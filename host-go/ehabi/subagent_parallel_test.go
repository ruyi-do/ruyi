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
	"testing"
	"time"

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

func TestSubagentWritePolicyInheritance(t *testing.T) {
	ctx := context.Background()
	// Default ask mode denies without matching allow rule or ApproveFunc.
	if subagentWriteAllowed(ctx, "t1", "ask", nil, "write", "src/a.go", nil) {
		t.Fatal("ask mode without rule or approveFn must deny")
	}
	// Saved allow rule for src/* permits src/a.go but not other/b.go.
	rules := []PolicyRule{
		{Action: "write", Resource: "src/*", Decision: "allow"},
		{Action: "write", Resource: "src/secret.go", Decision: "deny"},
	}
	if !subagentWriteAllowed(ctx, "t1", "ask", rules, "write", "src/a.go", nil) {
		t.Fatal("expected allow rule for src/* to permit src/a.go")
	}
	if subagentWriteAllowed(ctx, "t1", "ask", rules, "write", "other/b.go", nil) {
		t.Fatal("expected unmatched path other/b.go to be denied")
	}
	// Explicit deny rule overrides allow rule.
	if subagentWriteAllowed(ctx, "t1", "auto", rules, "write", "src/secret.go", nil) {
		t.Fatal("expected explicit deny rule to override auto and allow rule")
	}
	// ApproveFunc resolves ask mode when provided.
	if !subagentWriteAllowed(ctx, "t1", "ask", nil, "write", "other/b.go", func(context.Context, string, string, string) bool { return true }) {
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
