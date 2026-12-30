package ehabi

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"sync/atomic"
	"testing"
	"time"

	"ruyi.local/host/capability"
	"ruyi.local/host/eventstore"
	"ruyi.local/host/provider"
	"ruyi.local/host/snapshot"
)

func TestModesWildcardSimulationAndFixtureStore(t *testing.T) {
	if NormalizeMode("dry-run") != ModeDryRun || NormalizeMode("replay") != ModeReplay || NormalizeMode("weird") != ModeReal {
		t.Fatal("unexpected NormalizeMode behavior")
	}
	if !wildcardMatch("git status *", "git status") || !wildcardMatch("git status *", "git status -s") {
		t.Fatal("expected shell prefix wildcard match")
	}
	if wildcardMatch("git status *", "git push") {
		t.Fatal("unexpected shell prefix wildcard match")
	}
	if !wildcardMatch("/ws/src/*", "/ws/src/a.go") || !wildcardMatch("exact", "exact") {
		t.Fatal("expected glob/exact match")
	}
	rules := []PolicyRule{
		{Action: "shell", Resource: "ls *"},
		{Action: "shell", Resource: "git *", Decision: "allow"},
		{Action: "shell", Resource: "git push *", Decision: "deny"},
		{Action: "shell", Resource: "git tag *", Decision: "ask"},
	}
	if got := simulatedPolicyDecision("shell", "ls -la", rules, "never"); got != "would_allow" {
		t.Fatalf("expected would_allow, got %s", got)
	}
	if got := simulatedPolicyDecision("shell", "git push origin main", rules, "ask"); got != "would_deny" {
		t.Fatalf("expected deny to beat allow, got %s", got)
	}
	if got := simulatedPolicyDecision("shell", "git tag v1", rules, "ask"); got != "would_ask" {
		t.Fatalf("expected ask to beat allow, got %s", got)
	}
	if got := simulatedPolicyDecision("shell", "git tag v1", rules, "never"); got != "would_deny" {
		t.Fatalf("expected ask under approval=never to return would_deny, got %s", got)
	}
	if got := simulatedPolicyDecision("shell", "rm -rf /", rules, "never"); got != "would_deny" {
		t.Fatalf("expected would_deny, got %s", got)
	}
	if got := simulatedPolicyDecision("shell", "pwd", nil, "ask"); got != "would_ask" {
		t.Fatalf("expected would_ask, got %s", got)
	}

	var nilStore *FixtureStore
	nilStore.RecordEffect("k", map[string]any{"ok": true})
	if _, ok := nilStore.GetEffect("k"); ok {
		t.Fatal("nil FixtureStore must miss")
	}
	fs := NewFixtureStore()
	fs.RecordEffect("k1", map[string]any{"ok": true})
	if rec, ok := fs.GetEffect("k1"); !ok || rec.(map[string]any)["ok"] != true {
		t.Fatalf("unexpected fixture lookup: rec=%v ok=%v", rec, ok)
	}
	if _, ok := fs.GetEffect("missing"); ok {
		t.Fatal("missing fixture key must return false")
	}

	exported := fs.Export()
	exported["bad"] = json.RawMessage("{not json")
	fs2 := NewFixtureStore()
	if n := fs2.Import(exported); n != 1 {
		t.Fatalf("expected 1 valid fixture imported, got %d", n)
	}
	if rec, ok := fs2.GetEffect("k1"); !ok || rec.(map[string]any)["ok"] != true {
		t.Fatalf("expected imported fixture hit, got rec=%v ok=%v", rec, ok)
	}
}

func TestModesIsolateLlmCompactQuestionSnapshotAndClock(t *testing.T) {
	var hits atomic.Int32
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		hits.Add(1)
		w.WriteHeader(http.StatusInternalServerError)
	}))
	defer ts.Close()

	cfgPath := filepath.Join(t.TempDir(), "ruyi.json")
	cfgJSON, _ := json.Marshal(map[string]any{
		"providers": map[string]any{
			"local": map[string]any{
				"name": "Local", "baseUrl": ts.URL, "authOptional": true,
				"models": map[string]any{"m1": map[string]any{"name": "M1"}},
			},
		},
	})
	if err := os.WriteFile(cfgPath, cfgJSON, 0o600); err != nil {
		t.Fatal(err)
	}
	reg := provider.NewRegistry(provider.RegistryOptions{
		AuthFilePath: "/nonexistent/auth.json",
		ConfigPaths:  []string{cfgPath},
		DefaultModel: "local/m1",
	})

	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	snapRoot := t.TempDir()
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	fixtures := NewFixtureStore()
	ctx := context.Background()

	dry := NewServer(Options{
		Store: store, Providers: reg, Snapshots: snapshot.New(snapRoot),
		WorkspaceRoots: []string{root}, Mode: ModeDryRun, Fixtures: fixtures,
	})
	digest := dry.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_iso_dry"}}`)).Result.(map[string]any)["policyDigest"].(string)
	now := time.Now().UnixMilli()

	// llm.call dry-run must not hit remote server.
	llmReq := []byte(`{"jsonrpc":"2.0","id":2,"method":"llm.call","params":{"request":{"config":{"model":"local/m1"},"messages":[{"role":"user","content":"hi"}]}}}`)
	llmResp := dry.Handle(ctx, llmReq).Result.(map[string]any)
	if llmResp["simulated"] != true || llmResp["finishReason"] != "stop" {
		t.Fatalf("unexpected dry-run llm.call: %+v", llmResp)
	}

	// compact.summarize dry-run must not hit remote server.
	compReq := []byte(`{"jsonrpc":"2.0","id":3,"method":"compact.summarize","params":{"texts":["a","b"],"model":"local/m1"}}`)
	compResp := dry.Handle(ctx, compReq).Result.(map[string]any)
	if compResp["simulated"] != true || compResp["strategy"] != "mechanical" {
		t.Fatalf("unexpected dry-run compact.summarize: %+v", compResp)
	}

	// question.ask dry-run must return immediately and record simulated audit pair.
	qReq := []byte(`{"jsonrpc":"2.0","id":4,"method":"question.ask","params":{"questions":[{"question":"Pick?"}]}}`)
	qResp := dry.Handle(ctx, qReq).Result.(QuestionResult)
	if qResp.Answered || qResp.Reason != "simulated" {
		t.Fatalf("unexpected dry-run question.ask: %+v", qResp)
	}

	// snapshot.create / restore dry-run must not touch shadow-git or filesystem.
	scTok, _ := json.Marshal(&capability.Token{
		CapID: "cap_sc_dry", SessionID: "ses_iso_dry", Turn: 1, Step: 1,
		EffectKind: "Snapshot", Ops: []string{"create"}, Resources: []string{root},
		Write: false, Preset: "build", PolicyDigest: digest, IssuedAt: now, ExpiresAt: now + 60000,
	})
	scReq, _ := json.Marshal(map[string]any{
		"jsonrpc": "2.0", "id": 5, "method": "snapshot.create",
		"params": map[string]any{"turn": 1, "step": 1, "phase": "pre", "token": json.RawMessage(scTok)},
	})
	scResp := dry.Handle(ctx, scReq).Result.(map[string]any)
	if scResp["ok"] != true || scResp["simulated"] != true {
		t.Fatalf("unexpected dry-run snapshot.create: %+v", scResp)
	}
	if snaps, _ := store.ListSnapshots("ses_iso_dry"); len(snaps) != 0 {
		t.Fatalf("dry-run snapshot.create must not persist snapshot row, got %+v", snaps)
	}

	srTok, _ := json.Marshal(&capability.Token{
		CapID: "cap_sr_dry", SessionID: "ses_iso_dry", Turn: 1, Step: 2,
		EffectKind: "Snapshot", Ops: []string{"restore"}, Resources: []string{"snap_fake"},
		Write: false, Preset: "build", PolicyDigest: digest, IssuedAt: now, ExpiresAt: now + 60000,
	})
	srReq, _ := json.Marshal(map[string]any{
		"jsonrpc": "2.0", "id": 6, "method": "snapshot.restore",
		"params": map[string]any{"snapshotId": "snap_fake", "paths": []string{"a.txt"}, "token": json.RawMessage(srTok)},
	})
	srResp := dry.Handle(ctx, srReq).Result.(map[string]any)
	if srResp["ok"] != true || srResp["simulated"] != true {
		t.Fatalf("unexpected dry-run snapshot.restore: %+v", srResp)
	}

	// clock.now records fixture.
	clkReq := []byte(`{"jsonrpc":"2.0","id":7,"method":"clock.now","params":{}}`)
	clkDry := dry.Handle(ctx, clkReq).Result.(map[string]any)
	dryMs := clkDry["nowMs"].(int64)

	// shell.exec dry-run rejects missing capability token.
	noTokShell := dry.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":8,"method":"shell.exec","params":{"command":"ls"}}`)).Result.(map[string]any)
	if noTokShell["ok"] != false || noTokShell["error"].(map[string]string)["code"] != "CAPABILITY_DENIED" {
		t.Fatalf("expected CAPABILITY_DENIED for dry-run shell.exec without token, got %+v", noTokShell)
	}

	// Replay hits recorded fixtures and rejects misses without hitting remote server.
	rep := NewServer(Options{
		Store: store, Providers: reg, Snapshots: snapshot.New(snapRoot),
		WorkspaceRoots: []string{root}, Mode: ModeReplay, Fixtures: fixtures,
	})
	rep.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_iso_rep"}}`))

	if r := rep.Handle(ctx, llmReq).Result.(map[string]any); r["simulated"] != true {
		t.Fatalf("expected replay llm hit, got %+v", r)
	}
	if r := rep.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":9,"method":"llm.call","params":{"request":{"config":{"model":"local/m1"},"messages":[{"role":"user","content":"other"}]}}}`)).Result.(map[string]any); r["failure"].(map[string]string)["code"] != "REPLAY_MISMATCH" {
		t.Fatalf("expected REPLAY_MISMATCH for llm.call, got %+v", r)
	}
	if r := rep.Handle(ctx, compReq).Result.(map[string]any); r["simulated"] != true {
		t.Fatalf("expected replay compact hit, got %+v", r)
	}
	if r := rep.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":10,"method":"compact.summarize","params":{"texts":["unrecorded"]}}`)).Result.(map[string]any); r["error"].(map[string]string)["code"] != "REPLAY_MISMATCH" {
		t.Fatalf("expected REPLAY_MISMATCH for compact.summarize, got %+v", r)
	}
	if r := rep.Handle(ctx, qReq).Result.(map[string]any); r["reason"] != "simulated" {
		t.Fatalf("expected replay question hit, got %+v", r)
	}
	if r := rep.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":11,"method":"question.ask","params":{"questions":[{"question":"Other?"}]}}`)).Result.(QuestionResult); r.Reason != "REPLAY_MISMATCH" {
		t.Fatalf("expected REPLAY_MISMATCH for question.ask, got %+v", r)
	}
	if r := rep.Handle(ctx, scReq).Result.(map[string]any); r["simulated"] != true {
		t.Fatalf("expected replay snapshot.create hit, got %+v", r)
	}
	if r := rep.Handle(ctx, srReq).Result.(map[string]any); r["simulated"] != true {
		t.Fatalf("expected replay snapshot.restore hit, got %+v", r)
	}
	if r := rep.Handle(ctx, clkReq).Result.(map[string]any); int64(r["nowMs"].(float64)) != dryMs {
		t.Fatalf("expected replayed clock.now=%d, got %+v", dryMs, r)
	}
	if r := rep.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":12,"method":"clock.now","params":{"x":1}}`)).Result.(map[string]any); r["error"].(map[string]string)["code"] != "REPLAY_MISMATCH" {
		t.Fatalf("expected REPLAY_MISMATCH for clock.now, got %+v", r)
	}
	if hits.Load() != 0 {
		t.Fatalf("dry-run/replay must make 0 remote LLM requests, got %d", hits.Load())
	}
}

func TestReplayClockNowDistinguishesRepeatedCalls(t *testing.T) {
	ctx := context.Background()
	fixtures := NewFixtureStore()
	dry := NewServer(Options{Mode: ModeDryRun, Fixtures: fixtures})
	dry.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_clock"}}`))
	first := dry.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":7,"method":"clock.now","params":{}}`)).Result.(map[string]any)
	time.Sleep(5 * time.Millisecond)
	second := dry.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":8,"method":"clock.now","params":{}}`)).Result.(map[string]any)
	firstMs := first["nowMs"].(int64)
	secondMs := second["nowMs"].(int64)
	if secondMs <= firstMs {
		t.Fatalf("expected distinct timestamps, got %d and %d", firstMs, secondMs)
	}

	rep := NewServer(Options{Mode: ModeReplay, Fixtures: fixtures})
	rep.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_clock_rep"}}`))
	gotFirst := rep.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":7,"method":"clock.now","params":{}}`)).Result.(map[string]any)
	gotSecond := rep.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":8,"method":"clock.now","params":{}}`)).Result.(map[string]any)
	if int64(gotFirst["nowMs"].(float64)) != firstMs || int64(gotSecond["nowMs"].(float64)) != secondMs {
		t.Fatalf("replayed timestamps = %v, %v; want %d, %d", gotFirst, gotSecond, firstMs, secondMs)
	}
}
