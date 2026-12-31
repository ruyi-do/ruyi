package adapter

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

type responsesCapturedRequest struct {
	Method      string
	Path        string
	Auth        string
	ContentType string
	Body        map[string]any
}

func writeResponsesSSE(w http.ResponseWriter, events ...string) {
	w.Header().Set("Content-Type", "text/event-stream")
	flusher, _ := w.(http.Flusher)
	for _, evt := range events {
		_, _ = w.Write([]byte("data: " + evt + "\n\n"))
		if flusher != nil {
			flusher.Flush()
		}
	}
}

func mustMap(t *testing.T, v any) map[string]any {
	t.Helper()
	m, ok := v.(map[string]any)
	if !ok {
		t.Fatalf("expected JSON object, got %T: %#v", v, v)
	}
	return m
}

func mustSlice(t *testing.T, v any) []any {
	t.Helper()
	s, ok := v.([]any)
	if !ok {
		t.Fatalf("expected JSON array, got %T: %#v", v, v)
	}
	return s
}

func TestResponsesStreamTextRequestConversionAndUsage(t *testing.T) {
	capturedCh := make(chan responsesCapturedRequest, 1)
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var body map[string]any
		if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
			t.Errorf("decode responses body: %v", err)
		}
		capturedCh <- responsesCapturedRequest{
			Method:      r.Method,
			Path:        r.URL.Path,
			Auth:        r.Header.Get("Authorization"),
			ContentType: r.Header.Get("Content-Type"),
			Body:        body,
		}
		writeResponsesSSE(w,
			`{"type":"response.created","response":{"id":"resp_1","status":"in_progress"}}`,
			`{"type":"response.reasoning_summary_text.delta","item_id":"rs_1","output_index":0,"delta":"thinking"}`,
			`{"type":"response.output_item.added","output_index":0,"item":{"id":"msg_1","type":"message","role":"assistant","content":[]}}`,
			`{"type":"response.output_text.delta","item_id":"msg_1","output_index":0,"content_index":0,"delta":"Hello"}`,
			`{"type":"response.output_text.delta","item_id":"msg_1","output_index":0,"content_index":0,"delta":" world"}`,
			`{"type":"response.output_item.done","output_index":0,"item":{"id":"msg_1","type":"message","role":"assistant","content":[{"type":"output_text","text":"Hello world"}]}}`,
			`{"type":"response.completed","response":{"id":"resp_1","status":"completed","output":[{"id":"msg_1","type":"message","role":"assistant","content":[{"type":"output_text","text":"Hello world"}]}],"usage":{"input_tokens":120,"output_tokens":7,"input_tokens_details":{"cached_tokens":30}}}}`,
		)
	}))
	defer srv.Close()

	messages := []Message{
		{Role: "system", Content: []any{map[string]any{"type": "text", "text": "You are ruyi."}}},
		{Role: "system", Content: "Follow repo rules."},
		{Role: "user", Content: []any{
			map[string]any{"type": "text", "text": "look at this"},
			map[string]any{"type": "image_url", "image_url": map[string]any{"url": "data:image/png;base64,QUJD"}},
			map[string]any{"type": "image_url", "image_url": map[string]any{"url": "https://example.com/a.png"}},
			map[string]any{"type": "file", "blob": "blob://abc"},
		}},
		{Role: "assistant", Content: []any{
			map[string]any{"type": "reasoning", "thinking": "secret chain"},
			map[string]any{"type": "text", "text": "Reading now"},
			map[string]any{"type": "tool-call", "id": "call_1", "name": "fs_read", "argumentsRaw": "{\"path\":\"a.go\"}"},
		}},
		{Role: "tool-result", ToolCallID: "call_1", Content: []any{map[string]any{"type": "text", "text": "package main"}}},
		{Role: "tool", LegacyToolCallID: "call_2", Content: "more output"},
		{Role: "assistant", Content: "Done"},
	}
	tools := []ToolSchema{{Type: "function"}}
	tools[0].Function.Name = "fs_read"
	tools[0].Function.Description = "Read a file"
	tools[0].Function.Parameters = map[string]any{
		"type":       "object",
		"properties": map[string]any{"path": map[string]any{"type": "string"}},
		"required":   []any{"path"},
	}

	c := &Client{ProviderName: "Responses", BaseURL: srv.URL, APIKey: "sk-resp-test", Protocol: "responses", MaxTokens: 1234}
	var text, reasoning strings.Builder
	var finish string
	var promptTok, outTok, cacheRead int
	var sawDone bool
	var doneCalls []AssembledToolCall
	err := c.Stream(context.Background(), "responses-model", messages, "off", func(ch StreamChunk) {
		text.WriteString(ch.Text)
		reasoning.WriteString(ch.Reasoning)
		if ch.FinishReason != "" {
			finish = ch.FinishReason
		}
		if ch.PromptTokens > 0 {
			promptTok = ch.PromptTokens
		}
		if ch.OutputTokens > 0 {
			outTok = ch.OutputTokens
		}
		if ch.CacheRead > 0 {
			cacheRead = ch.CacheRead
		}
		if ch.Done {
			sawDone = true
			doneCalls = ch.ToolCalls
		}
	}, tools...)
	if err != nil {
		t.Fatalf("Stream failed: %v", err)
	}
	if text.String() != "Hello world" || reasoning.String() != "thinking" || finish != "stop" {
		t.Fatalf("unexpected stream outcome: text=%q reasoning=%q finish=%q", text.String(), reasoning.String(), finish)
	}
	if promptTok != 120 || outTok != 7 || cacheRead != 30 {
		t.Fatalf("unexpected usage: prompt=%d out=%d cache=%d", promptTok, outTok, cacheRead)
	}
	if !sawDone || len(doneCalls) != 0 {
		t.Fatalf("expected Done with no tool calls, sawDone=%v calls=%+v", sawDone, doneCalls)
	}

	captured := <-capturedCh
	if captured.Method != http.MethodPost || captured.Path != "/responses" {
		t.Fatalf("unexpected method/path: %s %s", captured.Method, captured.Path)
	}
	if captured.Auth != "Bearer sk-resp-test" {
		t.Fatalf("unexpected Authorization header: %q", captured.Auth)
	}
	if !strings.Contains(captured.ContentType, "application/json") {
		t.Fatalf("unexpected content-type: %q", captured.ContentType)
	}
	body := captured.Body
	if body["model"] != "responses-model" || body["stream"] != true || body["max_output_tokens"] != float64(1234) {
		t.Fatalf("unexpected body meta: %+v", body)
	}
	items := mustSlice(t, body["input"])
	if len(items) != 8 {
		t.Fatalf("expected 8 input items, got %d: %+v", len(items), items)
	}
	sys0 := mustMap(t, items[0])
	sysContent := mustSlice(t, sys0["content"])
	if sys0["role"] != "system" || len(sysContent) != 1 || mustMap(t, sysContent[0])["type"] != "input_text" || mustMap(t, sysContent[0])["text"] != "You are ruyi." {
		t.Fatalf("unexpected first system item: %+v", sys0)
	}
	sys1 := mustMap(t, items[1])
	if sys1["role"] != "system" || mustMap(t, mustSlice(t, sys1["content"])[0])["text"] != "Follow repo rules." {
		t.Fatalf("unexpected second system item: %+v", sys1)
	}
	user := mustMap(t, items[2])
	if user["role"] != "user" {
		t.Fatalf("expected user role, got %+v", user)
	}
	userContent := mustSlice(t, user["content"])
	if len(userContent) != 4 {
		t.Fatalf("expected 4 user content parts, got %d: %+v", len(userContent), userContent)
	}
	if p := mustMap(t, userContent[0]); p["type"] != "input_text" || p["text"] != "look at this" {
		t.Fatalf("unexpected user text part: %+v", p)
	}
	if p := mustMap(t, userContent[1]); p["type"] != "input_image" || p["image_url"] != "data:image/png;base64,QUJD" {
		t.Fatalf("unexpected base64 image part: %+v", p)
	}
	if p := mustMap(t, userContent[2]); p["type"] != "input_image" || p["image_url"] != "https://example.com/a.png" {
		t.Fatalf("unexpected remote image part: %+v", p)
	}
	if p := mustMap(t, userContent[3]); p["type"] != "input_text" || !strings.Contains(p["text"].(string), "file attachment omitted") {
		t.Fatalf("unexpected file fallback part: %+v", p)
	}
	assistant := mustMap(t, items[3])
	assistantContent := mustSlice(t, assistant["content"])
	if assistant["role"] != "assistant" || len(assistantContent) != 1 {
		t.Fatalf("unexpected assistant message item: %+v", assistant)
	}
	if p := mustMap(t, assistantContent[0]); p["type"] != "output_text" || p["text"] != "Reading now" {
		t.Fatalf("unexpected assistant output_text part: %+v", p)
	}
	callItem := mustMap(t, items[4])
	if callItem["type"] != "function_call" || callItem["call_id"] != "call_1" || callItem["name"] != "fs_read" || callItem["arguments"] != "{\"path\":\"a.go\"}" {
		t.Fatalf("unexpected function_call item: %+v", callItem)
	}
	out0 := mustMap(t, items[5])
	if out0["type"] != "function_call_output" || out0["call_id"] != "call_1" || out0["output"] != "package main" {
		t.Fatalf("unexpected first function_call_output: %+v", out0)
	}
	out1 := mustMap(t, items[6])
	if out1["type"] != "function_call_output" || out1["call_id"] != "call_2" || out1["output"] != "more output" {
		t.Fatalf("unexpected second function_call_output: %+v", out1)
	}
	finalAssistant := mustMap(t, items[7])
	if finalAssistant["role"] != "assistant" || mustMap(t, mustSlice(t, finalAssistant["content"])[0])["text"] != "Done" {
		t.Fatalf("unexpected final assistant item: %+v", finalAssistant)
	}
	rawTools := mustSlice(t, body["tools"])
	if len(rawTools) != 1 {
		t.Fatalf("expected 1 tool, got %+v", rawTools)
	}
	tool := mustMap(t, rawTools[0])
	if tool["type"] != "function" || tool["name"] != "fs_read" || tool["description"] != "Read a file" {
		t.Fatalf("unexpected converted tool: %+v", tool)
	}
	if params := mustMap(t, tool["parameters"]); params["type"] != "object" {
		t.Fatalf("unexpected tool parameters: %+v", params)
	}
	rawBody, _ := json.Marshal(body)
	for _, leaked := range []string{"secret chain", "\"tool-call\"", "\"tool-result\"", "\"reasoning\""} {
		if strings.Contains(string(rawBody), leaked) {
			t.Fatalf("responses body leaked internal Ruyi field %s: %s", leaked, string(rawBody))
		}
	}
}

func TestResponsesStreamAssemblesToolCalls(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		writeResponsesSSE(w,
			`{"type":"response.output_text.delta","item_id":"msg_2","output_index":0,"delta":"Checking"}`,
			`{"type":"response.output_item.added","output_index":1,"item":{"id":"fc_A","type":"function_call","call_id":"call_A","name":"fs_read","arguments":""}}`,
			`{"type":"response.function_call_arguments.delta","item_id":"fc_A","output_index":1,"delta":"{\"path\":\"a"}`,
			`{"type":"response.function_call_arguments.delta","item_id":"fc_A","output_index":1,"delta":".go\"}"}`,
			`{"type":"response.function_call_arguments.done","item_id":"fc_A","output_index":1,"arguments":"{\"path\":\"a.go\"}"}`,
			`{"type":"response.output_item.done","output_index":1,"item":{"id":"fc_A","type":"function_call","call_id":"call_A","name":"fs_read","arguments":"{\"path\":\"a.go\"}"}}`,
			`{"type":"response.output_item.added","output_index":2,"item":{"id":"fc_B","type":"function_call","call_id":"call_B","name":"shell","arguments":""}}`,
			`{"type":"response.function_call_arguments.delta","item_id":"fc_B","output_index":2,"delta":"{\"cmd\":\"ls\"}"}`,
			`{"type":"response.output_item.done","output_index":2,"item":{"id":"fc_B","type":"function_call","call_id":"call_B","name":"shell","arguments":"{\"cmd\":\"ls\"}"}}`,
			`{"type":"response.completed","response":{"id":"resp_2","status":"completed","output":[{"id":"fc_A","type":"function_call","call_id":"call_A","name":"fs_read","arguments":"{\"path\":\"a.go\"}"},{"id":"fc_B","type":"function_call","call_id":"call_B","name":"shell","arguments":"{\"cmd\":\"ls\"}"}],"usage":{"input_tokens":50,"output_tokens":22,"input_tokens_details":{"cached_tokens":5}}}}`,
		)
	}))
	defer srv.Close()

	c := &Client{ProviderName: "Responses", BaseURL: srv.URL, APIKey: "sk-resp-test", Protocol: "responses"}
	var text strings.Builder
	var finish string
	var promptTok, outTok, cacheRead int
	var doneCalls []AssembledToolCall
	var deltas []ToolCallDelta
	doneCount := 0
	err := c.Stream(context.Background(), "responses-model", []Message{{Role: "user", Content: "go"}}, "off", func(ch StreamChunk) {
		text.WriteString(ch.Text)
		if ch.FinishReason != "" {
			finish = ch.FinishReason
		}
		if ch.PromptTokens > 0 {
			promptTok = ch.PromptTokens
		}
		if ch.OutputTokens > 0 {
			outTok = ch.OutputTokens
		}
		if ch.CacheRead > 0 {
			cacheRead = ch.CacheRead
		}
		deltas = append(deltas, ch.ToolDeltas...)
		if ch.Done {
			doneCount++
			doneCalls = ch.ToolCalls
		}
	})
	if err != nil {
		t.Fatalf("Stream failed: %v", err)
	}
	if text.String() != "Checking" || finish != "tool_calls" || promptTok != 50 || outTok != 22 || cacheRead != 5 {
		t.Fatalf("unexpected stream outcome: text=%q finish=%q prompt=%d out=%d cache=%d", text.String(), finish, promptTok, outTok, cacheRead)
	}
	if doneCount != 1 {
		t.Fatalf("expected exactly one Done chunk, got %d", doneCount)
	}
	if len(doneCalls) != 2 {
		t.Fatalf("expected 2 tool calls, got %+v", doneCalls)
	}
	if doneCalls[0].ID != "call_A" || doneCalls[0].Name != "fs_read" || doneCalls[0].ArgumentsRaw != "{\"path\":\"a.go\"}" {
		t.Fatalf("unexpected call 0: %+v", doneCalls[0])
	}
	if doneCalls[1].ID != "call_B" || doneCalls[1].Name != "shell" || doneCalls[1].ArgumentsRaw != "{\"cmd\":\"ls\"}" {
		t.Fatalf("unexpected call 1: %+v", doneCalls[1])
	}
	sawStart, sawPartial := false, false
	for _, d := range deltas {
		if d.Index == 1 && d.ID == "call_A" && d.Name == "fs_read" {
			sawStart = true
		}
		if d.Index == 1 && d.ArgumentsRaw != "" {
			sawPartial = true
		}
	}
	if !sawStart || !sawPartial {
		t.Fatalf("expected function_call start and argument deltas, got %+v", deltas)
	}
}

func TestResponsesStreamIncompleteAndFailureMapping(t *testing.T) {
	t.Run("incomplete max output tokens", func(t *testing.T) {
		srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
			writeResponsesSSE(w,
				`{"type":"response.output_text.delta","item_id":"msg_3","output_index":0,"delta":"partial"}`,
				`{"type":"response.incomplete","response":{"id":"resp_3","status":"incomplete","incomplete_details":{"reason":"max_output_tokens"},"usage":{"input_tokens":10,"output_tokens":64}}}`,
			)
		}))
		defer srv.Close()
		c := &Client{ProviderName: "Responses", BaseURL: srv.URL, APIKey: "sk-resp-test", Protocol: "responses"}
		var text strings.Builder
		var finish string
		var promptTok, outTok int
		sawDone := false
		err := c.Stream(context.Background(), "responses-model", []Message{{Role: "user", Content: "hi"}}, "off", func(ch StreamChunk) {
			text.WriteString(ch.Text)
			if ch.FinishReason != "" {
				finish = ch.FinishReason
			}
			if ch.PromptTokens > 0 {
				promptTok = ch.PromptTokens
			}
			if ch.OutputTokens > 0 {
				outTok = ch.OutputTokens
			}
			if ch.Done {
				sawDone = true
			}
		})
		if err != nil {
			t.Fatalf("Stream failed: %v", err)
		}
		if text.String() != "partial" || finish != "length" || promptTok != 10 || outTok != 64 || !sawDone {
			t.Fatalf("unexpected outcome: text=%q finish=%q prompt=%d out=%d done=%v", text.String(), finish, promptTok, outTok, sawDone)
		}
	})

	t.Run("incomplete content filter", func(t *testing.T) {
		srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
			writeResponsesSSE(w,
				`{"type":"response.incomplete","response":{"status":"incomplete","incomplete_details":{"reason":"content_filter"}}}`,
			)
		}))
		defer srv.Close()
		c := &Client{ProviderName: "Responses", BaseURL: srv.URL, APIKey: "sk-resp-test", Protocol: "responses"}
		var se *StreamError
		err := c.Stream(context.Background(), "responses-model", []Message{{Role: "user", Content: "hi"}}, "off", func(StreamChunk) {})
		if !errors.As(err, &se) || se.Code != "CONTENT_FILTER" {
			t.Fatalf("expected CONTENT_FILTER *StreamError, got %T: %v", err, err)
		}
	})

	t.Run("completed output fallback and content filter mapping", func(t *testing.T) {
		srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
			writeResponsesSSE(w,
				`{"type":"response.completed","response":{"status":"completed","output":[{"id":"fc_Z","type":"function_call","call_id":"call_Z","name":"shell","arguments":"{\"cmd\":\"pwd\"}"}],"usage":{"input_tokens":9,"output_tokens":4}}}`,
			)
		}))
		defer srv.Close()
		c := &Client{ProviderName: "Responses", BaseURL: srv.URL, APIKey: "sk-resp-test", Protocol: "responses"}
		var finish string
		var doneCalls []AssembledToolCall
		err := c.Stream(context.Background(), "responses-model", []Message{{Role: "user", Content: "hi"}}, "off", func(ch StreamChunk) {
			if ch.FinishReason != "" {
				finish = ch.FinishReason
			}
			if ch.Done {
				doneCalls = ch.ToolCalls
			}
		})
		if err != nil {
			t.Fatalf("Stream failed: %v", err)
		}
		if finish != "tool_calls" || len(doneCalls) != 1 || doneCalls[0].ID != "call_Z" || doneCalls[0].Name != "shell" || doneCalls[0].ArgumentsRaw != "{\"cmd\":\"pwd\"}" {
			t.Fatalf("unexpected fallback outcome: finish=%q calls=%+v", finish, doneCalls)
		}
	})
}

func TestResponsesMaxTokensOverrideAndAuth(t *testing.T) {
	c := &Client{Protocol: "responses", MaxTokens: 1234}
	body := c.BuildResponsesBody("responses-model", nil)
	if body.MaxOutputTokens != 1234 || !body.Stream {
		t.Fatalf("unexpected responses body: %+v", body)
	}
	raw, _ := json.Marshal((&Client{Protocol: "responses"}).BuildResponsesBody("responses-model", nil))
	if strings.Contains(string(raw), "max_output_tokens") {
		t.Fatalf("max_output_tokens must be omitted when MaxTokens is 0, got %s", string(raw))
	}
	noKey := &Client{ProviderName: "Responses", BaseURL: "http://127.0.0.1:1", Protocol: "responses"}
	err := noKey.Stream(context.Background(), "responses-model", nil, "off", func(StreamChunk) {})
	var se *StreamError
	if !errors.As(err, &se) || se.Code != "AUTH" || !strings.HasPrefix(err.Error(), "AUTH:") {
		t.Fatalf("expected AUTH *StreamError for missing key, got %T: %v", err, err)
	}
}

func TestResponsesHTTPErrorMapping(t *testing.T) {
	cases := []struct {
		name       string
		status     int
		retryAfter string
		body       string
		wantCode   string
	}{
		{"rate limited", 429, "12", `{"error":{"message":"Rate limit reached","type":"rate_limit_error","code":"rate_limit_exceeded"}}`, "RATE_LIMITED"},
		{"auth", 401, "", `{"error":{"message":"Incorrect API key provided","type":"invalid_request_error","code":"invalid_api_key"}}`, "AUTH"},
		{"forbidden", 403, "", `{"error":{"message":"Forbidden","type":"invalid_request_error"}}`, "AUTH"},
		{"server", 500, "", `{"error":{"message":"Internal server error","type":"server_error"}}`, "TRANSPORT"},
		{"unavailable", 503, "", `{"error":{"message":"Service unavailable","type":"server_error"}}`, "TRANSPORT"},
		{"gateway timeout", 504, "", "gateway timeout", "TIMEOUT"},
		{"request timeout", 408, "", "request timeout", "TIMEOUT"},
		{"context", 400, "", `{"error":{"message":"Your input exceeds the context window of this model","type":"invalid_request_error","code":"context_length_exceeded"}}`, "CONTEXT_WINDOW_EXCEEDED"},
		{"invalid", 400, "", `{"error":{"message":"Invalid parameter: temperature","type":"invalid_request_error"}}`, "INVALID_REQUEST"},
	}
	for _, tc := range cases {
		tc := tc
		t.Run(tc.name, func(t *testing.T) {
			srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				if r.URL.Path != "/responses" {
					t.Errorf("expected /responses, got %s", r.URL.Path)
				}
				if tc.retryAfter != "" {
					w.Header().Set("Retry-After", tc.retryAfter)
				}
				w.WriteHeader(tc.status)
				_, _ = w.Write([]byte(tc.body))
			}))
			defer srv.Close()
			c := &Client{ProviderName: "Responses", BaseURL: srv.URL, APIKey: "sk-resp-test", Protocol: "responses"}
			err := c.Stream(context.Background(), "responses-model", nil, "off", func(StreamChunk) {})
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
			if !strings.Contains(err.Error(), "HTTP_") {
				t.Fatalf("error text %q does not contain HTTP_", err.Error())
			}
		})
	}
}

func TestResponsesStreamErrorEventMapping(t *testing.T) {
	cases := []struct {
		name     string
		event    string
		wantCode string
	}{
		{"rate limit", `{"type":"error","code":"rate_limit_exceeded","message":"Rate limit reached","param":null}`, "RATE_LIMITED"},
		{"server", `{"type":"error","code":"server_error","message":"Internal server error"}`, "TRANSPORT"},
		{"auth", `{"type":"error","code":"invalid_api_key","message":"Incorrect API key"}`, "AUTH"},
		{"timeout", `{"type":"error","code":"timeout","message":"Request timed out"}`, "TIMEOUT"},
		{"context", `{"type":"error","code":"context_length_exceeded","message":"Your input exceeds the context window"}`, "CONTEXT_WINDOW_EXCEEDED"},
		{"content filter", `{"type":"error","code":"content_filter","message":"The response was filtered"}`, "CONTENT_FILTER"},
		{"invalid", `{"type":"error","code":"invalid_request_error","message":"Invalid parameter: temperature"}`, "INVALID_REQUEST"},
		{"response failed", `{"type":"response.failed","response":{"status":"failed","error":{"code":"rate_limit_exceeded","message":"Rate limit reached"}}}`, "RATE_LIMITED"},
	}
	for _, tc := range cases {
		tc := tc
		t.Run(tc.name, func(t *testing.T) {
			srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
				writeResponsesSSE(w,
					`{"type":"response.output_text.delta","item_id":"msg_4","output_index":0,"delta":"before"}`,
					tc.event,
					`{"type":"response.output_text.delta","item_id":"msg_4","output_index":0,"delta":"after"}`,
					`{"type":"response.completed","response":{"status":"completed"}}`,
				)
			}))
			defer srv.Close()
			c := &Client{ProviderName: "Responses", BaseURL: srv.URL, APIKey: "sk-resp-test", Protocol: "responses"}
			var chunks []StreamChunk
			err := c.Stream(context.Background(), "responses-model", nil, "off", func(ch StreamChunk) {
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

func TestResponsesIdleTimeoutCancelsStalledStream(t *testing.T) {
	canceled := make(chan struct{})
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		writeResponsesSSE(w,
			`{"type":"response.output_text.delta","item_id":"msg_5","output_index":0,"delta":"hi"}`,
		)
		select {
		case <-r.Context().Done():
			close(canceled)
		case <-time.After(3 * time.Second):
		}
	}))
	defer srv.Close()
	c := &Client{ProviderName: "Responses", BaseURL: srv.URL, APIKey: "sk-resp-test", Protocol: "responses", StreamIdleTimeout: 60 * time.Millisecond}
	start := time.Now()
	err := c.Stream(context.Background(), "responses-model", []Message{{Role: "user", Content: "hi"}}, "off", func(StreamChunk) {})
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

func TestResponsesBodyCarriesPromptCacheKey(t *testing.T) {
	c := &Client{Protocol: "responses", PromptCacheKey: "ruyi-ses_1"}
	raw, err := json.Marshal(c.BuildResponsesBody("m", nil))
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(raw), `"prompt_cache_key":"ruyi-ses_1"`) {
		t.Fatalf("responses body missing prompt_cache_key: %s", raw)
	}
	blank, err := json.Marshal((&Client{Protocol: "responses", PromptCacheKey: "  "}).BuildResponsesBody("m", nil))
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(string(blank), "prompt_cache_key") {
		t.Fatalf("blank prompt_cache_key must be omitted: %s", blank)
	}
}
