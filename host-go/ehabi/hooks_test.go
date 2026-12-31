package ehabi

import (
	"context"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"ruyi.local/host/capability"
	"ruyi.local/host/eventstore"
	"ruyi.local/host/jobs"
	"ruyi.local/host/workspace"
)

type hooksHarness struct {
	t         *testing.T
	srv       *Server
	store     *eventstore.Store
	root      string
	home      string
	ruyiHome  string
	sessionID string
	digest    string
	capSeq    int
}

func newHooksHarness(t *testing.T) *hooksHarness {
	t.Helper()
	home := t.TempDir()
	ruyiHome := filepath.Join(home, ".ruyi")
	t.Setenv("HOME", home)
	t.Setenv("RUYI_HOME", ruyiHome)
	root, err := filepath.EvalSymlinks(t.TempDir())
	if err != nil {
		t.Fatalf("eval symlinks: %v", err)
	}
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	t.Cleanup(func() { store.Close() })
	if _, err := store.OpenSession("ses_hooks", []string{root}, "real"); err != nil {
		t.Fatalf("open session: %v", err)
	}
	srv := NewServer(Options{
		Store:          store,
		WorkspaceRoots: []string{root},
		PatchEnabled:   true,
		Jobs:           jobs.NewManager(),
		Mode:           ModeReal,
	})
	srv.sessionID = "ses_hooks"
	digest, _, _, _ := srv.foldedPolicy("ses_hooks")
	return &hooksHarness{t: t, srv: srv, store: store, root: root, home: home, ruyiHome: ruyiHome, sessionID: "ses_hooks", digest: digest}
}

func (h *hooksHarness) writeHooks(raw string) {
	h.t.Helper()
	if err := os.MkdirAll(h.ruyiHome, 0o700); err != nil {
		h.t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(h.ruyiHome, "hooks.json"), []byte(raw), 0o600); err != nil {
		h.t.Fatal(err)
	}
}

func (h *hooksHarness) token(effectKind, op, resource string) *capability.Token {
	h.capSeq++
	now := time.Now().UnixMilli()
	return &capability.Token{
		CapID: fmt.Sprintf("cap_hook_%d", h.capSeq), SessionID: h.sessionID, Turn: 1, Step: 1,
		EffectKind: effectKind, Ops: []string{op}, Resources: []string{resource},
		Write: true, Preset: "build", PolicyDigest: h.digest, IssuedAt: now - 1000, ExpiresAt: now + 60000,
	}
}

func (h *hooksHarness) call(method string, params map[string]any) map[string]any {
	h.t.Helper()
	raw, err := json.Marshal(params)
	if err != nil {
		h.t.Fatal(err)
	}
	var resp *rpcResponse
	switch method {
	case "fs.write":
		resp = h.srv.handleFsWrite(json.RawMessage("1"), raw, h.sessionID)
	case "fs.edit":
		resp = h.srv.handleFsEdit(json.RawMessage("1"), raw, h.sessionID)
	case "fs.patch":
		resp = h.srv.handleFsPatch(json.RawMessage("1"), raw, h.sessionID)
	case "shell.exec":
		resp = h.srv.handleShellExec(context.Background(), json.RawMessage("1"), raw, h.sessionID)
	case "fs.read":
		resp = h.srv.handleFsRead(json.RawMessage("1"), raw, h.sessionID)
	default:
		h.t.Fatalf("unsupported method %s", method)
	}
	if resp == nil || resp.Error != nil {
		h.t.Fatalf("%s rpc failed: %+v", method, resp)
	}
	encoded, err := json.Marshal(resp.Result)
	if err != nil {
		h.t.Fatal(err)
	}
	var out map[string]any
	if err := json.Unmarshal(encoded, &out); err != nil {
		h.t.Fatal(err)
	}
	return out
}

func (h *hooksHarness) write(path, content string) map[string]any {
	return h.call("fs.write", map[string]any{"path": path, "content": content, "token": h.token("FsWrite", "write", path)})
}

func (h *hooksHarness) edit(path, oldString, newString string) map[string]any {
	return h.call("fs.edit", map[string]any{"path": path, "oldString": oldString, "newString": newString, "token": h.token("FsWrite", "edit", path)})
}

func (h *hooksHarness) patch(patch string) map[string]any {
	return h.call("fs.patch", map[string]any{"patch": patch, "token": h.token("FsWrite", "patch", workspace.SHA256Text(patch))})
}

func (h *hooksHarness) shell(command string, extra map[string]any) map[string]any {
	params := map[string]any{"command": command, "workdir": h.root, "timeoutMs": 15000, "token": h.token("ShellExec", "exec", command)}
	for k, v := range extra {
		params[k] = v
	}
	return h.call("shell.exec", params)
}

func (h *hooksHarness) readToken(op, resource string) *capability.Token {
	tok := h.token("FsRead", op, resource)
	tok.Write = false
	return tok
}

func hookResultError(res map[string]any) (string, string) {
	raw, _ := res["error"].(map[string]any)
	if raw == nil {
		return "", ""
	}
	code, _ := raw["code"].(string)
	message, _ := raw["message"].(string)
	return code, message
}

func hookResultOutput(res map[string]any) string {
	out, _ := res["hookOutput"].(string)
	return out
}

func readHookFile(t *testing.T, path string) string {
	t.Helper()
	data, err := os.ReadFile(path)
	if err != nil {
		t.Fatalf("read %s: %v", path, err)
	}
	return string(data)
}

func TestLoadHooksConfigIgnoresInvalidAndUnknownEntries(t *testing.T) {
	home := t.TempDir()
	t.Setenv("HOME", home)
	t.Setenv("RUYI_HOME", filepath.Join(home, ".ruyi"))
	if got := loadHooks(""); len(got) != 0 {
		t.Fatalf("missing hooks.json must load zero hooks, got %+v", got)
	}
	if err := os.MkdirAll(os.Getenv("RUYI_HOME"), 0o700); err != nil {
		t.Fatal(err)
	}
	hooksPath := filepath.Join(os.Getenv("RUYI_HOME"), "hooks.json")
	if err := os.WriteFile(hooksPath, []byte("not json"), 0o600); err != nil {
		t.Fatal(err)
	}
	if got := loadHooks(""); len(got) != 0 {
		t.Fatalf("invalid hooks.json must load zero hooks, got %+v", got)
	}
	cfg := `{"hooks":[{"event":"preTool","tools":["write","shell"],"command":"exit 1"},{"event":"bogus","command":"exit 2"},{"event":"postTool","command":""},{"event":"postTool","command":"printf ok"}]}`
	if err := os.WriteFile(hooksPath, []byte(cfg), 0o600); err != nil {
		t.Fatal(err)
	}
	got := loadHooks("")
	if len(got) != 2 {
		t.Fatalf("expected 2 valid hooks, got %+v", got)
	}
	if got[0].Event != "preTool" || len(got[0].Tools) != 2 || got[0].Tools[0] != "write" || got[0].Tools[1] != "shell" || got[0].Command != "exit 1" {
		t.Fatalf("unexpected first hook: %+v", got[0])
	}
	if got[1].Event != "postTool" || len(got[1].Tools) != 0 || got[1].Command != "printf ok" {
		t.Fatalf("unexpected second hook: %+v", got[1])
	}
}

func TestPreToolHookRunsWithPayloadEnvAndWorkspaceCwd(t *testing.T) {
	h := newHooksHarness(t)
	h.writeHooks(`{"hooks":[{"event":"preTool","tools":["write"],"command":"cat > hook-payload.json; printf '%s|%s' $RUYI_HOOK_EVENT $RUYI_HOOK_TOOL > hook-env.txt; pwd > hook-cwd.txt; printf ignored-output"}]}`)
	target := filepath.Join(h.root, "note.txt")
	res := h.write(target, "hello")
	if res["ok"] != true {
		t.Fatalf("write with passing preTool hook failed: %+v", res)
	}
	if _, has := res["hookOutput"]; has {
		t.Fatalf("preTool stdout must be ignored, got %+v", res)
	}
	if got := readHookFile(t, target); got != "hello" {
		t.Fatalf("written content mismatch: %q", got)
	}
	pathJSON, _ := json.Marshal(target)
	wantPayload := fmt.Sprintf(`{"event":"preTool","tool":"write","sessionId":"ses_hooks","path":%s}`, pathJSON)
	if got := readHookFile(t, filepath.Join(h.root, "hook-payload.json")); got != wantPayload {
		t.Fatalf("stdin payload mismatch: got %s want %s", got, wantPayload)
	}
	if got := readHookFile(t, filepath.Join(h.root, "hook-env.txt")); got != "preTool|write" {
		t.Fatalf("env marker mismatch: %q", got)
	}
	if got := strings.TrimSpace(readHookFile(t, filepath.Join(h.root, "hook-cwd.txt"))); got != h.root {
		t.Fatalf("hook cwd mismatch: got %q want %q", got, h.root)
	}
}

func TestPreToolBlockPreventsSideEffectsAcrossTools(t *testing.T) {
	h := newHooksHarness(t)
	h.writeHooks(`{"hooks":[]}`)
	editTarget := filepath.Join(h.root, "edit.txt")
	if res := h.write(editTarget, "original\n"); res["ok"] != true {
		t.Fatalf("setup write failed: %+v", res)
	}
	h.writeHooks(`{"hooks":[{"event":"preTool","command":"printf 'blocked-by-hook' >&2; exit 7"}]}`)

	writeTarget := filepath.Join(h.root, "blocked-write.txt")
	res := h.write(writeTarget, "new")
	if res["ok"] != false {
		t.Fatalf("blocked write must fail: %+v", res)
	}
	code, msg := hookResultError(res)
	if code != "HOOK_BLOCKED" || !strings.Contains(msg, "preTool hook blocked write:") || !strings.Contains(msg, "blocked-by-hook") {
		t.Fatalf("unexpected write block error: code=%q msg=%q", code, msg)
	}
	if _, err := os.Stat(writeTarget); !os.IsNotExist(err) {
		t.Fatalf("blocked write created file: err=%v", err)
	}

	res = h.edit(editTarget, "original", "changed")
	if res["ok"] != false {
		t.Fatalf("blocked edit must fail: %+v", res)
	}
	code, msg = hookResultError(res)
	if code != "HOOK_BLOCKED" || !strings.Contains(msg, "preTool hook blocked edit:") || !strings.Contains(msg, "blocked-by-hook") {
		t.Fatalf("unexpected edit block error: code=%q msg=%q", code, msg)
	}
	if got := readHookFile(t, editTarget); got != "original\n" {
		t.Fatalf("blocked edit changed file: %q", got)
	}

	patch := "--- a/blocked-patch.txt\n+++ b/blocked-patch.txt\n@@ -0,0 +1 @@\n+patched\n"
	res = h.patch(patch)
	if res["ok"] != false {
		t.Fatalf("blocked patch must fail: %+v", res)
	}
	code, msg = hookResultError(res)
	if code != "HOOK_BLOCKED" || !strings.Contains(msg, "preTool hook blocked patch:") || !strings.Contains(msg, "blocked-by-hook") {
		t.Fatalf("unexpected patch block error: code=%q msg=%q", code, msg)
	}
	if _, err := os.Stat(filepath.Join(h.root, "blocked-patch.txt")); !os.IsNotExist(err) {
		t.Fatalf("blocked patch created file: err=%v", err)
	}

	shellTarget := filepath.Join(h.root, "shell-side-effect.txt")
	res = h.shell("touch "+shellTarget, nil)
	if res["ok"] != false {
		t.Fatalf("blocked shell must fail: %+v", res)
	}
	code, msg = hookResultError(res)
	if code != "HOOK_BLOCKED" || !strings.Contains(msg, "preTool hook blocked shell:") || !strings.Contains(msg, "blocked-by-hook") {
		t.Fatalf("unexpected shell block error: code=%q msg=%q", code, msg)
	}
	if _, err := os.Stat(shellTarget); !os.IsNotExist(err) {
		t.Fatalf("blocked shell ran command: err=%v", err)
	}
}

func TestPostToolHookOutputReturnedForWriteEditPatchAndShell(t *testing.T) {
	h := newHooksHarness(t)
	h.writeHooks(`{"hooks":[{"event":"postTool","tools":["write"],"command":"cat > post-payload.json"},{"event":"postTool","tools":["shell"],"command":"cat > shell-post-payload.json"},{"event":"postTool","command":"printf 'post-%s' $RUYI_HOOK_TOOL"}]}`)
	writeTarget := filepath.Join(h.root, "file.txt")
	res := h.write(writeTarget, "hello")
	if res["ok"] != true || hookResultOutput(res) != "post-write" {
		t.Fatalf("postTool write output mismatch: %+v", res)
	}
	if got := readHookFile(t, writeTarget); got != "hello" {
		t.Fatalf("write content mismatch: %q", got)
	}
	pathJSON, _ := json.Marshal(writeTarget)
	wantPayload := fmt.Sprintf(`{"event":"postTool","tool":"write","sessionId":"ses_hooks","path":%s,"ok":true}`, pathJSON)
	if got := readHookFile(t, filepath.Join(h.root, "post-payload.json")); got != wantPayload {
		t.Fatalf("postTool payload mismatch: got %s want %s", got, wantPayload)
	}

	res = h.edit(writeTarget, "hello", "world")
	if res["ok"] != true || hookResultOutput(res) != "post-edit" {
		t.Fatalf("postTool edit output mismatch: %+v", res)
	}
	if got := readHookFile(t, writeTarget); got != "world" {
		t.Fatalf("edit content mismatch: %q", got)
	}

	patch := "--- a/patched.txt\n+++ b/patched.txt\n@@ -0,0 +1 @@\n+patched\n"
	res = h.patch(patch)
	if res["ok"] != true || hookResultOutput(res) != "post-patch" {
		t.Fatalf("postTool patch output mismatch: %+v", res)
	}
	if got := readHookFile(t, filepath.Join(h.root, "patched.txt")); got != "patched\n" {
		t.Fatalf("patched content mismatch: %q", got)
	}

	res = h.shell("printf cmd-out", nil)
	if res["ok"] != true || res["stdout"] != "cmd-out" || hookResultOutput(res) != "post-shell" {
		t.Fatalf("postTool shell output mismatch: %+v", res)
	}
	wantShellPayload := `{"event":"postTool","tool":"shell","sessionId":"ses_hooks","command":"printf cmd-out","ok":true}`
	if got := readHookFile(t, filepath.Join(h.root, "shell-post-payload.json")); got != wantShellPayload {
		t.Fatalf("shell payload mismatch: got %s want %s", got, wantShellPayload)
	}

	res = h.shell("printf bg-out", map[string]any{"background": true})
	if res["ok"] != true || hookResultOutput(res) != "post-shell" {
		t.Fatalf("background shell postTool output mismatch: %+v", res)
	}
	if jobID, _ := res["jobId"].(string); jobID == "" {
		t.Fatalf("background shell missing jobId: %+v", res)
	}
	deadline := time.Now().Add(3 * time.Second)
	for time.Now().Before(deadline) && h.srv.jobs.ActiveCount(h.sessionID) > 0 {
		time.Sleep(10 * time.Millisecond)
	}
}

func TestHookToolsFilterAndDefaultAllTools(t *testing.T) {
	h := newHooksHarness(t)
	h.writeHooks(`{"hooks":[{"event":"postTool","tools":["edit"],"command":"printf edit-only"},{"event":"preTool","tools":["edit"],"command":"exit 9"}]}`)
	target := filepath.Join(h.root, "filter.txt")
	res := h.write(target, "one")
	if res["ok"] != true || hookResultOutput(res) != "" {
		t.Fatalf("write must ignore edit-only hooks: %+v", res)
	}
	res = h.edit(target, "one", "two")
	if res["ok"] != false {
		t.Fatalf("edit-only preTool hook must block edit: %+v", res)
	}
	if code, _ := hookResultError(res); code != "HOOK_BLOCKED" {
		t.Fatalf("expected HOOK_BLOCKED for filtered edit, got %q", code)
	}
	if got := readHookFile(t, target); got != "one" {
		t.Fatalf("filtered edit changed file: %q", got)
	}

	h.writeHooks(`{"hooks":[{"event":"postTool","command":"printf all-%s $RUYI_HOOK_TOOL"}]}`)
	res = h.edit(target, "one", "two")
	if res["ok"] != true || hookResultOutput(res) != "all-edit" {
		t.Fatalf("omitted tools must apply to edit: %+v", res)
	}
	res = h.write(target, "three")
	if res["ok"] != true || hookResultOutput(res) != "all-write" {
		t.Fatalf("omitted tools must apply to write: %+v", res)
	}
}

func TestInvalidHooksConfigIgnoredSafely(t *testing.T) {
	h := newHooksHarness(t)
	h.writeHooks(`not-json`)
	target := filepath.Join(h.root, "bad.txt")
	res := h.write(target, "first")
	if res["ok"] != true || hookResultOutput(res) != "" {
		t.Fatalf("invalid hooks.json must not affect write: %+v", res)
	}
	h.writeHooks(`{"hooks":[{"event":"bogus","command":"exit 9"},{"event":"preTool","command":"   "}]}`)
	res = h.edit(target, "first", "second")
	if res["ok"] != true || hookResultOutput(res) != "" {
		t.Fatalf("unknown events/empty commands must be ignored: %+v", res)
	}
	if err := os.Remove(filepath.Join(h.ruyiHome, "hooks.json")); err != nil {
		t.Fatal(err)
	}
	res = h.write(target, "third")
	if res["ok"] != true || hookResultOutput(res) != "" {
		t.Fatalf("removed hooks.json must not affect write: %+v", res)
	}
}

func TestPostToolNonZeroExitDoesNotFailTool(t *testing.T) {
	h := newHooksHarness(t)
	h.writeHooks(`{"hooks":[{"event":"postTool","tools":["write"],"command":"printf 'formatter ok'"},{"event":"postTool","tools":["write"],"command":"printf 'lint warning'; exit 6"}]}`)
	target := filepath.Join(h.root, "postfail.txt")
	res := h.write(target, "kept")
	if res["ok"] != true {
		t.Fatalf("postTool non-zero must not fail write: %+v", res)
	}
	if got := readHookFile(t, target); got != "kept" {
		t.Fatalf("write content mismatch: %q", got)
	}
	if out := hookResultOutput(res); out != "formatter ok\nlint warning\n[hook exit 6]" {
		t.Fatalf("unexpected postTool hookOutput: %q", out)
	}
}

func TestHookRunsSandboxedWithWorkspaceCwdAndEphemeralHome(t *testing.T) {
	h := newHooksHarness(t)
	h.writeHooks(`{"hooks":[{"event":"preTool","tools":["write"],"command":"printf '%s' $HOME > hook-home.txt; printf '%s' $RUYI_HOOK_EVENT:$RUYI_HOOK_TOOL > hook-env.txt; pwd > hook-cwd.txt"}]}`)
	res := h.write(filepath.Join(h.root, "sandbox.txt"), "ok")
	if res["ok"] != true {
		t.Fatalf("sandboxed hook write failed: %+v", res)
	}
	hookHome := strings.TrimSpace(readHookFile(t, filepath.Join(h.root, "hook-home.txt")))
	if hookHome == "" || hookHome == h.home {
		t.Fatalf("hook HOME must be an ephemeral sandbox home, got %q (real %q)", hookHome, h.home)
	}
	if got := readHookFile(t, filepath.Join(h.root, "hook-env.txt")); got != "preTool:write" {
		t.Fatalf("hook env marker mismatch: %q", got)
	}
	if got := strings.TrimSpace(readHookFile(t, filepath.Join(h.root, "hook-cwd.txt"))); got != h.root {
		t.Fatalf("hook cwd mismatch: got %q want %q", got, h.root)
	}
	if _, err := os.Stat(hookHome); !os.IsNotExist(err) {
		t.Fatalf("ephemeral hook home %s should be removed after hook, stat err=%v", hookHome, err)
	}

	outsidePath := filepath.Join(t.TempDir(), "escape.txt")
	h.writeHooks(fmt.Sprintf(`{"hooks":[{"event":"preTool","tools":["write"],"command":"printf escape > %s"}]}`, outsidePath))
	res = h.write(filepath.Join(h.root, "sandbox2.txt"), "no")
	if res["ok"] != false {
		t.Fatalf("hook writing outside workspace must not allow tool: %+v", res)
	}
	if code, _ := hookResultError(res); code != "HOOK_BLOCKED" && code != "HOOK_FAILED" {
		t.Fatalf("expected HOOK_BLOCKED or HOOK_FAILED for outside write, got %q", code)
	}
	if _, err := os.Stat(outsidePath); !os.IsNotExist(err) {
		t.Fatalf("hook escaped workspace sandbox: %s exists (err=%v)", outsidePath, err)
	}
}

func TestHookTimeoutBlocksPreToolAndDoesNotFailPostTool(t *testing.T) {
	h := newHooksHarness(t)
	h.srv.hookTimeout = 200 * time.Millisecond
	h.writeHooks(`{"hooks":[{"event":"preTool","tools":["write"],"command":"sleep 5; printf late"}]}`)
	target := filepath.Join(h.root, "timeout-pre.txt")
	start := time.Now()
	res := h.write(target, "should not exist")
	if elapsed := time.Since(start); elapsed > 3*time.Second {
		t.Fatalf("preTool timeout took too long: %v", elapsed)
	}
	if res["ok"] != false {
		t.Fatalf("timed-out preTool must block: %+v", res)
	}
	code, msg := hookResultError(res)
	if code != "HOOK_FAILED" || !strings.Contains(msg, "preTool hook failed write:") || !strings.Contains(msg, "timed out") {
		t.Fatalf("unexpected timeout error: code=%q msg=%q", code, msg)
	}
	if _, err := os.Stat(target); !os.IsNotExist(err) {
		t.Fatalf("timed-out preTool created file: err=%v", err)
	}

	h.writeHooks(`{"hooks":[{"event":"postTool","tools":["write"],"command":"sleep 5; printf late"}]}`)
	target2 := filepath.Join(h.root, "timeout-post.txt")
	start = time.Now()
	res = h.write(target2, "written")
	if elapsed := time.Since(start); elapsed > 3*time.Second {
		t.Fatalf("postTool timeout took too long: %v", elapsed)
	}
	if res["ok"] != true {
		t.Fatalf("timed-out postTool must not fail write: %+v", res)
	}
	if got := readHookFile(t, target2); got != "written" {
		t.Fatalf("write content mismatch: %q", got)
	}
	if out := hookResultOutput(res); !strings.Contains(out, "[hook failed:") || !strings.Contains(out, "timed out") {
		t.Fatalf("unexpected postTool timeout hookOutput: %q", out)
	}
}

func TestHookOutputCappedAtLimit(t *testing.T) {
	h := newHooksHarness(t)
	h.writeHooks(`{"hooks":[{"event":"postTool","tools":["write"],"command":"i=0; while [ $i -lt 4000 ]; do printf 0123456789abcdef; i=$((i + 1)); done"}]}`)
	res := h.write(filepath.Join(h.root, "cap.txt"), "x")
	if res["ok"] != true {
		t.Fatalf("write with large hook output failed: %+v", res)
	}
	out := hookResultOutput(res)
	if len(out) > hookMaxOutput {
		t.Fatalf("hookOutput len %d exceeds cap %d", len(out), hookMaxOutput)
	}
	if !strings.Contains(out, "[hook output truncated]") {
		t.Fatalf("expected truncation marker in hookOutput tail: %q", out[len(out)-40:])
	}
}

func TestHooksDoNotRunForMemoryOp(t *testing.T) {
	h := newHooksHarness(t)
	h.writeHooks(`{"hooks":[{"event":"preTool","command":"exit 9"},{"event":"postTool","command":"printf should-not-run"}]}`)
	res := h.call("fs.write", map[string]any{
		"op": "memory", "action": "add", "content": "hook-free fact",
		"token": h.token("FsWrite", "memory", "memory:project"),
	})
	if res["ok"] != true {
		t.Fatalf("memory op must not be hooked: %+v", res)
	}
	if hookResultOutput(res) != "" {
		t.Fatalf("memory op must not return hookOutput: %+v", res)
	}
	if _, err := os.Stat(MemoryPath(h.root)); err != nil {
		t.Fatalf("memory file missing: %v", err)
	}
}

func writeExtensionManifest(t *testing.T, dir, filename, raw string) {
	t.Helper()
	if err := os.MkdirAll(dir, 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, filename+".json"), []byte(raw), 0o600); err != nil {
		t.Fatal(err)
	}
}

func TestExtensionHookManifestsRunPreAndPostTool(t *testing.T) {
	h := newHooksHarness(t)
	userExtDir := filepath.Join(h.ruyiHome, "extensions")
	writeExtensionManifest(t, userExtDir, "block-write", `{"id":"block-write","name":"Block Write","kind":"hook","enabled":true,"event":"preTool","tools":["write"],"command":"printf 'blocked-by-ext' >&2; exit 3"}`)
	target := filepath.Join(h.root, "ext-blocked.txt")
	res := h.write(target, "nope")
	if res["ok"] != false {
		t.Fatalf("extension preTool hook must block write: %+v", res)
	}
	code, msg := hookResultError(res)
	if code != "HOOK_BLOCKED" || !strings.Contains(msg, "blocked-by-ext") {
		t.Fatalf("unexpected extension hook block error: code=%q msg=%q", code, msg)
	}
	if _, err := os.Stat(target); !os.IsNotExist(err) {
		t.Fatalf("blocked write created file: err=%v", err)
	}

	// Disabling the user extension lets the write through; a workspace
	// extension postTool hook then contributes hookOutput.
	writeExtensionManifest(t, userExtDir, "block-write", `{"id":"block-write","name":"Block Write","kind":"hook","enabled":false,"event":"preTool","tools":["write"],"command":"exit 3"}`)
	workspaceExtDir := filepath.Join(h.root, ".ruyi", "extensions")
	writeExtensionManifest(t, workspaceExtDir, "post-note", `{"id":"post-note","name":"Post Note","kind":"hook","enabled":true,"event":"postTool","tools":["write"],"command":"printf 'ext-post-%s' $RUYI_HOOK_TOOL"}`)
	res = h.write(target, "allowed")
	if res["ok"] != true || hookResultOutput(res) != "ext-post-write" {
		t.Fatalf("workspace extension postTool hookOutput mismatch: %+v", res)
	}
	if got := readHookFile(t, target); got != "allowed" {
		t.Fatalf("write content mismatch: %q", got)
	}

	// Workspace extension preTool hook blocks edit through HOOK_BLOCKED.
	writeExtensionManifest(t, workspaceExtDir, "block-edit", `{"id":"block-edit","name":"Block Edit","kind":"hook","enabled":true,"event":"preTool","tools":["edit"],"command":"printf 'no-edit' >&2; exit 5"}`)
	res = h.edit(target, "allowed", "changed")
	if res["ok"] != false {
		t.Fatalf("workspace extension preTool hook must block edit: %+v", res)
	}
	code, msg = hookResultError(res)
	if code != "HOOK_BLOCKED" || !strings.Contains(msg, "no-edit") {
		t.Fatalf("unexpected workspace extension block error: code=%q msg=%q", code, msg)
	}
	if got := readHookFile(t, target); got != "allowed" {
		t.Fatalf("blocked edit changed file: %q", got)
	}
}

func TestExtensionHooksSkipDisabledInvalidAndOtherKinds(t *testing.T) {
	h := newHooksHarness(t)
	userExtDir := filepath.Join(h.ruyiHome, "extensions")
	writeExtensionManifest(t, userExtDir, "disabled-hook", `{"id":"disabled-hook","name":"Off","kind":"hook","enabled":false,"event":"preTool","command":"exit 9"}`)
	writeExtensionManifest(t, userExtDir, "tool-kind", `{"id":"tool-kind","name":"Tool","kind":"tool","enabled":true,"event":"preTool","command":"exit 9"}`)
	writeExtensionManifest(t, userExtDir, "agent-kind", `{"id":"agent-kind","name":"Agent","kind":"agent","enabled":true,"event":"preTool","command":"exit 9"}`)
	writeExtensionManifest(t, userExtDir, "unknown-kind", `{"id":"unknown-kind","name":"Weird","kind":"mystery","enabled":true,"event":"preTool","command":"exit 9"}`)
	writeExtensionManifest(t, userExtDir, "invalid-hook", `{"id":"invalid-hook","name":"Bad","kind":"hook","enabled":true,"command":"exit 9"}`)
	writeExtensionManifest(t, userExtDir, "skill-kind", `{"id":"skill-kind","name":"Skill","kind":"skill","enabled":true,"skillPath":"demo"}`)
	workspaceExtDir := filepath.Join(h.root, ".ruyi", "extensions")
	writeExtensionManifest(t, workspaceExtDir, "disabled-ws", `{"id":"disabled-ws","name":"Off","kind":"hook","enabled":false,"event":"postTool","command":"printf should-not-run"}`)
	if got := loadHooks(h.root); len(got) != 0 {
		t.Fatalf("non-hook/disabled/invalid extensions must not load hooks, got %+v", got)
	}
	target := filepath.Join(h.root, "skip.txt")
	res := h.write(target, "ok")
	if res["ok"] != true || hookResultOutput(res) != "" {
		t.Fatalf("skipped extensions must not affect write: %+v", res)
	}
}

func TestExtensionHooksMergeOrderIsDeterministic(t *testing.T) {
	h := newHooksHarness(t)
	h.writeHooks(`{"hooks":[{"event":"postTool","tools":["write"],"command":"printf 1"}]}`)
	userExtDir := filepath.Join(h.ruyiHome, "extensions")
	writeExtensionManifest(t, userExtDir, "b", `{"id":"b","name":"B","kind":"hook","enabled":true,"event":"postTool","tools":["write"],"command":"printf 2"}`)
	writeExtensionManifest(t, userExtDir, "a", `{"id":"a","name":"A","kind":"hook","enabled":true,"event":"postTool","tools":["write"],"command":"printf 3"}`)
	workspaceExtDir := filepath.Join(h.root, ".ruyi", "extensions")
	writeExtensionManifest(t, workspaceExtDir, "z", `{"id":"z","name":"Z","kind":"hook","enabled":true,"event":"postTool","tools":["write"],"command":"printf 4"}`)
	res := h.write(filepath.Join(h.root, "order.txt"), "ordered")
	if res["ok"] != true || hookResultOutput(res) != "1\n3\n2\n4" {
		t.Fatalf("hook merge order = %q, want hooks.json -> user id -> workspace id", hookResultOutput(res))
	}
}

func TestHookPriorityOrdersExecutionBeforeLoadOrder(t *testing.T) {
	h := newHooksHarness(t)
	h.writeHooks(`{"hooks":[{"event":"postTool","tools":["write"],"command":"printf low"},{"event":"postTool","tools":["write"],"command":"printf high","priority":10},{"event":"postTool","tools":["write"],"command":"printf mid","priority":5}]}`)
	res := h.write(filepath.Join(h.root, "priority.txt"), "ok")
	if res["ok"] != true || hookResultOutput(res) != "high\nmid\nlow" {
		t.Fatalf("priority order = %q, want high -> mid -> low", hookResultOutput(res))
	}
}

func TestPatchHookPayloadIncludesAllTargetPaths(t *testing.T) {
	h := newHooksHarness(t)
	h.writeHooks(`{"hooks":[{"event":"preTool","tools":["patch"],"command":"cat > patch-payload.json"}]}`)
	patch := "--- a/first.txt\n+++ b/first.txt\n@@ -0,0 +1 @@\n+one\n--- a/second.txt\n+++ b/second.txt\n@@ -0,0 +1 @@\n+two\n"
	res := h.patch(patch)
	if res["ok"] != true {
		t.Fatalf("patch failed: %+v", res)
	}
	raw := readHookFile(t, filepath.Join(h.root, "patch-payload.json"))
	var payload hookPayload
	if err := json.Unmarshal([]byte(raw), &payload); err != nil {
		t.Fatalf("decode patch payload: %v (%s)", err, raw)
	}
	first := filepath.Join(h.root, "first.txt")
	second := filepath.Join(h.root, "second.txt")
	if payload.Tool != "patch" || payload.Path != first || len(payload.Paths) != 2 || payload.Paths[0] != first || payload.Paths[1] != second {
		t.Fatalf("patch payload = %+v, want path=first paths=[first second]", payload)
	}
}

func TestReadOnlyToolHooksBlockAndAnnotateModelCallsOnly(t *testing.T) {
	h := newHooksHarness(t)
	target := filepath.Join(h.root, "read-me.txt")
	if res := h.write(target, "hello"); res["ok"] != true {
		t.Fatalf("seed write failed: %+v", res)
	}
	writeEhabiSkill(t, h.root, filepath.Join(".agents", "skills", "demo"),
		"---\nname: demo\ndescription: Demo skill\n---\n\nDemo body\n")

	h.writeHooks(`{"hooks":[{"event":"preTool","tools":["read"],"command":"printf 'read-blocked' >&2; exit 5"}]}`)
	blocked := h.call("fs.read", map[string]any{"path": target, "callId": "c_read_blocked", "token": h.readToken("read", target)})
	if blocked["ok"] != false {
		t.Fatalf("blocked read must fail: %+v", blocked)
	}
	code, msg := hookResultError(blocked)
	if code != "HOOK_BLOCKED" || !strings.Contains(msg, "read-blocked") {
		t.Fatalf("blocked read error = %q %q", code, msg)
	}

	h.writeHooks(`{"hooks":[
		{"event":"postTool","tools":["read"],"command":"printf 'read-note'"},
		{"event":"postTool","tools":["list_dir"],"command":"cat > listdir-payload.json"},
		{"event":"postTool","tools":["list_dir"],"command":"printf 'search-note'"},
		{"event":"postTool","tools":["skill"],"command":"printf 'skill-note'"}
	]}`)
	modelRead := h.call("fs.read", map[string]any{"path": target, "callId": "c_model_read", "token": h.readToken("read", target)})
	if modelRead["ok"] != true || hookResultOutput(modelRead) != "read-note" {
		t.Fatalf("model read hook output mismatch: %+v", modelRead)
	}
	internalRead := h.call("fs.read", map[string]any{"path": target, "token": h.readToken("read", target)})
	if internalRead["ok"] != true || hookResultOutput(internalRead) != "" {
		t.Fatalf("internal read (no callId) must not run hooks: %+v", internalRead)
	}

	listed := h.call("fs.read", map[string]any{"op": "list_dir", "path": h.root, "callId": "c_listdir", "token": h.readToken("read", h.root)})
	if listed["ok"] != true || hookResultOutput(listed) != "search-note" {
		t.Fatalf("list_dir hook output mismatch: %+v", listed)
	}
	raw := readHookFile(t, filepath.Join(h.root, "listdir-payload.json"))
	var payload hookPayload
	if err := json.Unmarshal([]byte(raw), &payload); err != nil {
		t.Fatalf("decode list_dir payload: %v (%s)", err, raw)
	}
	if payload.Event != "postTool" || payload.Tool != "list_dir" || payload.Path != h.root || payload.SessionID != h.sessionID {
		t.Fatalf("list_dir payload = %+v", payload)
	}

	skillRes := h.call("fs.read", map[string]any{"op": "skill", "name": "demo", "callId": "c_skill", "token": h.readToken("skill", "skill:demo")})
	if skillRes["ok"] != true || hookResultOutput(skillRes) != "skill-note" {
		t.Fatalf("skill hook output mismatch: %+v", skillRes)
	}
}

func TestUserPromptSubmitHookPayloadContextAndBlock(t *testing.T) {
	h := newHooksHarness(t)
	h.writeHooks(`{"hooks":[{"event":"userPromptSubmit","command":"cat > prompt-payload.json; printf 'ctx-one'"}]}`)
	outcome := RunUserPromptSubmitHooks([]string{h.root}, h.sessionID, "ship it", 0)
	if outcome.Blocked || outcome.Code != "" || outcome.Context != "ctx-one" {
		t.Fatalf("userPromptSubmit outcome = %+v, want context ctx-one", outcome)
	}
	raw := readHookFile(t, filepath.Join(h.root, "prompt-payload.json"))
	var payload hookPayload
	if err := json.Unmarshal([]byte(raw), &payload); err != nil {
		t.Fatalf("decode prompt payload: %v (%s)", err, raw)
	}
	if payload.Event != "userPromptSubmit" || payload.Prompt != "ship it" || payload.SessionID != h.sessionID || payload.Tool != "" {
		t.Fatalf("prompt payload = %+v", payload)
	}

	h.writeHooks(`{"hooks":[{"event":"userPromptSubmit","command":"printf 'nope' >&2; exit 3"}]}`)
	outcome = RunUserPromptSubmitHooks([]string{h.root}, h.sessionID, "blocked prompt", 0)
	if !outcome.Blocked || outcome.Code != "HOOK_BLOCKED" || !strings.Contains(outcome.Message, "nope") {
		t.Fatalf("blocked userPromptSubmit outcome = %+v", outcome)
	}
}

func TestStopHookBlocksCompletionAndBoundsContinuations(t *testing.T) {
	h := newHooksHarness(t)
	h.writeHooks(`{"hooks":[{"event":"stop","command":"cat >> stop-payloads.jsonl; printf '\n' >> stop-payloads.jsonl; printf 'continue-check'; exit 1"}]}`)
	appendTurnEnd := func() {
		raw, _ := json.Marshal(map[string]any{
			"events": []map[string]any{{
				"type": "turn/end",
				"data": map[string]any{"turn": 2, "reason": "completed"},
			}},
		})
		resp := h.srv.handleLogAppend(json.RawMessage("1"), raw, h.sessionID)
		if resp == nil || resp.Error != nil {
			t.Fatalf("handleLogAppend turn/end failed: %+v", resp)
		}
	}
	appendTurnEnd()
	h.srv.noteClaimedInput("stop-hook")
	appendTurnEnd()
	appendTurnEnd()
	appendTurnEnd()

	inputs, err := h.store.ListInputs(h.sessionID, "admitted")
	if err != nil || len(inputs) != maxStopHookContinuations {
		t.Fatalf("stop continuation inputs = %+v err=%v, want %d", inputs, err, maxStopHookContinuations)
	}
	var content map[string]any
	if err := json.Unmarshal(inputs[0].Content, &content); err != nil {
		t.Fatal(err)
	}
	var source map[string]any
	if err := json.Unmarshal(inputs[0].Source, &source); err != nil {
		t.Fatal(err)
	}
	if content["text"] != "continue-check" || source["kind"] != "stop-hook" || inputs[0].Kind != "system" || inputs[0].Delivery != "queue" {
		t.Fatalf("stop continuation input = %+v content=%+v source=%+v", inputs[0], content, source)
	}
	lines := strings.Split(strings.TrimSpace(readHookFile(t, filepath.Join(h.root, "stop-payloads.jsonl"))), "\n")
	if len(lines) != maxStopHookContinuations+1 {
		t.Fatalf("stop hook invocations = %d, want %d: %q", len(lines), maxStopHookContinuations+1, lines)
	}
	var first, last hookPayload
	if err := json.Unmarshal([]byte(lines[0]), &first); err != nil {
		t.Fatalf("decode first stop payload: %v (%s)", err, lines[0])
	}
	if err := json.Unmarshal([]byte(lines[len(lines)-1]), &last); err != nil {
		t.Fatalf("decode last stop payload: %v (%s)", err, lines[len(lines)-1])
	}
	if first.Event != "stop" || first.Turn != 2 || first.StopHookActive == nil || *first.StopHookActive {
		t.Fatalf("first stop payload = %+v", first)
	}
	if last.StopHookActive == nil || !*last.StopHookActive {
		t.Fatalf("last stop payload must report stopHookActive=true: %+v", last)
	}
}
