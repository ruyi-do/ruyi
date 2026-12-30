package ehabi

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"ruyi.local/host/capability"
)

func newMemoryTestServer(t *testing.T, roots []string, mode string, fixtures *FixtureStore) (*Server, string) {
	t.Helper()
	srv := NewServer(Options{WorkspaceRoots: roots, Mode: mode, Fixtures: fixtures})
	resp := srv.Handle(context.Background(), []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_mem"}}`))
	if resp == nil || resp.Error != nil {
		t.Fatalf("initialize failed: %+v", resp)
	}
	return srv, resp.Result.(map[string]any)["policyDigest"].(string)
}

func memoryToken(t *testing.T, capID, sessionID, digest, effectKind, op, resource string, write bool) string {
	t.Helper()
	now := time.Now().UnixMilli()
	raw, err := json.Marshal(&capability.Token{
		CapID: capID, SessionID: sessionID, Turn: 1, Step: 1,
		EffectKind: effectKind, Ops: []string{op}, Resources: []string{resource},
		Write: write, Preset: "build", PolicyDigest: digest, IssuedAt: now, ExpiresAt: now + 60000,
	})
	if err != nil {
		t.Fatal(err)
	}
	return string(raw)
}

func sendMemory(t *testing.T, srv *Server, id int, action, content, tokenJSON string, extra map[string]any) (map[string]any, []byte) {
	t.Helper()
	params := map[string]any{"op": "memory", "action": action}
	if content != "" || action != "clear" {
		params["content"] = content
	}
	if tokenJSON != "" {
		params["token"] = json.RawMessage(tokenJSON)
	}
	for k, v := range extra {
		params[k] = v
	}
	req, err := json.Marshal(map[string]any{"jsonrpc": "2.0", "id": id, "method": "fs.write", "params": params})
	if err != nil {
		t.Fatal(err)
	}
	resp := srv.Handle(context.Background(), req)
	if resp == nil || resp.Error != nil {
		t.Fatalf("fs.write memory RPC failed: %+v", resp)
	}
	res, ok := resp.Result.(map[string]any)
	if !ok {
		t.Fatalf("unexpected result type %T", resp.Result)
	}
	return res, req
}

func memErrCode(res map[string]any) string {
	switch e := res["error"].(type) {
	case map[string]string:
		return e["code"]
	case map[string]any:
		code, _ := e["code"].(string)
		return code
	}
	return ""
}

func TestMemoryAddReplaceClearThroughFsWrite(t *testing.T) {
	isolateSkillEnv(t)
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	srv, digest := newMemoryTestServer(t, []string{root}, ModeReal, nil)
	memPath := MemoryPath(root)

	// add -> creates the file with a bullet line.
	res, _ := sendMemory(t, srv, 2, "add", "First fact", memoryToken(t, "cap_m1", "ses_mem", digest, "FsWrite", "memory", "memory:project", true), nil)
	if res["ok"] != true || res["action"] != "add" || res["content"] != "- First fact\n" || res["size"] != len("- First fact\n") {
		t.Fatalf("unexpected add result: %+v", res)
	}
	got, err := os.ReadFile(memPath)
	if err != nil || string(got) != "- First fact\n" {
		t.Fatalf("memory file = %q err=%v", string(got), err)
	}
	if info, err := os.Stat(memPath); err != nil || info.Mode().Perm() != 0o600 {
		t.Fatalf("memory file mode = %v err=%v, want 0600", info.Mode().Perm(), err)
	}
	if info, err := os.Stat(filepath.Dir(memPath)); err != nil || info.Mode().Perm() != 0o700 {
		t.Fatalf("memory dir mode = %v err=%v, want 0700", info.Mode().Perm(), err)
	}

	// second add appends with newline separation and preserves existing text.
	res, _ = sendMemory(t, srv, 3, "add", "Second fact", memoryToken(t, "cap_m2", "ses_mem", digest, "FsWrite", "memory", "memory:project", true), nil)
	if res["ok"] != true || res["content"] != "- First fact\n- Second fact\n" {
		t.Fatalf("unexpected second add result: %+v", res)
	}

	// replace rewrites the file from scratch.
	res, _ = sendMemory(t, srv, 4, "replace", "  Rewritten memory  ", memoryToken(t, "cap_m3", "ses_mem", digest, "FsWrite", "memory", "memory:project", true), nil)
	if res["ok"] != true || res["action"] != "replace" || res["content"] != "Rewritten memory" || res["size"] != len("Rewritten memory") {
		t.Fatalf("unexpected replace result: %+v", res)
	}
	got, _ = os.ReadFile(memPath)
	if string(got) != "Rewritten memory" {
		t.Fatalf("memory file after replace = %q", string(got))
	}

	// add after replace still separates onto a new line.
	res, _ = sendMemory(t, srv, 5, "add", "Third fact", memoryToken(t, "cap_m4", "ses_mem", digest, "FsWrite", "memory", "memory:project", true), nil)
	if res["ok"] != true || res["content"] != "Rewritten memory\n- Third fact\n" {
		t.Fatalf("unexpected add-after-replace result: %+v", res)
	}

	// clear erases the file (content ignored).
	res, _ = sendMemory(t, srv, 6, "clear", "ignored", memoryToken(t, "cap_m5", "ses_mem", digest, "FsWrite", "memory", "memory:project", true), nil)
	if res["ok"] != true || res["action"] != "clear" || res["content"] != "" || res["size"] != 0 {
		t.Fatalf("unexpected clear result: %+v", res)
	}
	got, _ = os.ReadFile(memPath)
	if string(got) != "" {
		t.Fatalf("memory file after clear = %q", string(got))
	}
}

func TestMemoryPathIsPerWorkspaceAndDeterministic(t *testing.T) {
	isolateSkillEnv(t)
	ruyiHome := t.TempDir()
	t.Setenv("RUYI_HOME", ruyiHome)
	wsA := t.TempDir()
	wsB := t.TempDir()
	rootA, _ := filepath.EvalSymlinks(wsA)
	rootB, _ := filepath.EvalSymlinks(wsB)

	pathA := MemoryPath(rootA)
	pathB := MemoryPath(rootB)
	if pathA == pathB {
		t.Fatalf("distinct workspaces must map to distinct memory files: %s", pathA)
	}
	if filepath.Dir(pathA) != filepath.Join(ruyiHome, "memory") {
		t.Fatalf("memory dir = %s, want %s", filepath.Dir(pathA), filepath.Join(ruyiHome, "memory"))
	}
	sum := sha256.Sum256([]byte(filepath.Clean(rootA)))
	wantName := hex.EncodeToString(sum[:])[:16] + ".md"
	if filepath.Base(pathA) != wantName {
		t.Fatalf("memory filename = %s, want %s", filepath.Base(pathA), wantName)
	}
	if MemoryHash(rootA) != hex.EncodeToString(sum[:])[:16] || len(MemoryHash(rootA)) != 16 {
		t.Fatalf("unexpected memory hash: %s", MemoryHash(rootA))
	}
	if MemoryPath(rootA) != pathA {
		t.Fatal("memory path must be deterministic")
	}

	// Two workspace roots: the primary (first) root selects the memory file.
	srvA, digestA := newMemoryTestServer(t, []string{rootA, rootB}, ModeReal, nil)
	if res, _ := sendMemory(t, srvA, 2, "add", "fact A", memoryToken(t, "cap_ma", "ses_mem", digestA, "FsWrite", "memory", "memory:project", true), nil); res["ok"] != true {
		t.Fatalf("add on workspace A failed: %+v", res)
	}
	got, err := os.ReadFile(pathA)
	if err != nil || string(got) != "- fact A\n" {
		t.Fatalf("workspace A memory = %q err=%v", string(got), err)
	}
	if _, err := os.Stat(pathB); !os.IsNotExist(err) {
		t.Fatalf("workspace B memory must stay untouched, err=%v", err)
	}
}

func TestMemoryFullCap(t *testing.T) {
	isolateSkillEnv(t)
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	srv, digest := newMemoryTestServer(t, []string{root}, ModeReal, nil)
	memPath := MemoryPath(root)

	atCap := strings.Repeat("a", MemoryMaxBytes)
	res, _ := sendMemory(t, srv, 2, "replace", atCap, memoryToken(t, "cap_f1", "ses_mem", digest, "FsWrite", "memory", "memory:project", true), nil)
	if res["ok"] != true || res["size"] != MemoryMaxBytes {
		t.Fatalf("replace at cap should succeed: %+v", res)
	}

	// add beyond the cap -> MEMORY_FULL, file unchanged.
	res, _ = sendMemory(t, srv, 3, "add", "one more", memoryToken(t, "cap_f2", "ses_mem", digest, "FsWrite", "memory", "memory:project", true), nil)
	if res["ok"] != false || memErrCode(res) != "MEMORY_FULL" {
		t.Fatalf("expected MEMORY_FULL on add, got %+v", res)
	}
	got, _ := os.ReadFile(memPath)
	if string(got) != atCap {
		t.Fatalf("failed add must not modify file, size=%d", len(got))
	}

	// replace beyond the cap -> MEMORY_FULL.
	over := strings.Repeat("b", MemoryMaxBytes+1)
	res, _ = sendMemory(t, srv, 4, "replace", over, memoryToken(t, "cap_f3", "ses_mem", digest, "FsWrite", "memory", "memory:project", true), nil)
	if res["ok"] != false || memErrCode(res) != "MEMORY_FULL" {
		t.Fatalf("expected MEMORY_FULL on replace, got %+v", res)
	}
	got, _ = os.ReadFile(memPath)
	if string(got) != atCap {
		t.Fatalf("failed replace must not modify file, size=%d", len(got))
	}
}

func TestMemoryValidation(t *testing.T) {
	isolateSkillEnv(t)
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	srv, digest := newMemoryTestServer(t, []string{root}, ModeReal, nil)

	cases := []struct {
		name   string
		action string
		body   string
	}{
		{"unknown action", "append", "x"},
		{"missing action", "", "x"},
		{"empty add", "add", ""},
		{"blank add", "add", "   "},
		{"empty replace", "replace", ""},
		{"blank replace", "replace", "  \n "},
	}
	for i, tc := range cases {
		res, _ := sendMemory(t, srv, 10+i, tc.action, tc.body, memoryToken(t, "cap_v"+tc.name, "ses_mem", digest, "FsWrite", "memory", "memory:project", true), nil)
		if res["ok"] != false || memErrCode(res) != "INVALID_ARGS" {
			t.Fatalf("%s: expected INVALID_ARGS, got %+v", tc.name, res)
		}
	}
	if _, err := os.Stat(MemoryPath(root)); !os.IsNotExist(err) {
		t.Fatalf("invalid args must not create a memory file, err=%v", err)
	}

	// clear ignores content entirely.
	res, _ := sendMemory(t, srv, 30, "clear", "", memoryToken(t, "cap_vclear", "ses_mem", digest, "FsWrite", "memory", "memory:project", true), nil)
	if res["ok"] != true || res["action"] != "clear" || res["content"] != "" {
		t.Fatalf("clear should succeed: %+v", res)
	}
}

func TestMemoryCapabilityDenied(t *testing.T) {
	isolateSkillEnv(t)
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	srv, digest := newMemoryTestServer(t, []string{root}, ModeReal, nil)
	memPath := MemoryPath(root)

	bad := []struct {
		name string
		tok  string
	}{
		{"missing token", ""},
		{"wrong effect kind", memoryToken(t, "cap_b1", "ses_mem", digest, "FsRead", "memory", "memory:project", true)},
		{"wrong op", memoryToken(t, "cap_b2", "ses_mem", digest, "FsWrite", "write", "memory:project", true)},
		{"wrong resource", memoryToken(t, "cap_b3", "ses_mem", digest, "FsWrite", "memory", memPath, true)},
		{"read only", memoryToken(t, "cap_b4", "ses_mem", digest, "FsWrite", "memory", "memory:project", false)},
		{"wrong digest", memoryToken(t, "cap_b5", "ses_mem", "pol.v2:other:-1", "FsWrite", "memory", "memory:project", true)},
		{"wrong session", memoryToken(t, "cap_b6", "ses_other", digest, "FsWrite", "memory", "memory:project", true)},
	}
	for i, tc := range bad {
		res, _ := sendMemory(t, srv, 40+i, "add", "should not persist", tc.tok, nil)
		if res["ok"] != false || memErrCode(res) != "CAPABILITY_DENIED" {
			t.Fatalf("%s: expected CAPABILITY_DENIED, got %+v", tc.name, res)
		}
	}
	if _, err := os.Stat(memPath); !os.IsNotExist(err) {
		t.Fatalf("denied capability must not create a memory file, err=%v", err)
	}

	// A valid token is single-use.
	tok := memoryToken(t, "cap_once", "ses_mem", digest, "FsWrite", "memory", "memory:project", true)
	if res, _ := sendMemory(t, srv, 50, "add", "once", tok, nil); res["ok"] != true {
		t.Fatalf("valid token should succeed: %+v", res)
	}
	if res, _ := sendMemory(t, srv, 51, "add", "twice", tok, nil); res["ok"] != false || memErrCode(res) != "CAPABILITY_DENIED" {
		t.Fatalf("replayed token should be denied: %+v", res)
	}
}

func TestMemoryDryRunDoesNotWriteAndRecordsFixture(t *testing.T) {
	isolateSkillEnv(t)
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	fixtures := NewFixtureStore()
	srv, digest := newMemoryTestServer(t, []string{root}, ModeDryRun, fixtures)
	memPath := MemoryPath(root)

	tok := memoryToken(t, "cap_dry", "ses_mem", digest, "FsWrite", "memory", "memory:project", true)
	res, req := sendMemory(t, srv, 2, "add", "ghost memory", tok, nil)
	if res["ok"] != true || res["simulated"] != true || res["action"] != "add" || res["content"] != "- ghost memory\n" {
		t.Fatalf("unexpected dry-run result: %+v", res)
	}
	if _, err := os.Stat(memPath); !os.IsNotExist(err) {
		t.Fatalf("dry-run must not create the memory file, err=%v", err)
	}

	// DryRun records a fixture keyed by the fs.write effect.
	var envelope struct {
		Params json.RawMessage `json:"params"`
	}
	if err := json.Unmarshal(req, &envelope); err != nil {
		t.Fatal(err)
	}
	key := effectFixtureKey("fs.write", envelope.Params)
	rec, ok := fixtures.GetEffect(key)
	if !ok {
		t.Fatal("dry-run must record an fs.write fixture for the memory op")
	}
	recMap, _ := rec.(map[string]any)
	if recMap["ok"] != true || recMap["simulated"] != true || recMap["action"] != "add" {
		t.Fatalf("unexpected recorded fixture: %+v", recMap)
	}

	// Replay returns the recorded fixture without touching the file.
	replay, _ := newMemoryTestServer(t, []string{root}, ModeReplay, fixtures)
	repRes, _ := sendMemory(t, replay, 2, "add", "ghost memory", tok, nil)
	if repRes["ok"] != true || repRes["content"] != "- ghost memory\n" {
		t.Fatalf("unexpected replay result: %+v", repRes)
	}
	if _, err := os.Stat(memPath); !os.IsNotExist(err) {
		t.Fatalf("replay must not create the memory file, err=%v", err)
	}
	// Missing fixture -> REPLAY_MISMATCH.
	missRes, _ := sendMemory(t, replay, 3, "add", "other memory", tok, nil)
	if missRes["ok"] != false || memErrCode(missRes) != "REPLAY_MISMATCH" {
		t.Fatalf("expected REPLAY_MISMATCH, got %+v", missRes)
	}
}

func TestMemoryOnlyTouchesMemoryFile(t *testing.T) {
	isolateSkillEnv(t)
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	srv, digest := newMemoryTestServer(t, []string{root}, ModeReal, nil)
	outside := filepath.Join(t.TempDir(), "outside.txt")

	// Extra path fields are ignored; a token bound to the outside path is denied.
	res, _ := sendMemory(t, srv, 2, "add", "confined", memoryToken(t, "cap_esc1", "ses_mem", digest, "FsWrite", "memory", outside, true), map[string]any{"path": outside})
	if res["ok"] != false || memErrCode(res) != "CAPABILITY_DENIED" {
		t.Fatalf("token bound to an arbitrary path must be denied: %+v", res)
	}
	if _, err := os.Stat(outside); !os.IsNotExist(err) {
		t.Fatalf("arbitrary path must never be touched, err=%v", err)
	}
	res, _ = sendMemory(t, srv, 3, "add", "confined", memoryToken(t, "cap_esc2", "ses_mem", digest, "FsWrite", "memory", "memory:project", true), map[string]any{"path": outside})
	if res["ok"] != true {
		t.Fatalf("valid memory request should succeed: %+v", res)
	}
	if _, err := os.Stat(outside); !os.IsNotExist(err) {
		t.Fatalf("extra path param must not be written, err=%v", err)
	}
	got, err := os.ReadFile(MemoryPath(root))
	if err != nil || string(got) != "- confined\n" {
		t.Fatalf("memory file = %q err=%v", string(got), err)
	}
}

func TestMemoryRejectsSymlinkedMemoryFile(t *testing.T) {
	isolateSkillEnv(t)
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	srv, digest := newMemoryTestServer(t, []string{root}, ModeReal, nil)
	memPath := MemoryPath(root)
	if err := os.MkdirAll(filepath.Dir(memPath), 0o700); err != nil {
		t.Fatal(err)
	}
	outside := filepath.Join(t.TempDir(), "outside.md")
	if err := os.WriteFile(outside, []byte("DO NOT TOUCH"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(outside, memPath); err != nil {
		t.Fatal(err)
	}
	res, _ := sendMemory(t, srv, 2, "add", "evil", memoryToken(t, "cap_sym", "ses_mem", digest, "FsWrite", "memory", "memory:project", true), nil)
	if res["ok"] != false || memErrCode(res) != "IO_ERROR" {
		t.Fatalf("symlinked memory file must be rejected with IO_ERROR: %+v", res)
	}
	got, _ := os.ReadFile(outside)
	if string(got) != "DO NOT TOUCH" {
		t.Fatalf("symlink target must not be modified: %q", string(got))
	}
}
