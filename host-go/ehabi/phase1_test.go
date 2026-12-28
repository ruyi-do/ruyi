package ehabi

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"testing"
	"time"

	"ruyi.local/host/capability"
	"ruyi.local/host/eventstore"
	"ruyi.local/host/workspace"
)

type fakeMcpClient struct {
	tools   []McpTool
	content string
	isErr   bool
	calls   int
}

func (f *fakeMcpClient) ListTools() []McpTool { return f.tools }
func (f *fakeMcpClient) CallTool(_ context.Context, name string, args json.RawMessage) (string, bool, error) {
	f.calls++
	return f.content + ":" + name + ":" + string(args), f.isErr, nil
}

func TestEhabiMcpListAndCall(t *testing.T) {
	mcp := &fakeMcpClient{
		tools:   []McpTool{{Name: "echo", Description: "Echo input", ParametersJSON: `{"type":"object"}`}},
		content: "ok",
	}
	srv := NewServer(Options{WorkspaceRoots: []string{t.TempDir()}, MCP: mcp})
	ctx := context.Background()
	initResp := srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_mcp"}}`))
	initMap := initResp.Result.(map[string]any)
	digest := initMap["policyDigest"].(string)
	if len(initMap["mcpTools"].([]McpTool)) != 1 {
		t.Fatalf("expected mcpTools in initialize result, got %+v", initMap)
	}

	listResp := srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":2,"method":"mcp.list","params":{}}`))
	if len(listResp.Result.(map[string]any)["tools"].([]McpTool)) != 1 {
		t.Fatalf("unexpected mcp.list result: %+v", listResp)
	}

	// Missing token rejected
	noTok := srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":3,"method":"mcp.call","params":{"name":"echo","arguments":{"x":1}}}`))
	if noTok.Result.(map[string]any)["ok"] != false {
		t.Fatalf("expected missing capability token rejected, got %+v", noTok)
	}

	now := time.Now().UnixMilli()
	tok, _ := json.Marshal(&capability.Token{
		CapID: "cap_m1", SessionID: "ses_mcp", Turn: 1, Step: 1,
		EffectKind: "NetFetch", Ops: []string{"mcp"}, Resources: []string{"echo"},
		Write: true, Preset: "build", PolicyDigest: digest, IssuedAt: now, ExpiresAt: now + 60000,
	})
	callReq, _ := json.Marshal(map[string]any{
		"jsonrpc": "2.0", "id": 4, "method": "mcp.call",
		"params": map[string]any{"name": "echo", "arguments": map[string]int{"x": 1}, "token": json.RawMessage(tok)},
	})
	callResp := srv.Handle(ctx, callReq)
	cm := callResp.Result.(map[string]any)
	if cm["ok"] != true || cm["content"] != `ok:echo:{"x":1}` || mcp.calls != 1 {
		t.Fatalf("unexpected mcp.call result: %+v calls=%d", cm, mcp.calls)
	}

	// Replay rejected
	replayResp := srv.Handle(ctx, callReq)
	if replayResp.Result.(map[string]any)["ok"] != false || mcp.calls != 1 {
		t.Fatalf("expected replayed token rejected, got %+v calls=%d", replayResp, mcp.calls)
	}
}

func TestRecoverSessionIsIdempotentAndReconcilesHashes(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore open failed: %v", err)
	}
	defer store.Close()

	dir := t.TempDir()
	appliedFile := filepath.Join(dir, "applied.txt")
	unappliedFile := filepath.Join(dir, "unapplied.txt")
	_ = os.WriteFile(appliedFile, []byte("after"), 0o644)
	_ = os.WriteFile(unappliedFile, []byte("before"), 0o644)

	_, _ = store.OpenSession("ses_rec", []string{dir}, "real")
	_, _ = store.Append("ses_rec", []eventstore.EventInput{
		{Type: "turn/start", Data: map[string]any{"turn": 1}},
		{Type: "snapshot/created", Data: map[string]any{"snapshotId": "snap_ok"}},
		{Type: "effect/intent", Data: map[string]any{
			"effectId": "eff_w1", "kind": "FsWrite",
			"recovery": map[string]any{"files": []map[string]string{
				{"path": appliedFile, "beforeHash": workspace.SHA256Text("before"), "afterHash": workspace.SHA256Text("after")},
			}},
		}},
		{Type: "effect/intent", Data: map[string]any{
			"effectId": "eff_w2", "kind": "FsWrite",
			"recovery": map[string]any{"files": []map[string]string{
				{"path": unappliedFile, "beforeHash": workspace.SHA256Text("before"), "afterHash": workspace.SHA256Text("after")},
			}},
		}},
		{Type: "effect/intent", Data: map[string]any{
			"effectId": "eff_snap", "kind": "Snapshot", "recovery": map[string]any{"snapshotId": "snap_ok"},
		}},
		{Type: "approval/asked", Data: map[string]any{"approvalId": "apr_hang"}},
	})

	rep, err := RecoverSession(store, "ses_rec")
	if err != nil {
		t.Fatalf("RecoverSession failed: %v", err)
	}
	if !rep.Recovered || rep.ClosedTurn == nil || *rep.ClosedTurn != 1 {
		t.Fatalf("unexpected recovery report: %+v", rep)
	}
	if len(rep.Outcomes) != 3 || rep.Outcomes[0].Status != "ok" || rep.Outcomes[1].Status != "not_applied" || rep.Outcomes[2].Status != "ok" {
		t.Fatalf("unexpected reconciled outcomes: %+v", rep.Outcomes)
	}
	if len(rep.ApprovalsClosed) != 1 || rep.ApprovalsClosed[0] != "apr_hang" || rep.NoticeInputID == "" {
		t.Fatalf("expected approval closed and notice queued: %+v", rep)
	}

	// Second run must be strictly idempotent.
	rep2, err := RecoverSession(store, "ses_rec")
	if err != nil || rep2.Recovered || len(rep2.EventsAppended) != 0 {
		t.Fatalf("expected idempotent second RecoverSession, got %+v err=%v", rep2, err)
	}
}

func TestEhabiDryRunAndReplayModes(t *testing.T) {
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore open failed: %v", err)
	}
	defer store.Close()

	fixtures := NewFixtureStore()
	ctx := context.Background()

	// DryRun simulates fs.write, shell.exec, and permission.ask with zero OS side effects.
	dry := NewServer(Options{Store: store, WorkspaceRoots: []string{root}, Mode: ModeDryRun, Fixtures: fixtures})
	initResp := dry.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_dry"}}`))
	digest := initResp.Result.(map[string]any)["policyDigest"].(string)

	target := filepath.Join(root, "never-created.txt")
	now := time.Now().UnixMilli()
	tok, _ := json.Marshal(&capability.Token{
		CapID: "cap_d1", SessionID: "ses_dry", Turn: 1, Step: 1,
		EffectKind: "FsWrite", Ops: []string{"write"}, Resources: []string{target},
		Write: true, Preset: "build", PolicyDigest: digest, IssuedAt: now, ExpiresAt: now + 60000,
	})
	writeReq, _ := json.Marshal(map[string]any{
		"jsonrpc": "2.0", "id": 2, "method": "fs.write",
		"params": map[string]any{"path": target, "content": "ghost", "token": json.RawMessage(tok)},
	})
	wResp := dry.Handle(ctx, writeReq)
	wm := wResp.Result.(map[string]any)
	if wm["ok"] != true || wm["simulated"] != true {
		t.Fatalf("expected simulated fs.write, got %+v", wm)
	}
	if _, err := os.Stat(target); !os.IsNotExist(err) {
		t.Fatalf("dry-run must not write file to disk, err=%v", err)
	}

	shResp := dry.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":3,"method":"shell.exec","params":{"command":"rm -rf nope"}}`))
	sm := shResp.Result.(map[string]any)
	if sm["ok"] != true || sm["simulated"] != true {
		t.Fatalf("expected simulated shell.exec, got %+v", sm)
	}

	permResp := dry.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":4,"method":"permission.ask","params":{"toolName":"shell","action":"shell","resource":"ls"}}`))
	if permResp.Result.(ApprovalResult).Outcome != "allowed-once" {
		t.Fatalf("expected dry-run auto-answer allowed-once, got %+v", permResp)
	}

	// Replay returns recorded fixture and rejects missing fixture with REPLAY_MISMATCH.
	rep := NewServer(Options{Store: store, WorkspaceRoots: []string{root}, Mode: ModeReplay, Fixtures: fixtures})
	rep.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_rep"}}`))
	hit := rep.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":2,"method":"shell.exec","params":{"command":"rm -rf nope"}}`))
	if hit.Result.(map[string]any)["ok"] != true {
		t.Fatalf("expected replay hit, got %+v", hit)
	}
	miss := rep.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":3,"method":"shell.exec","params":{"command":"never recorded"}}`))
	if miss.Result.(map[string]any)["ok"] != false {
		t.Fatalf("expected REPLAY_MISMATCH, got %+v", miss)
	}
}
