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

type geminiCapturedRequest struct {
	Method      string
	Path        string
	RawQuery    string
	APIKey      string
	Auth        string
	ContentType string
	Body        map[string]any
}

func writeGeminiSSE(w http.ResponseWriter, chunks ...string) {
	w.Header().Set("Content-Type", "text/event-stream")
	flusher, _ := w.(http.Flusher)
	for _, chunk := range chunks {
		_, _ = w.Write([]byte("data: " + chunk + "\n\n"))
		if flusher != nil {
			flusher.Flush()
		}
	}
}

func TestGeminiStreamTextRequestConversionAndUsage(t *testing.T) {
	capturedCh := make(chan geminiCapturedRequest, 1)
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var body map[string]any
		if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
			t.Errorf("decode gemini body: %v", err)
		}
		capturedCh <- geminiCapturedRequest{
			Method:      r.Method,
			Path:        r.URL.Path,
			RawQuery:    r.URL.RawQuery,
			APIKey:      r.Header.Get("x-goog-api-key"),
			Auth:        r.Header.Get("Authorization"),
			ContentType: r.Header.Get("Content-Type"),
			Body:        body,
		}
		writeGeminiSSE(w,
			`{"candidates":[{"content":{"role":"model","parts":[{"text":"Hello"}]}}]}`,
			`{"candidates":[{"content":{"role":"model","parts":[{"text":"plan","thought":true}]}}],"usageMetadata":{"promptTokenCount":120,"candidatesTokenCount":3,"cachedContentTokenCount":30}}`,
			`{"candidates":[{"content":{"role":"model","parts":[{"text":" world"}]},"finishReason":"STOP"}],"usageMetadata":{"promptTokenCount":120,"candidatesTokenCount":7,"thoughtsTokenCount":4,"cachedContentTokenCount":30}}`,
		)
	}))
	defer srv.Close()

	var shellCall ToolCall
	shellCall.ID = "toolu_2"
	shellCall.Type = "function"
	shellCall.Function.Name = "shell"
	shellCall.Function.Arguments = "{\"cmd\":\"pwd\"}"
	messages := []Message{
		{Role: "system", Content: []any{map[string]any{"type": "text", "text": "You are ruyi."}}},
		{Role: "system", Content: "Follow repo rules."},
		{Role: "user", Content: []any{
			map[string]any{"type": "text", "text": "look at this"},
			map[string]any{"type": "image_url", "image_url": map[string]any{"url": "data:image/png;base64,QUJD"}},
			map[string]any{"type": "image_url", "image_url": map[string]any{"url": "https://example.com/a.png"}},
		}},
		{Role: "assistant", Content: []any{
			map[string]any{"type": "reasoning", "thinking": "secret chain"},
			map[string]any{"type": "text", "text": "Reading now"},
			map[string]any{"type": "tool-call", "id": "toolu_1", "name": "fs_read", "argumentsRaw": "{\"path\":\"a.go\"}"},
		}, ToolCalls: []ToolCall{shellCall}},
		{Role: "tool-result", ToolCallID: "toolu_1", Content: []any{map[string]any{"type": "text", "text": "package main"}}},
		{Role: "tool", LegacyToolCallID: "toolu_2", Content: "more output"},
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

	c := &Client{ProviderName: "Gemini", BaseURL: srv.URL, APIKey: "gem-key", Protocol: "gemini", MaxTokens: 1234}
	var text, reasoning strings.Builder
	var finish string
	var promptTok, outTok, cacheRead int
	sawDone := false
	err := c.Stream(context.Background(), "gemini-test-model", messages, "off", func(ch StreamChunk) {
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
		}
	}, tools...)
	if err != nil {
		t.Fatalf("Stream failed: %v", err)
	}
	if text.String() != "Hello world" || reasoning.String() != "plan" || finish != "stop" {
		t.Fatalf("unexpected stream outcome: text=%q reasoning=%q finish=%q", text.String(), reasoning.String(), finish)
	}
	if promptTok != 120 || outTok != 11 || cacheRead != 30 || !sawDone {
		t.Fatalf("unexpected usage/done: prompt=%d out=%d cache=%d done=%v", promptTok, outTok, cacheRead, sawDone)
	}

	captured := <-capturedCh
	if captured.Method != http.MethodPost || captured.Path != "/v1beta/models/gemini-test-model:streamGenerateContent" {
		t.Fatalf("unexpected method/path: %s %s", captured.Method, captured.Path)
	}
	if captured.RawQuery != "alt=sse" {
		t.Fatalf("unexpected query: %q", captured.RawQuery)
	}
	if captured.APIKey != "gem-key" || captured.Auth != "" {
		t.Fatalf("unexpected auth headers: x-goog-api-key=%q authorization=%q", captured.APIKey, captured.Auth)
	}
	if !strings.Contains(captured.ContentType, "application/json") {
		t.Fatalf("unexpected content-type: %q", captured.ContentType)
	}
	body := captured.Body
	if _, hasModel := body["model"]; hasModel {
		t.Fatalf("gemini body must not carry model field: %+v", body)
	}
	sys := mustMap(t, body["systemInstruction"])
	sysParts := mustSlice(t, sys["parts"])
	if len(sysParts) != 1 || mustMap(t, sysParts[0])["text"] != "You are ruyi.\n\nFollow repo rules." {
		t.Fatalf("unexpected systemInstruction: %+v", sys)
	}
	contents := mustSlice(t, body["contents"])
	if len(contents) != 4 {
		t.Fatalf("expected 4 gemini contents, got %d: %+v", len(contents), contents)
	}
	user0 := mustMap(t, contents[0])
	if user0["role"] != "user" {
		t.Fatalf("unexpected user role: %+v", user0)
	}
	userParts := mustSlice(t, user0["parts"])
	if len(userParts) != 3 {
		t.Fatalf("expected 3 user parts, got %d: %+v", len(userParts), userParts)
	}
	if p := mustMap(t, userParts[0]); p["text"] != "look at this" {
		t.Fatalf("unexpected user text part: %+v", p)
	}
	inline, _ := mustMap(t, userParts[1])["inlineData"].(map[string]any)
	if inline["mimeType"] != "image/png" || inline["data"] != "QUJD" {
		t.Fatalf("unexpected inlineData part: %+v", userParts[1])
	}
	if p := mustMap(t, userParts[2]); p["text"] == nil || strings.Contains(p["text"].(string), "https://") {
		t.Fatalf("expected remote image text fallback, got %+v", p)
	}
	model1 := mustMap(t, contents[1])
	modelParts := mustSlice(t, model1["parts"])
	if model1["role"] != "model" || len(modelParts) != 3 {
		t.Fatalf("unexpected model content: %+v", model1)
	}
	if p := mustMap(t, modelParts[0]); p["text"] != "Reading now" {
		t.Fatalf("unexpected model text part: %+v", p)
	}
	fc, _ := mustMap(t, modelParts[1])["functionCall"].(map[string]any)
	fcArgs, _ := fc["args"].(map[string]any)
	if fc["name"] != "fs_read" || fcArgs["path"] != "a.go" {
		t.Fatalf("unexpected first functionCall part: %+v", modelParts[1])
	}
	fc2, _ := mustMap(t, modelParts[2])["functionCall"].(map[string]any)
	fc2Args, _ := fc2["args"].(map[string]any)
	if fc2["name"] != "shell" || fc2Args["cmd"] != "pwd" {
		t.Fatalf("unexpected second functionCall part: %+v", modelParts[2])
	}
	user2 := mustMap(t, contents[2])
	user2Parts := mustSlice(t, user2["parts"])
	if user2["role"] != "user" || len(user2Parts) != 2 {
		t.Fatalf("unexpected tool result content: %+v", user2)
	}
	fr, _ := mustMap(t, user2Parts[0])["functionResponse"].(map[string]any)
	frResp, _ := fr["response"].(map[string]any)
	if fr["name"] != "fs_read" || frResp["result"] != "package main" {
		t.Fatalf("unexpected functionResponse: %+v", user2Parts[0])
	}
	fr2, _ := mustMap(t, user2Parts[1])["functionResponse"].(map[string]any)
	fr2Resp, _ := fr2["response"].(map[string]any)
	if fr2["name"] != "shell" || fr2Resp["result"] != "more output" {
		t.Fatalf("unexpected second functionResponse: %+v", user2Parts[1])
	}
	model3 := mustMap(t, contents[3])
	if model3["role"] != "model" || mustMap(t, mustSlice(t, model3["parts"])[0])["text"] != "Done" {
		t.Fatalf("unexpected final model content: %+v", model3)
	}
	rawTools := mustSlice(t, body["tools"])
	if len(rawTools) != 1 {
		t.Fatalf("expected 1 tool group, got %+v", rawTools)
	}
	decls := mustSlice(t, mustMap(t, rawTools[0])["functionDeclarations"])
	if len(decls) != 1 {
		t.Fatalf("expected 1 function declaration, got %+v", decls)
	}
	decl := mustMap(t, decls[0])
	if decl["name"] != "fs_read" || decl["description"] != "Read a file" || mustMap(t, decl["parameters"])["type"] != "object" {
		t.Fatalf("unexpected function declaration: %+v", decl)
	}
	genCfg := mustMap(t, body["generationConfig"])
	if genCfg["maxOutputTokens"] != float64(1234) {
		t.Fatalf("unexpected generationConfig: %+v", genCfg)
	}
	rawBody, _ := json.Marshal(body)
	for _, leaked := range []string{"secret chain", "\"tool-call\"", "\"tool-result\"", "\"toolCallId\"", "\"reasoning\""} {
		if strings.Contains(string(rawBody), leaked) {
			t.Fatalf("gemini body leaked internal Ruyi field %s: %s", leaked, string(rawBody))
		}
	}
}

func TestGeminiStreamAssemblesToolCallsAndSyntheticIDs(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		writeGeminiSSE(w,
			`{"candidates":[{"content":{"role":"model","parts":[{"text":"Checking"}]}}]}`,
			`{"candidates":[{"content":{"role":"model","parts":[{"functionCall":{"name":"fs_read","args":{"path":"a.go"}}}]}}]}`,
			`{"candidates":[{"content":{"role":"model","parts":[{"functionCall":{"name":"shell","args":{"cmd":"ls"}}}]},"finishReason":"STOP"}],"usageMetadata":{"promptTokenCount":50,"candidatesTokenCount":22,"cachedContentTokenCount":5}}`,
		)
	}))
	defer srv.Close()

	c := &Client{ProviderName: "Gemini", BaseURL: srv.URL, APIKey: "gem-key", Protocol: "gemini"}
	var text strings.Builder
	var finish string
	var promptTok, outTok, cacheRead int
	var doneCalls []AssembledToolCall
	var deltas []ToolCallDelta
	doneCount := 0
	err := c.Stream(context.Background(), "gemini-test-model", []Message{{Role: "user", Content: "go"}}, "off", func(ch StreamChunk) {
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
	if doneCount != 1 || len(doneCalls) != 2 {
		t.Fatalf("expected one Done with 2 calls, done=%d calls=%+v", doneCount, doneCalls)
	}
	if doneCalls[0].ID != "call_1" || doneCalls[0].Name != "fs_read" || doneCalls[0].ArgumentsRaw != "{\"path\":\"a.go\"}" {
		t.Fatalf("unexpected call 0: %+v", doneCalls[0])
	}
	if doneCalls[1].ID != "call_2" || doneCalls[1].Name != "shell" || doneCalls[1].ArgumentsRaw != "{\"cmd\":\"ls\"}" {
		t.Fatalf("unexpected call 1: %+v", doneCalls[1])
	}
	if len(deltas) != 2 || deltas[0].ID != "call_1" || deltas[1].ID != "call_2" {
		t.Fatalf("expected deterministic synthetic tool deltas, got %+v", deltas)
	}
}

func TestGeminiStopReasonMapping(t *testing.T) {
	cases := []struct {
		reason       string
		hasToolCalls bool
		wantFinish   string
		wantCode     string
	}{
		{"STOP", false, "stop", ""},
		{"STOP", true, "tool_calls", ""},
		{"MAX_TOKENS", false, "length", ""},
		{"SAFETY", false, "", "CONTENT_FILTER"},
		{"RECITATION", false, "", "CONTENT_FILTER"},
		{"PROHIBITED_CONTENT", false, "", "CONTENT_FILTER"},
		{"MALFORMED_FUNCTION_CALL", false, "", "INVALID_REQUEST"},
		{"", false, "", ""},
	}
	for _, tc := range cases {
		finish, code := mapGeminiFinishReason(tc.reason, tc.hasToolCalls)
		if finish != tc.wantFinish || code != tc.wantCode {
			t.Fatalf("mapGeminiFinishReason(%q,%v)=(%q,%q), want (%q,%q)", tc.reason, tc.hasToolCalls, finish, code, tc.wantFinish, tc.wantCode)
		}
	}
}

func TestGeminiSafetyAndPromptBlockMapping(t *testing.T) {
	cases := []struct {
		name     string
		chunk    string
		wantCode string
	}{
		{"safety finish", `{"candidates":[{"finishReason":"SAFETY"}]}`, "CONTENT_FILTER"},
		{"recitation finish", `{"candidates":[{"finishReason":"RECITATION"}]}`, "CONTENT_FILTER"},
		{"prohibited finish", `{"candidates":[{"finishReason":"PROHIBITED_CONTENT"}]}`, "CONTENT_FILTER"},
		{"malformed call", `{"candidates":[{"finishReason":"MALFORMED_FUNCTION_CALL"}]}`, "INVALID_REQUEST"},
		{"prompt block", `{"promptFeedback":{"blockReason":"SAFETY"}}`, "CONTENT_FILTER"},
	}
	for _, tc := range cases {
		tc := tc
		t.Run(tc.name, func(t *testing.T) {
			srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
				writeGeminiSSE(w,
					`{"candidates":[{"content":{"role":"model","parts":[{"text":"before"}]}}]}`,
					tc.chunk,
					`{"candidates":[{"content":{"role":"model","parts":[{"text":"after"}]}}]}`,
				)
			}))
			defer srv.Close()
			c := &Client{ProviderName: "Gemini", BaseURL: srv.URL, APIKey: "gem-key", Protocol: "gemini"}
			var chunks []StreamChunk
			err := c.Stream(context.Background(), "gemini-test-model", nil, "off", func(ch StreamChunk) {
				chunks = append(chunks, ch)
			})
			var se *StreamError
			if !errors.As(err, &se) || se.Code != tc.wantCode {
				t.Fatalf("expected %s *StreamError, got %T: %v", tc.wantCode, err, err)
			}
			for _, ch := range chunks {
				if ch.Text == "after" || ch.Done {
					t.Fatalf("stream must return immediately on blocked finish, got chunk %+v", ch)
				}
			}
		})
	}
}

func TestGeminiMaxTokensOverrideAndAuth(t *testing.T) {
	c := &Client{Protocol: "gemini", MaxTokens: 1234}
	body := c.BuildGeminiBody("gemini-test-model", nil)
	if body.GenerationConfig == nil || body.GenerationConfig.MaxOutputTokens != 1234 {
		t.Fatalf("unexpected gemini body: %+v", body)
	}
	if got := (&Client{Protocol: "gemini"}).BuildGeminiBody("gemini-test-model", nil); got.GenerationConfig != nil {
		t.Fatalf("generationConfig must be omitted when MaxTokens is 0, got %+v", got.GenerationConfig)
	}
	noKey := &Client{ProviderName: "Gemini", BaseURL: "http://127.0.0.1:1", Protocol: "gemini"}
	err := noKey.Stream(context.Background(), "gemini-test-model", nil, "off", func(StreamChunk) {})
	var se *StreamError
	if !errors.As(err, &se) || se.Code != "AUTH" || !strings.HasPrefix(err.Error(), "AUTH:") {
		t.Fatalf("expected AUTH *StreamError for missing key, got %T: %v", err, err)
	}
}

func TestGeminiBuildBodyKeepsDuplicateSyntheticCallIDsAcrossTurns(t *testing.T) {
	c := &Client{Protocol: "gemini"}
	messages := []Message{
		{Role: "user", Content: "first"},
		{Role: "assistant", Content: []any{
			map[string]any{"type": "tool-call", "id": "call_1", "name": "fs_read", "argumentsRaw": `{"path":"a.go"}`},
		}},
		{Role: "tool-result", ToolCallID: "call_1", Content: "first result"},
		{Role: "assistant", Content: []any{
			map[string]any{"type": "tool-call", "id": "call_1", "name": "shell", "argumentsRaw": `{"cmd":"pwd"}`},
		}},
		{Role: "tool-result", ToolCallID: "call_1", Content: "second result"},
	}
	body := c.BuildGeminiBody("gemini-test-model", messages)
	if len(body.Contents) != 5 {
		t.Fatalf("expected 5 gemini contents, got %d: %+v", len(body.Contents), body.Contents)
	}
	callNames := []string{}
	responseNames := []string{}
	for _, content := range body.Contents {
		if len(content.Parts) != 1 {
			t.Fatalf("expected single part per content, got %+v", content)
		}
		part := content.Parts[0]
		if part.FunctionCall != nil {
			callNames = append(callNames, part.FunctionCall.Name)
		}
		if part.FunctionResponse != nil {
			responseNames = append(responseNames, part.FunctionResponse.Name)
		}
	}
	if strings.Join(callNames, ",") != "fs_read,shell" {
		t.Fatalf("expected both duplicate-id calls preserved, got %v (contents=%+v)", callNames, body.Contents)
	}
	if strings.Join(responseNames, ",") != "fs_read,shell" {
		t.Fatalf("expected tool results matched per turn, got %v (contents=%+v)", responseNames, body.Contents)
	}
}

func TestGeminiHTTPErrorMapping(t *testing.T) {
	cases := []struct {
		name       string
		status     int
		retryAfter string
		body       string
		wantCode   string
	}{
		{"rate limited", 429, "12", `{"error":{"code":429,"message":"Resource has been exhausted","status":"RESOURCE_EXHAUSTED"}}`, "RATE_LIMITED"},
		{"auth", 401, "", `{"error":{"code":401,"message":"API key not valid","status":"UNAUTHENTICATED"}}`, "AUTH"},
		{"forbidden", 403, "", `{"error":{"code":403,"message":"Permission denied","status":"PERMISSION_DENIED"}}`, "AUTH"},
		{"server", 500, "", `{"error":{"code":500,"message":"Internal error","status":"INTERNAL"}}`, "TRANSPORT"},
		{"unavailable", 503, "", `{"error":{"code":503,"message":"Service unavailable","status":"UNAVAILABLE"}}`, "TRANSPORT"},
		{"gateway timeout", 504, "", "gateway timeout", "TIMEOUT"},
		{"request timeout", 408, "", "request timeout", "TIMEOUT"},
		{"context", 400, "", `{"error":{"code":400,"message":"The input token count (1200000) exceeds the maximum number of tokens allowed (1048576).","status":"INVALID_ARGUMENT"}}`, "CONTEXT_WINDOW_EXCEEDED"},
		{"invalid", 400, "", `{"error":{"code":400,"message":"Invalid JSON payload received","status":"INVALID_ARGUMENT"}}`, "INVALID_REQUEST"},
	}
	for _, tc := range cases {
		tc := tc
		t.Run(tc.name, func(t *testing.T) {
			srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				if r.URL.Path != "/v1beta/models/gemini-test-model:streamGenerateContent" {
					t.Errorf("unexpected path: %s", r.URL.Path)
				}
				if tc.retryAfter != "" {
					w.Header().Set("Retry-After", tc.retryAfter)
				}
				w.WriteHeader(tc.status)
				_, _ = w.Write([]byte(tc.body))
			}))
			defer srv.Close()
			c := &Client{ProviderName: "Gemini", BaseURL: srv.URL, APIKey: "gem-key", Protocol: "gemini"}
			err := c.Stream(context.Background(), "gemini-test-model", nil, "off", func(StreamChunk) {})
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

func TestGeminiStreamErrorEventMapping(t *testing.T) {
	cases := []struct {
		name     string
		event    string
		wantCode string
	}{
		{"rate limit", `{"error":{"code":429,"message":"Resource has been exhausted","status":"RESOURCE_EXHAUSTED"}}`, "RATE_LIMITED"},
		{"server", `{"error":{"code":500,"message":"Internal error","status":"INTERNAL"}}`, "TRANSPORT"},
		{"unavailable", `{"error":{"code":503,"message":"Service unavailable","status":"UNAVAILABLE"}}`, "TRANSPORT"},
		{"auth", `{"error":{"code":401,"message":"API key not valid","status":"UNAUTHENTICATED"}}`, "AUTH"},
		{"permission", `{"error":{"code":403,"message":"Permission denied","status":"PERMISSION_DENIED"}}`, "AUTH"},
		{"timeout", `{"error":{"code":504,"message":"Deadline exceeded","status":"DEADLINE_EXCEEDED"}}`, "TIMEOUT"},
		{"context", `{"error":{"code":400,"message":"The input token count (1200000) exceeds the maximum number of tokens allowed (1048576).","status":"INVALID_ARGUMENT"}}`, "CONTEXT_WINDOW_EXCEEDED"},
		{"content filter", `{"error":{"code":400,"message":"The response was blocked due to safety","status":"INVALID_ARGUMENT"}}`, "CONTENT_FILTER"},
		{"invalid", `{"error":{"code":400,"message":"Invalid JSON payload received","status":"INVALID_ARGUMENT"}}`, "INVALID_REQUEST"},
	}
	for _, tc := range cases {
		tc := tc
		t.Run(tc.name, func(t *testing.T) {
			srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
				writeGeminiSSE(w,
					`{"candidates":[{"content":{"role":"model","parts":[{"text":"before"}]}}]}`,
					tc.event,
					`{"candidates":[{"content":{"role":"model","parts":[{"text":"after"}]}}]}`,
				)
			}))
			defer srv.Close()
			c := &Client{ProviderName: "Gemini", BaseURL: srv.URL, APIKey: "gem-key", Protocol: "gemini"}
			var chunks []StreamChunk
			err := c.Stream(context.Background(), "gemini-test-model", nil, "off", func(ch StreamChunk) {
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

func TestGeminiIdleTimeoutCancelsStalledStream(t *testing.T) {
	canceled := make(chan struct{})
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		writeGeminiSSE(w,
			`{"candidates":[{"content":{"role":"model","parts":[{"text":"hi"}]}}]}`,
		)
		select {
		case <-r.Context().Done():
			close(canceled)
		case <-time.After(3 * time.Second):
		}
	}))
	defer srv.Close()
	c := &Client{ProviderName: "Gemini", BaseURL: srv.URL, APIKey: "gem-key", Protocol: "gemini", StreamIdleTimeout: 60 * time.Millisecond}
	start := time.Now()
	err := c.Stream(context.Background(), "gemini-test-model", []Message{{Role: "user", Content: "hi"}}, "off", func(StreamChunk) {})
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
