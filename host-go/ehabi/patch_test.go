package ehabi

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"ruyi.local/host/capability"
	"ruyi.local/host/eventstore"
	"ruyi.local/host/workspace"
)

func TestHandleFsPatchRejectsDuplicateTargetAndOversized(t *testing.T) {
	root, _ := filepath.EvalSymlinks(t.TempDir())
	target := filepath.Join(root, "a.txt")
	if err := os.WriteFile(target, []byte("hello\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	if _, err := store.OpenSession("ses_patch", []string{root}, "real"); err != nil {
		t.Fatal(err)
	}
	srv := NewServer(Options{Store: store, WorkspaceRoots: []string{root}, PatchEnabled: true})
	srv.sessionID = "ses_patch"
	digest, _, _, _ := srv.foldedPolicy("ses_patch")

	dupPatch := "--- a/a.txt\n+++ b/a.txt\n@@ -1,1 +1,1 @@\n-hello\n+one\n--- a/a.txt\n+++ b/a.txt\n@@ -1,1 +1,1 @@\n-hello\n+two\n"
	now := time.Now().UnixMilli()
	tok := &capability.Token{
		CapID: "cap_dup", SessionID: "ses_patch", Turn: 1, Step: 1,
		EffectKind: "FsWrite", Ops: []string{"patch"},
		Resources: []string{workspace.SHA256Text(dupPatch)}, Write: true,
		Preset: "build", PolicyDigest: digest, IssuedAt: now - 1000, ExpiresAt: now + 60_000,
	}
	params, _ := json.Marshal(map[string]any{"patch": dupPatch, "token": tok})
	resp := srv.handleFsPatch(json.RawMessage("1"), params, "ses_patch")
	resBytes, _ := json.Marshal(resp.Result)
	if !strings.Contains(string(resBytes), "multiple times") {
		t.Fatalf("expected duplicate target error, got %s", string(resBytes))
	}

	bigParams, _ := json.Marshal(map[string]any{"patch": strings.Repeat("x", maxPatchBytes+1)})
	bigResp := srv.handleFsPatch(json.RawMessage("2"), bigParams, "ses_patch")
	bigBytes, _ := json.Marshal(bigResp.Result)
	if !strings.Contains(string(bigBytes), "4 MiB") {
		t.Fatalf("expected 4 MiB limit error, got %s", string(bigBytes))
	}
}
