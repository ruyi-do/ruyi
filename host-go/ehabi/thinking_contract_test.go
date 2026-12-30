package ehabi

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"

	"ruyi.local/host/eventstore"
	"ruyi.local/host/provider"
)

// newThinkingTestServer wires a real in-memory store + a local mock provider that
// records the last request body so tests can assert what the wire carried.
func newThinkingTestServer(t *testing.T, sess string) (*Server, *eventstore.Store, *map[string]any) {
	t.Helper()
	var mu sync.Mutex
	captured := map[string]any{}
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var body map[string]any
		_ = json.NewDecoder(r.Body).Decode(&body)
		mu.Lock()
		captured = body
		mu.Unlock()
		w.Header().Set("Content-Type", "text/event-stream")
		fmt.Fprintf(w, "data: {\"choices\":[{\"delta\":{\"content\":\"ok\"}}]}\n\n")
		fmt.Fprintf(w, "data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}]}\n\n")
		fmt.Fprintf(w, "data: [DONE]\n\n")
	}))
	t.Cleanup(ts.Close)
	cfgPath := filepath.Join(t.TempDir(), "ruyi.json")
	cfgJSON, _ := json.Marshal(map[string]any{
		"providers": map[string]any{
			"local": map[string]any{
				"name":           "Local Mock",
				"baseUrl":        ts.URL,
				"authOptional":   true,
				"thinkingFormat": "deepseek-object",
				"models":         map[string]any{"mock-1": map[string]any{"name": "Mock 1"}},
			},
		},
	})
	if err := os.WriteFile(cfgPath, cfgJSON, 0o600); err != nil {
		t.Fatalf("write config failed: %v", err)
	}
	reg := provider.NewRegistry(provider.RegistryOptions{AuthFilePath: "/nonexistent/auth.json", ConfigPaths: []string{cfgPath}})
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore open: %v", err)
	}
	t.Cleanup(func() { store.Close() })
	if _, err := store.OpenSession(sess, []string{t.TempDir()}, "real"); err != nil {
		t.Fatalf("OpenSession: %v", err)
	}
	srv := NewServer(Options{Store: store, Providers: reg, WorkspaceRoots: []string{t.TempDir()}})
	srv.Handle(context.Background(), []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"`+sess+`"}}`))
	return srv, store, &captured
}

// TestPolicyGetExposesThinking pins the kernel-facing contract read by the kernel
// at the turn boundary: policy.get returns the folded thinking level.
func TestPolicyGetExposesThinking(t *testing.T) {
	srv, store, _ := newThinkingTestServer(t, "ses_think_get")
	if _, err := store.Append("ses_think_get", []eventstore.EventInput{{Type: "policy/set", Data: map[string]string{"key": "thinking", "value": "high"}}}); err != nil {
		t.Fatalf("append policy/set: %v", err)
	}
	resp := srv.Handle(context.Background(), []byte(`{"jsonrpc":"2.0","id":2,"method":"policy.get","params":{}}`))
	if resp.Error != nil {
		t.Fatalf("policy.get error: %+v", resp.Error)
	}
	m := resp.Result.(map[string]any)
	if m["thinking"] != "high" {
		t.Fatalf("policy.get thinking = %v, want high", m["thinking"])
	}
}

// TestLlmCallThinkingIsNotSilentlyRewritten: the kernel declares thinkingMode=high
// and the provider body must carry thinking enabled. The host must not silently
// override the kernel-declared mode (e.g. back to the folded policy), and an
// invalid level is a hard explicit error rather than a silent drop.
func TestLlmCallThinkingIsNotSilentlyRewritten(t *testing.T) {
	srv, store, captured := newThinkingTestServer(t, "ses_think_llm")
	if _, err := store.Append("ses_think_llm", []eventstore.EventInput{{Type: "policy/set", Data: map[string]string{"key": "thinking", "value": "high"}}}); err != nil {
		t.Fatalf("append policy/set: %v", err)
	}
	// Matching declaration -> request goes through with thinking enabled.
	req := []byte(`{"jsonrpc":"2.0","id":2,"method":"llm.call","params":{"effectId":"eff_t1","request":{"config":{"model":"local/mock-1","thinkingMode":"high"},"messages":[{"role":"user","content":"hi"}]}}}`)
	resp := srv.Handle(context.Background(), req)
	if resp.Error != nil {
		t.Fatalf("matching llm.call error: %+v", resp.Error)
	}
	if r := resp.Result.(map[string]any); r["finishReason"] != "stop" {
		t.Fatalf("matching llm.call finishReason=%v", r["finishReason"])
	}
	if thinkObj, ok := (*captured)["thinking"].(map[string]any); !ok || thinkObj["type"] != "enabled" {
		t.Fatalf("expected thinking enabled on wire, got %#v", (*captured)["thinking"])
	}

	// The kernel declaration is authoritative: a mode that differs from the
	// folded policy must NOT be silently rewritten to the policy value.
	declaredOff := []byte(`{"jsonrpc":"2.0","id":3,"method":"llm.call","params":{"effectId":"eff_t2","request":{"config":{"model":"local/mock-1","thinkingMode":"off"},"messages":[{"role":"user","content":"hi"}]}}}`)
	oresp := srv.Handle(context.Background(), declaredOff)
	if oresp.Error != nil {
		t.Fatalf("declared-off llm.call error: %+v", oresp.Error)
	}
	if thinkObj, ok := (*captured)["thinking"].(map[string]any); !ok || thinkObj["type"] != "disabled" {
		t.Fatalf("kernel-declared off must win over folded policy high, got %#v", (*captured)["thinking"])
	}

	// Invalid level -> explicit error, no silent drop.
	bad := []byte(`{"jsonrpc":"2.0","id":4,"method":"llm.call","params":{"effectId":"eff_t3","request":{"config":{"model":"local/mock-1","thinkingMode":"turbo"},"messages":[{"role":"user","content":"hi"}]}}}`)
	bresp := srv.Handle(context.Background(), bad)
	if bresp.Error == nil || !strings.Contains(bresp.Error.Message, "thinkingMode") {
		t.Fatalf("expected explicit invalid thinkingMode error, got %+v", bresp)
	}
}