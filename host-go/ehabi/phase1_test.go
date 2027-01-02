package ehabi

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"ruyi.local/host/capability"
	"ruyi.local/host/eventstore"
	"ruyi.local/host/jobs"
	"ruyi.local/host/lsp"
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

	shTok, _ := json.Marshal(&capability.Token{
		CapID: "cap_sh_dry", SessionID: "ses_dry", Turn: 1, Step: 2,
		EffectKind: "ShellExec", Ops: []string{"exec"}, Resources: []string{"rm -rf nope"},
		Write: true, Preset: "build", PolicyDigest: digest, IssuedAt: now, ExpiresAt: now + 60000,
	})
	shReq, _ := json.Marshal(map[string]any{
		"jsonrpc": "2.0", "id": 3, "method": "shell.exec",
		"params": map[string]any{"command": "rm -rf nope", "token": json.RawMessage(shTok)},
	})
	shResp := dry.Handle(ctx, shReq)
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
	hit := rep.Handle(ctx, shReq)
	if hit.Result.(map[string]any)["ok"] != true {
		t.Fatalf("expected replay hit, got %+v", hit)
	}
	miss := rep.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":3,"method":"shell.exec","params":{"command":"never recorded"}}`))
	if miss.Result.(map[string]any)["ok"] != false {
		t.Fatalf("expected REPLAY_MISMATCH, got %+v", miss)
	}
}

func TestEhabiDryRunAndReplayFsEditAndPatch(t *testing.T) {
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	target := filepath.Join(root, "doc.txt")
	if err := os.WriteFile(target, []byte("alpha\nbeta\ngamma\n"), 0o644); err != nil {
		t.Fatalf("seed file: %v", err)
	}
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore open failed: %v", err)
	}
	defer store.Close()
	fixtures := NewFixtureStore()
	ctx := context.Background()

	dry := NewServer(Options{Store: store, WorkspaceRoots: []string{root}, Mode: ModeDryRun, Fixtures: fixtures, PatchEnabled: true})
	digest := dry.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_dry_fs"}}`)).Result.(map[string]any)["policyDigest"].(string)
	now := time.Now().UnixMilli()
	readTok, _ := json.Marshal(&capability.Token{
		CapID: "cap_r_dry", SessionID: "ses_dry_fs", Turn: 1, Step: 1,
		EffectKind: "FsRead", Ops: []string{"read"}, Resources: []string{target},
		Write: false, Preset: "build", PolicyDigest: digest, IssuedAt: now, ExpiresAt: now + 60000,
	})
	readReq, _ := json.Marshal(map[string]any{
		"jsonrpc": "2.0", "id": 10, "method": "fs.read",
		"params": map[string]any{"path": target, "callId": "call_read_dry", "token": json.RawMessage(readTok)},
	})
	if r := dry.Handle(ctx, readReq).Result.(map[string]any); r["ok"] != true {
		t.Fatalf("dry-run fs.read before edit failed: %+v", r)
	}
	editTok, _ := json.Marshal(&capability.Token{
		CapID: "cap_e1", SessionID: "ses_dry_fs", Turn: 1, Step: 1,
		EffectKind: "FsWrite", Ops: []string{"edit"}, Resources: []string{target},
		Write: true, Preset: "build", PolicyDigest: digest, IssuedAt: now, ExpiresAt: now + 60000,
	})
	editReq, _ := json.Marshal(map[string]any{
		"jsonrpc": "2.0", "id": 2, "method": "fs.edit",
		"params": map[string]any{"path": target, "oldString": "beta", "newString": "BETA", "token": json.RawMessage(editTok)},
	})
	editResp := dry.Handle(ctx, editReq)
	em := editResp.Result.(map[string]any)
	if em["ok"] != true || em["simulated"] != true {
		t.Fatalf("expected simulated fs.edit, got %+v", em)
	}
	patch := "--- a/doc.txt\n+++ b/doc.txt\n@@ -1,3 +1,3 @@\n alpha\n beta\n-gamma\n+GAMMA\n"
	patchTok, _ := json.Marshal(&capability.Token{
		CapID: "cap_p2", SessionID: "ses_dry_fs", Turn: 1, Step: 2,
		EffectKind: "FsWrite", Ops: []string{"patch"}, Resources: []string{workspace.SHA256Text(patch)},
		Write: true, Preset: "build", PolicyDigest: digest, IssuedAt: now, ExpiresAt: now + 60000,
	})
	patchReq, _ := json.Marshal(map[string]any{
		"jsonrpc": "2.0", "id": 3, "method": "fs.patch",
		"params": map[string]any{"patch": patch, "token": json.RawMessage(patchTok)},
	})
	patchResp := dry.Handle(ctx, patchReq)
	pm := patchResp.Result.(map[string]any)
	if pm["ok"] != true || pm["simulated"] != true {
		t.Fatalf("expected simulated fs.patch, got %+v", pm)
	}
	got, _ := os.ReadFile(target)
	if string(got) != "alpha\nbeta\ngamma\n" {
		t.Fatalf("dry-run mutated file: %q", string(got))
	}

	rep := NewServer(Options{Store: store, WorkspaceRoots: []string{root}, Mode: ModeReplay, Fixtures: fixtures, PatchEnabled: true})
	rep.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_rep_fs"}}`))
	for _, req := range [][]byte{editReq, patchReq} {
		resp := rep.Handle(ctx, req)
		m := resp.Result.(map[string]any)
		if m["ok"] != true || m["simulated"] != true {
			t.Fatalf("expected replay fixture hit, got %+v", m)
		}
	}
	miss := rep.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":9,"method":"fs.edit","params":{"path":"x","oldString":"a","newString":"b"}}`))
	if miss.Result.(map[string]any)["ok"] != false || miss.Result.(map[string]any)["error"].(map[string]string)["code"] != "REPLAY_MISMATCH" {
		t.Fatalf("expected REPLAY_MISMATCH for fs.edit, got %+v", miss.Result)
	}
	got, _ = os.ReadFile(target)
	if string(got) != "alpha\nbeta\ngamma\n" {
		t.Fatalf("replay mutated file: %q", string(got))
	}
}

func TestEhabiDryRunAndReplayFsReadMcpAndLsp(t *testing.T) {
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	target := filepath.Join(root, "read.txt")
	if err := os.WriteFile(target, []byte("recorded content"), 0o644); err != nil {
		t.Fatalf("seed read file: %v", err)
	}
	marker := filepath.Join(t.TempDir(), "lsp-ran")
	fakeLsp := filepath.Join(t.TempDir(), "fake-lsp.sh")
	script := "#!/bin/sh\ntouch '" + marker + "'\nexit 1\n"
	if err := os.WriteFile(fakeLsp, []byte(script), 0o755); err != nil {
		t.Fatalf("write fake lsp: %v", err)
	}
	lspMgr := lsp.NewManager([]lsp.ServerConfig{{Command: []string{fakeLsp}, Extensions: []string{".txt"}}})
	mcp := &fakeMcpClient{tools: []McpTool{{Name: "echo", Description: "echo"}}, content: "ok"}

	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore open failed: %v", err)
	}
	defer store.Close()
	fixtures := NewFixtureStore()
	ctx := context.Background()

	dry := NewServer(Options{Store: store, WorkspaceRoots: []string{root}, Mode: ModeDryRun, Fixtures: fixtures, MCP: mcp, LSP: lspMgr})
	digest := dry.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_dry_ext"}}`)).Result.(map[string]any)["policyDigest"].(string)
	now := time.Now().UnixMilli()
	readTok, _ := json.Marshal(&capability.Token{
		CapID: "cap_r1", SessionID: "ses_dry_ext", Turn: 1, Step: 1,
		EffectKind: "FsRead", Ops: []string{"read"}, Resources: []string{target},
		Write: false, Preset: "build", PolicyDigest: digest, IssuedAt: now, ExpiresAt: now + 60000,
	})
	readReq, _ := json.Marshal(map[string]any{
		"jsonrpc": "2.0", "id": 2, "method": "fs.read",
		"params": map[string]any{"path": target, "token": json.RawMessage(readTok)},
	})
	readResp := dry.Handle(ctx, readReq)
	rm := readResp.Result.(map[string]any)
	if rm["ok"] != true || rm["content"] != "recorded content" || rm["simulated"] != true {
		t.Fatalf("unexpected dry-run fs.read: %+v", rm)
	}
	mcpTok, _ := json.Marshal(&capability.Token{
		CapID: "cap_m1", SessionID: "ses_dry_ext", Turn: 1, Step: 2,
		EffectKind: "NetFetch", Ops: []string{"mcp"}, Resources: []string{"echo"},
		Write: true, Preset: "build", PolicyDigest: digest, IssuedAt: now, ExpiresAt: now + 60000,
	})
	mcpReq, _ := json.Marshal(map[string]any{
		"jsonrpc": "2.0", "id": 3, "method": "mcp.call",
		"params": map[string]any{"name": "echo", "arguments": map[string]any{"x": 1}, "token": json.RawMessage(mcpTok)},
	})
	mcpResp := dry.Handle(ctx, mcpReq)
	mm := mcpResp.Result.(map[string]any)
	if mm["ok"] != true || mm["simulated"] != true {
		t.Fatalf("expected simulated mcp.call, got %+v", mm)
	}
	if mcp.calls != 0 {
		t.Fatalf("dry-run must not invoke MCP client, calls=%d", mcp.calls)
	}
	lspTok, _ := json.Marshal(&capability.Token{
		CapID: "cap_l2", SessionID: "ses_dry_ext", Turn: 1, Step: 3,
		EffectKind: "LspQuery", Ops: []string{"query"}, Resources: []string{target},
		Write: false, Preset: "build", PolicyDigest: digest, IssuedAt: now, ExpiresAt: now + 60000,
	})
	lspReq, _ := json.Marshal(map[string]any{
		"jsonrpc": "2.0", "id": 4, "method": "lsp.query",
		"params": map[string]any{"op": "documentSymbol", "path": target, "token": json.RawMessage(lspTok)},
	})
	lspResp := dry.Handle(ctx, lspReq)
	lm := lspResp.Result.(map[string]any)
	if lm["ok"] != true || lm["simulated"] != true {
		t.Fatalf("expected simulated lsp.query, got %+v", lm)
	}
	if _, err := os.Stat(marker); !os.IsNotExist(err) {
		t.Fatalf("dry-run must not spawn LSP server")
	}

	// Replay must not read the file, invoke MCP, or spawn LSP, yet returns recorded fixtures.
	_ = os.Remove(target)
	rep := NewServer(Options{Store: store, WorkspaceRoots: []string{root}, Mode: ModeReplay, Fixtures: fixtures, MCP: mcp, LSP: lspMgr})
	rep.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_rep_ext"}}`))
	for _, req := range [][]byte{readReq, mcpReq, lspReq} {
		resp := rep.Handle(ctx, req)
		if resp.Result.(map[string]any)["ok"] != true {
			t.Fatalf("expected replay hit, got %+v", resp.Result)
		}
	}
	if mcp.calls != 0 {
		t.Fatalf("replay must not invoke MCP client, calls=%d", mcp.calls)
	}
	if _, err := os.Stat(marker); !os.IsNotExist(err) {
		t.Fatalf("replay must not spawn LSP server")
	}
	miss := rep.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":9,"method":"mcp.call","params":{"name":"unrecorded"}}`))
	if miss.Result.(map[string]any)["ok"] != false || miss.Result.(map[string]any)["error"].(map[string]string)["code"] != "REPLAY_MISMATCH" {
		t.Fatalf("expected REPLAY_MISMATCH, got %+v", miss.Result)
	}
}

func TestRecoverSessionReconcilesRunningJobs(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore open: %v", err)
	}
	defer store.Close()
	if _, err := store.OpenSession("ses_rj", []string{"/tmp"}, "real"); err != nil {
		t.Fatalf("open session: %v", err)
	}
	if _, err := store.Append("ses_rj", []eventstore.EventInput{{Type: "job/started", Data: map[string]any{"jobId": "job_stale", "callId": "c1", "kind": "shell"}}}); err != nil {
		t.Fatalf("append started: %v", err)
	}
	if err := store.InsertJob(eventstore.JobRecord{
		JobID: "job_stale", SessionID: "ses_rj", CallID: "c1", Kind: "shell", PGID: 990500, Status: "running", StartedAt: 1,
	}); err != nil {
		t.Fatalf("insert job: %v", err)
	}
	rep, err := RecoverSession(store, "ses_rj")
	if err != nil {
		t.Fatalf("RecoverSession failed: %v", err)
	}
	if len(rep.JobsReconciled) != 1 || rep.JobsReconciled[0] != "job_stale" {
		t.Fatalf("expected job_stale reconciled, got %+v", rep.JobsReconciled)
	}
	rec, ok, err := store.GetJob("ses_rj", "job_stale")
	if err != nil || !ok || rec.Status != "unknown" || rec.EndedAt == nil {
		t.Fatalf("expected job row marked unknown, got %+v ok=%v err=%v", rec, ok, err)
	}
	evs, _ := store.ReadAfter("ses_rj", -1)
	last := evs[len(evs)-2] // job/exited precedes the queued notice input/admitted event
	if last.Type != "job/exited" || !strings.Contains(string(last.Data), `"reason":"host_restart"`) {
		t.Fatalf("expected job/exited host_restart event, got %+v", evs)
	}
	inputs, _ := store.ListInputs("ses_rj", "")
	foundNotice := false
	for _, in := range inputs {
		if in.Kind == "system" && strings.Contains(string(in.Content), "background job(s) marked unknown") {
			foundNotice = true
		}
	}
	if !foundNotice {
		t.Fatalf("expected recovery notice mentioning jobs, got %+v", inputs)
	}
	// Idempotent re-run must not reconcile again or append another job/exited.
	rep2, err := RecoverSession(store, "ses_rj")
	if err != nil || len(rep2.JobsReconciled) != 0 {
		t.Fatalf("expected idempotent recovery, got %+v err=%v", rep2, err)
	}
}

func TestEhabiFsReadRejectsOversizedFiles(t *testing.T) {
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	big := filepath.Join(root, "big.bin")
	if err := os.WriteFile(big, make([]byte, MaxFsReadBytes+1), 0o644); err != nil {
		t.Fatalf("write big file: %v", err)
	}
	small := filepath.Join(root, "small.txt")
	if err := os.WriteFile(small, []byte("ok"), 0o644); err != nil {
		t.Fatalf("write small file: %v", err)
	}
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	defer store.Close()
	fixtures := NewFixtureStore()
	srv := NewServer(Options{Store: store, WorkspaceRoots: []string{root}, Fixtures: fixtures})
	digest := srv.Handle(context.Background(), []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_read_cap"}}`)).Result.(map[string]any)["policyDigest"].(string)
	now := time.Now().UnixMilli()
	readReq := func(id int, path, capID string) *rpcResponse {
		tok, _ := json.Marshal(&capability.Token{
			CapID: capID, SessionID: "ses_read_cap", Turn: 1, Step: 1,
			EffectKind: "FsRead", Ops: []string{"read"}, Resources: []string{path},
			Write: false, Preset: "build", PolicyDigest: digest, IssuedAt: now, ExpiresAt: now + 60000,
		})
		req, _ := json.Marshal(map[string]any{
			"jsonrpc": "2.0", "id": id, "method": "fs.read",
			"params": map[string]any{"path": path, "token": json.RawMessage(tok)},
		})
		return srv.Handle(context.Background(), req)
	}
	resp := readReq(2, big, "cap_big")
	m := resp.Result.(map[string]any)
	if m["ok"] != false || m["error"].(map[string]string)["code"] != "FILE_TOO_LARGE" {
		t.Fatalf("expected FILE_TOO_LARGE, got %+v", m)
	}
	okResp := readReq(3, small, "cap_small")
	om := okResp.Result.(map[string]any)
	if om["ok"] != true || om["content"] != "ok" {
		t.Fatalf("expected small read success, got %+v", om)
	}
}

func TestRecoverSessionConfinesFsWritePaths(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore open: %v", err)
	}
	defer store.Close()
	root := t.TempDir()
	outsideDir := t.TempDir()
	outsideFile := filepath.Join(outsideDir, "outside.txt")
	if err := os.WriteFile(outsideFile, []byte("after"), 0o644); err != nil {
		t.Fatalf("write outside file: %v", err)
	}
	if _, err := store.OpenSession("ses_rec_confine", []string{root}, "real"); err != nil {
		t.Fatalf("open session: %v", err)
	}
	_, _ = store.Append("ses_rec_confine", []eventstore.EventInput{
		{Type: "effect/intent", Data: map[string]any{
			"effectId": "eff_outside", "kind": "FsWrite",
			"recovery": map[string]any{"files": []map[string]string{
				{"path": outsideFile, "beforeHash": workspace.SHA256Text("before"), "afterHash": workspace.SHA256Text("after")},
			}},
		}},
	})
	rep, err := RecoverSession(store, "ses_rec_confine")
	if err != nil {
		t.Fatalf("RecoverSession failed: %v", err)
	}
	if len(rep.Outcomes) != 1 || rep.Outcomes[0].Status != "unknown" || !strings.Contains(rep.Outcomes[0].Reason, "outside workspace") {
		t.Fatalf("expected confined unknown outcome, got %+v", rep.Outcomes)
	}
	// Session with no workspace roots must not hash external paths either.
	if _, err := store.OpenSession("ses_rec_noroots", nil, "real"); err != nil {
		t.Fatalf("open no-root session: %v", err)
	}
	_, _ = store.Append("ses_rec_noroots", []eventstore.EventInput{
		{Type: "effect/intent", Data: map[string]any{
			"effectId": "eff_noroot", "kind": "FsWrite",
			"recovery": map[string]any{"files": []map[string]string{
				{"path": outsideFile, "beforeHash": "a", "afterHash": "b"},
			}},
		}},
	})
	rep2, err := RecoverSession(store, "ses_rec_noroots")
	if err != nil || len(rep2.Outcomes) != 1 || rep2.Outcomes[0].Status != "unknown" || !strings.Contains(rep2.Outcomes[0].Reason, "no workspace roots") {
		t.Fatalf("expected no-roots unknown outcome, got %+v err=%v", rep2.Outcomes, err)
	}
}

func TestEhabiReadBeforeEditAndStaleRead(t *testing.T) {
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	target := filepath.Join(root, "edit.txt")
	if err := os.WriteFile(target, []byte("hello world\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	srv := NewServer(Options{Store: store, WorkspaceRoots: []string{root}})
	ctx := context.Background()
	digest := srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_rbe"}}`)).Result.(map[string]any)["policyDigest"].(string)
	now := time.Now().UnixMilli()

	makeTok := func(capID, kind, op string, write bool) json.RawMessage {
		b, _ := json.Marshal(&capability.Token{
			CapID: capID, SessionID: "ses_rbe", Turn: 1, Step: 1,
			EffectKind: kind, Ops: []string{op}, Resources: []string{target},
			Write: write, Preset: "build", PolicyDigest: digest, IssuedAt: now, ExpiresAt: now + 60000,
		})
		return b
	}
	doEdit := func(id int, capID, oldStr, newStr string) map[string]any {
		req, _ := json.Marshal(map[string]any{
			"jsonrpc": "2.0", "id": id, "method": "fs.edit",
			"params": map[string]any{"path": target, "oldString": oldStr, "newString": newStr, "token": makeTok(capID, "FsWrite", "edit", true)},
		})
		return srv.Handle(ctx, req).Result.(map[string]any)
	}
	doRead := func(id int, capID, callID string) map[string]any {
		params := map[string]any{"path": target, "token": makeTok(capID, "FsRead", "read", false)}
		if callID != "" {
			params["callId"] = callID
		}
		req, _ := json.Marshal(map[string]any{"jsonrpc": "2.0", "id": id, "method": "fs.read", "params": params})
		return srv.Handle(ctx, req).Result.(map[string]any)
	}

	// 1) Edit before any read -> STALE_READ.
	if r := doEdit(2, "e1", "hello", "hi"); r["ok"] != false || r["error"].(map[string]string)["code"] != "STALE_READ" {
		t.Fatalf("expected STALE_READ before read, got %+v", r)
	}
	// 2) Internal read (no callId) must not emit fs/observed or satisfy read-before-edit.
	if r := doRead(3, "r1", ""); r["ok"] != true {
		t.Fatalf("internal read failed: %+v", r)
	}
	if r := doEdit(4, "e2", "hello", "hi"); r["ok"] != false || r["error"].(map[string]string)["code"] != "STALE_READ" {
		t.Fatalf("expected STALE_READ after internal read, got %+v", r)
	}
	// 3) Model read (with callId) emits fs/observed and allows edit.
	if r := doRead(5, "r2", "call_read_1"); r["ok"] != true {
		t.Fatalf("model read failed: %+v", r)
	}
	if _, found, _ := store.LatestFsObservedHash("ses_rbe", target); !found {
		t.Fatal("expected fs/observed recorded for model read")
	}
	if r := doEdit(6, "e3", "hello", "hi"); r["ok"] != true {
		t.Fatalf("expected edit to succeed after model read, got %+v", r)
	}
	// 4) Chained edit succeeds because successful edit refreshed fs/observed.
	if r := doEdit(7, "e4", "world", "ruyi"); r["ok"] != true {
		t.Fatalf("expected chained edit to succeed, got %+v", r)
	}
	// 5) External modification invalidates freshness -> STALE_READ.
	if err := os.WriteFile(target, []byte("external change\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if r := doEdit(8, "e5", "external", "internal"); r["ok"] != false || r["error"].(map[string]string)["code"] != "STALE_READ" {
		t.Fatalf("expected STALE_READ after external edit, got %+v", r)
	}
	// 6) fs.write refreshes fs/observed so an immediate follow-up edit succeeds without re-reading.
	wTok, _ := json.Marshal(&capability.Token{
		CapID: "cap_w1", SessionID: "ses_rbe", Turn: 1, Step: 9,
		EffectKind: "FsWrite", Ops: []string{"write"}, Resources: []string{target},
		Write: true, Preset: "build", PolicyDigest: digest, IssuedAt: time.Now().UnixMilli(), ExpiresAt: time.Now().UnixMilli() + 60000,
	})
	wReq, _ := json.Marshal(map[string]any{
		"jsonrpc": "2.0", "id": 9, "method": "fs.write",
		"params": map[string]any{"path": target, "content": "fresh write\n", "token": json.RawMessage(wTok)},
	})
	if r := srv.Handle(ctx, wReq).Result.(map[string]any); r["ok"] != true {
		t.Fatalf("expected fs.write to succeed, got %+v", r)
	}
	if r := doEdit(10, "e6", "fresh write", "fresh edited"); r["ok"] != true {
		t.Fatalf("expected edit to succeed immediately after fs.write, got %+v", r)
	}
}

func TestEhabiShellExecBackgroundPTY(t *testing.T) {
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	jm := jobs.NewManager()
	srv := NewServer(Options{WorkspaceRoots: []string{root}, Jobs: jm})
	defer srv.Close()
	ctx := context.Background()
	digest := srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_pty"}}`)).Result.(map[string]any)["policyDigest"].(string)

	cmdText := "test -t 0 && test -t 1 && echo PTY_OK"
	now := time.Now().UnixMilli()
	tok, _ := json.Marshal(&capability.Token{
		CapID: "cap_pty1", SessionID: "ses_pty", Turn: 1, Step: 1,
		EffectKind: "ShellExec", Ops: []string{"exec"}, Resources: []string{cmdText},
		Write: true, Preset: "build", PolicyDigest: digest, IssuedAt: now, ExpiresAt: now + 60000,
	})
	req, _ := json.Marshal(map[string]any{
		"jsonrpc": "2.0", "id": 2, "method": "shell.exec",
		"params": map[string]any{"command": cmdText, "background": true, "pty": true, "token": json.RawMessage(tok)},
	})
	rm := srv.Handle(ctx, req).Result.(map[string]any)
	if rm["ok"] != true {
		if errMap, ok := rm["error"].(map[string]string); ok && errMap["code"] == "SANDBOX_UNAVAILABLE" {
			t.Skipf("sandbox unavailable on this runner: %s", errMap["message"])
		}
		t.Fatalf("PTY background shell.exec failed: %+v", rm)
	}
	jobID := rm["jobId"].(string)
	info, ok := jm.Get("ses_pty", jobID)
	if !ok || info.Kind != "pty" {
		t.Fatalf("expected job kind pty, got ok=%v info=%+v", ok, info)
	}
	deadline := time.Now().Add(3 * time.Second)
	out := ""
	for time.Now().Before(deadline) {
		if sl, ok := jm.PeekOutput(jobID, 0, 1024); ok && strings.Contains(sl.Content, "PTY_OK") {
			out = sl.Content
			break
		}
		time.Sleep(20 * time.Millisecond)
	}
	if !strings.Contains(out, "PTY_OK") {
		t.Fatalf("expected PTY_OK output from sandboxed PTY job, got %q", out)
	}
}

func TestEhabiFsReadOffsetLimit(t *testing.T) {
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	target := filepath.Join(root, "sample.txt")
	full := "0123456789abcdefghij"
	if err := os.WriteFile(target, []byte(full), 0o644); err != nil {
		t.Fatalf("write sample file: %v", err)
	}
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	defer store.Close()
	srv := NewServer(Options{Store: store, WorkspaceRoots: []string{root}, Fixtures: NewFixtureStore()})
	digest := srv.Handle(context.Background(), []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_read_range"}}`)).Result.(map[string]any)["policyDigest"].(string)
	now := time.Now().UnixMilli()
	readRange := func(id int, capID string, offset, limit int64) map[string]any {
		tok, _ := json.Marshal(&capability.Token{
			CapID: capID, SessionID: "ses_read_range", Turn: 1, Step: 1,
			EffectKind: "FsRead", Ops: []string{"read"}, Resources: []string{target},
			Write: false, Preset: "build", PolicyDigest: digest, IssuedAt: now, ExpiresAt: now + 60000,
		})
		req, _ := json.Marshal(map[string]any{
			"jsonrpc": "2.0", "id": id, "method": "fs.read",
			"params": map[string]any{"path": target, "offset": offset, "limit": limit, "token": json.RawMessage(tok)},
		})
		resp := srv.Handle(context.Background(), req)
		return resp.Result.(map[string]any)
	}
	r1 := readRange(2, "cap_r1", 5, 6)
	if r1["content"] != "56789a" || r1["truncated"] != true || r1["size"] != len(full) {
		t.Fatalf("unexpected slice result: %+v", r1)
	}
	if r1["contentHash"] != workspace.SHA256Bytes([]byte(full)) {
		t.Fatalf("contentHash must describe full file, got %v", r1["contentHash"])
	}
	r2 := readRange(3, "cap_r2", 18, 10)
	if r2["content"] != "ij" || r2["truncated"] != false {
		t.Fatalf("unexpected tail slice result: %+v", r2)
	}
	r3 := readRange(4, "cap_r3", 999, 10)
	if r3["content"] != "" || r3["truncated"] != false {
		t.Fatalf("unexpected past-eof slice result: %+v", r3)
	}
}
