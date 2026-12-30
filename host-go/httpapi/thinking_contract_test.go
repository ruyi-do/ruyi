package httpapi

import (
	"bytes"
	"context"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"ruyi.local/host/ehabi"
	"ruyi.local/host/eventstore"
	"ruyi.local/host/provider"
)

// TestServerThinkingModeContract pins GAP-02: POST /sessions/{id}/mode accepts the
// canonical thinking enum (including "on"), rejects invalid values, echoes the
// folded thinking policy, and policy.get exposes the same value to the kernel.
func TestServerThinkingModeContract(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore.Open failed: %v", err)
	}
	defer store.Close()
	reg := provider.NewRegistry(provider.RegistryOptions{Env: map[string]string{}, AuthFilePath: "/nonexistent/auth.json"})
	srv := New(Options{Store: store, Providers: reg, DefaultRoots: []string{"/tmp"}})
	w := httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions", strings.NewReader(`{"sessionId":"ses_think_mode"}`)))
	if w.Code != http.StatusCreated {
		t.Fatalf("seed session failed: %d %s", w.Code, w.Body.String())
	}
	for _, level := range []string{"off", "on", "low", "medium", "high", "max", "auto"} {
		w = httptest.NewRecorder()
		srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions/ses_think_mode/mode", bytes.NewBufferString(`{"thinking":"`+level+`"}`)))
		if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), `"thinking":"`+level+`"`) {
			t.Fatalf("thinking level %q rejected: %d %s", level, w.Code, w.Body.String())
		}
		if got := ehabi.PolicyThinking(store, "ses_think_mode"); got != level {
			t.Fatalf("PolicyThinking after %q = %q", level, got)
		}
	}
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions/ses_think_mode/mode", strings.NewReader(`{"thinking":"turbo"}`)))
	if w.Code != http.StatusBadRequest || !strings.Contains(w.Body.String(), "INVALID_THINKING") {
		t.Fatalf("expected INVALID_THINKING for bad level, got %d %s", w.Code, w.Body.String())
	}
	// The kernel reads the same folded thinking value through policy.get.
	eSrv := ehabi.NewServer(ehabi.Options{Store: store, Providers: reg, WorkspaceRoots: []string{"/tmp"}})
	eSrv.Handle(context.Background(), []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_think_mode"}}`))
	resp := eSrv.Handle(context.Background(), []byte(`{"jsonrpc":"2.0","id":2,"method":"policy.get","params":{}}`))
	m := resp.Result.(map[string]any)
	if m["thinking"] != "auto" {
		t.Fatalf("expected policy.get thinking=auto, got %+v", m)
	}
}
