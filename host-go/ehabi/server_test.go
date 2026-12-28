package ehabi

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"ruyi.local/host/capability"
	"ruyi.local/host/eventstore"
	"ruyi.local/host/provider"
	"ruyi.local/host/snapshot"
)

func TestEhabiServerCoreMethodsAndCapabilityChecks(t *testing.T) {
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore open failed: %v", err)
	}
	defer store.Close()

	srv := NewServer(Options{Store: store, WorkspaceRoots: []string{root}})
	ctx := context.Background()

	// Initialize handshake
	initResp := srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","kernelVersion":"0.0.25","sessionId":"ses_ehabi","capabilities":["ndjson"]}}`))
	if initResp == nil || initResp.Error != nil {
		t.Fatalf("initialize failed: %+v", initResp)
	}
	initMap := initResp.Result.(map[string]any)
	digest := initMap["policyDigest"].(string)
	if digest == "" {
		t.Fatal("expected non-empty policyDigest")
	}

	// log.append returns contiguous seqs
	logResp := srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":2,"method":"log.append","params":{"sessionId":"ses_ehabi","events":[{"type":"turn/start","data":{"turn":1}}]}}`))
	if logResp == nil || logResp.Error != nil {
		t.Fatalf("log.append failed: %+v", logResp)
	}

	// fs.write with valid one-time token succeeds, replay fails
	now := time.Now().UnixMilli()
	target := filepath.Join(root, "hello.txt")
	tokBytes, _ := json.Marshal(&capability.Token{
		CapID: "cap_w1", SessionID: "ses_ehabi", Turn: 1, Step: 1,
		EffectKind: "FsWrite", Ops: []string{"write"}, Resources: []string{target},
		Write: true, Preset: "build", PolicyDigest: digest, IssuedAt: now, ExpiresAt: now + 60000,
	})
	writeReq, _ := json.Marshal(map[string]any{
		"jsonrpc": "2.0", "id": 3, "method": "fs.write",
		"params": map[string]any{"path": target, "content": "from go ehabi", "token": json.RawMessage(tokBytes)},
	})
	wResp := srv.Handle(ctx, writeReq)
	if wResp == nil || wResp.Result.(map[string]any)["ok"] != true {
		t.Fatalf("fs.write failed: %+v", wResp)
	}
	got, _ := os.ReadFile(target)
	if string(got) != "from go ehabi" {
		t.Fatalf("unexpected written file: %q", string(got))
	}
	// Replay rejected
	wReplay := srv.Handle(ctx, writeReq)
	if wReplay.Result.(map[string]any)["ok"] != false {
		t.Fatalf("expected replayed token rejected, got %+v", wReplay)
	}
}

func TestRunRealBloodKernelEhabiSelftest(t *testing.T) {
	kernelBin := filepath.Join("..", "..", ".probe-out", "ruyi_kernel")
	if _, err := os.Stat(kernelBin); err != nil {
		t.Skipf("ruyi_kernel not built at %s; skipping live Blood kernel test", kernelBin)
	}
	ws := t.TempDir()
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore open failed: %v", err)
	}
	defer store.Close()

	srv := NewServer(Options{Store: store, WorkspaceRoots: []string{ws}})
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	res, err := RunKernel(ctx, kernelBin, []string{"ehabi-selftest", "ses_go_blood"}, srv)
	if err != nil {
		t.Fatalf("RunKernel error: %v (stderr=%s)", err, res.Stderr)
	}
	if res.ExitCode != 0 || !strings.Contains(res.Stderr, "ehabi-selftest ok") {
		t.Fatalf("unexpected kernel selftest result: exit=%d stderr=%q", res.ExitCode, res.Stderr)
	}
	evs, err := store.ReadAfter("ses_go_blood", -1)
	if err != nil || len(evs) != 2 || evs[0].Type != "turn/start" || evs[1].Type != "turn/end" {
		t.Fatalf("expected turn/start + turn/end persisted by Go host, got %+v err=%v", evs, err)
	}
}

func waitPending[T any](t *testing.T, fn func() []T) []T {
	t.Helper()
	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		items := fn()
		if len(items) > 0 {
			return items
		}
		time.Sleep(5 * time.Millisecond)
	}
	t.Fatal("timed out waiting for pending broker item")
	return nil
}

func TestEhabiPermissionAskBrokersAndPolicyDigest(t *testing.T) {
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore open failed: %v", err)
	}
	defer store.Close()

	srv := NewServer(Options{Store: store, WorkspaceRoots: []string{root}})
	ctx := context.Background()
	initResp := srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_perm"}}`))
	if initResp == nil || initResp.Error != nil {
		t.Fatalf("initialize failed: %+v", initResp)
	}
	initialDigest := initResp.Result.(map[string]any)["policyDigest"].(string)

	// 1) allow-once preserves policyDigest
	ask1Ch := make(chan *rpcResponse, 1)
	go func() {
		req, _ := json.Marshal(map[string]any{
			"jsonrpc": "2.0", "id": 2, "method": "permission.ask",
			"params": map[string]any{
				"callId": "call_1", "toolName": "shell", "action": "shell", "resource": "go test ./...",
				"suggestedRule": map[string]string{"action": "shell", "resource": "go test *"},
			},
		})
		ask1Ch <- srv.Handle(ctx, req)
	}()
	pending := waitPending(t, srv.ListPendingApprovals)
	res1, err := srv.RespondApproval(pending[0].ApprovalID, "allow", nil)
	if err != nil {
		t.Fatalf("RespondApproval allow-once failed: %v", err)
	}
	if res1.Outcome != "allowed-once" || res1.PolicyDigest != initialDigest {
		t.Fatalf("unexpected allow-once result: %+v (initialDigest=%s)", res1, initialDigest)
	}
	resp1 := <-ask1Ch
	if resp1.Result.(ApprovalResult).Outcome != "allowed-once" {
		t.Fatalf("kernel response mismatch: %+v", resp1)
	}

	// 2) allow + savedRule validates exact match, shell safety, bare wildcard, and updates policyDigest
	ask2Ch := make(chan *rpcResponse, 1)
	go func() {
		req, _ := json.Marshal(map[string]any{
			"jsonrpc": "2.0", "id": 3, "method": "permission.ask",
			"params": map[string]any{
				"toolName": "shell", "action": "shell", "resource": "go test ./ehabi",
				"suggestedRule": map[string]string{"action": "shell", "resource": "go test *"},
			},
		})
		ask2Ch <- srv.Handle(ctx, req)
	}()
	pending = waitPending(t, srv.ListPendingApprovals)
	id2 := pending[0].ApprovalID
	if _, err := srv.RespondApproval(id2, "allow", &SavedRule{Action: "shell", Resource: "*"}); !errors.Is(err, ErrInvalidRule) {
		t.Fatalf("expected bare wildcard rejection, got %v", err)
	}
	if _, err := srv.RespondApproval(id2, "allow", &SavedRule{Action: "shell", Resource: "go build *"}); !errors.Is(err, ErrInvalidRule) {
		t.Fatalf("expected mismatched rule rejection, got %v", err)
	}
	if _, err := srv.RespondApproval(id2, "deny", &SavedRule{Action: "shell", Resource: "go test *"}); !errors.Is(err, ErrInvalidRule) {
		t.Fatalf("expected savedRule on deny rejected, got %v", err)
	}
	res2, err := srv.RespondApproval(id2, "allow", &SavedRule{Action: "shell", Resource: "go test *"})
	if err != nil {
		t.Fatalf("RespondApproval savedRule failed: %v", err)
	}
	if res2.PolicyDigest == initialDigest || res2.SavedRule == nil {
		t.Fatalf("expected updated policyDigest & savedRule, got %+v", res2)
	}
	if _, err := srv.RespondApproval(id2, "allow", nil); !errors.Is(err, ErrApprovalResolved) {
		t.Fatalf("expected ErrApprovalResolved on replay, got %v", err)
	}
	<-ask2Ch

	polResp := srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":4,"method":"policy.get","params":{}}`))
	polMap := polResp.Result.(map[string]any)
	if polMap["policyDigest"].(string) != res2.PolicyDigest {
		t.Fatalf("policy.get digest mismatch: got %v want %v", polMap["policyDigest"], res2.PolicyDigest)
	}
	if len(polMap["savedRules"].([]PolicyRule)) != 1 {
		t.Fatalf("expected 1 savedRule, got %+v", polMap["savedRules"])
	}

	// 3) Close() fail-closed cancels pending approvals
	ask3Ch := make(chan *rpcResponse, 1)
	go func() {
		ask3Ch <- srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":5,"method":"permission.ask","params":{"toolName":"shell","action":"shell","resource":"ls"}}`))
	}()
	waitPending(t, srv.ListPendingApprovals)
	srv.Close()
	resp3 := <-ask3Ch
	if resp3.Result.(ApprovalResult).Outcome != "cancelled" {
		t.Fatalf("expected Close() to cancel pending approval, got %+v", resp3)
	}

	// 4) approvalPolicy == "never" deterministically rejects without blocking
	if _, err := store.Append("ses_perm", []eventstore.EventInput{
		{Type: "policy/set", Data: map[string]string{"key": "approval", "value": "never"}},
	}); err != nil {
		t.Fatalf("append policy/set failed: %v", err)
	}
	resp4 := srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":6,"method":"permission.ask","params":{"toolName":"shell","action":"shell","resource":"rm -rf tmp"}}`))
	if resp4.Result.(ApprovalResult).Outcome != "rejected" {
		t.Fatalf("expected immediate reject under approval=never, got %+v", resp4)
	}
}

func TestEhabiQuestionAskBrokerAndClose(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore open failed: %v", err)
	}
	defer store.Close()

	srv := NewServer(Options{Store: store, WorkspaceRoots: []string{t.TempDir()}})
	ctx := context.Background()
	srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_q"}}`))

	qCh := make(chan *rpcResponse, 1)
	go func() {
		qCh <- srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":2,"method":"question.ask","params":{"questions":[{"id":"q1","prompt":"Pick mode"}]}}`))
	}()
	pending := waitPending(t, srv.ListPendingQuestions)
	ansRes, err := srv.AnswerQuestion(pending[0].QuestionID, "build")
	if err != nil {
		t.Fatalf("AnswerQuestion failed: %v", err)
	}
	if !ansRes.Answered || ansRes.Answer != "build" {
		t.Fatalf("unexpected answer result: %+v", ansRes)
	}
	if _, err := srv.AnswerQuestion(pending[0].QuestionID, "plan"); !errors.Is(err, ErrQuestionAnswered) {
		t.Fatalf("expected ErrQuestionAnswered, got %v", err)
	}
	qResp := <-qCh
	if !qResp.Result.(QuestionResult).Answered || qResp.Result.(QuestionResult).Answer != "build" {
		t.Fatalf("kernel question response mismatch: %+v", qResp)
	}

	// Close() cancels pending question
	q2Ch := make(chan *rpcResponse, 1)
	go func() {
		q2Ch <- srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":3,"method":"question.ask","params":{"questions":[{"id":"q2","prompt":"Wait"}]}}`))
	}()
	waitPending(t, srv.ListPendingQuestions)
	srv.Close()
	q2Resp := <-q2Ch
	res2 := q2Resp.Result.(QuestionResult)
	if res2.Answered || res2.Reason != "cancelled" {
		t.Fatalf("expected cancelled question on Close(), got %+v", res2)
	}
}

func TestEhabiSnapshotCreateAndRestore(t *testing.T) {
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	snapRoot := t.TempDir()
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore open failed: %v", err)
	}
	defer store.Close()

	origFile := filepath.Join(root, "a.txt")
	extraFile := filepath.Join(root, "new.txt")
	if err := os.WriteFile(origFile, []byte("v1"), 0o644); err != nil {
		t.Fatalf("write seed file failed: %v", err)
	}

	srv := NewServer(Options{
		Store:          store,
		Snapshots:      snapshot.New(snapRoot),
		WorkspaceRoots: []string{root},
	})
	ctx := context.Background()
	initResp := srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_snap"}}`))
	digest := initResp.Result.(map[string]any)["policyDigest"].(string)

	// Missing token rejected
	noTok := srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":2,"method":"snapshot.create","params":{"turn":1,"step":1,"phase":"pre"}}`))
	if noTok.Result.(map[string]any)["ok"] != false {
		t.Fatalf("expected missing capability token rejected, got %+v", noTok)
	}

	now := time.Now().UnixMilli()
	createTok, _ := json.Marshal(&capability.Token{
		CapID: "cap_sc1", SessionID: "ses_snap", Turn: 1, Step: 1,
		EffectKind: "Snapshot", Ops: []string{"create"}, Resources: []string{root},
		Write: false, Preset: "build", PolicyDigest: digest, IssuedAt: now, ExpiresAt: now + 60000,
	})
	createReq, _ := json.Marshal(map[string]any{
		"jsonrpc": "2.0", "id": 3, "method": "snapshot.create",
		"params": map[string]any{"turn": 1, "step": 1, "phase": "pre", "token": json.RawMessage(createTok)},
	})
	createResp := srv.Handle(ctx, createReq)
	cr := createResp.Result.(map[string]any)
	if cr["ok"] != true {
		t.Fatalf("snapshot.create failed: %+v", createResp)
	}
	snapID := cr["snapshotId"].(string)
	snaps, err := store.ListSnapshots("ses_snap")
	if err != nil || len(snaps) != 1 || snaps[0].SnapshotID != snapID {
		t.Fatalf("expected persisted snapshot row, got %+v err=%v", snaps, err)
	}

	// Mutate workspace and restore
	_ = os.WriteFile(origFile, []byte("v2"), 0o644)
	_ = os.WriteFile(extraFile, []byte("extra"), 0o644)

	restoreTok, _ := json.Marshal(&capability.Token{
		CapID: "cap_sr1", SessionID: "ses_snap", Turn: 1, Step: 2,
		EffectKind: "Snapshot", Ops: []string{"restore"}, Resources: []string{snapID},
		Write: false, Preset: "build", PolicyDigest: digest, IssuedAt: now, ExpiresAt: now + 60000,
	})
	restoreReq, _ := json.Marshal(map[string]any{
		"jsonrpc": "2.0", "id": 4, "method": "snapshot.restore",
		"params": map[string]any{"snapshotId": snapID, "paths": []string{"a.txt", "new.txt"}, "token": json.RawMessage(restoreTok)},
	})
	restoreResp := srv.Handle(ctx, restoreReq)
	rr := restoreResp.Result.(map[string]any)
	if rr["ok"] != true {
		t.Fatalf("snapshot.restore failed: %+v", restoreResp)
	}
	got, _ := os.ReadFile(origFile)
	if string(got) != "v1" {
		t.Fatalf("expected a.txt restored to v1, got %q", string(got))
	}
	if _, err := os.Stat(extraFile); !os.IsNotExist(err) {
		t.Fatalf("expected new.txt deleted on restore, err=%v", err)
	}

	// Replay rejected
	replayResp := srv.Handle(ctx, restoreReq)
	if replayResp.Result.(map[string]any)["ok"] != false {
		t.Fatalf("expected replayed snapshot token rejected, got %+v", replayResp)
	}
}

func TestEhabiLlmCallStreamingToolCalls(t *testing.T) {
	var capturedBody map[string]any
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_ = json.NewDecoder(r.Body).Decode(&capturedBody)
		w.Header().Set("Content-Type", "text/event-stream")
		flusher, _ := w.(http.Flusher)
		chunks := []string{
			`data: {"choices":[{"delta":{"content":"Let me check."}}]}`,
			`data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"tc_1","function":{"name":"fs_read","arguments":"{\"path\":"}}]}}]}`,
			`data: {"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"\"a.txt\"}"}}]},"finish_reason":"stop"}]}`,
			`data: {"usage":{"prompt_tokens":12,"completion_tokens":7,"prompt_cache_hit_tokens":3}}`,
			`data: [DONE]`,
		}
		for _, c := range chunks {
			fmt.Fprintf(w, "%s\n\n", c)
			flusher.Flush()
		}
	}))
	defer ts.Close()

	cfgPath := filepath.Join(t.TempDir(), "ruyi.json")
	cfgJSON, _ := json.Marshal(map[string]any{
		"providers": map[string]any{
			"local": map[string]any{
				"name":         "Local Mock",
				"baseUrl":      ts.URL,
				"authOptional": true,
				"models": map[string]any{
					"mock-1": map[string]any{"name": "Mock 1"},
				},
			},
		},
	})
	if err := os.WriteFile(cfgPath, cfgJSON, 0o600); err != nil {
		t.Fatalf("write config failed: %v", err)
	}
	reg := provider.NewRegistry(provider.RegistryOptions{
		Env:          map[string]string{"DEEPSEEK_API_KEY": "sk-test-local"},
		AuthFilePath: "/nonexistent/auth.json",
		ConfigPaths:  []string{cfgPath},
	})
	var mu sync.Mutex
	var notifs []string
	srv := NewServer(Options{
		Providers:      reg,
		WorkspaceRoots: []string{t.TempDir()},
		Notify: func(method string, params any) {
			mu.Lock()
			notifs = append(notifs, method)
			mu.Unlock()
		},
	})
	ctx := context.Background()
	srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_llm"}}`))

	req, _ := json.Marshal(map[string]any{
		"jsonrpc": "2.0", "id": 2, "method": "llm.call",
		"params": map[string]any{
			"effectId": "eff_1",
			"request": map[string]any{
				"config":   map[string]string{"model": "local/mock-1"},
				"messages": []map[string]string{{"role": "user", "content": "read a.txt"}},
				"tools": []map[string]any{
					{"name": "fs_read", "description": "Read a file", "parameters": map[string]any{"type": "object"}},
				},
			},
		},
	})
	resp := srv.Handle(ctx, req)
	if resp == nil || resp.Error != nil {
		t.Fatalf("llm.call failed: %+v", resp)
	}
	res := resp.Result.(map[string]any)
	if res["finishReason"] != "tool_calls" {
		t.Fatalf("expected finishReason=tool_calls, got %+v", res)
	}
	if _, ok := capturedBody["tools"]; !ok {
		t.Fatalf("expected tools forwarded to provider request body, got %+v", capturedBody)
	}
	blocksRaw := res["blocksJson"].(string)
	if !strings.Contains(blocksRaw, `"type":"text"`) || !strings.Contains(blocksRaw, `"type":"tool-call"`) || !strings.Contains(blocksRaw, `"id":"tc_1"`) {
		t.Fatalf("unexpected blocksJson: %s", blocksRaw)
	}
	mu.Lock()
	notifCount := len(notifs)
	mu.Unlock()
	if notifCount != 1 {
		t.Fatalf("expected 1 $/stream notification, got %d", notifCount)
	}
}
