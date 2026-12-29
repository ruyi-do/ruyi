package ehabi

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"ruyi.local/host/blob"
	"ruyi.local/host/capability"
	"ruyi.local/host/eventstore"
	"ruyi.local/host/snapshot"
	"ruyi.local/host/workspace"
)

func TestSpillAndBlobRangeReadOverEhabi(t *testing.T) {
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	blobs := blob.New(t.TempDir())
	big := strings.Repeat("0123456789abcdef\n", 4000) // > 64 KiB and > 2000 lines
	target := filepath.Join(root, "big.log")
	if err := os.WriteFile(target, []byte(big), 0o644); err != nil {
		t.Fatal(err)
	}

	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()

	srv := NewServer(Options{Store: store, Blobs: blobs, WorkspaceRoots: []string{root}})
	ctx := context.Background()
	digest := srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_spill"}}`)).Result.(map[string]any)["policyDigest"].(string)
	now := time.Now().UnixMilli()

	// Model read (with callId) spills oversized file into BlobStore.
	rTok, _ := json.Marshal(&capability.Token{
		CapID: "cap_sp1", SessionID: "ses_spill", Turn: 1, Step: 1,
		EffectKind: "FsRead", Ops: []string{"read"}, Resources: []string{target},
		Write: false, Preset: "build", PolicyDigest: digest, IssuedAt: now, ExpiresAt: now + 60000,
	})
	readReq, _ := json.Marshal(map[string]any{
		"jsonrpc": "2.0", "id": 2, "method": "fs.read",
		"params": map[string]any{"path": target, "callId": "c_spill", "token": json.RawMessage(rTok)},
	})
	rm := srv.Handle(ctx, readReq).Result.(map[string]any)
	if rm["ok"] != true || rm["spilled"] != true {
		t.Fatalf("expected spilled fs.read, got %+v", rm)
	}
	handle, _ := rm["blobHandle"].(string)
	if !strings.HasPrefix(handle, BlobHandlePrefix) {
		t.Fatalf("expected blob:// handle, got %q", handle)
	}

	// Dereference range via fs.read(path="blob://...", offset=17, limit=17).
	bTok, _ := json.Marshal(&capability.Token{
		CapID: "cap_sp2", SessionID: "ses_spill", Turn: 1, Step: 2,
		EffectKind: "FsRead", Ops: []string{"read"}, Resources: []string{handle},
		Write: false, Preset: "build", PolicyDigest: digest, IssuedAt: now, ExpiresAt: now + 60000,
	})
	rangeReq, _ := json.Marshal(map[string]any{
		"jsonrpc": "2.0", "id": 3, "method": "fs.read",
		"params": map[string]any{"path": handle, "offset": 17, "limit": 17, "token": json.RawMessage(bTok)},
	})
	bm := srv.Handle(ctx, rangeReq).Result.(map[string]any)
	if bm["ok"] != true || bm["content"] != "0123456789abcdef\n" || bm["truncated"] != true {
		t.Fatalf("unexpected blob range read result: %+v", bm)
	}

	// Internal read (no callId) returns full unsplitted bytes for hashing.
	iTok, _ := json.Marshal(&capability.Token{
		CapID: "cap_sp3", SessionID: "ses_spill", Turn: 1, Step: 3,
		EffectKind: "FsRead", Ops: []string{"read"}, Resources: []string{target},
		Write: false, Preset: "build", PolicyDigest: digest, IssuedAt: now, ExpiresAt: now + 60000,
	})
	intReq, _ := json.Marshal(map[string]any{
		"jsonrpc": "2.0", "id": 4, "method": "fs.read",
		"params": map[string]any{"path": target, "token": json.RawMessage(iTok)},
	})
	im := srv.Handle(ctx, intReq).Result.(map[string]any)
	if im["spilled"] == true || len(im["content"].(string)) != len(big) {
		t.Fatalf("internal pre-read must return full bytes without spilling")
	}
}

func TestRecoverSessionWithAutoRestoreSnapshots(t *testing.T) {
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	snapRoot := t.TempDir()
	snaps := snapshot.New(snapRoot)
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()

	target := filepath.Join(root, "file.txt")
	if err := os.WriteFile(target, []byte("clean-v1\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if _, err := store.OpenSession("ses_ar", []string{root}, ModeReal); err != nil {
		t.Fatal(err)
	}
	oid, err := snaps.CreateSnapshot("ses_ar", root, "pre step 1")
	if err != nil {
		t.Fatal(err)
	}
	if err := store.InsertSnapshot(eventstore.SnapshotRecord{
		SnapshotID: "snap_pre_1", SessionID: "ses_ar", Turn: 1, Step: 1, Phase: "pre", RepoOID: oid,
	}); err != nil {
		t.Fatal(err)
	}
	// Simulate torn/conflicted write on disk.
	if err := os.WriteFile(target, []byte("CORRUPT-PARTIAL\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	_, _ = store.Append("ses_ar", []eventstore.EventInput{
		{Type: "effect/intent", Data: map[string]any{
			"effectId": "eff_torn", "kind": "FsWrite",
			"recovery": map[string]any{"files": []map[string]string{
				{"path": target, "beforeHash": workspace.SHA256Text("clean-v1\n"), "afterHash": workspace.SHA256Text("intended-v2\n")},
			}},
		}},
	})

	rep, err := RecoverSessionWithOptions(store, "ses_ar", snaps, RecoveryOptions{AutoRestoreSnapshots: true})
	if err != nil {
		t.Fatalf("RecoverSessionWithOptions failed: %v", err)
	}
	if len(rep.AutoRestored) != 1 || rep.AutoRestored[0] != "file.txt" {
		t.Fatalf("expected file.txt auto-restored, got %+v", rep)
	}
	got, _ := os.ReadFile(target)
	if string(got) != "clean-v1\n" {
		t.Fatalf("expected file.txt restored to clean-v1, got %q", string(got))
	}
	// Repeat recovery must be idempotent.
	rep2, err := RecoverSessionWithOptions(store, "ses_ar", snaps, RecoveryOptions{AutoRestoreSnapshots: true})
	if err != nil || len(rep2.AutoRestored) != 0 {
		t.Fatalf("expected idempotent recovery, got %+v err=%v", rep2, err)
	}
}
