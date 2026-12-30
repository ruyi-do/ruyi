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
	"testing"
	"time"

	"ruyi.local/host/eventstore"
	"ruyi.local/host/provider"
)

// newLlmFailureTestServer wires an in-memory store plus a local mock provider
// whose BaseURL points at the supplied httptest handler, matching how the
// kernel reaches providers through the registry in production.
func newLlmFailureTestServer(t *testing.T, handler http.HandlerFunc, authOptional bool) *Server {
	t.Helper()
	ts := httptest.NewServer(handler)
	t.Cleanup(ts.Close)
	cfgPath := filepath.Join(t.TempDir(), "ruyi.json")
	cfgJSON, _ := json.Marshal(map[string]any{
		"providers": map[string]any{
			"local": map[string]any{
				"name":           "Local Mock",
				"baseUrl":        ts.URL,
				"authOptional":   authOptional,
				"thinkingFormat": "deepseek-object",
				"models":         map[string]any{"mock-1": map[string]any{"name": "Mock 1"}},
			},
		},
	})
	if err := os.WriteFile(cfgPath, cfgJSON, 0o600); err != nil {
		t.Fatalf("write config failed: %v", err)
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
	sess := "ses_llm_failure"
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

func llmCallRequest(effectID string) []byte {
	req, _ := json.Marshal(map[string]any{
		"jsonrpc": "2.0", "id": 2, "method": "llm.call",
		"params": map[string]any{
			"effectId": effectID,
			"request": map[string]any{
				"config":   map[string]string{"model": "local/mock-1", "thinkingMode": "off"},
				"messages": []map[string]string{{"role": "user", "content": "hi"}},
			},
		},
	})
	return req
}

func callLlm(t *testing.T, srv *Server, ctx context.Context, effectID string) map[string]any {
	t.Helper()
	resp := srv.Handle(ctx, llmCallRequest(effectID))
	if resp == nil || resp.Error != nil {
		t.Fatalf("llm.call rpc error: %+v", resp)
	}
	res, ok := resp.Result.(map[string]any)
	if !ok {
		t.Fatalf("unexpected llm.call result type %T", resp.Result)
	}
	return res
}

func assertLlmFailure(t *testing.T, res map[string]any, wantCode string) {
	t.Helper()
	if res["finishReason"] != "error" {
		t.Fatalf("finishReason=%v, want error (result=%+v)", res["finishReason"], res)
	}
	failure, ok := res["failure"].(map[string]string)
	if !ok {
		t.Fatalf("failure has unexpected type %T: %+v", res["failure"], res["failure"])
	}
	if failure["code"] != wantCode {
		t.Fatalf("failure.code=%q, want %q (message=%q)", failure["code"], wantCode, failure["message"])
	}
	if failure["message"] == "" {
		t.Fatalf("failure.message is empty")
	}
}

func TestHandleLlmCallMapsProviderFailures(t *testing.T) {
	cases := []struct {
		name     string
		status   int
		body     string
		header   map[string]string
		wantCode string
	}{
		{"rate limited", 429, `{"error":{"message":"rate limit exceeded"}}`, map[string]string{"Retry-After": "12"}, "RATE_LIMITED"},
		{"server error", 500, `{"error":{"message":"internal server error"}}`, nil, "TRANSPORT"},
		{"gateway timeout", 504, `{"error":{"message":"gateway timeout"}}`, nil, "TIMEOUT"},
		{"request timeout", 408, `{"error":{"message":"request timeout"}}`, nil, "TIMEOUT"},
		{"context window", 400, `{"error":{"message":"This model's maximum context length is 8192 tokens"}}`, nil, "CONTEXT_WINDOW_EXCEEDED"},
		{"context window too long 422", 422, `{"error":{"message":"prompt is too long for this model"}}`, nil, "CONTEXT_WINDOW_EXCEEDED"},
		{"reasoning replay", 400, `{"error":{"message":"reasoning_content is required in assistant messages with tool_calls"}}`, nil, "REASONING_REPLAY_REJECTED"},
		{"reasoning missing", 422, `{"error":{"message":"missing reasoning_content for tool call history"}}`, nil, "REASONING_REPLAY_REJECTED"},
		{"invalid request", 400, `{"error":{"message":"invalid parameter: temperature"}}`, nil, "INVALID_REQUEST"},
		{"auth", 401, `{"error":{"message":"invalid api key"}}`, nil, "AUTH"},
		{"forbidden", 403, `{"error":{"message":"forbidden"}}`, nil, "AUTH"},
	}
	for _, tc := range cases {
		tc := tc
		t.Run(tc.name, func(t *testing.T) {
			srv := newLlmFailureTestServer(t, func(w http.ResponseWriter, _ *http.Request) {
				for k, v := range tc.header {
					w.Header().Set(k, v)
				}
				w.WriteHeader(tc.status)
				_, _ = w.Write([]byte(tc.body))
			}, true)
			res := callLlm(t, srv, context.Background(), "eff_"+strings.ReplaceAll(tc.name, " ", "_"))
			assertLlmFailure(t, res, tc.wantCode)
		})
	}
}

func TestHandleLlmCallMissingAPIKeyIsAuth(t *testing.T) {
	srv := newLlmFailureTestServer(t, func(w http.ResponseWriter, _ *http.Request) {
		t.Errorf("provider must not be called when the API key is missing")
		w.WriteHeader(http.StatusOK)
	}, false)
	res := callLlm(t, srv, context.Background(), "eff_nokey")
	assertLlmFailure(t, res, "AUTH")
}

func TestHandleLlmCallNormalizesEmptyCompletion(t *testing.T) {
	cases := []struct {
		name   string
		stream string
	}{
		{"finish stop no content", "data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n"},
		{"empty stream", "data: [DONE]\n\n"},
	}
	for _, tc := range cases {
		tc := tc
		t.Run(tc.name, func(t *testing.T) {
			srv := newLlmFailureTestServer(t, func(w http.ResponseWriter, _ *http.Request) {
				w.Header().Set("Content-Type", "text/event-stream")
				_, _ = w.Write([]byte(tc.stream))
			}, true)
			res := callLlm(t, srv, context.Background(), "eff_empty_"+strings.ReplaceAll(tc.name, " ", "_"))
			assertLlmFailure(t, res, "EMPTY_RESPONSE")
		})
	}
}

func TestHandleLlmCallPreservesLengthFinish(t *testing.T) {
	srv := newLlmFailureTestServer(t, func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "text/event-stream")
		fmt.Fprint(w, "data: {\"choices\":[{\"delta\":{\"content\":\"partial\"},\"finish_reason\":\"length\"}]}\n\ndata: [DONE]\n\n")
	}, true)
	res := callLlm(t, srv, context.Background(), "eff_length")
	if res["finishReason"] != "length" {
		t.Fatalf("finishReason=%v, want length (result=%+v)", res["finishReason"], res)
	}
	if blocks, _ := res["blocksJson"].(string); !strings.Contains(blocks, `"type":"text"`) || !strings.Contains(blocks, "partial") {
		t.Fatalf("unexpected blocksJson: %v", res["blocksJson"])
	}
}

func TestHandleLlmCallReasoningOnlyCompletionIsNotEmpty(t *testing.T) {
	srv := newLlmFailureTestServer(t, func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "text/event-stream")
		fmt.Fprint(w, "data: {\"choices\":[{\"delta\":{\"reasoning_content\":\"thinking\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n")
	}, true)
	res := callLlm(t, srv, context.Background(), "eff_reasoning_only")
	if res["finishReason"] != "stop" {
		t.Fatalf("finishReason=%v, want stop (result=%+v)", res["finishReason"], res)
	}
	if blocks, _ := res["blocksJson"].(string); !strings.Contains(blocks, `"type":"reasoning"`) {
		t.Fatalf("unexpected blocksJson: %v", res["blocksJson"])
	}
}

func TestHandleLlmCallMapsStreamErrorEvent(t *testing.T) {
	srv := newLlmFailureTestServer(t, func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "text/event-stream")
		fmt.Fprint(w, "data: {\"error\":{\"message\":\"maximum context length exceeded\",\"type\":\"invalid_request_error\"}}\n\n")
	}, true)
	res := callLlm(t, srv, context.Background(), "eff_stream_err")
	assertLlmFailure(t, res, "CONTEXT_WINDOW_EXCEEDED")
}

func TestHandleLlmCallUserCancelStaysAborted(t *testing.T) {
	started := make(chan struct{})
	srv := newLlmFailureTestServer(t, func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/event-stream")
		fmt.Fprint(w, "data: {\"choices\":[{\"delta\":{\"content\":\"hi\"}}]}\n\n")
		if f, ok := w.(http.Flusher); ok {
			f.Flush()
		}
		close(started)
		select {
		case <-r.Context().Done():
		case <-time.After(3 * time.Second):
		}
	}, true)
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	respCh := make(chan *rpcResponse, 1)
	go func() {
		respCh <- srv.Handle(ctx, llmCallRequest("eff_cancel"))
	}()
	select {
	case <-started:
	case <-time.After(2 * time.Second):
		t.Fatal("provider stream did not start")
	}
	cancel()
	select {
	case resp := <-respCh:
		if resp == nil || resp.Error != nil {
			t.Fatalf("llm.call rpc error: %+v", resp)
		}
		res := resp.Result.(map[string]any)
		if res["finishReason"] != "aborted" {
			t.Fatalf("finishReason=%v, want aborted (result=%+v)", res["finishReason"], res)
		}
		failure, _ := res["failure"].(map[string]string)
		if failure["code"] != "CANCELLED" {
			t.Fatalf("failure.code=%q, want CANCELLED", failure["code"])
		}
	case <-time.After(2 * time.Second):
		t.Fatal("llm.call did not abort after user cancel")
	}
}
