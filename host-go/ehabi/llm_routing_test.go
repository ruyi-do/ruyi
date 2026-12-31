package ehabi

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"sync/atomic"
	"testing"
	"time"

	"ruyi.local/host/eventstore"
	"ruyi.local/host/provider"
)

func newRoutingTestServer(t *testing.T, primary, backup http.HandlerFunc, routing map[string]any) *Server {
	t.Helper()
	tsPrimary := httptest.NewServer(primary)
	t.Cleanup(tsPrimary.Close)
	tsBackup := httptest.NewServer(backup)
	t.Cleanup(tsBackup.Close)

	cfgPath := filepath.Join(t.TempDir(), "ruyi.json")
	cfgJSON, _ := json.Marshal(map[string]any{
		"routing": routing,
		"providers": map[string]any{
			"primary": map[string]any{
				"name":         "Primary",
				"baseUrl":      tsPrimary.URL,
				"authOptional": true,
				"models":       map[string]any{"m1": map[string]any{"name": "M1"}},
			},
			"backup": map[string]any{
				"name":         "Backup",
				"baseUrl":      tsBackup.URL,
				"authOptional": true,
				"models":       map[string]any{"m2": map[string]any{"name": "M2"}},
			},
		},
	})
	if err := os.WriteFile(cfgPath, cfgJSON, 0o600); err != nil {
		t.Fatalf("write config: %v", err)
	}
	reg := provider.NewRegistry(provider.RegistryOptions{
		Env:          map[string]string{},
		AuthFilePath: "/nonexistent/auth.json",
		ConfigPaths:  []string{cfgPath},
	})
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore open: %v", err)
	}
	t.Cleanup(func() { store.Close() })
	sess := "ses_routing"
	if _, err := store.OpenSession(sess, []string{t.TempDir()}, "real"); err != nil {
		t.Fatalf("OpenSession: %v", err)
	}
	srv := NewServer(Options{Store: store, Providers: reg, WorkspaceRoots: []string{t.TempDir()}})
	initResp := srv.Handle(context.Background(), []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"`+sess+`"}}`))
	if initResp == nil || initResp.Error != nil {
		t.Fatalf("initialize failed: %+v", initResp)
	}
	return srv
}

func routingCallReq(effectID, modelRef string) []byte {
	req, _ := json.Marshal(map[string]any{
		"jsonrpc": "2.0", "id": 2, "method": "llm.call",
		"params": map[string]any{
			"effectId": effectID,
			"request": map[string]any{
				"config":   map[string]string{"model": modelRef, "thinkingMode": "off"},
				"messages": []map[string]string{{"role": "user", "content": "hi"}},
			},
		},
	})
	return req
}

func TestHandleLlmCallRetriesWithBackoff(t *testing.T) {
	var calls atomic.Int32
	srv := newRoutingTestServer(t, func(w http.ResponseWriter, _ *http.Request) {
		n := calls.Add(1)
		if n == 1 {
			w.Header().Set("Retry-After", "0")
			w.WriteHeader(http.StatusTooManyRequests)
			_, _ = w.Write([]byte(`{"error":{"message":"rate limited"}}`))
			return
		}
		w.Header().Set("Content-Type", "text/event-stream")
		fmt.Fprint(w, "data: {\"choices\":[{\"delta\":{\"content\":\"recovered\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n")
	}, func(w http.ResponseWriter, _ *http.Request) {
		t.Errorf("backup should not be called when retry succeeds")
		w.WriteHeader(http.StatusInternalServerError)
	}, map[string]any{
		"maxRetries":       2,
		"initialBackoffMs": 10,
		"maxBackoffMs":     50,
		"fallbacks":        map[string][]string{"primary/m1": {"backup/m2"}},
	})

	resp := srv.Handle(context.Background(), routingCallReq("eff_retry", "primary/m1"))
	res := resp.Result.(map[string]any)
	if res["finishReason"] != "stop" {
		t.Fatalf("finishReason=%v, want stop (res=%+v)", res["finishReason"], res)
	}
	if calls.Load() != 2 {
		t.Fatalf("primary calls=%d, want 2", calls.Load())
	}
	if _, usedFallback := res["usedModel"]; usedFallback {
		t.Fatalf("unexpected fallback metadata: %+v", res)
	}
}

func TestHandleLlmCallFallsBackOn503AndOpensCircuit(t *testing.T) {
	var primaryCalls, backupCalls atomic.Int32
	srv := newRoutingTestServer(t, func(w http.ResponseWriter, _ *http.Request) {
		primaryCalls.Add(1)
		w.WriteHeader(http.StatusServiceUnavailable)
		_, _ = w.Write([]byte(`{"error":{"message":"overloaded"}}`))
	}, func(w http.ResponseWriter, _ *http.Request) {
		backupCalls.Add(1)
		w.Header().Set("Content-Type", "text/event-stream")
		fmt.Fprint(w, "data: {\"choices\":[{\"delta\":{\"content\":\"from backup\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n")
	}, map[string]any{
		"maxRetries":         0,
		"circuitThreshold":   1,
		"circuitCooldownSec": 60,
		"fallbacks":          map[string][]string{"primary/m1": {"backup/m2"}},
	})

	// First call hits primary (503), opens circuit, and falls back to backup/m2.
	resp1 := srv.Handle(context.Background(), routingCallReq("eff_fb_1", "primary/m1"))
	res1 := resp1.Result.(map[string]any)
	if res1["finishReason"] != "stop" || res1["usedModel"] != "backup/m2" || res1["fallbackFrom"] != "primary/m1" {
		t.Fatalf("unexpected fallback result: %+v", res1)
	}
	if primaryCalls.Load() != 1 || backupCalls.Load() != 1 {
		t.Fatalf("call counts after 1st = primary:%d backup:%d, want 1:1", primaryCalls.Load(), backupCalls.Load())
	}

	// Second call skips open primary and goes straight to backup.
	resp2 := srv.Handle(context.Background(), routingCallReq("eff_fb_2", "primary/m1"))
	res2 := resp2.Result.(map[string]any)
	if res2["finishReason"] != "stop" || res2["usedModel"] != "backup/m2" {
		t.Fatalf("unexpected second fallback result: %+v", res2)
	}
	if primaryCalls.Load() != 1 || backupCalls.Load() != 2 {
		t.Fatalf("call counts after 2nd = primary:%d backup:%d, want 1:2", primaryCalls.Load(), backupCalls.Load())
	}
}

func TestHandleLlmCallDoesNotFallbackOnInvalidRequest(t *testing.T) {
	var backupCalls atomic.Int32
	srv := newRoutingTestServer(t, func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(http.StatusBadRequest)
		_, _ = w.Write([]byte(`{"error":{"message":"invalid parameter"}}`))
	}, func(w http.ResponseWriter, _ *http.Request) {
		backupCalls.Add(1)
		w.WriteHeader(http.StatusOK)
	}, map[string]any{
		"maxRetries": 1,
		"fallbacks":  map[string][]string{"primary/m1": {"backup/m2"}},
	})

	resp := srv.Handle(context.Background(), routingCallReq("eff_nofb", "primary/m1"))
	assertLlmFailure(t, resp.Result.(map[string]any), "INVALID_REQUEST")
	if backupCalls.Load() != 0 {
		t.Fatalf("backup must not be called on INVALID_REQUEST, got %d", backupCalls.Load())
	}
}

func TestHandleLlmCallCancelDuringBackoff(t *testing.T) {
	srv := newRoutingTestServer(t, func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Retry-After", "5")
		w.WriteHeader(http.StatusTooManyRequests)
		_, _ = w.Write([]byte(`{"error":{"message":"rate limited"}}`))
	}, func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(http.StatusOK)
	}, map[string]any{
		"maxRetries":       2,
		"initialBackoffMs": 2000,
		"maxBackoffMs":     5000,
	})

	ctx, cancel := context.WithTimeout(context.Background(), 120*time.Millisecond)
	defer cancel()
	ctx2, cancel2 := context.WithCancel(ctx)
	go func() {
		time.Sleep(60 * time.Millisecond)
		cancel2()
	}()
	start := time.Now()
	resp := srv.Handle(ctx2, routingCallReq("eff_cancel_backoff", "primary/m1"))
	if time.Since(start) > time.Second {
		t.Fatalf("backoff cancel took too long: %s", time.Since(start))
	}
	res := resp.Result.(map[string]any)
	if res["finishReason"] != "aborted" {
		t.Fatalf("finishReason=%v, want aborted (res=%+v)", res["finishReason"], res)
	}
}
