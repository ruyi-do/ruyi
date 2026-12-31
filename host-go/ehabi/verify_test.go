package ehabi

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"ruyi.local/host/capability"
)

type verifyHarness struct {
	t          *testing.T
	srv        *Server
	ctx        context.Context
	root       string
	sessionID  string
	digest     string
	initResult map[string]any
}

func newVerifyHarness(t *testing.T, mode, verifyCommand string, fixtures *FixtureStore, sessionID string) *verifyHarness {
	t.Helper()
	ws := t.TempDir()
	root, err := filepath.EvalSymlinks(ws)
	if err != nil {
		t.Fatal(err)
	}
	srv := NewServer(Options{WorkspaceRoots: []string{root}, Mode: mode, Fixtures: fixtures, VerifyCommand: verifyCommand})
	ctx := context.Background()
	initRaw, err := json.Marshal(map[string]any{
		"jsonrpc": "2.0", "id": 1, "method": "ehabi.initialize",
		"params": map[string]any{"protocolVersion": "1", "sessionId": sessionID},
	})
	if err != nil {
		t.Fatal(err)
	}
	resp := srv.Handle(ctx, initRaw)
	if resp == nil || resp.Error != nil {
		t.Fatalf("initialize failed: %+v", resp)
	}
	result, ok := resp.Result.(map[string]any)
	if !ok {
		t.Fatalf("unexpected initialize result: %+v", resp.Result)
	}
	digest, _ := result["policyDigest"].(string)
	if digest == "" {
		t.Fatalf("initialize returned empty digest: %+v", result)
	}
	return &verifyHarness{t: t, srv: srv, ctx: ctx, root: root, sessionID: sessionID, digest: digest, initResult: result}
}

func (h *verifyHarness) token(capID string, mutate func(*capability.Token)) *capability.Token {
	now := time.Now().UnixMilli()
	tok := &capability.Token{
		CapID: capID, SessionID: h.sessionID, Turn: 1, Step: 1,
		EffectKind: "ShellExec", Ops: []string{"verify"}, Resources: []string{"verify"},
		Write: false, Preset: "build", PolicyDigest: h.digest, IssuedAt: now, ExpiresAt: now + 60000,
	}
	if mutate != nil {
		mutate(tok)
	}
	return tok
}

func verifyRawRequest(t *testing.T, id int, callID string, tok *capability.Token) []byte {
	t.Helper()
	params := map[string]any{"op": "verify", "callId": callID}
	if tok != nil {
		params["token"] = tok
	}
	raw, err := json.Marshal(map[string]any{"jsonrpc": "2.0", "id": id, "method": "shell.exec", "params": params})
	if err != nil {
		t.Fatal(err)
	}
	return raw
}

func verifyCall(t *testing.T, srv *Server, ctx context.Context, raw []byte) map[string]any {
	t.Helper()
	resp := srv.Handle(ctx, raw)
	if resp == nil || resp.Error != nil {
		t.Fatalf("unexpected rpc error: %+v", resp)
	}
	res, ok := resp.Result.(map[string]any)
	if !ok {
		t.Fatalf("unexpected result: %+v", resp.Result)
	}
	return res
}

func verifyOut(t *testing.T, res map[string]any) string {
	t.Helper()
	out, _ := res["output"].(string)
	return out
}

func TestEhabiShellVerifySuccessRunsInWorkspaceRootSandbox(t *testing.T) {
	h := newVerifyHarness(t, ModeReal, `printf 'cwd=%s\n' "$PWD"; test -d "$HOME" && printf 'home=%s\n' "$HOME"; echo verify-err >&2`, NewFixtureStore(), "ses_verify_ok")
	if h.initResult["verifyEnabled"] != true {
		t.Fatalf("initialize result verifyEnabled = %v, want true", h.initResult["verifyEnabled"])
	}
	raw := verifyRawRequest(t, 2, "call_verify", h.token("cap_verify_ok", nil))
	res := verifyCall(t, h.srv, h.ctx, raw)
	if res["ok"] != true || jobNum(t, res["exitCode"]) != 0 || res["timedOut"] != false {
		t.Fatalf("unexpected verify success result: %+v", res)
	}
	out := verifyOut(t, res)
	if !strings.Contains(out, "cwd="+h.root+"\n") {
		t.Fatalf("verify command did not run in workspace root %q: %q", h.root, out)
	}
	if !strings.Contains(out, "verify-err") {
		t.Fatalf("combined output missing stderr: %q", out)
	}
	homeLine := ""
	for _, line := range strings.Split(out, "\n") {
		if strings.HasPrefix(line, "home=") {
			homeLine = strings.TrimPrefix(line, "home=")
		}
	}
	if homeLine == "" {
		t.Fatalf("verify output missing ephemeral HOME: %q", out)
	}
	if homeLine == os.Getenv("HOME") {
		t.Fatalf("verify ran with real HOME %q instead of ephemeral shellHome", homeLine)
	}
	if res["truncated"] != false {
		t.Fatalf("unexpected truncated flag: %+v", res)
	}
	if _, hasErr := res["error"]; hasErr {
		t.Fatalf("successful verify must not carry error: %+v", res)
	}
}

func TestEhabiShellVerifyFailureReportsExitCodeAndOutput(t *testing.T) {
	h := newVerifyHarness(t, ModeReal, "echo failing-out; echo failing-err >&2; exit 7", NewFixtureStore(), "ses_verify_fail")
	res := verifyCall(t, h.srv, h.ctx, verifyRawRequest(t, 2, "call_verify", h.token("cap_verify_fail", nil)))
	if res["ok"] != true || jobNum(t, res["exitCode"]) != 7 || res["timedOut"] != false {
		t.Fatalf("unexpected verify failure result: %+v", res)
	}
	out := verifyOut(t, res)
	if !strings.Contains(out, "failing-out") || !strings.Contains(out, "failing-err") {
		t.Fatalf("combined output missing failing streams: %q", out)
	}
}

func TestEhabiShellVerifyDisabledWhenNotConfigured(t *testing.T) {
	h := newVerifyHarness(t, ModeReal, "   ", NewFixtureStore(), "ses_verify_disabled")
	if h.initResult["verifyEnabled"] != false {
		t.Fatalf("initialize result verifyEnabled = %v, want false", h.initResult["verifyEnabled"])
	}
	res := verifyCall(t, h.srv, h.ctx, verifyRawRequest(t, 2, "call_verify", h.token("cap_verify_disabled", nil)))
	if res["ok"] != false || errCodeOf(res) != "VERIFY_DISABLED" {
		t.Fatalf("expected VERIFY_DISABLED, got %+v", res)
	}
}

func errCodeOf(res map[string]any) string {
	switch errObj := res["error"].(type) {
	case map[string]string:
		return errObj["code"]
	case map[string]any:
		code, _ := errObj["code"].(string)
		return code
	}
	return ""
}

func TestEhabiShellVerifyResolverHotReloads(t *testing.T) {
	ws := t.TempDir()
	root, err := filepath.EvalSymlinks(ws)
	if err != nil {
		t.Fatal(err)
	}
	var mu sync.Mutex
	command := "echo first-pass"
	srv := NewServer(Options{
		WorkspaceRoots: []string{root},
		Mode:           ModeReal,
		Fixtures:       NewFixtureStore(),
		VerifyCommandResolver: func() string {
			mu.Lock()
			defer mu.Unlock()
			return command
		},
	})
	ctx := context.Background()
	initRaw, _ := json.Marshal(map[string]any{
		"jsonrpc": "2.0", "id": 1, "method": "ehabi.initialize",
		"params": map[string]any{"protocolVersion": "1", "sessionId": "ses_verify_hot"},
	})
	initResp := srv.Handle(ctx, initRaw)
	if initResp == nil || initResp.Error != nil {
		t.Fatalf("initialize failed: %+v", initResp)
	}
	initResult := initResp.Result.(map[string]any)
	if initResult["verifyEnabled"] != true {
		t.Fatalf("initialize verifyEnabled = %v, want true", initResult["verifyEnabled"])
	}
	digest, _ := initResult["policyDigest"].(string)
	h := &verifyHarness{t: t, srv: srv, ctx: ctx, root: root, sessionID: "ses_verify_hot", digest: digest}

	policyEnabled := func() any {
		resp := srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":9,"method":"policy.get","params":{}}`))
		if resp == nil || resp.Error != nil {
			t.Fatalf("policy.get failed: %+v", resp)
		}
		return resp.Result.(map[string]any)["verifyEnabled"]
	}
	if got := policyEnabled(); got != true {
		t.Fatalf("policy.get verifyEnabled = %v, want true", got)
	}
	res := verifyCall(t, srv, ctx, verifyRawRequest(t, 2, "call_hot_1", h.token("cap_hot_1", nil)))
	if res["ok"] != true || !strings.Contains(verifyOut(t, res), "first-pass") {
		t.Fatalf("first verify result = %+v", res)
	}

	mu.Lock()
	command = ""
	mu.Unlock()
	if got := policyEnabled(); got != false {
		t.Fatalf("policy.get verifyEnabled after clear = %v, want false", got)
	}
	res = verifyCall(t, srv, ctx, verifyRawRequest(t, 3, "call_hot_2", h.token("cap_hot_2", nil)))
	if res["ok"] != false || errCodeOf(res) != "VERIFY_DISABLED" {
		t.Fatalf("expected VERIFY_DISABLED after clearing config, got %+v", res)
	}

	mu.Lock()
	command = "echo second-pass"
	mu.Unlock()
	if got := policyEnabled(); got != true {
		t.Fatalf("policy.get verifyEnabled after re-enable = %v, want true", got)
	}
	res = verifyCall(t, srv, ctx, verifyRawRequest(t, 4, "call_hot_3", h.token("cap_hot_3", nil)))
	if res["ok"] != true || !strings.Contains(verifyOut(t, res), "second-pass") {
		t.Fatalf("second verify result = %+v", res)
	}
}

func TestEhabiShellVerifyRequiresVerifyCapability(t *testing.T) {
	h := newVerifyHarness(t, ModeReal, "touch denied-marker", NewFixtureStore(), "ses_verify_sec")
	marker := filepath.Join(h.root, "denied-marker")
	cases := []struct {
		name string
		raw  []byte
	}{
		{"missing token", verifyRawRequest(t, 2, "c1", nil)},
		{"wrong op", verifyRawRequest(t, 3, "c2", h.token("cap_sec_op", func(tok *capability.Token) { tok.Ops = []string{"exec"} }))},
		{"wrong resource", verifyRawRequest(t, 4, "c3", h.token("cap_sec_res", func(tok *capability.Token) { tok.Resources = []string{"echo hi"} }))},
		{"wrong effect kind", verifyRawRequest(t, 5, "c4", h.token("cap_sec_kind", func(tok *capability.Token) { tok.EffectKind = "FsRead" }))},
		{"wrong digest", verifyRawRequest(t, 6, "c5", h.token("cap_sec_digest", func(tok *capability.Token) { tok.PolicyDigest = "other" }))},
		{"wrong session", verifyRawRequest(t, 7, "c6", h.token("cap_sec_session", func(tok *capability.Token) { tok.SessionID = "ses_other" }))},
	}
	for _, tc := range cases {
		res := verifyCall(t, h.srv, h.ctx, tc.raw)
		if res["ok"] != false || errCodeOf(res) != "CAPABILITY_DENIED" {
			t.Fatalf("%s: expected CAPABILITY_DENIED, got %+v", tc.name, res)
		}
		if _, err := os.Stat(marker); err == nil {
			t.Fatalf("%s: denied verify command still executed", tc.name)
		}
	}

	reuseTok := h.token("cap_sec_reuse", nil)
	raw := verifyRawRequest(t, 8, "c7", reuseTok)
	if res := verifyCall(t, h.srv, h.ctx, raw); res["ok"] != true {
		t.Fatalf("first use of verify token should succeed: %+v", res)
	}
	_ = os.Remove(marker)
	reused := verifyCall(t, h.srv, h.ctx, raw)
	if reused["ok"] != false || errCodeOf(reused) != "CAPABILITY_DENIED" {
		t.Fatalf("replayed verify token must be denied: %+v", reused)
	}
	if _, err := os.Stat(marker); err == nil {
		t.Fatal("replayed verify token still executed the command")
	}
}

func TestEhabiShellVerifyTimeoutIsReported(t *testing.T) {
	h := newVerifyHarness(t, ModeReal, "echo verify-start; sleep 5; echo verify-end", NewFixtureStore(), "ses_verify_timeout")
	h.srv.verifyTimeout = 250 * time.Millisecond
	start := time.Now()
	res := verifyCall(t, h.srv, h.ctx, verifyRawRequest(t, 2, "call_verify", h.token("cap_verify_timeout", nil)))
	if elapsed := time.Since(start); elapsed > 4*time.Second {
		t.Fatalf("verify timeout took too long: %v", elapsed)
	}
	if res["ok"] != false || res["timedOut"] != true || errCodeOf(res) != "VERIFY_TIMEOUT" {
		t.Fatalf("expected VERIFY_TIMEOUT with timedOut=true, got %+v", res)
	}
	out := verifyOut(t, res)
	if !strings.Contains(out, "verify-start") || strings.Contains(out, "verify-end") {
		t.Fatalf("unexpected timeout output: %q", out)
	}
}

func TestEhabiShellVerifyOutputIsCapped(t *testing.T) {
	h := newVerifyHarness(t, ModeReal, "i=0; while [ $i -lt 8000 ]; do printf '0123456789'; i=$((i+1)); done", NewFixtureStore(), "ses_verify_cap")
	res := verifyCall(t, h.srv, h.ctx, verifyRawRequest(t, 2, "call_verify", h.token("cap_verify_cap", nil)))
	if res["ok"] != true || jobNum(t, res["exitCode"]) != 0 || res["truncated"] != true {
		t.Fatalf("expected truncated success, got %+v", res)
	}
	if got := len(verifyOut(t, res)); got != verifyDefaultMaxOutput {
		t.Fatalf("capped output length = %d, want %d", got, verifyDefaultMaxOutput)
	}
}

func TestEhabiShellVerifyDryRunAndReplay(t *testing.T) {
	fixtures := NewFixtureStore()
	dry := newVerifyHarness(t, ModeDryRun, "touch dry-run-marker", fixtures, "ses_verify_dry")
	raw := verifyRawRequest(t, 2, "call_verify", dry.token("cap_verify_dry", nil))
	res := verifyCall(t, dry.srv, dry.ctx, raw)
	if res["ok"] != true || res["simulated"] != true || jobNum(t, res["exitCode"]) != 0 || res["timedOut"] != false {
		t.Fatalf("unexpected dry-run verify result: %+v", res)
	}
	if _, err := os.Stat(filepath.Join(dry.root, "dry-run-marker")); err == nil {
		t.Fatal("dry-run verify executed the configured command")
	}

	rep := newVerifyHarness(t, ModeReplay, "this command would fail if replayed", fixtures, "ses_verify_dry")
	replayed := verifyCall(t, rep.srv, rep.ctx, raw)
	if replayed["ok"] != true || replayed["simulated"] != true || jobNum(t, replayed["exitCode"]) != 0 {
		t.Fatalf("replayed verify mismatch: %+v", replayed)
	}
	missingRaw := verifyRawRequest(t, 3, "call_missing", rep.token("cap_verify_missing", nil))
	missing := verifyCall(t, rep.srv, rep.ctx, missingRaw)
	if missing["ok"] != false || errCodeOf(missing) != "REPLAY_MISMATCH" {
		t.Fatalf("expected REPLAY_MISMATCH for unrecorded verify, got %+v", missing)
	}
}
