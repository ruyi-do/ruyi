package ehabi

import (
	"context"
	"encoding/json"
	"fmt"
	"net"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
	"time"

	"ruyi.local/host/blob"
	"ruyi.local/host/capability"
)

func initWebFetchTestSessionResult(t *testing.T, srv *Server, sessionID string) map[string]any {
	t.Helper()
	raw, _ := json.Marshal(map[string]any{
		"jsonrpc": "2.0", "id": 1, "method": "ehabi.initialize",
		"params": map[string]any{"protocolVersion": "1", "sessionId": sessionID},
	})
	resp := srv.Handle(context.Background(), raw)
	m, ok := resp.Result.(map[string]any)
	if !ok {
		t.Fatalf("initialize failed: %+v", resp)
	}
	if digest, _ := m["policyDigest"].(string); digest == "" {
		t.Fatalf("initialize returned empty digest: %+v", m)
	}
	return m
}

func initWebFetchTestSession(t *testing.T, srv *Server, sessionID string) string {
	t.Helper()
	m := initWebFetchTestSessionResult(t, srv, sessionID)
	return m["policyDigest"].(string)
}

func newWebFetchTestServer(t *testing.T, handler http.Handler, mode string, enabled bool, fixtures *FixtureStore, blobs *blob.Store) (*Server, string, *int) {
	t.Helper()
	httpSrv := httptest.NewServer(handler)
	t.Cleanup(httpSrv.Close)
	parsed, err := url.Parse(httpSrv.URL)
	if err != nil {
		t.Fatalf("parse httptest url: %v", err)
	}
	srv := NewServer(Options{
		WorkspaceRoots:  []string{t.TempDir()},
		Mode:            mode,
		Fixtures:        fixtures,
		WebfetchEnabled: enabled,
		Blobs:           blobs,
	})
	srv.webFetchResolver = publicFetchResolver()
	srv.webFetchDial = func(ctx context.Context, network, _ string) (net.Conn, error) {
		return (&net.Dialer{Timeout: 2 * time.Second}).DialContext(ctx, network, parsed.Host)
	}
	return srv, "http://public.test:" + parsed.Port(), nil
}

func newNetFetchToken(sessionID, digest, capID, resource string) *capability.Token {
	now := time.Now().UnixMilli()
	return &capability.Token{
		CapID: capID, SessionID: sessionID, Turn: 1, Step: 1,
		EffectKind: "NetFetch", Ops: []string{"fetch"}, Resources: []string{resource},
		Write: true, Preset: "build", PolicyDigest: digest, IssuedAt: now, ExpiresAt: now + 60000,
	}
}

func buildWebFetchRequest(t *testing.T, id int, rawURL string, tok *capability.Token) []byte {
	t.Helper()
	rawTok, err := json.Marshal(tok)
	if err != nil {
		t.Fatalf("marshal token: %v", err)
	}
	raw, err := json.Marshal(map[string]any{
		"jsonrpc": "2.0", "id": id, "method": "fs.read",
		"params": map[string]any{"op": "webfetch", "url": rawURL, "callId": "call_web", "token": json.RawMessage(rawTok)},
	})
	if err != nil {
		t.Fatalf("marshal request: %v", err)
	}
	return raw
}

func resultMap(t *testing.T, srv *Server, raw []byte) map[string]any {
	t.Helper()
	resp := srv.Handle(context.Background(), raw)
	m, ok := resp.Result.(map[string]any)
	if !ok {
		t.Fatalf("unexpected response: %+v", resp)
	}
	return m
}

func TestWebFetchHandlerTokenAndEnableGate(t *testing.T) {
	handler := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/plain; charset=utf-8")
		_, _ = w.Write([]byte("hello web"))
	})
	sessionID := "ses_web_gate"

	disabled, base, _ := newWebFetchTestServer(t, handler, ModeReal, false, NewFixtureStore(), nil)
	disabledDigest := initWebFetchTestSession(t, disabled, sessionID)
	if m := resultMap(t, disabled, buildWebFetchRequest(t, 2, base+"/", newNetFetchToken(sessionID, disabledDigest, "cap_web_dis", base+"/"))); m["ok"] != false || m["error"].(map[string]string)["code"] != "WEBFETCH_DISABLED" {
		t.Fatalf("expected WEBFETCH_DISABLED, got %+v", m)
	}

	srv, base, _ := newWebFetchTestServer(t, handler, ModeReal, true, NewFixtureStore(), nil)
	initMap := initWebFetchTestSessionResult(t, srv, sessionID)
	digest := initMap["policyDigest"].(string)
	if initMap["webfetchEnabled"] != true {
		t.Fatalf("initialize did not advertise webfetchEnabled: %+v", initMap)
	}

	url := base + "/page"
	m := resultMap(t, srv, buildWebFetchRequest(t, 3, url, newNetFetchToken(sessionID, digest, "cap_web_ok", url)))
	if m["ok"] != true || m["content"] != "hello web" || m["status"] != 200 {
		t.Fatalf("unexpected webfetch result: %+v", m)
	}
	if m["url"] != url {
		t.Fatalf("final url = %v, want %s", m["url"], url)
	}

	// Reusing the same token is rejected.
	replayTok := newNetFetchToken(sessionID, digest, "cap_web_replay", url)
	replayReq := buildWebFetchRequest(t, 4, url, replayTok)
	if r := resultMap(t, srv, replayReq); r["ok"] != true {
		t.Fatalf("first call failed: %+v", r)
	}
	if r := resultMap(t, srv, replayReq); r["ok"] != false || r["error"].(map[string]string)["code"] != "CAPABILITY_DENIED" {
		t.Fatalf("expected CAPABILITY_DENIED on token replay, got %+v", r)
	}

	// FsRead token cannot authorize webfetch.
	fsTok := &capability.Token{
		CapID: "cap_fs_wrong", SessionID: sessionID, Turn: 1, Step: 1,
		EffectKind: "FsRead", Ops: []string{"read"}, Resources: []string{url},
		Write: false, Preset: "build", PolicyDigest: digest,
		IssuedAt: time.Now().UnixMilli(), ExpiresAt: time.Now().UnixMilli() + 60000,
	}
	if r := resultMap(t, srv, buildWebFetchRequest(t, 5, url, fsTok)); r["ok"] != false || r["error"].(map[string]string)["code"] != "CAPABILITY_DENIED" {
		t.Fatalf("expected CAPABILITY_DENIED with FsRead token, got %+v", r)
	}

	// Wrong resource token is rejected.
	if r := resultMap(t, srv, buildWebFetchRequest(t, 6, base+"/other", newNetFetchToken(sessionID, digest, "cap_web_wrongres", url))); r["ok"] != false || r["error"].(map[string]string)["code"] != "CAPABILITY_DENIED" {
		t.Fatalf("expected CAPABILITY_DENIED with mismatched resource, got %+v", r)
	}

	// Unknown fs.read op is rejected instead of falling through.
	raw := mustJSON(t, map[string]any{
		"jsonrpc": "2.0", "id": 7, "method": "fs.read",
		"params": map[string]any{"op": "unknown_op", "path": "/tmp/x"},
	})
	if r := resultMap(t, srv, raw); r["ok"] != false || r["error"].(map[string]string)["code"] != "INVALID_ARGS" {
		t.Fatalf("expected INVALID_ARGS for unknown op, got %+v", r)
	}
}

func mustJSON(t *testing.T, v any) []byte {
	t.Helper()
	raw, err := json.Marshal(v)
	if err != nil {
		t.Fatalf("marshal: %v", err)
	}
	return raw
}

func TestWebFetchHandlerDryRunAndReplay(t *testing.T) {
	hits := 0
	handler := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		hits++
		w.Header().Set("Content-Type", "text/plain; charset=utf-8")
		_, _ = w.Write([]byte("live body"))
	})
	sessionID := "ses_web_modes"
	fixtures := NewFixtureStore()
	dry, base, _ := newWebFetchTestServer(t, handler, ModeDryRun, true, fixtures, nil)
	digest := initWebFetchTestSession(t, dry, sessionID)
	url := base + "/dry"
	req := buildWebFetchRequest(t, 2, url, newNetFetchToken(sessionID, digest, "cap_web_dry", url))
	res := resultMap(t, dry, req)
	if res["ok"] != true || res["simulated"] != true || hits != 0 {
		t.Fatalf("dry-run should simulate with zero network, got %+v hits=%d", res, hits)
	}

	// DryRun still verifies the token.
	badReq := buildWebFetchRequest(t, 3, url, newNetFetchToken(sessionID, digest, "cap_web_dry_bad", base+"/other"))
	if r := resultMap(t, dry, badReq); r["ok"] != false || r["error"].(map[string]string)["code"] != "CAPABILITY_DENIED" {
		t.Fatalf("dry-run must verify token, got %+v", r)
	}

	rep, _, _ := newWebFetchTestServer(t, handler, ModeReplay, true, fixtures, nil)
	initWebFetchTestSession(t, rep, sessionID)
	replayed := resultMap(t, rep, req)
	if replayed["ok"] != true || replayed["simulated"] != true || hits != 0 {
		t.Fatalf("replay should use fixture, got %+v hits=%d", replayed, hits)
	}

	// Different request has no fixture.
	missing := resultMap(t, rep, buildWebFetchRequest(t, 4, url, newNetFetchToken(sessionID, digest, "cap_web_rep_miss", base+"/other")))
	if missing["ok"] != false || missing["error"].(map[string]string)["code"] != "REPLAY_MISMATCH" {
		t.Fatalf("expected REPLAY_MISMATCH, got %+v", missing)
	}
}

func TestWebFetchHandlerSpillsToBlobAndReadsRange(t *testing.T) {
	body := strings.Repeat("x", 60*1024)
	handler := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/plain; charset=utf-8")
		_, _ = w.Write([]byte(body))
	})
	blobs := blob.New(t.TempDir())
	sessionID := "ses_web_spill"
	srv, base, _ := newWebFetchTestServer(t, handler, ModeReal, true, NewFixtureStore(), blobs)
	digest := initWebFetchTestSession(t, srv, sessionID)
	url := base + "/big"
	m := resultMap(t, srv, buildWebFetchRequest(t, 2, url, newNetFetchToken(sessionID, digest, "cap_web_big", url)))
	if m["ok"] != true || m["spilled"] != true {
		t.Fatalf("expected spilled webfetch result, got %+v", m)
	}
	hash, _ := m["blobHash"].(string)
	if !blob.IsValidHash(hash) {
		t.Fatalf("invalid blob hash %q", hash)
	}
	if len(m["content"].(string)) > SpillMaxBytes+1024 {
		t.Fatalf("spilled preview too large: %d", len(m["content"].(string)))
	}

	// Read a range back via the existing blob:// path with an FsRead token.
	handle := BlobHandlePrefix + hash
	now := time.Now().UnixMilli()
	readTok := &capability.Token{
		CapID: "cap_web_blobread", SessionID: sessionID, Turn: 1, Step: 2,
		EffectKind: "FsRead", Ops: []string{"read"}, Resources: []string{handle},
		Write: false, Preset: "build", PolicyDigest: digest, IssuedAt: now, ExpiresAt: now + 60000,
	}
	rawTok, _ := json.Marshal(readTok)
	raw := mustJSON(t, map[string]any{
		"jsonrpc": "2.0", "id": 3, "method": "fs.read",
		"params": map[string]any{"path": handle, "offset": 0, "limit": 100, "token": json.RawMessage(rawTok)},
	})
	rm := resultMap(t, srv, raw)
	if rm["ok"] != true || len(rm["content"].(string)) != 100 || fmt.Sprint(rm["totalSize"]) != fmt.Sprint(len(body)) {
		t.Fatalf("unexpected blob read result: %+v", rm)
	}
}

func TestWebFetchSavedRuleValidation(t *testing.T) {
	valid := []string{
		"https://example.com/*",
		"http://example.com:8080/*",
		"https://[2001:4860:4860::8888]/*",
	}
	for _, resource := range valid {
		rule := SavedRule{Action: "webfetch", Resource: resource}
		if err := validateSavedRule(rule, "webfetch", &rule, nil); err != nil {
			t.Errorf("valid webfetch rule %q rejected: %v", resource, err)
		}
	}
	invalid := []string{
		"*", "**", "https://example.com/path/*", "https://example.com/*/*",
		"https://example.com:443/*", "http://localhost/*", "http://127.0.0.1/*",
		"ftp://example.com/*", "https://user:example@example.com/*", "https://example.com?x=1/*",
		"http://[::1]/*",
	}
	for _, resource := range invalid {
		rule := SavedRule{Action: "webfetch", Resource: resource}
		if err := validateSavedRule(rule, "webfetch", &rule, nil); err == nil {
			t.Errorf("invalid webfetch rule %q accepted", resource)
		}
	}
}

func TestWebFetchSavedRuleMustMatchSuggestion(t *testing.T) {
	suggested := SavedRule{Action: "webfetch", Resource: "https://example.com/*"}
	other := SavedRule{Action: "webfetch", Resource: "https://other.example/*"}
	if err := validateSavedRule(other, "webfetch", &suggested, nil); err == nil {
		t.Fatal("savedRule that differs from suggestedRule must be rejected")
	}
	if err := validateSavedRule(suggested, "webfetch", &suggested, nil); err != nil {
		t.Fatalf("matching suggestedRule rejected: %v", err)
	}
}
