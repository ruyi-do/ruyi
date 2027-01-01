package ehabi

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"ruyi.local/host/blob"
	"ruyi.local/host/eventstore"
	"ruyi.local/host/provider"
	"ruyi.local/host/snapshot"
)

func initParallelSubagentRepo(t *testing.T) string {
	t.Helper()
	dir := t.TempDir()
	realDir, err := filepath.EvalSymlinks(dir)
	if err != nil {
		t.Fatal(err)
	}
	run := func(args ...string) {
		t.Helper()
		cmd := exec.Command("git", append([]string{"-C", realDir}, args...)...)
		cmd.Env = append(os.Environ(),
			"GIT_AUTHOR_NAME=test",
			"GIT_AUTHOR_EMAIL=test@example.com",
			"GIT_COMMITTER_NAME=test",
			"GIT_COMMITTER_EMAIL=test@example.com",
		)
		if out, err := cmd.CombinedOutput(); err != nil {
			t.Fatalf("git %v failed: %v\n%s", args, err, string(out))
		}
	}
	run("init", "-b", "main")
	if err := os.WriteFile(filepath.Join(realDir, "README.md"), []byte("hello\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	run("add", "README.md")
	run("commit", "-m", "initial commit")
	return realDir
}

func newParallelSubagentTestServer(t *testing.T, repoRoot string, handler http.HandlerFunc) (*Server, *eventstore.Store, *snapshot.ShadowGit, string) {
	t.Helper()
	ts := httptest.NewServer(handler)
	t.Cleanup(ts.Close)

	cfgPath := filepath.Join(t.TempDir(), "ruyi.json")
	cfgJSON, _ := json.Marshal(map[string]any{
		"providers": map[string]any{
			"mock": map[string]any{
				"name":         "Mock",
				"baseUrl":      ts.URL,
				"authOptional": true,
				"models":       map[string]any{"m1": map[string]any{"name": "M1"}},
			},
		},
	})
	if err := os.WriteFile(cfgPath, cfgJSON, 0o600); err != nil {
		t.Fatal(err)
	}
	reg := provider.NewRegistry(provider.RegistryOptions{
		Env:          map[string]string{},
		AuthFilePath: "/nonexistent/auth.json",
		ConfigPaths:  []string{cfgPath},
	})
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { store.Close() })

	sess := "ses_parallel"
	if _, err := store.OpenSession(sess, []string{repoRoot}, "real"); err != nil {
		t.Fatal(err)
	}
	sg := &snapshot.ShadowGit{
		RootDir:      filepath.Join(t.TempDir(), "snapshots"),
		WorktreeRoot: filepath.Join(t.TempDir(), "worktrees"),
	}
	srv := NewServer(Options{
		Store:          store,
		Providers:      reg,
		Snapshots:      sg,
		WorkspaceRoots: []string{repoRoot},
	})
	return srv, store, sg, sess
}

func TestRunParallelSubagentsIsolatedWorktreesAndMerge(t *testing.T) {
	repo := initParallelSubagentRepo(t)

	// Barrier proves both write subagents run concurrently.
	bothStarted := make(chan struct{})
	var startMu sync.Mutex
	started := map[string]bool{}
	rounds := map[string]int{}

	srv, store, sg, sess := newParallelSubagentTestServer(t, repo, func(w http.ResponseWriter, r *http.Request) {
		raw, _ := io.ReadAll(r.Body)
		body := string(raw)
		taskKey := ""
		switch {
		case strings.Contains(body, "create alpha.txt"):
			taskKey = "alpha"
		case strings.Contains(body, "create beta.txt"):
			taskKey = "beta"
		}
		startMu.Lock()
		round := rounds[taskKey]
		rounds[taskKey]++
		if !started[taskKey] && taskKey != "" {
			started[taskKey] = true
			if len(started) == 2 {
				close(bothStarted)
			}
		}
		startMu.Unlock()

		// On round 0, wait until both subagents are in-flight concurrently.
		if round == 0 {
			select {
			case <-bothStarted:
			case <-time.After(3 * time.Second):
				w.WriteHeader(http.StatusGatewayTimeout)
				return
			}
		}
		w.Header().Set("Content-Type", "text/event-stream")
		if round == 0 {
			file := taskKey + ".txt"
			args, _ := json.Marshal(map[string]string{"path": file, "content": "written by " + taskKey + "\n"})
			callID := "tc_" + taskKey
			fmt.Fprintf(w, "data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":%q,\"type\":\"function\",\"function\":{\"name\":\"write\",\"arguments\":%q}}]}}]}\n\n", callID, string(args))
			fmt.Fprint(w, "data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"tool_calls\"}]}\n\ndata: [DONE]\n\n")
			return
		}
		fmt.Fprintf(w, "data: {\"choices\":[{\"delta\":{\"content\":\"done %s\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n", taskKey)
	})

	// Set parent session approval mode to never so children inherit write permission.
	if _, err := store.Append(sess, []eventstore.EventInput{{Type: "policy/set", Data: map[string]any{"key": "approval", "value": "never"}}}); err != nil {
		t.Fatal(err)
	}

	resp, err := srv.RunParallelSubagents(context.Background(), sess, ParallelSubagentsRequest{
		Model:          "mock/m1",
		MaxConcurrency: 2,
		Merge:          true,
		Tasks: []SubagentTask{
			{ID: "alpha", Task: "create alpha.txt", Mode: "write", MaxSteps: 4},
			{ID: "beta", Task: "create beta.txt", Mode: "write", MaxSteps: 4},
		},
	})
	if err != nil {
		t.Fatalf("RunParallelSubagents: %v", err)
	}
	if len(resp.Results) != 2 {
		t.Fatalf("got %d results, want 2", len(resp.Results))
	}
	for _, r := range resp.Results {
		if !r.OK || !r.Wrote || !r.Merged || !r.CleanedUp {
			t.Fatalf("unexpected result for %s: %+v", r.ID, r)
		}
	}

	if got, err := os.ReadFile(filepath.Join(repo, "alpha.txt")); err != nil || string(got) != "written by alpha\n" {
		t.Fatalf("alpha.txt = %q, err=%v", string(got), err)
	}
	if got, err := os.ReadFile(filepath.Join(repo, "beta.txt")); err != nil || string(got) != "written by beta\n" {
		t.Fatalf("beta.txt = %q, err=%v", string(got), err)
	}
	wts, err := sg.ListWorktrees()
	if err != nil || len(wts) != 0 {
		t.Fatalf("expected all subagent worktrees cleaned up, got %+v (err=%v)", wts, err)
	}
}

func TestRunParallelSubagentsCleanupOnFailureAndPlanDenied(t *testing.T) {
	repo := initParallelSubagentRepo(t)
	srv, store, sg, sess := newParallelSubagentTestServer(t, repo, func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(http.StatusInternalServerError)
		_, _ = w.Write([]byte(`{"error":{"message":"boom"}}`))
	})

	// Failure cleans up worktree automatically.
	resp, err := srv.RunParallelSubagents(context.Background(), sess, ParallelSubagentsRequest{
		Model: "mock/m1",
		Merge: true,
		Tasks: []SubagentTask{
			{ID: "fail1", Task: "will fail", Mode: "write", MaxSteps: 2},
		},
	})
	if err != nil {
		t.Fatal(err)
	}
	if resp.Results[0].OK || !resp.Results[0].CleanedUp {
		t.Fatalf("expected failed subagent to clean up worktree, got %+v", resp.Results[0])
	}
	if wts, _ := sg.ListWorktrees(); len(wts) != 0 {
		t.Fatalf("leaked worktrees after failure: %+v", wts)
	}

	// Plan preset denies write-mode subagents immediately.
	if _, err := store.Append(sess, []eventstore.EventInput{{Type: "policy/set", Data: map[string]any{"key": "preset", "value": "plan"}}}); err != nil {
		t.Fatal(err)
	}
	resp2, err := srv.RunParallelSubagents(context.Background(), sess, ParallelSubagentsRequest{
		Model: "mock/m1",
		Tasks: []SubagentTask{
			{ID: "plan1", Task: "should be denied", Mode: "write", MaxSteps: 2},
		},
	})
	if err != nil {
		t.Fatal(err)
	}
	if resp2.Results[0].OK || resp2.Results[0].Code != "CAPABILITY_DENIED" {
		t.Fatalf("expected CAPABILITY_DENIED in plan preset, got %+v", resp2.Results[0])
	}
}

func TestRunParallelSubagentsPartialFailureIsolatesSibling(t *testing.T) {
	repo := initParallelSubagentRepo(t)
	var mu sync.Mutex
	rounds := map[string]int{}
	srv, store, sg, sess := newParallelSubagentTestServer(t, repo, func(w http.ResponseWriter, r *http.Request) {
		raw, _ := io.ReadAll(r.Body)
		body := string(raw)
		taskKey := ""
		switch {
		case strings.Contains(body, "create good.txt"):
			taskKey = "good"
		case strings.Contains(body, "create bad.txt"):
			taskKey = "bad"
		}
		if taskKey == "bad" {
			w.WriteHeader(http.StatusInternalServerError)
			_, _ = w.Write([]byte(`{"error":{"message":"boom"}}`))
			return
		}
		mu.Lock()
		round := rounds[taskKey]
		rounds[taskKey]++
		mu.Unlock()
		w.Header().Set("Content-Type", "text/event-stream")
		if round == 0 {
			args, _ := json.Marshal(map[string]string{"path": "good.txt", "content": "sibling survived\n"})
			fmt.Fprintf(w, "data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"tc_good\",\"type\":\"function\",\"function\":{\"name\":\"write\",\"arguments\":%q}}]}}]}\n\n", string(args))
			fmt.Fprint(w, "data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"tool_calls\"}]}\n\ndata: [DONE]\n\n")
			return
		}
		fmt.Fprint(w, "data: {\"choices\":[{\"delta\":{\"content\":\"good done\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n")
	})
	if _, err := store.Append(sess, []eventstore.EventInput{{Type: "policy/set", Data: map[string]any{"key": "approval", "value": "never"}}}); err != nil {
		t.Fatal(err)
	}

	resp, err := srv.RunParallelSubagents(context.Background(), sess, ParallelSubagentsRequest{
		Model:          "mock/m1",
		MaxConcurrency: 2,
		Merge:          true,
		Tasks: []SubagentTask{
			{ID: "bad", Task: "create bad.txt", Mode: "write", MaxSteps: 3},
			{ID: "good", Task: "create good.txt", Mode: "write", MaxSteps: 3},
		},
	})
	if err != nil {
		t.Fatalf("RunParallelSubagents: %v", err)
	}
	if len(resp.Results) != 2 {
		t.Fatalf("got %d results, want 2", len(resp.Results))
	}
	bad, good := resp.Results[0], resp.Results[1]
	if bad.ID != "bad" || bad.OK || bad.Merged || !bad.CleanedUp || bad.Error == "" {
		t.Fatalf("failed sibling result = %+v", bad)
	}
	if good.ID != "good" || !good.OK || !good.Wrote || !good.Merged || !good.CleanedUp {
		t.Fatalf("successful sibling result = %+v", good)
	}
	if got, err := os.ReadFile(filepath.Join(repo, "good.txt")); err != nil || string(got) != "sibling survived\n" {
		t.Fatalf("good.txt = %q, err=%v", string(got), err)
	}
	if _, err := os.Stat(filepath.Join(repo, "bad.txt")); !os.IsNotExist(err) {
		t.Fatalf("bad.txt should not exist in repo (err=%v)", err)
	}
	if wts, err := sg.ListWorktrees(); err != nil || len(wts) != 0 {
		t.Fatalf("expected all worktrees cleaned up, got %+v (err=%v)", wts, err)
	}
}

func TestSubagentWritePolicyInheritance(t *testing.T) {
	ctx := context.Background()
	// Default ask mode denies without matching allow rule or ApproveFunc.
	if subagentWriteAllowed(ctx, "t1", subagentPolicyContext{approval: "ask"}, "write", "src/a.go") {
		t.Fatal("ask mode without rule or approveFn must deny")
	}
	// Saved allow rule for src/* permits src/a.go but not other/b.go.
	rules := []PolicyRule{
		{Action: "write", Resource: "src/*", Decision: "allow"},
		{Action: "write", Resource: "src/secret.go", Decision: "deny"},
	}
	if !subagentWriteAllowed(ctx, "t1", subagentPolicyContext{approval: "ask", savedRules: rules}, "write", "src/a.go") {
		t.Fatal("expected allow rule for src/* to permit src/a.go")
	}
	if subagentWriteAllowed(ctx, "t1", subagentPolicyContext{approval: "ask", savedRules: rules}, "write", "other/b.go") {
		t.Fatal("expected unmatched path other/b.go to be denied")
	}
	// Explicit deny rule overrides allow rule.
	if subagentWriteAllowed(ctx, "t1", subagentPolicyContext{approval: "auto", savedRules: rules}, "write", "src/secret.go") {
		t.Fatal("expected explicit deny rule to override auto and allow rule")
	}
	// ApproveFunc resolves ask mode when provided.
	if !subagentWriteAllowed(ctx, "t1", subagentPolicyContext{
		approval:  "ask",
		approveFn: func(context.Context, string, string, string) bool { return true },
	}, "write", "other/b.go") {
		t.Fatal("expected ApproveFunc=true to allow write")
	}
}

func TestHandleSubagentParallelRPC(t *testing.T) {
	repo := initParallelSubagentRepo(t)
	srv, _, _, sess := newParallelSubagentTestServer(t, repo, func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "text/event-stream")
		fmt.Fprint(w, "data: {\"choices\":[{\"delta\":{\"content\":\"ok\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n")
	})
	initResp := srv.Handle(context.Background(), []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"`+sess+`"}}`))
	if initResp == nil || initResp.Error != nil {
		t.Fatalf("initialize failed: %+v", initResp)
	}
	req := `{"jsonrpc":"2.0","id":2,"method":"subagent.parallel","params":{"model":"mock/m1","tasks":[{"id":"r1","task":"inspect","mode":"read"},{"id":"r2","task":"inspect 2","mode":"read"}]}}`
	resp := srv.Handle(context.Background(), []byte(req))
	if resp == nil || resp.Error != nil {
		t.Fatalf("subagent.parallel rpc error: %+v", resp)
	}
	out, ok := resp.Result.(ParallelSubagentsResponse)
	if !ok || len(out.Results) != 2 || !out.Results[0].OK || !out.Results[1].OK {
		t.Fatalf("unexpected subagent.parallel result: %+v", resp.Result)
	}
	// Empty tasks returns JSON-RPC invalid params error.
	bad := srv.Handle(context.Background(), []byte(`{"jsonrpc":"2.0","id":3,"method":"subagent.parallel","params":{"tasks":[]}}`))
	if bad == nil || bad.Error == nil || bad.Error.Code != -32602 {
		t.Fatalf("expected -32602 for empty tasks, got %+v", bad)
	}
}

func TestRunParallelSubagentsRoutingFallbackAndTelemetry(t *testing.T) {
	repo := initParallelSubagentRepo(t)
	var primaryHits, backupHits int
	primary := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		primaryHits++
		http.Error(w, "unavailable", http.StatusServiceUnavailable)
	}))
	defer primary.Close()
	backup := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		backupHits++
		w.Header().Set("Content-Type", "text/event-stream")
		fmt.Fprint(w, "data: {\"choices\":[{\"delta\":{\"content\":\"done via backup\"},\"finish_reason\":\"stop\"}],\"usage\":{\"prompt_tokens\":75,\"completion_tokens\":20,\"prompt_tokens_details\":{\"cached_tokens\":25}}}\n\ndata: [DONE]\n\n")
	}))
	defer backup.Close()

	cfgPath := filepath.Join(t.TempDir(), "ruyi.json")
	cfgJSON, _ := json.Marshal(map[string]any{
		"providers": map[string]any{
			"p1": map[string]any{"name": "P1", "baseUrl": primary.URL, "authOptional": true, "models": map[string]any{"m1": map[string]any{"name": "M1"}}},
			"p2": map[string]any{"name": "P2", "baseUrl": backup.URL, "authOptional": true, "models": map[string]any{"m2": map[string]any{"name": "M2"}}},
		},
		"routing": map[string]any{
			"fallbacks":          map[string][]string{"p1/m1": {"p2/m2"}},
			"maxRetries":         0,
			"circuitThreshold":   1,
			"circuitCooldownSec": 60,
		},
	})
	if err := os.WriteFile(cfgPath, cfgJSON, 0o600); err != nil {
		t.Fatal(err)
	}
	reg := provider.NewRegistry(provider.RegistryOptions{AuthFilePath: "/nonexistent/auth.json", ConfigPaths: []string{cfgPath}})
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	sess := "ses_sub_fb"
	if _, err := store.OpenSession(sess, []string{repo}, "real"); err != nil {
		t.Fatal(err)
	}
	srv := NewServer(Options{Store: store, Providers: reg, WorkspaceRoots: []string{repo}})
	res, err := srv.RunParallelSubagents(context.Background(), sess, ParallelSubagentsRequest{
		Model: "p1/m1",
		Tasks: []SubagentTask{{ID: "t1", Task: "summarize", Mode: "read"}},
	})
	if err != nil {
		t.Fatalf("RunParallelSubagents failed: %v", err)
	}
	if len(res.Results) != 1 || !res.Results[0].OK {
		t.Fatalf("unexpected results: %+v", res.Results)
	}
	r := res.Results[0]
	if r.Text != "done via backup" || r.UsedModel != "p2/m2" || r.FallbackFrom != "p1/m1" || r.Steps != 1 {
		t.Fatalf("unexpected routing telemetry: %+v", r)
	}
	if r.Usage.InputTokens != 75 || r.Usage.OutputTokens != 20 || r.Usage.CacheReadTokens != 25 {
		t.Fatalf("unexpected usage: %+v", r.Usage)
	}
	if primaryHits != 1 || backupHits != 1 {
		t.Fatalf("expected primary=1 backup=1, got primary=%d backup=%d", primaryHits, backupHits)
	}
}

func TestParallelSubagentManifestRuntime(t *testing.T) {
	repo := initParallelSubagentRepo(t)
	ruyiHome := t.TempDir()
	t.Setenv("RUYI_HOME", ruyiHome)
	subagentDir := filepath.Join(ruyiHome, "subagents")
	if err := os.MkdirAll(subagentDir, 0o700); err != nil {
		t.Fatal(err)
	}
	manifest := `{"id":"reviewer","name":"Reviewer","maxSteps":2,"readonly":true,"systemPrompt":"MANIFEST_REVIEWER_PROMPT","allowedTools":["read"]}`
	if err := os.WriteFile(filepath.Join(subagentDir, "reviewer.json"), []byte(manifest), 0o600); err != nil {
		t.Fatal(err)
	}

	var calls atomic.Int32
	srv, _, _, sess := newParallelSubagentTestServer(t, repo, func(w http.ResponseWriter, r *http.Request) {
		call := calls.Add(1)
		raw, _ := io.ReadAll(r.Body)
		body := string(raw)
		var reqBody struct {
			Tools []struct {
				Function struct {
					Name string `json:"name"`
				} `json:"function"`
			} `json:"tools"`
		}
		if err := json.Unmarshal(raw, &reqBody); err != nil {
			t.Errorf("decode model request: %v", err)
		}
		toolNames := make(map[string]bool, len(reqBody.Tools))
		for _, tool := range reqBody.Tools {
			toolNames[tool.Function.Name] = true
		}
		if !strings.Contains(body, "MANIFEST_REVIEWER_PROMPT") {
			t.Errorf("request missing manifest system prompt: %s", body)
		}
		if !toolNames["read"] || !toolNames["list_dir"] {
			t.Errorf("request missing allowed read tools: %v", toolNames)
		}
		if toolNames["write"] || toolNames["edit"] {
			t.Errorf("readonly manifest must not receive write/edit schemas: %v", toolNames)
		}
		w.Header().Set("Content-Type", "text/event-stream")
		if call == 1 {
			args, _ := json.Marshal(map[string]string{"path": "README.md", "content": "should not write\n"})
			fmt.Fprintf(w, "data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"tc_denied\",\"type\":\"function\",\"function\":{\"name\":\"write\",\"arguments\":%q}}]}}]}\n\ndata: {\"choices\":[{\"delta\":{},\"finish_reason\":\"tool_calls\"}]}\n\ndata: [DONE]\n\n", string(args))
			return
		}
		if !strings.Contains(body, "CAPABILITY_DENIED") {
			t.Errorf("disallowed tool call must be denied at execution time: %s", body)
		}
		fmt.Fprint(w, "data: {\"choices\":[{\"delta\":{\"content\":\"manifest result\"},\"finish_reason\":\"stop\"}],\"usage\":{\"prompt_tokens\":10,\"completion_tokens\":3}}\n\ndata: [DONE]\n\n")
	})

	res, err := srv.RunParallelSubagents(context.Background(), sess, ParallelSubagentsRequest{
		Model: "mock/m1",
		Tasks: []SubagentTask{{ID: "t1", Task: "inspect repo", Agent: "reviewer"}},
	})
	if err != nil {
		t.Fatalf("RunParallelSubagents failed: %v", err)
	}
	if len(res.Results) != 1 || !res.Results[0].OK {
		t.Fatalf("unexpected manifest subagent result: %+v", res.Results)
	}
	r := res.Results[0]
	if r.Agent != "reviewer" || r.Mode != "read" || r.Text != "manifest result" || r.Steps != 2 || r.Wrote {
		t.Fatalf("unexpected manifest subagent telemetry: %+v", r)
	}
	if calls.Load() != 2 {
		t.Fatalf("model calls=%d, want 2", calls.Load())
	}

	missing, err := srv.RunParallelSubagents(context.Background(), sess, ParallelSubagentsRequest{
		Model: "mock/m1",
		Tasks: []SubagentTask{{ID: "t2", Task: "inspect", Agent: "missing-agent"}},
	})
	if err != nil {
		t.Fatalf("RunParallelSubagents missing agent failed: %v", err)
	}
	if len(missing.Results) != 1 || missing.Results[0].Code != "AGENT_NOT_FOUND" || missing.Results[0].OK {
		t.Fatalf("expected AGENT_NOT_FOUND, got %+v", missing.Results)
	}
	if calls.Load() != 2 {
		t.Fatalf("unknown agent must not call model, calls=%d", calls.Load())
	}

	writeDenied, err := srv.RunParallelSubagents(context.Background(), sess, ParallelSubagentsRequest{
		Model: "mock/m1",
		Tasks: []SubagentTask{{ID: "t3", Task: "modify", Mode: "write", Agent: "reviewer"}},
	})
	if err != nil {
		t.Fatalf("RunParallelSubagents readonly write failed: %v", err)
	}
	if len(writeDenied.Results) != 1 || writeDenied.Results[0].Code != "CAPABILITY_DENIED" || writeDenied.Results[0].OK {
		t.Fatalf("expected CAPABILITY_DENIED for readonly write, got %+v", writeDenied.Results)
	}
}

func TestHandleSubagentParallelDryRunAndReplay(t *testing.T) {
	fixtures := NewFixtureStore()
	wtRoot := filepath.Join(t.TempDir(), "wt")
	sg := &snapshot.ShadowGit{RootDir: filepath.Join(t.TempDir(), "snap"), WorktreeRoot: wtRoot}

	dry := NewServer(Options{Mode: ModeDryRun, Fixtures: fixtures, Snapshots: sg, WorkspaceRoots: []string{t.TempDir()}})
	dry.Handle(context.Background(), []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_sub_dry"}}`))
	req := `{"jsonrpc":"2.0","id":2,"method":"subagent.parallel","params":{"tasks":[{"id":"w1","task":"modify file","mode":"write"}]}}`
	resp := dry.Handle(context.Background(), []byte(req))
	if resp == nil || resp.Error != nil {
		t.Fatalf("dryrun failed: %+v", resp)
	}
	sim := resp.Result.(map[string]any)
	if sim["simulated"] != true {
		t.Fatalf("expected simulated=true, got %+v", sim)
	}
	if _, err := os.Stat(wtRoot); !os.IsNotExist(err) {
		t.Fatalf("dryrun must not create worktrees")
	}

	// Replay returns the recorded fixture with zero side effects.
	rep := NewServer(Options{Mode: ModeReplay, Fixtures: fixtures, Snapshots: sg, WorkspaceRoots: []string{t.TempDir()}})
	rep.Handle(context.Background(), []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_sub_rep"}}`))
	repResp := rep.Handle(context.Background(), []byte(req))
	if repResp == nil || repResp.Error != nil {
		t.Fatalf("replay failed: %+v", repResp)
	}
	if repRes := repResp.Result.(map[string]any); repRes["simulated"] != true {
		t.Fatalf("unexpected replay result: %+v", repRes)
	}

	// Missing replay fixture returns REPLAY_MISMATCH.
	miss := rep.Handle(context.Background(), []byte(`{"jsonrpc":"2.0","id":3,"method":"subagent.parallel","params":{"tasks":[{"id":"w2","task":"other","mode":"read"}]}}`))
	missRes := miss.Result.(map[string]any)
	if missRes["ok"] != false || missRes["error"].(map[string]string)["code"] != "REPLAY_MISMATCH" {
		t.Fatalf("expected REPLAY_MISMATCH, got %+v", missRes)
	}
}

func TestRunParallelSubagentsPersistsAuditEventAndBlobRef(t *testing.T) {
	repo := initParallelSubagentRepo(t)
	srv, store, _, sess := newParallelSubagentTestServer(t, repo, func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "text/event-stream")
		fmt.Fprint(w, "data: {\"choices\":[{\"delta\":{\"content\":\"audited\"},\"finish_reason\":\"stop\"}],\"usage\":{\"prompt_tokens\":40,\"completion_tokens\":10}}\n\ndata: [DONE]\n\n")
	})
	blobs := &blob.Store{RootDir: filepath.Join(t.TempDir(), "blobs")}
	srv.blobs = blobs

	res, err := srv.RunParallelSubagents(context.Background(), sess, ParallelSubagentsRequest{
		Model: "mock/m1",
		Tasks: []SubagentTask{{ID: "a1", Task: "audit me", Mode: "read"}},
	})
	if err != nil {
		t.Fatalf("RunParallelSubagents failed: %v", err)
	}
	if len(res.Results) != 1 || !res.Results[0].OK {
		t.Fatalf("unexpected results: %+v", res.Results)
	}
	ref := res.Results[0].TranscriptBlobRef
	if ref == "" || !blobs.Has(ref) {
		t.Fatalf("expected transcript blob stored, got ref=%q", ref)
	}
	events, err := store.ReadAfter(sess, -1)
	if err != nil {
		t.Fatalf("ReadAfter failed: %v", err)
	}
	var found bool
	for _, ev := range events {
		if ev.Type != "subagent/completed" {
			continue
		}
		found = true
		var data map[string]any
		if err := json.Unmarshal(ev.Data, &data); err != nil {
			t.Fatalf("decode audit event: %v", err)
		}
		if data["taskId"] != "a1" || data["ok"] != true || data["transcriptBlobRef"] != ref || data["usedModel"] != "mock/m1" {
			t.Fatalf("unexpected audit event data: %+v", data)
		}
	}
	if !found {
		t.Fatalf("expected subagent/completed audit event in eventstore, got %d events", len(events))
	}
}
