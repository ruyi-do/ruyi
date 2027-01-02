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

func TestHandleFsPatchRefreshesFsObserved(t *testing.T) {
	root, _ := filepath.EvalSymlinks(t.TempDir())
	target := filepath.Join(root, "a.txt")
	if err := os.WriteFile(target, []byte("hello\nworld\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	if _, err := store.OpenSession("ses_patch_obs", []string{root}, "real"); err != nil {
		t.Fatal(err)
	}
	srv := NewServer(Options{Store: store, WorkspaceRoots: []string{root}, PatchEnabled: true, Mode: ModeReal})
	srv.sessionID = "ses_patch_obs"
	digest, _, _, _ := srv.foldedPolicy("ses_patch_obs")
	// A model read establishes the freshness baseline that fs.patch requires.
	patchTestModelRead(t, srv, "ses_patch_obs", target, "call_patch_obs_read")

	patchText := "--- a/a.txt\n+++ b/a.txt\n@@ -1,2 +1,2 @@\n-hello\n+hi\n world\n"
	now := time.Now().UnixMilli()
	tok := &capability.Token{
		CapID: "cap_patch_obs", SessionID: "ses_patch_obs", Turn: 2, Step: 1,
		EffectKind: "FsWrite", Ops: []string{"patch"},
		Resources: []string{workspace.SHA256Text(patchText)}, Write: true,
		Preset: "build", PolicyDigest: digest, IssuedAt: now - 1000, ExpiresAt: now + 60_000,
	}
	params, _ := json.Marshal(map[string]any{"patch": patchText, "token": tok})
	resp := srv.handleFsPatch(json.RawMessage("1"), params, "ses_patch_obs")
	resMap, ok := resp.Result.(map[string]any)
	if !ok || resMap["ok"] != true {
		t.Fatalf("expected ok patch result, got %#v", resp.Result)
	}

	events, err := store.ReadAfter("ses_patch_obs", -1)
	if err != nil {
		t.Fatal(err)
	}
	var found bool
	wantHash := workspace.SHA256Text("hi\nworld\n")
	for _, ev := range events {
		if ev.Type != "fs/observed" {
			continue
		}
		var data map[string]any
		if err := json.Unmarshal(ev.Data, &data); err != nil {
			t.Fatal(err)
		}
		if data["path"] == target && data["contentHash"] == wantHash {
			found = true
			if data["turn"] != float64(2) {
				t.Fatalf("expected turn=2, got %#v", data["turn"])
			}
		}
	}
	if !found {
		t.Fatalf("expected fs/observed event for %s with hash %s; got %d events: %+v", target, wantHash, len(events), events)
	}
}

// patchTestModelRead drives fs.read with a callId so the server records the
// same fs/observed event shape as a model read.
func patchTestModelRead(t *testing.T, srv *Server, sessionID, target, callID string) {
	t.Helper()
	digest, _, _, _ := srv.foldedPolicy(sessionID)
	now := time.Now().UnixMilli()
	tok := &capability.Token{
		CapID: "cap_read_" + callID, SessionID: sessionID, Turn: 1, Step: 1,
		EffectKind: "FsRead", Ops: []string{"read"},
		Resources: []string{target}, Write: false,
		Preset: "build", PolicyDigest: digest, IssuedAt: now - 1000, ExpiresAt: now + 60_000,
	}
	params, _ := json.Marshal(map[string]any{"path": target, "callId": callID, "token": tok})
	resp := srv.handleFsRead(json.RawMessage("0"), params, sessionID)
	resMap, ok := resp.Result.(map[string]any)
	if !ok || resMap["ok"] != true {
		t.Fatalf("expected model read to succeed, got %#v", resp.Result)
	}
}

func patchTestCall(t *testing.T, srv *Server, sessionID, capID, patchText string, turn int) map[string]any {
	t.Helper()
	digest, _, _, _ := srv.foldedPolicy(sessionID)
	now := time.Now().UnixMilli()
	tok := &capability.Token{
		CapID: capID, SessionID: sessionID, Turn: turn, Step: 1,
		EffectKind: "FsWrite", Ops: []string{"patch"},
		Resources: []string{workspace.SHA256Text(patchText)}, Write: true,
		Preset: "build", PolicyDigest: digest, IssuedAt: now - 1000, ExpiresAt: now + 60_000,
	}
	params, _ := json.Marshal(map[string]any{"patch": patchText, "token": tok})
	resp := srv.handleFsPatch(json.RawMessage("1"), params, sessionID)
	resMap, ok := resp.Result.(map[string]any)
	if !ok {
		t.Fatalf("unexpected fs.patch result shape: %#v", resp.Result)
	}
	return resMap
}

func patchTestNewServer(t *testing.T, sessionID, mode string) (*Server, string) {
	t.Helper()
	root, err := filepath.EvalSymlinks(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = store.Close() })
	if _, err := store.OpenSession(sessionID, []string{root}, "real"); err != nil {
		t.Fatal(err)
	}
	srv := NewServer(Options{Store: store, WorkspaceRoots: []string{root}, PatchEnabled: true, Mode: mode})
	srv.sessionID = sessionID
	return srv, root
}

func patchTestAssertStaleRead(t *testing.T, res map[string]any, wantMessage string) {
	t.Helper()
	if res["ok"] != false {
		t.Fatalf("expected ok=false, got %#v", res)
	}
	errObj, ok := res["error"].(map[string]string)
	if !ok {
		t.Fatalf("expected error object, got %#v", res["error"])
	}
	if errObj["code"] != "STALE_READ" {
		t.Fatalf("expected STALE_READ, got %#v", errObj)
	}
	if errObj["message"] != wantMessage {
		t.Fatalf("expected message %q, got %q", wantMessage, errObj["message"])
	}
}

func TestHandleFsPatchRejectsNeverReadExistingFile(t *testing.T) {
	srv, root := patchTestNewServer(t, "ses_patch_stale", ModeReal)
	target := filepath.Join(root, "a.txt")
	if err := os.WriteFile(target, []byte("hello\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	patchText := "--- a/a.txt\n+++ b/a.txt\n@@ -1,1 +1,1 @@\n-hello\n+hi\n"
	res := patchTestCall(t, srv, "ses_patch_stale", "cap_stale_never", patchText, 1)
	patchTestAssertStaleRead(t, res, "file must be read before patching")
	got, err := os.ReadFile(target)
	if err != nil {
		t.Fatal(err)
	}
	if string(got) != "hello\n" {
		t.Fatalf("STALE_READ must not modify the file, got %q", string(got))
	}
}

func TestHandleFsPatchRejectsExternalEditAfterRead(t *testing.T) {
	srv, root := patchTestNewServer(t, "ses_patch_ext", ModeReal)
	target := filepath.Join(root, "a.txt")
	if err := os.WriteFile(target, []byte("hello\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	patchTestModelRead(t, srv, "ses_patch_ext", target, "call_patch_ext_read")
	if err := os.WriteFile(target, []byte("external\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	patchText := "--- a/a.txt\n+++ b/a.txt\n@@ -1,1 +1,1 @@\n-hello\n+hi\n"
	res := patchTestCall(t, srv, "ses_patch_ext", "cap_stale_ext", patchText, 2)
	patchTestAssertStaleRead(t, res, "file changed since last read; read it again before patching")
	got, err := os.ReadFile(target)
	if err != nil {
		t.Fatal(err)
	}
	if string(got) != "external\n" {
		t.Fatalf("STALE_READ must not modify the file, got %q", string(got))
	}
}

func TestHandleFsPatchStaleReadRejectedInDryRun(t *testing.T) {
	srv, root := patchTestNewServer(t, "ses_patch_dry", ModeDryRun)
	target := filepath.Join(root, "a.txt")
	if err := os.WriteFile(target, []byte("hello\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	patchText := "--- a/a.txt\n+++ b/a.txt\n@@ -1,1 +1,1 @@\n-hello\n+hi\n"
	res := patchTestCall(t, srv, "ses_patch_dry", "cap_stale_dry", patchText, 1)
	patchTestAssertStaleRead(t, res, "file must be read before patching")
	got, err := os.ReadFile(target)
	if err != nil {
		t.Fatal(err)
	}
	if string(got) != "hello\n" {
		t.Fatalf("dry-run STALE_READ must not modify the file, got %q", string(got))
	}
}

func TestHandleFsPatchValidatesAllTargetsBeforeWriting(t *testing.T) {
	srv, root := patchTestNewServer(t, "ses_patch_multi", ModeReal)
	fresh := filepath.Join(root, "a.txt")
	stale := filepath.Join(root, "b.txt")
	if err := os.WriteFile(fresh, []byte("hello\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(stale, []byte("world\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	patchTestModelRead(t, srv, "ses_patch_multi", fresh, "call_patch_multi_read")
	patchText := "--- a/a.txt\n+++ b/a.txt\n@@ -1,1 +1,1 @@\n-hello\n+hi\n--- a/b.txt\n+++ b/b.txt\n@@ -1,1 +1,1 @@\n-world\n+there\n"
	res := patchTestCall(t, srv, "ses_patch_multi", "cap_stale_multi", patchText, 2)
	patchTestAssertStaleRead(t, res, "file must be read before patching")
	got, err := os.ReadFile(fresh)
	if err != nil {
		t.Fatal(err)
	}
	if string(got) != "hello\n" {
		t.Fatalf("no target may be written when another target is STALE_READ, got %q", string(got))
	}
}

func TestHandleFsPatchCreatesNewFileWithoutPriorRead(t *testing.T) {
	srv, root := patchTestNewServer(t, "ses_patch_new", ModeReal)
	newTarget := filepath.Join(root, "new.txt")
	patchText := "--- /dev/null\n+++ b/new.txt\n@@ -0,0 +1,2 @@\n+line1\n+line2\n"
	res := patchTestCall(t, srv, "ses_patch_new", "cap_new_file", patchText, 1)
	if res["ok"] != true {
		t.Fatalf("expected new-file patch to succeed, got %#v", res)
	}
	got, err := os.ReadFile(newTarget)
	if err != nil {
		t.Fatal(err)
	}
	if string(got) != "line1\nline2\n" {
		t.Fatalf("unexpected new file contents: %q", string(got))
	}
}

func TestHandleFsPatchRejectsBeginPatchWithActionableHint(t *testing.T) {
	srv, _ := patchTestNewServer(t, "ses_patch_hint", ModeReal)
	patchText := "*** Begin Patch\n*** Update File: a.txt\n@@\n-old\n+new\n*** End Patch\n"
	res := patchTestCall(t, srv, "ses_patch_hint", "cap_hint", patchText, 1)
	resBytes, _ := json.Marshal(res)
	if !strings.Contains(string(resBytes), "Begin Patch") || !strings.Contains(string(resBytes), "--- a/path") {
		t.Fatalf("expected actionable unified-diff hint, got %s", string(resBytes))
	}
}

func TestHandleFsPatchRejectsBareHunkHeaderAndZeroHunkFile(t *testing.T) {
	srv, root := patchTestNewServer(t, "ses_patch_bare", ModeReal)
	target := filepath.Join(root, "a.txt")
	if err := os.WriteFile(target, []byte("hello\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	barePatch := "--- a/a.txt\n+++ b/a.txt\n@@\n-hello\n+world\n"
	res := patchTestCall(t, srv, "ses_patch_bare", "cap_bare", barePatch, 1)
	resBytes, _ := json.Marshal(res)
	if !strings.Contains(string(resBytes), "INVALID_PATCH") || !strings.Contains(string(resBytes), "@@ -old,len +new,len @@") {
		t.Fatalf("expected INVALID_PATCH for bare @@ hunk header, got %s", string(resBytes))
	}

	emptyHunkPatch := "--- a/a.txt\n+++ b/a.txt\n"
	res2 := patchTestCall(t, srv, "ses_patch_bare", "cap_zero", emptyHunkPatch, 2)
	res2Bytes, _ := json.Marshal(res2)
	if !strings.Contains(string(res2Bytes), "INVALID_PATCH") || !strings.Contains(string(res2Bytes), "no hunks") {
		t.Fatalf("expected INVALID_PATCH for zero-hunk file entry, got %s", string(res2Bytes))
	}
}
