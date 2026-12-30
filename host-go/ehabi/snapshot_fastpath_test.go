package ehabi

import (
	"context"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"testing"
	"time"

	"ruyi.local/host/capability"
	"ruyi.local/host/eventstore"
	"ruyi.local/host/executil"
	"ruyi.local/host/jobs"
	"ruyi.local/host/snapshot"
)

func TestEhabiSnapshotPostFastPathAndFallbacks(t *testing.T) {
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	snapRoot := t.TempDir()
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore open failed: %v", err)
	}
	defer store.Close()

	origFile := filepath.Join(root, "a.txt")
	if err := os.WriteFile(origFile, []byte("v1"), 0o644); err != nil {
		t.Fatalf("write seed file failed: %v", err)
	}

	sg := snapshot.New(snapRoot)
	jm := jobs.NewManager()
	srv := NewServer(Options{
		Store:          store,
		Snapshots:      sg,
		Jobs:           jm,
		WorkspaceRoots: []string{root},
	})
	defer srv.Close()

	ctx := context.Background()
	initResp := srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_fp"}}`))
	if initResp == nil || initResp.Error != nil {
		t.Fatalf("initialize failed: %+v", initResp)
	}
	digest := initResp.Result.(map[string]any)["policyDigest"].(string)

	reqID := 10
	capSeq := 0
	mintToken := func(turn, step int, kind, op, resource string, write bool) json.RawMessage {
		capSeq++
		now := time.Now().UnixMilli()
		b, _ := json.Marshal(&capability.Token{
			CapID: fmt.Sprintf("cap_%d", capSeq), SessionID: "ses_fp", Turn: turn, Step: step,
			EffectKind: kind, Ops: []string{op}, Resources: []string{resource},
			Write: write, Preset: "build", PolicyDigest: digest, IssuedAt: now, ExpiresAt: now + 60000,
		})
		return b
	}
	snapCreate := func(turn, step int, phase string) map[string]any {
		reqID++
		tok := mintToken(turn, step, "Snapshot", "create", root, false)
		raw, _ := json.Marshal(map[string]any{
			"jsonrpc": "2.0", "id": reqID, "method": "snapshot.create",
			"params": map[string]any{"turn": turn, "step": step, "phase": phase, "token": tok},
		})
		resp := srv.Handle(ctx, raw)
		if resp == nil || resp.Error != nil {
			t.Fatalf("snapshot.create(%d,%d,%s) rpc error: %+v", turn, step, phase, resp)
		}
		m := resp.Result.(map[string]any)
		if m["ok"] != true {
			t.Fatalf("snapshot.create(%d,%d,%s) failed: %+v", turn, step, phase, m)
		}
		return m
	}

	// 1. Pure read-only step: post must reuse pre repoOid without spawning git.
	pre1 := snapCreate(1, 1, "pre")
	oidPre1 := pre1["repoOid"].(string)
	savedGit := sg.GitBinary
	sg.GitBinary = "/nonexistent/git-must-not-run"
	post1 := snapCreate(1, 1, "post")
	sg.GitBinary = savedGit
	if post1["repoOid"].(string) != oidPre1 {
		t.Fatalf("read-only post expected reused oid %s, got %s", oidPre1, post1["repoOid"])
	}

	// 2. Controlled fs.write step: post updates only dirty path via CreateSnapshotPaths.
	pre2 := snapCreate(1, 2, "pre")
	oidPre2 := pre2["repoOid"].(string)
	reqID++
	wTarget := filepath.Join(root, "written.txt")
	wTok := mintToken(1, 2, "FsWrite", "write", wTarget, true)
	wReq, _ := json.Marshal(map[string]any{
		"jsonrpc": "2.0", "id": reqID, "method": "fs.write",
		"params": map[string]any{"path": wTarget, "content": "controlled", "token": wTok},
	})
	if wResp := srv.Handle(ctx, wReq); wResp.Result.(map[string]any)["ok"] != true {
		t.Fatalf("fs.write failed: %+v", wResp)
	}
	post2 := snapCreate(1, 2, "post")
	oidPost2 := post2["repoOid"].(string)
	if oidPost2 == oidPre2 {
		t.Fatalf("controlled fs.write post must advance oid, still %s", oidPost2)
	}
	diff2, err := sg.DiffPaths("ses_fp", root, oidPre2, oidPost2)
	if err != nil || len(diff2) != 1 || diff2[0] != "written.txt" {
		t.Fatalf("expected diff [written.txt], got %v err=%v", diff2, err)
	}

	// 3. Uncontrolled shell.exec step: post must run full CreateSnapshot and capture shell writes.
	pre3 := snapCreate(1, 3, "pre")
	oidPre3 := pre3["repoOid"].(string)
	reqID++
	cmd := "printf shell-out > shell_created.txt"
	sTok := mintToken(1, 3, "ShellExec", "exec", cmd, true)
	sReq, _ := json.Marshal(map[string]any{
		"jsonrpc": "2.0", "id": reqID, "method": "shell.exec",
		"params": map[string]any{"command": cmd, "token": sTok},
	})
	sResp := srv.Handle(ctx, sReq)
	sm, ok := sResp.Result.(executil.ShellResult)
	if !ok {
		t.Fatalf("unexpected shell.exec result type %T: %+v", sResp.Result, sResp)
	}
	if sm.OK {
		post3 := snapCreate(1, 3, "post")
		oidPost3 := post3["repoOid"].(string)
		if oidPost3 == oidPre3 {
			t.Fatalf("shell.exec post must capture shell_created.txt, oid unchanged %s", oidPost3)
		}
		diff3, err := sg.DiffPaths("ses_fp", root, oidPre3, oidPost3)
		if err != nil || len(diff3) != 1 || diff3[0] != "shell_created.txt" {
			t.Fatalf("expected diff [shell_created.txt], got %v err=%v", diff3, err)
		}
	}

	// 4. Active background job forces full CreateSnapshot on post even with no foreground write tool.
	pre4 := snapCreate(1, 4, "pre")
	oidPre4 := pre4["repoOid"].(string)
	if _, err := jm.Register("job_active_1", "ses_fp", "shell", 999999, nil); err != nil {
		t.Fatalf("register fake active job failed: %v", err)
	}
	if err := os.WriteFile(filepath.Join(root, "bg_out.txt"), []byte("from-bg"), 0o644); err != nil {
		t.Fatal(err)
	}
	post4 := snapCreate(1, 4, "post")
	jm.MarkDone("job_active_1", 0)
	oidPost4 := post4["repoOid"].(string)
	if oidPost4 == oidPre4 {
		t.Fatalf("active background job must force full post snapshot, oid unchanged %s", oidPost4)
	}
	diff4, err := sg.DiffPaths("ses_fp", root, oidPre4, oidPost4)
	if err != nil || len(diff4) != 1 || diff4[0] != "bg_out.txt" {
		t.Fatalf("expected diff [bg_out.txt], got %v err=%v", diff4, err)
	}

	// 5. External edit between steps is always captured on next step's pre snapshot.
	if err := os.WriteFile(filepath.Join(root, "external.txt"), []byte("user-edit"), 0o644); err != nil {
		t.Fatal(err)
	}
	pre5 := snapCreate(2, 1, "pre")
	oidPre5 := pre5["repoOid"].(string)
	if oidPre5 == oidPost4 {
		t.Fatalf("pre snapshot must capture external edit, oid unchanged %s", oidPre5)
	}
	diff5, err := sg.DiffPaths("ses_fp", root, oidPost4, oidPre5)
	if err != nil || len(diff5) != 1 || diff5[0] != "external.txt" {
		t.Fatalf("expected diff [external.txt], got %v err=%v", diff5, err)
	}
}
