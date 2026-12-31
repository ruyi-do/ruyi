package ehabi

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"ruyi.local/host/capability"
	"ruyi.local/host/eventstore"
	"ruyi.local/host/jobs"
	"ruyi.local/host/lsp"
	"ruyi.local/host/provider"
	"ruyi.local/host/snapshot"
	"ruyi.local/host/workspace"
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
	initResp := srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","kernelVersion":"0.0.27","sessionId":"ses_ehabi","capabilities":["ndjson"]}}`))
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

func TestPolicyDigestMatchesPolicyRevision(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore open failed: %v", err)
	}
	defer store.Close()

	_, _ = store.OpenSession("ses_golden", []string{"/ws/z", "/ws/a"}, "real")
	digest, preset, approval, rules := FoldPolicy(store, "ses_golden", []string{"/ws/z", "/ws/a"})
	if digest != "pol.v2:ses_golden:-1" || preset != "build" || approval != "ask" || len(rules) != 0 {
		t.Fatalf("unexpected genesis policy: digest=%s preset=%s approval=%s rules=%+v", digest, preset, approval, rules)
	}

	// Non-policy events do not advance the revision.
	if _, err := store.Append("ses_golden", []eventstore.EventInput{{Type: "turn/start", Data: map[string]any{"turn": 1}}}); err != nil {
		t.Fatalf("append turn/start failed: %v", err)
	}
	if d, _, _, _ := FoldPolicy(store, "ses_golden", []string{"/ws/z", "/ws/a"}); d != digest {
		t.Fatalf("non-policy append changed digest: %s -> %s", digest, d)
	}

	if _, err := store.Append("ses_golden", []eventstore.EventInput{
		{Type: "policy/set", Data: map[string]any{"key": "preset", "value": "plan"}},
		{Type: "policy/set", Data: map[string]any{"key": "approval", "value": "never"}},
		{Type: "policy/set", Data: map[string]any{"key": "workspace-roots", "value": []string{"/ws/c", "/ws/b"}}},
		{Type: "permission/rule-added", Data: map[string]any{"ruleId": "rule_b", "action": "shell", "resource": "go test *"}},
		{Type: "permission/rule-added", Data: map[string]any{"ruleId": "rule_a", "action": "edit", "resource": "/ws/b/src/*"}},
		{Type: "permission/rule-removed", Data: map[string]any{"ruleId": "rule_b"}},
	}); err != nil {
		t.Fatalf("append policy events failed: %v", err)
	}
	newDigest, newPreset, newApproval, newRules := FoldPolicy(store, "ses_golden", []string{"/ws/z", "/ws/a"})
	if newDigest != "pol.v2:ses_golden:6" {
		t.Fatalf("revision digest = %s, want pol.v2:ses_golden:6", newDigest)
	}
	if newPreset != "plan" || newApproval != "never" || len(newRules) != 1 || newRules[0].RuleID != "rule_a" {
		t.Fatalf("unexpected folded policy: preset=%s approval=%s rules=%+v", newPreset, newApproval, newRules)
	}
	if newDigest == digest {
		t.Fatal("policy changes must advance the digest")
	}
	if d, _, _, _ := FoldPolicy(store, "ses_golden", []string{"/ws/z", "/ws/a"}); d != newDigest {
		t.Fatalf("digest must be stable across recomputation: %s vs %s", d, newDigest)
	}
}

func TestCancelRequestAbortsBlockingMethods(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore open failed: %v", err)
	}
	defer store.Close()

	srv := NewServer(Options{Store: store, WorkspaceRoots: []string{t.TempDir()}})
	ctx := context.Background()
	srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_cancel"}}`))

	// Cancel permission.ask by effectId
	permCh := make(chan *rpcResponse, 1)
	go func() {
		permCh <- srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":10,"method":"permission.ask","params":{"effectId":"eff_perm","toolName":"shell","action":"shell","resource":"sleep 9"}}`))
	}()
	waitPending(t, srv.ListPendingApprovals)
	srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","method":"$/cancelRequest","params":{"effectId":"eff_perm"}}`))
	permResp := <-permCh
	if permResp.Result.(ApprovalResult).Outcome != "cancelled" {
		t.Fatalf("expected permission.ask cancelled via $/cancelRequest, got %+v", permResp)
	}

	// Cancel question.ask by request id
	qCh := make(chan *rpcResponse, 1)
	go func() {
		qCh <- srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":11,"method":"question.ask","params":{"questions":[{"id":"q","prompt":"wait"}]}}`))
	}()
	waitPending(t, srv.ListPendingQuestions)
	srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","method":"$/cancelRequest","params":{"id":11}}`))
	qResp := <-qCh
	if qResp.Result.(QuestionResult).Answered || qResp.Result.(QuestionResult).Reason != "cancelled" {
		t.Fatalf("expected question.ask cancelled via $/cancelRequest, got %+v", qResp)
	}

	// Cancel inbox.claim long-poll by requestId
	inCh := make(chan *rpcResponse, 1)
	start := time.Now()
	go func() {
		inCh <- srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":12,"method":"inbox.claim","params":{"boundary":"idle","waitMs":5000}}`))
	}()
	time.Sleep(25 * time.Millisecond)
	srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","method":"$/cancelRequest","params":{"requestId":12}}`))
	<-inCh
	if elapsed := time.Since(start); elapsed > 2*time.Second {
		t.Fatalf("inbox.claim was not cancelled promptly: %v", elapsed)
	}
}

func TestEhabiLlmCallRejectsInvalidTokenWhenProvided(t *testing.T) {
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/event-stream")
		fmt.Fprint(w, "data: {\"choices\":[{\"delta\":{\"content\":\"ok\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n")
	}))
	defer ts.Close()
	cfgPath := filepath.Join(t.TempDir(), "ruyi.json")
	cfgJSON, _ := json.Marshal(map[string]any{
		"providers": map[string]any{
			"local": map[string]any{"name": "Local", "baseUrl": ts.URL, "authOptional": true, "models": map[string]any{"m1": map[string]any{"name": "M1"}}},
		},
	})
	_ = os.WriteFile(cfgPath, cfgJSON, 0o600)
	reg := provider.NewRegistry(provider.RegistryOptions{AuthFilePath: "/nonexistent/auth.json", ConfigPaths: []string{cfgPath}})
	srv := NewServer(Options{Providers: reg, WorkspaceRoots: []string{t.TempDir()}})
	ctx := context.Background()
	initResp := srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_tok"}}`))
	digest := initResp.Result.(map[string]any)["policyDigest"].(string)

	// Bad digest token must fail
	reqBad, _ := json.Marshal(map[string]any{
		"jsonrpc": "2.0", "id": 2, "method": "llm.call",
		"params": map[string]any{
			"token": map[string]any{
				"capId": "cap_bad", "sessionId": "ses_tok", "turn": 1, "step": 1,
				"effectKind": "LLMCall", "ops": []string{"call"}, "resources": []string{"local/m1"},
				"write": false, "preset": "build", "policyDigest": "wrong", "issuedAt": time.Now().UnixMilli(), "expiresAt": time.Now().UnixMilli() + 60000,
			},
			"request": map[string]any{"config": map[string]string{"model": "local/m1"}, "messages": []map[string]string{{"role": "user", "content": "hi"}}},
		},
	})
	badResp := srv.Handle(ctx, reqBad)
	if badResp.Result.(map[string]any)["finishReason"] != "error" {
		t.Fatalf("expected invalid token rejected, got %+v", badResp)
	}

	// Valid token succeeds once, replay rejected
	now := time.Now().UnixMilli()
	reqGood, _ := json.Marshal(map[string]any{
		"jsonrpc": "2.0", "id": 3, "method": "llm.call",
		"params": map[string]any{
			"token": map[string]any{
				"capId": "cap_ok", "sessionId": "ses_tok", "turn": 1, "step": 1,
				"effectKind": "LLMCall", "ops": []string{"call"}, "resources": []string{"local/m1"},
				"write": false, "preset": "build", "policyDigest": digest, "issuedAt": now, "expiresAt": now + 60000,
			},
			"request": map[string]any{"config": map[string]string{"model": "local/m1"}, "messages": []map[string]string{{"role": "user", "content": "hi"}}},
		},
	})
	okResp := srv.Handle(ctx, reqGood)
	if okResp.Result.(map[string]any)["finishReason"] != "stop" {
		t.Fatalf("expected valid token call to succeed, got %+v", okResp)
	}
	replayResp := srv.Handle(ctx, reqGood)
	if replayResp.Result.(map[string]any)["finishReason"] != "error" {
		t.Fatalf("expected replayed token rejected, got %+v", replayResp)
	}
}

func TestEhabiFsPatchCompactSummarizeAndLspQuery(t *testing.T) {
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	target := filepath.Join(root, "doc.txt")
	_ = os.WriteFile(target, []byte("alpha\nbeta\ngamma\n"), 0o644)

	// Fake LSP stdio server speaking Content-Length JSON-RPC frames.
	fakeLsp := filepath.Join(t.TempDir(), "fake-lsp.py")
	py := `#!/usr/bin/env python3
import json, sys
def read_msg():
    headers = {}
    while True:
        line = sys.stdin.buffer.readline()
        if not line: return None
        s = line.decode().strip()
        if not s: break
        k, v = s.split(":", 1)
        headers[k.lower()] = v.strip()
    n = int(headers["content-length"])
    return json.loads(sys.stdin.buffer.read(n).decode())
def send(obj):
    b = json.dumps(obj).encode()
    sys.stdout.buffer.write(f"Content-Length: {len(b)}\r\n\r\n".encode() + b)
    sys.stdout.buffer.flush()
while True:
    m = read_msg()
    if m is None: break
    mid = m.get("id")
    meth = m.get("method")
    if meth == "initialize":
        send({"jsonrpc":"2.0","id":mid,"result":{"capabilities":{"documentSymbolProvider":True,"diagnosticProvider":{"interFileDependencies":False,"workspaceDiagnostics":False}}}})
    elif meth == "textDocument/documentSymbol":
        send({"jsonrpc":"2.0","id":mid,"result":[{"name":"FakeSym","kind":12}]})
    elif meth == "textDocument/diagnostic":
        send({"jsonrpc":"2.0","id":mid,"result":{"kind":"full","items":[{"range":{"start":{"line":0,"character":0},"end":{"line":0,"character":1}},"severity":1,"message":"FakeDiag","source":"fake","code":"D1"}]}})
    elif meth == "shutdown":
        send({"jsonrpc":"2.0","id":mid,"result":None})
    elif meth == "exit":
        break
`
	_ = os.WriteFile(fakeLsp, []byte(py), 0o755)
	lspMgr := lsp.NewManager([]lsp.ServerConfig{{Command: []string{"python3", fakeLsp}, Extensions: []string{".txt"}}})

	srv := NewServer(Options{WorkspaceRoots: []string{root}, PatchEnabled: true, LSP: lspMgr})
	ctx := context.Background()
	initResp := srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_ext"}}`))
	initMap := initResp.Result.(map[string]any)
	digest := initMap["policyDigest"].(string)
	if initMap["patchEnabled"] != true || initMap["lspEnabled"] != true {
		t.Fatalf("expected patchEnabled & lspEnabled true, got %+v", initMap)
	}

	// fs.patch
	patch := "--- a/doc.txt\n+++ b/doc.txt\n@@ -1,3 +1,3 @@\n alpha\n-beta\n+BETA\n gamma\n"
	now := time.Now().UnixMilli()
	pTok, _ := json.Marshal(&capability.Token{
		CapID: "cap_p1", SessionID: "ses_ext", Turn: 1, Step: 1,
		EffectKind: "FsWrite", Ops: []string{"patch"}, Resources: []string{workspace.SHA256Text(patch)},
		Write: true, Preset: "build", PolicyDigest: digest, IssuedAt: now, ExpiresAt: now + 60000,
	})
	patchReq, _ := json.Marshal(map[string]any{
		"jsonrpc": "2.0", "id": 2, "method": "fs.patch",
		"params": map[string]any{"patch": patch, "token": json.RawMessage(pTok)},
	})
	pResp := srv.Handle(ctx, patchReq)
	if pResp.Result.(map[string]any)["ok"] != true {
		t.Fatalf("fs.patch failed: %+v", pResp)
	}
	got, _ := os.ReadFile(target)
	if string(got) != "alpha\nBETA\ngamma\n" {
		t.Fatalf("unexpected patched content: %q", string(got))
	}

	// compact.summarize mechanical fallback
	cResp := srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":3,"method":"compact.summarize","params":{"texts":["first decision","second step"]}}`))
	cMap := cResp.Result.(map[string]any)
	if cMap["strategy"] != "mechanical" || !strings.Contains(cMap["summary"].(string), "first decision") {
		t.Fatalf("unexpected compact.summarize result: %+v", cMap)
	}

	// lsp.query
	if _, err := exec.LookPath("python3"); err == nil {
		lTok, _ := json.Marshal(&capability.Token{
			CapID: "cap_l1", SessionID: "ses_ext", Turn: 1, Step: 2,
			EffectKind: "LspQuery", Ops: []string{"query"}, Resources: []string{target},
			Write: false, Preset: "build", PolicyDigest: digest, IssuedAt: now, ExpiresAt: now + 60000,
		})
		lReq, _ := json.Marshal(map[string]any{
			"jsonrpc": "2.0", "id": 4, "method": "lsp.query",
			"params": map[string]any{"op": "documentSymbol", "path": target, "token": json.RawMessage(lTok)},
		})
		lResp := srv.Handle(ctx, lReq)
		lMap := lResp.Result.(map[string]any)
		if lMap["ok"] != true || !strings.Contains(lMap["content"].(string), "FakeSym") {
			t.Fatalf("lsp.query failed: %+v", lResp)
		}

		// diagnostics needs no line/character and keeps the LspQuery token expectation.
		noTokReq, _ := json.Marshal(map[string]any{
			"jsonrpc": "2.0", "id": 5, "method": "lsp.query",
			"params": map[string]any{"op": "diagnostics", "path": target},
		})
		noTokResp := srv.Handle(ctx, noTokReq)
		noTokMap := noTokResp.Result.(map[string]any)
		noTokErr, _ := noTokMap["error"].(map[string]string)
		if noTokMap["ok"] != false || noTokErr["code"] != "CAPABILITY_DENIED" {
			t.Fatalf("diagnostics without token must be denied: %+v", noTokResp)
		}
		if strings.HasPrefix(noTokErr["message"], "CAPABILITY_DENIED:") {
			t.Fatalf("capability error message must not duplicate code prefix: %q", noTokErr["message"])
		}
		diagTok, _ := json.Marshal(&capability.Token{
			CapID: "cap_l2", SessionID: "ses_ext", Turn: 1, Step: 3,
			EffectKind: "LspQuery", Ops: []string{"query"}, Resources: []string{target},
			Write: false, Preset: "build", PolicyDigest: digest, IssuedAt: now, ExpiresAt: now + 60000,
		})
		diagReq, _ := json.Marshal(map[string]any{
			"jsonrpc": "2.0", "id": 6, "method": "lsp.query",
			"params": map[string]any{"op": "diagnostics", "path": target, "token": json.RawMessage(diagTok)},
		})
		diagResp := srv.Handle(ctx, diagReq)
		diagMap := diagResp.Result.(map[string]any)
		if diagMap["ok"] != true || !strings.Contains(diagMap["content"].(string), "FakeDiag") {
			t.Fatalf("lsp.query diagnostics failed: %+v", diagResp)
		}
	}
}

func TestEhabiShellExecBackgroundJob(t *testing.T) {
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	jm := jobs.NewManager()
	srv := NewServer(Options{WorkspaceRoots: []string{root}, Jobs: jm})
	ctx := context.Background()
	initResp := srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_bg"}}`))
	digest := initResp.Result.(map[string]any)["policyDigest"].(string)

	cmdText := "echo job-ready && sleep 5"
	now := time.Now().UnixMilli()
	tok, _ := json.Marshal(&capability.Token{
		CapID: "cap_bg1", SessionID: "ses_bg", Turn: 1, Step: 1,
		EffectKind: "ShellExec", Ops: []string{"exec"}, Resources: []string{cmdText},
		Write: true, Preset: "build", PolicyDigest: digest, IssuedAt: now, ExpiresAt: now + 60000,
	})
	req, _ := json.Marshal(map[string]any{
		"jsonrpc": "2.0", "id": 2, "method": "shell.exec",
		"params": map[string]any{"command": cmdText, "background": true, "callId": "c_bg", "token": json.RawMessage(tok)},
	})
	resp := srv.Handle(ctx, req)
	rm := resp.Result.(map[string]any)
	if rm["ok"] != true {
		t.Fatalf("background shell.exec failed: %+v", resp)
	}
	jobID := rm["jobId"].(string)

	deadline := time.Now().Add(3 * time.Second)
	gotOut := ""
	for time.Now().Before(deadline) {
		sl, ok := jm.PeekOutput(jobID, 0, 1024)
		if ok && strings.Contains(sl.Content, "job-ready") {
			gotOut = sl.Content
			break
		}
		time.Sleep(20 * time.Millisecond)
	}
	if !strings.Contains(gotOut, "job-ready") {
		t.Fatalf("expected job-ready output, got %q", gotOut)
	}
	// Close kills active session jobs.
	srv.Close()
	if jm.ActiveCount("ses_bg") != 0 {
		t.Fatalf("expected Close() to kill background job, remaining=%d", jm.ActiveCount("ses_bg"))
	}
}

func TestEhabiShellExecBackgroundTimeoutAndNewFilePatch(t *testing.T) {
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	jm := jobs.NewManager()
	srv := NewServer(Options{WorkspaceRoots: []string{root}, Jobs: jm, PatchEnabled: true})
	ctx := context.Background()
	initResp := srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_to"}}`))
	digest := initResp.Result.(map[string]any)["policyDigest"].(string)

	// 1) Background job timeout terminates hung command and marks status timed-out.
	now := time.Now().UnixMilli()
	cmdText := "sleep 10"
	tok, _ := json.Marshal(&capability.Token{
		CapID: "cap_to1", SessionID: "ses_to", Turn: 1, Step: 1,
		EffectKind: "ShellExec", Ops: []string{"exec"}, Resources: []string{cmdText},
		Write: true, Preset: "build", PolicyDigest: digest, IssuedAt: now, ExpiresAt: now + 60000,
	})
	req, _ := json.Marshal(map[string]any{
		"jsonrpc": "2.0", "id": 2, "method": "shell.exec",
		"params": map[string]any{"command": cmdText, "background": true, "timeoutMs": 150, "token": json.RawMessage(tok)},
	})
	resp := srv.Handle(ctx, req)
	rm := resp.Result.(map[string]any)
	if okVal, _ := rm["ok"].(bool); !okVal {
		if errMap, ok := rm["error"].(map[string]string); ok && errMap["code"] == "SANDBOX_UNAVAILABLE" {
			t.Skipf("sandbox unavailable on this runner: %s", errMap["message"])
		}
		t.Fatalf("background shell.exec failed: %+v", rm)
	}
	jobID, ok := rm["jobId"].(string)
	if !ok || jobID == "" {
		t.Fatalf("missing jobId in shell.exec response: %+v", rm)
	}

	deadline := time.Now().Add(3 * time.Second)
	status := ""
	for time.Now().Before(deadline) {
		if sum, ok := jm.Get("ses_to", jobID); ok && sum.Status != "running" {
			status = sum.Status
			break
		}
		time.Sleep(20 * time.Millisecond)
	}
	if status != "timed-out" {
		t.Fatalf("expected background job status timed-out, got %q", status)
	}

	// 2) Newly created file via fs.patch preserves trailing newline.
	patch := "--- /dev/null\n+++ b/created.txt\n@@ -0,0 +1,2 @@\n+line1\n+line2\n"
	pTok, _ := json.Marshal(&capability.Token{
		CapID: "cap_new1", SessionID: "ses_to", Turn: 1, Step: 2,
		EffectKind: "FsWrite", Ops: []string{"patch"}, Resources: []string{workspace.SHA256Text(patch)},
		Write: true, Preset: "build", PolicyDigest: digest, IssuedAt: now, ExpiresAt: now + 60000,
	})
	pReq, _ := json.Marshal(map[string]any{
		"jsonrpc": "2.0", "id": 3, "method": "fs.patch",
		"params": map[string]any{"patch": patch, "token": json.RawMessage(pTok)},
	})
	pResp := srv.Handle(ctx, pReq)
	if pResp.Result.(map[string]any)["ok"] != true {
		t.Fatalf("new file fs.patch failed: %+v", pResp)
	}
	got, _ := os.ReadFile(filepath.Join(root, "created.txt"))
	if string(got) != "line1\nline2\n" {
		t.Fatalf("expected trailing newline on created file, got %q", string(got))
	}
}

func TestEhabiConcurrentApprovalAndQuestionResolution(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore open failed: %v", err)
	}
	defer store.Close()
	srv := NewServer(Options{Store: store, WorkspaceRoots: []string{t.TempDir()}})
	ctx := context.Background()
	srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_race"}}`))

	askDone := make(chan *rpcResponse, 1)
	go func() {
		askDone <- srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":2,"method":"permission.ask","params":{"toolName":"shell","action":"shell","resource":"rm -rf x"}}`))
	}()
	var aprID string
	for i := 0; i < 200; i++ {
		pend := srv.ListPendingApprovals()
		if len(pend) == 1 {
			aprID = pend[0].ApprovalID
			break
		}
		time.Sleep(5 * time.Millisecond)
	}
	if aprID == "" {
		t.Fatal("approval never became pending")
	}
	results := make(chan error, 8)
	for i := 0; i < 8; i++ {
		go func() {
			_, err := srv.RespondApproval(aprID, "allow", nil)
			results <- err
		}()
	}
	success := 0
	for i := 0; i < 8; i++ {
		if err := <-results; err == nil {
			success++
		} else if !errors.Is(err, ErrApprovalResolved) && !errors.Is(err, ErrApprovalNotFound) {
			t.Fatalf("unexpected concurrent respond error: %v", err)
		}
	}
	if success != 1 {
		t.Fatalf("expected exactly one successful approval resolution, got %d", success)
	}
	select {
	case resp := <-askDone:
		if resp.Result.(ApprovalResult).Outcome != "allowed-once" {
			t.Fatalf("unexpected approval result: %+v", resp.Result)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("permission.ask waiter hung")
	}

	// Question broker: concurrent answers resolve once and waiter receives.
	qDone := make(chan *rpcResponse, 1)
	go func() {
		qDone <- srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":3,"method":"question.ask","params":{"questions":[{"question":"ok?"}]}}`))
	}()
	var qID string
	for i := 0; i < 200; i++ {
		pend := srv.ListPendingQuestions()
		if len(pend) == 1 {
			qID = pend[0].QuestionID
			break
		}
		time.Sleep(5 * time.Millisecond)
	}
	if qID == "" {
		t.Fatal("question never became pending")
	}
	qResults := make(chan error, 6)
	for i := 0; i < 6; i++ {
		go func() {
			_, err := srv.AnswerQuestion(qID, "yes")
			qResults <- err
		}()
	}
	qSuccess := 0
	for i := 0; i < 6; i++ {
		err := <-qResults
		if err == nil {
			qSuccess++
		} else if !errors.Is(err, ErrQuestionAnswered) && !errors.Is(err, ErrQuestionNotFound) {
			t.Fatalf("unexpected concurrent answer error: %v", err)
		}
	}
	if qSuccess != 1 {
		t.Fatalf("expected exactly one successful question answer, got %d", qSuccess)
	}
	select {
	case resp := <-qDone:
		if !resp.Result.(QuestionResult).Answered {
			t.Fatalf("unexpected question result: %+v", resp.Result)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("question.ask waiter hung")
	}
}

func TestInitializeProtocolVersionAndErrorPropagation(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore open failed: %v", err)
	}
	defer store.Close()
	srv := NewServer(Options{Store: store, WorkspaceRoots: []string{t.TempDir()}, Mode: ModeDryRun})
	ctx := context.Background()

	mismatch := srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"2","sessionId":"ses_init"}}`))
	if mismatch == nil || mismatch.Error == nil || mismatch.Error.Code != -32602 {
		t.Fatalf("expected protocol version mismatch error, got %+v", mismatch)
	}
	ok := srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":2,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_init"}}`))
	if ok == nil || ok.Error != nil {
		t.Fatalf("valid initialize after mismatch failed: %+v", ok)
	}
	if got := store.SessionMode("ses_init"); got != ModeDryRun {
		t.Fatalf("expected session mode %s, got %s", ModeDryRun, got)
	}

	broken, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("open broken store: %v", err)
	}
	_ = broken.Close()
	srvBroken := NewServer(Options{Store: broken, WorkspaceRoots: []string{t.TempDir()}})
	resp := srvBroken.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":3,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_broken"}}`))
	if resp == nil || resp.Error == nil {
		t.Fatalf("expected store error from initialize, got %+v", resp)
	}
	// Failed initialize must not latch initialized state.
	srvBroken.store = nil
	ok2 := srvBroken.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":4,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_broken"}}`))
	if ok2 == nil || ok2.Error != nil {
		t.Fatalf("initialize should remain retryable after failure: %+v", ok2)
	}
}

func TestShellExecGuardsRootsAndWorkdir(t *testing.T) {
	ctx := context.Background()
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore open failed: %v", err)
	}
	defer store.Close()

	// No workspace roots: must return PATH_DENIED rather than panic.
	noRoots := NewServer(Options{Store: store})
	noRoots.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_noroots"}}`))
	resp := noRoots.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":2,"method":"shell.exec","params":{"command":"echo hi"}}`))
	m := resp.Result.(map[string]any)
	if m["ok"] != false || m["error"].(map[string]string)["code"] != "PATH_DENIED" {
		t.Fatalf("expected PATH_DENIED without roots, got %+v", m)
	}

	root := t.TempDir()
	realRoot, _ := filepath.EvalSymlinks(root)
	srv := NewServer(Options{Store: store, WorkspaceRoots: []string{realRoot}})
	digest := srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_wd"}}`)).Result.(map[string]any)["policyDigest"].(string)
	outside := t.TempDir()
	filePath := filepath.Join(realRoot, "plain.txt")
	_ = os.WriteFile(filePath, []byte("x"), 0o644)
	now := time.Now().UnixMilli()
	run := func(capID, workdir string) map[string]any {
		tok, _ := json.Marshal(&capability.Token{
			CapID: capID, SessionID: "ses_wd", Turn: 1, Step: 1,
			EffectKind: "ShellExec", Ops: []string{"exec"}, Resources: []string{"echo hi"},
			Write: true, Preset: "build", PolicyDigest: digest, IssuedAt: now, ExpiresAt: now + 60000,
		})
		req, _ := json.Marshal(map[string]any{
			"jsonrpc": "2.0", "id": 2, "method": "shell.exec",
			"params": map[string]any{"command": "echo hi", "workdir": workdir, "token": json.RawMessage(tok)},
		})
		r := srv.Handle(ctx, req)
		return r.Result.(map[string]any)
	}
	if got := run("cap_wd1", outside); got["ok"] != false || got["error"].(map[string]string)["code"] != "PATH_DENIED" {
		t.Fatalf("outside workdir must be denied, got %+v", got)
	}
	if got := run("cap_wd2", filePath); got["ok"] != false || got["error"].(map[string]string)["code"] != "INVALID_WORKDIR" {
		t.Fatalf("file workdir must be INVALID_WORKDIR, got %+v", got)
	}
	// Dry-run also rejects invalid workdir.
	dry := NewServer(Options{Store: store, WorkspaceRoots: []string{realRoot}, Mode: ModeDryRun})
	dry.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_wd_dry"}}`))
	dReq, _ := json.Marshal(map[string]any{
		"jsonrpc": "2.0", "id": 2, "method": "shell.exec",
		"params": map[string]any{"command": "echo hi", "workdir": outside},
	})
	dResp := dry.Handle(ctx, dReq)
	dm := dResp.Result.(map[string]any)
	if dm["ok"] != false || dm["error"].(map[string]string)["code"] != "PATH_DENIED" {
		t.Fatalf("dry-run must reject outside workdir, got %+v", dm)
	}
}

func TestLogAppendRejectsCrossSessionAndInvalidEvents(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore open: %v", err)
	}
	defer store.Close()
	srv := NewServer(Options{Store: store, WorkspaceRoots: []string{t.TempDir()}})
	ctx := context.Background()
	srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_log_guard"}}`))
	cases := []struct {
		name string
		raw  string
		code string
	}{
		{"cross-session", `{"jsonrpc":"2.0","id":2,"method":"log.append","params":{"sessionId":"ses_other","events":[{"type":"turn/start","data":{"turn":1}}]}}`, "SESSION_MISMATCH"},
		{"empty-type", `{"jsonrpc":"2.0","id":3,"method":"log.append","params":{"events":[{"type":"   ","data":{}}]}}`, "INVALID_EVENT"},
		{"array-data", `{"jsonrpc":"2.0","id":4,"method":"log.append","params":{"events":[{"type":"turn/start","data":[]}]}}`, "INVALID_EVENT"},
	}
	for _, tc := range cases {
		resp := srv.Handle(ctx, []byte(tc.raw))
		if resp == nil || resp.Error == nil || resp.Error.Code != -32602 {
			t.Fatalf("%s: expected -32602 error, got %+v", tc.name, resp)
		}
		if data, ok := resp.Error.Data.(map[string]string); !ok || data["code"] != tc.code {
			t.Fatalf("%s: expected code %s, got %+v", tc.name, tc.code, resp.Error.Data)
		}
	}
	valid := srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":5,"method":"log.append","params":{"sessionId":"ses_log_guard","events":[{"type":"turn/start","data":{"turn":1}}]}}`))
	if valid == nil || valid.Error != nil {
		t.Fatalf("valid log.append failed: %+v", valid)
	}
	evs, _ := store.ReadAfter("ses_log_guard", -1)
	if len(evs) != 1 || evs[0].Type != "turn/start" {
		t.Fatalf("expected only valid event persisted, got %+v", evs)
	}
	if other, _ := store.ReadAfter("ses_other", -1); len(other) != 0 {
		t.Fatalf("cross-session append must not write events: %+v", other)
	}
}
