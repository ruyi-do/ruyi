package adapter

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"ruyi.local/host/provider"
)

func TestOpenAICompatibleAdapterThinkingAndStream(t *testing.T) {
	var gotBody map[string]any
	var gotAuth string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		gotAuth = r.Header.Get("Authorization")
		gotBody = map[string]any{}
		_ = json.NewDecoder(r.Body).Decode(&gotBody)
		w.Header().Set("Content-Type", "text/event-stream")
		_, _ = w.Write([]byte("data: {\"choices\":[{\"delta\":{\"reasoning_content\":\"think\",\"content\":\"hi\"}}]}\n\n"))
		_, _ = w.Write([]byte("data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}],\"usage\":{\"prompt_tokens\":10,\"completion_tokens\":2,\"prompt_cache_hit_tokens\":8}}\n\n"))
		_, _ = w.Write([]byte("data: [DONE]\n\n"))
	}))
	defer srv.Close()

	ds := &Client{ProviderName: "DeepSeek", BaseURL: srv.URL, APIKey: "sk-ds", ThinkingFormat: provider.ThinkingDeepSeekObject}
	var text, reasoning strings.Builder
	var cacheRead int
	var done bool
	err := ds.Stream(context.Background(), "deepseek-flash", []Message{{Role: "user", Content: "hi"}}, "on", func(ch StreamChunk) {
		text.WriteString(ch.Text)
		reasoning.WriteString(ch.Reasoning)
		if ch.CacheRead > 0 {
			cacheRead = ch.CacheRead
		}
		if ch.Done {
			done = true
		}
	})
	if err != nil {
		t.Fatalf("Stream failed: %v", err)
	}
	if gotAuth != "Bearer sk-ds" || text.String() != "hi" || reasoning.String() != "think" || cacheRead != 8 || !done {
		t.Fatalf("unexpected stream outcome: auth=%q text=%q reasoning=%q cache=%d done=%v", gotAuth, text.String(), reasoning.String(), cacheRead, done)
	}
	thinkObj, ok := gotBody["thinking"].(map[string]any)
	if !ok || thinkObj["type"] != "enabled" {
		t.Fatalf("expected thinking object enabled, got %#v", gotBody["thinking"])
	}

	// Non-DeepSeek provider must omit thinking object.
	oa := &Client{ProviderName: "Ollama", BaseURL: srv.URL, AuthOptional: true, ThinkingFormat: provider.ThinkingNone}
	_ = oa.Stream(context.Background(), "qwen3-coder", []Message{{Role: "user", Content: "hi"}}, "on", func(StreamChunk) {})
	if _, present := gotBody["thinking"]; present {
		t.Fatalf("non-deepseek provider must omit thinking, got %#v", gotBody)
	}
	if gotAuth != "" {
		t.Fatalf("authOptional provider must omit empty Authorization header, got %q", gotAuth)
	}
}

func TestOpenAICompatibleAdapterParsesCachedTokensAndIncludeUsage(t *testing.T) {
	var gotBody map[string]any
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		gotBody = map[string]any{}
		_ = json.NewDecoder(r.Body).Decode(&gotBody)
		w.Header().Set("Content-Type", "text/event-stream")
		_, _ = w.Write([]byte("data: {\"choices\":[{\"delta\":{\"content\":\"ok\"}}]}\n\n"))
		_, _ = w.Write([]byte("data: {\"choices\":[],\"usage\":{\"prompt_tokens\":1000,\"completion_tokens\":50,\"prompt_tokens_details\":{\"cached_tokens\":800}}}\n\n"))
		_, _ = w.Write([]byte("data: [DONE]\n\n"))
	}))
	defer srv.Close()

	oa := &Client{ProviderName: "Magpie", BaseURL: srv.URL, AuthOptional: true, ThinkingFormat: provider.ThinkingNone}
	var promptTok, outTok, cacheRead int
	err := oa.Stream(context.Background(), "demo-model", []Message{{Role: "user", Content: "hi"}}, "auto", func(ch StreamChunk) {
		if ch.PromptTokens > 0 {
			promptTok = ch.PromptTokens
		}
		if ch.OutputTokens > 0 {
			outTok = ch.OutputTokens
		}
		if ch.CacheRead > 0 {
			cacheRead = ch.CacheRead
		}
	})
	if err != nil {
		t.Fatalf("stream failed: %v", err)
	}
	so, ok := gotBody["stream_options"].(map[string]any)
	if !ok || so["include_usage"] != true {
		t.Fatalf("expected stream_options.include_usage=true, got %#v", gotBody["stream_options"])
	}
	if promptTok != 1000 || outTok != 50 || cacheRead != 800 {
		t.Fatalf("expected usage 1000/50/800, got %d/%d/%d", promptTok, outTok, cacheRead)
	}
}

func TestOpenAICompatibleAdapterAssemblesStreamingToolCalls(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "text/event-stream")
		_, _ = w.Write([]byte("data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"call_1\",\"function\":{\"name\":\"read\",\"arguments\":\"{\\\"path\\\":\"}}]}}]}\n\n"))
		_, _ = w.Write([]byte("data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"\\\"a.txt\\\"}\"}}]},\"finish_reason\":\"tool_calls\"}]}\n\n"))
		_, _ = w.Write([]byte("data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":1,\"id\":\"call_2\",\"function\":{\"name\":\"shell\",\"arguments\":\"{\\\"command\\\":\\\"ls\\\"}\"}}]}}]}\n\n"))
		_, _ = w.Write([]byte("data: [DONE]\n\n"))
	}))
	defer srv.Close()

	c := &Client{ProviderName: "DeepSeek", BaseURL: srv.URL, APIKey: "sk-tc", ThinkingFormat: provider.ThinkingDeepSeekObject}
	var assembled []AssembledToolCall
	var finish string
	err := c.Stream(context.Background(), "deepseek-flash", []Message{{Role: "user", Content: "go"}}, "off", func(ch StreamChunk) {
		if ch.FinishReason != "" {
			finish = ch.FinishReason
		}
		if ch.Done {
			assembled = ch.ToolCalls
		}
	})
	if err != nil {
		t.Fatalf("Stream failed: %v", err)
	}
	if finish != "tool_calls" || len(assembled) != 2 {
		t.Fatalf("expected 2 tool_calls, got finish=%q calls=%+v", finish, assembled)
	}
	if assembled[0].ID != "call_1" || assembled[0].Name != "read" || assembled[0].ArgumentsRaw != `{"path":"a.txt"}` {
		t.Fatalf("unexpected call 0: %+v", assembled[0])
	}
	if assembled[1].ID != "call_2" || assembled[1].Name != "shell" || assembled[1].ArgumentsRaw != `{"command":"ls"}` {
		t.Fatalf("unexpected call 1: %+v", assembled[1])
	}
}

func TestOpenAICompatibleAdapterEmitsToolCallsOnCleanEOFWithoutDONE(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "text/event-stream")
		_, _ = w.Write([]byte("data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"tc_eof\",\"function\":{\"name\":\"fs_read\",\"arguments\":\"{\\\"path\\\":\\\"b.txt\\\"}\"}}]}}]}\n\n"))
		// Close without data: [DONE]
	}))
	defer srv.Close()

	c := &Client{ProviderName: "Test", BaseURL: srv.URL, APIKey: "sk-test", ThinkingFormat: provider.ThinkingNone}
	var gotCalls []AssembledToolCall
	var sawDone bool
	if err := c.Stream(context.Background(), "m1", []Message{{Role: "user", Content: "hi"}}, "off", func(ch StreamChunk) {
		if ch.Done {
			sawDone = true
			gotCalls = ch.ToolCalls
		}
	}); err != nil {
		t.Fatalf("stream failed: %v", err)
	}
	if !sawDone || len(gotCalls) != 1 || gotCalls[0].ID != "tc_eof" {
		t.Fatalf("expected tool calls flushed on clean EOF, sawDone=%v calls=%+v", sawDone, gotCalls)
	}
}

func TestOpenAICompatibleAdapterErrorAndEdgeCases(t *testing.T) {
	noKey := &Client{ProviderName: "DeepSeek", BaseURL: "http://127.0.0.1:1"}
	if err := noKey.Stream(context.Background(), "m", nil, "off", func(StreamChunk) {}); err == nil || !strings.HasPrefix(err.Error(), "AUTH:") {
		t.Fatalf("expected AUTH error when key missing, got %v", err)
	}
	ds := &Client{ProviderName: "DeepSeek", ThinkingFormat: provider.ThinkingDeepSeekObject}
	body := ds.BuildBody("deepseek-flash", nil, "off")
	if body.Thinking == nil || body.Thinking.Type != "disabled" {
		t.Fatalf("expected thinking disabled for off mode, got %+v", body.Thinking)
	}
	asm := NewToolCallAssembler()
	asm.Push([]ToolCallDelta{{Index: 0, ID: "c0", Name: "noop"}})
	res := asm.Result()
	if len(res) != 1 || res[0].ArgumentsRaw != "{}" {
		t.Fatalf("expected empty arguments defaulted to {}, got %+v", res)
	}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(http.StatusTooManyRequests)
		_, _ = w.Write([]byte("rate limited"))
	}))
	defer srv.Close()
	c := &Client{ProviderName: "Test", BaseURL: srv.URL, APIKey: "sk-x"}
	if err := c.Stream(context.Background(), "m", nil, "off", func(StreamChunk) {}); err == nil || !strings.Contains(err.Error(), "HTTP_429") || !strings.Contains(err.Error(), "rate limited") {
		t.Fatalf("expected HTTP_429 rate limited error, got %v", err)
	}
}

func TestNormalizeMessagesTranslatesRuyiBlocksForOpenAIWire(t *testing.T) {
	ds := &Client{ProviderName: "DeepSeek", ThinkingFormat: provider.ThinkingDeepSeekObject}
	msgs := []Message{
		{
			Role: "system",
			Content: []any{
				map[string]any{"type": "text", "text": "You are ruyi."},
			},
		},
		{
			Role: "user",
			Content: []any{
				map[string]any{"type": "text", "text": "hi"},
			},
		},
		{
			Role: "assistant",
			Content: []any{
				map[string]any{"type": "reasoning", "thinking": "let me think"},
				map[string]any{"type": "text", "text": "hello there"},
			},
		},
		{
			Role: "assistant",
			Content: []any{
				map[string]any{"type": "reasoning", "thinking": "need to read file"},
				map[string]any{"type": "tool-call", "id": "call_1", "name": "fs_read", "argumentsRaw": `{"path":"a.go"}`},
			},
		},
		{
			Role:             "tool-result",
			LegacyToolCallID: "call_1",
			Content: []any{
				map[string]any{"type": "text", "text": "package main"},
			},
		},
		{
			Role: "user",
			Content: []any{
				map[string]any{"type": "text", "text": "what is this?"},
				map[string]any{"type": "image_url", "image_url": map[string]any{"url": "data:image/png;base64,abc"}},
			},
		},
	}

	body := ds.BuildBody("deepseek-flash", msgs, "on")
	raw, err := json.Marshal(body)
	if err != nil {
		t.Fatalf("marshal failed: %v", err)
	}
	if strings.Contains(string(raw), `"type":"reasoning"`) || strings.Contains(string(raw), `"type":"tool-call"`) || strings.Contains(string(raw), `"toolCallId"`) || strings.Contains(string(raw), `"tool-result"`) {
		t.Fatalf("wire body leaked internal Ruyi fields: %s", string(raw))
	}

	// Plain assistant message strips reasoning into omitted field and flattens text.
	if body.Messages[2].Content != "hello there" || body.Messages[2].ReasoningContent != "" {
		t.Fatalf("unexpected plain assistant message: %+v", body.Messages[2])
	}
	// Tool-calling assistant message preserves reasoning_content and hoists tool_calls.
	tcMsg := body.Messages[3]
	if tcMsg.ReasoningContent != "need to read file" || tcMsg.Content != "" || len(tcMsg.ToolCalls) != 1 {
		t.Fatalf("unexpected tool-call assistant message: %+v", tcMsg)
	}
	if tcMsg.ToolCalls[0].ID != "call_1" || tcMsg.ToolCalls[0].Type != "function" || tcMsg.ToolCalls[0].Function.Name != "fs_read" || tcMsg.ToolCalls[0].Function.Arguments != `{"path":"a.go"}` {
		t.Fatalf("unexpected hoisted tool_call: %+v", tcMsg.ToolCalls[0])
	}
	// tool-result translates to tool + tool_call_id.
	trMsg := body.Messages[4]
	if trMsg.Role != "tool" || trMsg.ToolCallID != "call_1" || trMsg.Content != "package main" {
		t.Fatalf("unexpected tool-result message: %+v", trMsg)
	}
	// Multimodal user message retains text + image_url parts.
	mmParts, ok := body.Messages[5].Content.([]any)
	if !ok || len(mmParts) != 2 {
		t.Fatalf("expected 2 multimodal parts, got %#v", body.Messages[5].Content)
	}
}

func TestDefaultHTTPClientIsPooled(t *testing.T) {
	tr, ok := defaultHTTPClient.Transport.(*http.Transport)
	if !ok || tr == nil {
		t.Fatalf("expected *http.Transport on defaultHTTPClient")
	}
	if tr.MaxIdleConnsPerHost < 16 || tr.ResponseHeaderTimeout <= 0 || !tr.ForceAttemptHTTP2 {
		t.Fatalf("unexpected transport tuning: %+v", tr)
	}
}

func TestStreamSkipsNoOpEmptyChunks(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "text/event-stream")
		_, _ = w.Write([]byte("data: {\"choices\":[{\"delta\":{}}]}\n\n"))
		_, _ = w.Write([]byte("data: {\"choices\":[]}\n\n"))
		_, _ = w.Write([]byte("data: {\"choices\":[{\"delta\":{\"content\":\"hi\"}}]}\n\n"))
		_, _ = w.Write([]byte("data: [DONE]\n\n"))
	}))
	defer srv.Close()
	c := &Client{ProviderName: "Test", BaseURL: srv.URL, APIKey: "sk-x"}
	count := 0
	if err := c.Stream(context.Background(), "m", nil, "off", func(StreamChunk) { count++ }); err != nil {
		t.Fatal(err)
	}
	if count != 2 {
		t.Fatalf("expected 2 callbacks (text + done), got %d", count)
	}
}

func TestToolCallAssemblerSortsOutOfOrderIndices(t *testing.T) {
	asm := NewToolCallAssembler()
	asm.Push([]ToolCallDelta{
		{Index: 2, ID: "c2", Name: "write", ArgumentsRaw: `{"a":2}`},
		{Index: 0, ID: "c0", Name: "read", ArgumentsRaw: `{"a":0}`},
		{Index: 1, ID: "c1", Name: "edit", ArgumentsRaw: `{"a":1}`},
	})
	res := asm.Result()
	if len(res) != 3 || res[0].ID != "c0" || res[1].ID != "c1" || res[2].ID != "c2" {
		t.Fatalf("expected sorted indices [c0,c1,c2], got %+v", res)
	}
}

func TestStreamSanitizesErrorAndSurfacesRetryAfter(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Retry-After", "12")
		w.WriteHeader(http.StatusTooManyRequests)
		_, _ = w.Write([]byte("line1\nline2\t" + strings.Repeat("x", 900)))
	}))
	defer srv.Close()
	c := &Client{ProviderName: "Test", BaseURL: srv.URL, APIKey: "sk-x"}
	err := c.Stream(context.Background(), "m", nil, "off", func(StreamChunk) {})
	if err == nil {
		t.Fatal("expected error")
	}
	msg := err.Error()
	if !strings.Contains(msg, "HTTP_429 (retry-after=12):") || strings.Contains(msg, "\n") || len(msg) > 600 {
		t.Fatalf("unexpected sanitized error (len=%d): %q", len(msg), msg)
	}
}

func TestStreamErrorClassificationByStatusAndBody(t *testing.T) {
	cases := []struct {
		name       string
		status     int
		retryAfter string
		body       string
		wantCode   string
		wantText   string
	}{
		{"unauthorized", 401, "", `invalid api key`, "AUTH", "HTTP_401: invalid api key"},
		{"forbidden", 403, "", `forbidden`, "AUTH", "HTTP_403: forbidden"},
		{"rate limited", 429, "12", `rate limited`, "RATE_LIMITED", "HTTP_429 (retry-after=12): rate limited"},
		{"request timeout", 408, "", `request timeout`, "TIMEOUT", "HTTP_408: request timeout"},
		{"gateway timeout", 504, "", `gateway timeout`, "TIMEOUT", "HTTP_504: gateway timeout"},
		{"server error", 500, "", `internal server error`, "TRANSPORT", "HTTP_500: internal server error"},
		{"service unavailable", 503, "3", `service unavailable`, "TRANSPORT", "HTTP_503 (retry-after=3): service unavailable"},
		{"context length", 400, "", `This model's maximum context length is 8192 tokens`, "CONTEXT_WINDOW_EXCEEDED", "HTTP_400:"},
		{"context window", 400, "", `context window exceeded`, "CONTEXT_WINDOW_EXCEEDED", "HTTP_400:"},
		{"max tokens", 422, "", `max_tokens is too large`, "CONTEXT_WINDOW_EXCEEDED", "HTTP_422:"},
		{"too long", 400, "", `The input is too long for this model`, "CONTEXT_WINDOW_EXCEEDED", "HTTP_400:"},
		{"reasoning passed back", 400, "", `messages[1].reasoning_content: must be passed back to the API`, "REASONING_REPLAY_REJECTED", "HTTP_400:"},
		{"reasoning required", 400, "", `reasoning_content is required for assistant messages with tool_calls`, "REASONING_REPLAY_REJECTED", "HTTP_400:"},
		{"reasoning missing", 422, "", `missing reasoning_content in assistant message`, "REASONING_REPLAY_REJECTED", "HTTP_422:"},
		{"invalid request", 400, "", `invalid parameter: temperature`, "INVALID_REQUEST", "HTTP_400: invalid parameter: temperature"},
		{"unprocessable", 422, "", `unprocessable entity`, "INVALID_REQUEST", "HTTP_422: unprocessable entity"},
	}
	for _, tc := range cases {
		tc := tc
		t.Run(tc.name, func(t *testing.T) {
			srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
				if tc.retryAfter != "" {
					w.Header().Set("Retry-After", tc.retryAfter)
				}
				w.WriteHeader(tc.status)
				_, _ = w.Write([]byte(tc.body))
			}))
			defer srv.Close()
			c := &Client{ProviderName: "Test", BaseURL: srv.URL, APIKey: "sk-x"}
			err := c.Stream(context.Background(), "m", nil, "off", func(StreamChunk) {})
			if err == nil {
				t.Fatal("expected error")
			}
			var se *StreamError
			if !errors.As(err, &se) {
				t.Fatalf("expected *StreamError, got %T: %v", err, err)
			}
			if se.Code != tc.wantCode || se.StatusCode != tc.status {
				t.Fatalf("got code=%q status=%d, want code=%q status=%d (err=%v)", se.Code, se.StatusCode, tc.wantCode, tc.status, err)
			}
			if tc.retryAfter != "" && se.RetryAfter != tc.retryAfter {
				t.Fatalf("RetryAfter=%q, want %q", se.RetryAfter, tc.retryAfter)
			}
			if !strings.Contains(err.Error(), tc.wantText) {
				t.Fatalf("error text %q does not contain %q", err.Error(), tc.wantText)
			}
		})
	}
}

func TestStreamMissingAPIKeyIsTypedAuthError(t *testing.T) {
	c := &Client{ProviderName: "DeepSeek", BaseURL: "http://127.0.0.1:1"}
	err := c.Stream(context.Background(), "m", nil, "off", func(StreamChunk) {})
	var se *StreamError
	if !errors.As(err, &se) || se.Code != "AUTH" {
		t.Fatalf("expected AUTH *StreamError, got %T: %v", err, err)
	}
	if !strings.HasPrefix(err.Error(), "AUTH:") {
		t.Fatalf("expected AUTH: prefix, got %q", err.Error())
	}
}

func TestStreamNetworkErrorsAreTyped(t *testing.T) {
	t.Run("timeout", func(t *testing.T) {
		block := make(chan struct{})
		srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			select {
			case <-r.Context().Done():
			case <-block:
			}
		}))
		defer func() {
			close(block)
			srv.Close()
		}()
		c := &Client{ProviderName: "Test", BaseURL: srv.URL, APIKey: "sk-x", HTTPClient: &http.Client{Timeout: 40 * time.Millisecond}}
		err := c.Stream(context.Background(), "m", nil, "off", func(StreamChunk) {})
		var se *StreamError
		if !errors.As(err, &se) || se.Code != "TIMEOUT" {
			t.Fatalf("expected TIMEOUT *StreamError, got %T: %v", err, err)
		}
	})
	t.Run("transport", func(t *testing.T) {
		srv := httptest.NewServer(http.HandlerFunc(func(http.ResponseWriter, *http.Request) {}))
		url := srv.URL
		srv.Close()
		c := &Client{ProviderName: "Test", BaseURL: url, APIKey: "sk-x"}
		err := c.Stream(context.Background(), "m", nil, "off", func(StreamChunk) {})
		var se *StreamError
		if !errors.As(err, &se) || se.Code != "TRANSPORT" {
			t.Fatalf("expected TRANSPORT *StreamError, got %T: %v", err, err)
		}
	})
}

func TestStreamErrorEventClassification(t *testing.T) {
	cases := []struct {
		name     string
		event    string
		wantCode string
	}{
		{"context", `{"error":{"message":"This model's maximum context length is 8192 tokens","type":"invalid_request_error","code":"context_length_exceeded"}}`, "CONTEXT_WINDOW_EXCEEDED"},
		{"reasoning", `{"error":{"message":"reasoning_content is required for assistant messages with tool calls","type":"invalid_request_error"}}`, "REASONING_REPLAY_REJECTED"},
		{"generic", `{"error":{"message":"bad request","type":"invalid_request_error"}}`, "INVALID_REQUEST"},
	}
	for _, tc := range cases {
		tc := tc
		t.Run(tc.name, func(t *testing.T) {
			srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
				w.Header().Set("Content-Type", "text/event-stream")
				_, _ = w.Write([]byte("data: {\"choices\":[{\"delta\":{\"content\":\"before\"}}]}\n\n"))
				_, _ = w.Write([]byte("data: " + tc.event + "\n\n"))
				_, _ = w.Write([]byte("data: {\"choices\":[{\"delta\":{\"content\":\"after\"}}]}\n\n"))
				_, _ = w.Write([]byte("data: [DONE]\n\n"))
			}))
			defer srv.Close()
			c := &Client{ProviderName: "Test", BaseURL: srv.URL, APIKey: "sk-x"}
			var chunks []StreamChunk
			err := c.Stream(context.Background(), "m", nil, "off", func(ch StreamChunk) {
				chunks = append(chunks, ch)
			})
			var se *StreamError
			if !errors.As(err, &se) || se.Code != tc.wantCode {
				t.Fatalf("expected %s *StreamError, got %T: %v", tc.wantCode, err, err)
			}
			for _, ch := range chunks {
				if ch.Text == "after" || ch.Done {
					t.Fatalf("stream must return immediately on error event, got chunk %+v", ch)
				}
			}
			if strings.Contains(err.Error(), "\n") || len(err.Error()) > 600 {
				t.Fatalf("unexpected stream error text (len=%d): %q", len(err.Error()), err.Error())
			}
		})
	}
}

func TestStreamIdleTimeoutCancelsStalledStream(t *testing.T) {
	canceled := make(chan struct{})
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/event-stream")
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write([]byte("data: {\"choices\":[{\"delta\":{\"content\":\"hi\"}}]}\n\n"))
		if f, ok := w.(http.Flusher); ok {
			f.Flush()
		}
		select {
		case <-r.Context().Done():
			close(canceled)
		case <-time.After(3 * time.Second):
		}
	}))
	defer srv.Close()
	c := &Client{ProviderName: "Test", BaseURL: srv.URL, APIKey: "sk-x", StreamIdleTimeout: 60 * time.Millisecond}
	start := time.Now()
	err := c.Stream(context.Background(), "m", nil, "off", func(StreamChunk) {})
	if time.Since(start) > 2*time.Second {
		t.Fatalf("idle timeout took too long: %s", time.Since(start))
	}
	var se *StreamError
	if !errors.As(err, &se) || se.Code != "TIMEOUT" {
		t.Fatalf("expected TIMEOUT *StreamError, got %T: %v", err, err)
	}
	if errors.Is(err, context.Canceled) {
		t.Fatalf("idle timeout must not be misclassified as user cancel: %v", err)
	}
	select {
	case <-canceled:
	case <-time.After(2 * time.Second):
		t.Fatal("idle timeout did not cancel the in-flight request")
	}
}

func TestStreamIdleTimeoutResetsOnEachLine(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "text/event-stream")
		flusher, _ := w.(http.Flusher)
		for i := 0; i < 6; i++ {
			_, _ = fmt.Fprintf(w, "data: {\"choices\":[{\"delta\":{\"content\":\"tok%d\"}}]}\n\n", i)
			if flusher != nil {
				flusher.Flush()
			}
			time.Sleep(40 * time.Millisecond)
		}
		_, _ = w.Write([]byte("data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n"))
		if flusher != nil {
			flusher.Flush()
		}
	}))
	defer srv.Close()
	c := &Client{ProviderName: "Test", BaseURL: srv.URL, APIKey: "sk-x", StreamIdleTimeout: 150 * time.Millisecond}
	var text strings.Builder
	if err := c.Stream(context.Background(), "m", nil, "off", func(ch StreamChunk) { text.WriteString(ch.Text) }); err != nil {
		t.Fatalf("stream should survive lines arriving faster than idle timeout: %v", err)
	}
	if text.String() != "tok0tok1tok2tok3tok4tok5" {
		t.Fatalf("unexpected streamed text: %q", text.String())
	}
}

func TestStreamIdleTimeoutStartsAfterHeaders(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		time.Sleep(60 * time.Millisecond)
		w.Header().Set("Content-Type", "text/event-stream")
		_, _ = w.Write([]byte("data: {\"choices\":[{\"delta\":{\"content\":\"ok\"}}]}\n\ndata: [DONE]\n\n"))
	}))
	defer srv.Close()
	c := &Client{ProviderName: "Test", BaseURL: srv.URL, APIKey: "sk-x", StreamIdleTimeout: 20 * time.Millisecond}
	if err := c.Stream(context.Background(), "m", nil, "off", func(StreamChunk) {}); err != nil {
		t.Fatalf("idle timeout must start after response headers: %v", err)
	}
}

func TestStreamUserCancelRemainsContextCanceled(t *testing.T) {
	started := make(chan struct{})
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/event-stream")
		_, _ = w.Write([]byte("data: {\"choices\":[{\"delta\":{\"content\":\"hi\"}}]}\n\n"))
		if f, ok := w.(http.Flusher); ok {
			f.Flush()
		}
		close(started)
		select {
		case <-r.Context().Done():
		case <-time.After(3 * time.Second):
		}
	}))
	defer srv.Close()
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	go func() {
		<-started
		cancel()
	}()
	c := &Client{ProviderName: "Test", BaseURL: srv.URL, APIKey: "sk-x", StreamIdleTimeout: 5 * time.Second}
	err := c.Stream(ctx, "m", nil, "off", func(StreamChunk) {})
	if !errors.Is(err, context.Canceled) {
		t.Fatalf("expected context.Canceled for user cancel, got %T: %v", err, err)
	}
	var se *StreamError
	if errors.As(err, &se) {
		t.Fatalf("user cancel must not be wrapped as StreamError: %+v", se)
	}
}
func BenchmarkStreamSSE(b *testing.B) {
	var payload strings.Builder
	for i := 0; i < 64; i++ {
		payload.WriteString("data: {\"choices\":[{\"delta\":{\"content\":\"tok\"}}]}\n\n")
	}
	payload.WriteString("data: [DONE]\n\n")
	bodyBytes := []byte(payload.String())
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "text/event-stream")
		_, _ = w.Write(bodyBytes)
	}))
	defer srv.Close()
	c := &Client{ProviderName: "Test", BaseURL: srv.URL, APIKey: "sk-x", HTTPClient: srv.Client()}
	b.ReportAllocs()
	b.ResetTimer()
	for i := 0; i < b.N; i++ {
		if err := c.Stream(context.Background(), "m", nil, "off", func(StreamChunk) {}); err != nil {
			b.Fatal(err)
		}
	}
}
