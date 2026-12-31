package adapter

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"

	"ruyi.local/host/provider"
)

type anthropicCapturedRequest struct {
	Model     string `json:"model"`
	MaxTokens int    `json:"max_tokens"`
	System    []struct {
		Type         string         `json:"type"`
		Text         string         `json:"text"`
		CacheControl map[string]any `json:"cache_control"`
	} `json:"system"`
	Stream   bool `json:"stream"`
	Messages []struct {
		Role    string           `json:"role"`
		Content []map[string]any `json:"content"`
	} `json:"messages"`
	Tools []struct {
		Name         string         `json:"name"`
		Description  string         `json:"description"`
		InputSchema  map[string]any `json:"input_schema"`
		CacheControl map[string]any `json:"cache_control"`
	} `json:"tools"`
}

func writeAnthropicSSE(w http.ResponseWriter, events ...string) {
	w.Header().Set("Content-Type", "text/event-stream")
	flusher, _ := w.(http.Flusher)
	for _, evt := range events {
		_, _ = w.Write([]byte(evt))
		if flusher != nil {
			flusher.Flush()
		}
	}
}

func TestAnthropicStreamTextRequestConversionAndUsage(t *testing.T) {
	var mu sync.Mutex
	var captured anthropicCapturedRequest
	var gotPath, gotMethod, gotAPIKey, gotVersion, gotAuth, gotContentType string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		gotPath, gotMethod = r.URL.Path, r.Method
		gotAPIKey = r.Header.Get("x-api-key")
		gotVersion = r.Header.Get("anthropic-version")
		gotAuth = r.Header.Get("Authorization")
		gotContentType = r.Header.Get("Content-Type")
		if err := json.NewDecoder(r.Body).Decode(&captured); err != nil {
			t.Errorf("decode anthropic body: %v", err)
		}
		mu.Unlock()
		writeAnthropicSSE(w,
			"event: message_start\ndata: {\"type\":\"message_start\",\"message\":{\"id\":\"msg_1\",\"type\":\"message\",\"role\":\"assistant\",\"content\":[],\"usage\":{\"input_tokens\":120,\"cache_read_input_tokens\":30,\"cache_creation_input_tokens\":5,\"output_tokens\":1}}}\n\n",
			"event: content_block_start\ndata: {\"type\":\"content_block_start\",\"index\":0,\"content_block\":{\"type\":\"text\",\"text\":\"\"}}\n\n",
			"event: content_block_delta\ndata: {\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"text_delta\",\"text\":\"Hello\"}}\n\n",
			"event: content_block_delta\ndata: {\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"text_delta\",\"text\":\" world\"}}\n\n",
			"event: content_block_stop\ndata: {\"type\":\"content_block_stop\",\"index\":0}\n\n",
			"event: message_delta\ndata: {\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\"end_turn\",\"stop_sequence\":null},\"usage\":{\"output_tokens\":7}}\n\n",
			"event: message_stop\ndata: {\"type\":\"message_stop\"}\n\n",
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
		}},
		{Role: "assistant", Content: []any{
			map[string]any{"type": "reasoning", "thinking": "secret chain"},
			map[string]any{"type": "text", "text": "Reading now"},
			map[string]any{"type": "tool-call", "id": "toolu_1", "name": "fs_read", "argumentsRaw": "{\"path\":\"a.go\"}"},
		}},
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

	c := &Client{ProviderName: "Anthropic", BaseURL: srv.URL, APIKey: "sk-ant-test", Protocol: "anthropic"}
	var text strings.Builder
	var finish string
	var promptTok, outTok, cacheRead, cacheWrite int
	var sawDone bool
	var doneCalls []AssembledToolCall
	var chunks []StreamChunk
	err := c.Stream(context.Background(), "claude-sonnet-4-5", messages, "off", func(ch StreamChunk) {
		chunks = append(chunks, ch)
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
		if ch.CacheWrite > 0 {
			cacheWrite = ch.CacheWrite
		}
		if ch.Done {
			sawDone = true
			doneCalls = ch.ToolCalls
		}
	}, tools...)
	if err != nil {
		t.Fatalf("Stream failed: %v", err)
	}
	if text.String() != "Hello world" || finish != "stop" || promptTok != 155 || cacheRead != 30 || cacheWrite != 5 || outTok != 7 {
		t.Fatalf("unexpected stream outcome: text=%q finish=%q prompt=%d cacheRead=%d cacheWrite=%d out=%d", text.String(), finish, promptTok, cacheRead, cacheWrite, outTok)
	}
	if !sawDone || len(doneCalls) != 0 {
		t.Fatalf("expected Done with no tool calls, sawDone=%v calls=%+v", sawDone, doneCalls)
	}
	if len(chunks) == 0 || !chunks[len(chunks)-1].Done {
		t.Fatalf("expected final Done chunk, got %+v", chunks)
	}

	mu.Lock()
	defer mu.Unlock()
	if gotMethod != http.MethodPost || gotPath != "/v1/messages" {
		t.Fatalf("unexpected method/path: %s %s", gotMethod, gotPath)
	}
	if gotAPIKey != "sk-ant-test" || gotVersion != "2023-06-01" || gotAuth != "" {
		t.Fatalf("unexpected headers: x-api-key=%q anthropic-version=%q authorization=%q", gotAPIKey, gotVersion, gotAuth)
	}
	if !strings.Contains(gotContentType, "application/json") {
		t.Fatalf("unexpected content-type: %q", gotContentType)
	}
	if captured.Model != "claude-sonnet-4-5" || captured.MaxTokens != 8192 || !captured.Stream {
		t.Fatalf("unexpected body meta: %+v", captured)
	}
	if len(captured.System) != 1 || captured.System[0].Type != "text" || captured.System[0].Text != "You are ruyi.\n\nFollow repo rules." {
		t.Fatalf("unexpected system: %+v", captured.System)
	}
	if captured.System[0].CacheControl["type"] != "ephemeral" {
		t.Fatalf("expected system cache breakpoint, got %+v", captured.System[0].CacheControl)
	}
	// The final assistant text block carries the moving conversation breakpoint.
	lastMsg := captured.Messages[len(captured.Messages)-1]
	lastBlock := lastMsg.Content[len(lastMsg.Content)-1]
	if lastBlock["cache_control"] == nil {
		t.Fatalf("expected conversation cache breakpoint on final block, got %+v", lastBlock)
	}
	if len(captured.Messages) != 4 {
		t.Fatalf("expected 4 anthropic messages, got %d: %+v", len(captured.Messages), captured.Messages)
	}
	// user: text + base64 image + text fallback for remote URL
	if captured.Messages[0].Role != "user" || len(captured.Messages[0].Content) != 3 {
		t.Fatalf("unexpected user message: %+v", captured.Messages[0])
	}
	if captured.Messages[0].Content[0]["type"] != "text" || captured.Messages[0].Content[0]["text"] != "look at this" {
		t.Fatalf("unexpected first user block: %+v", captured.Messages[0].Content[0])
	}
	img := captured.Messages[0].Content[1]
	src, _ := img["source"].(map[string]any)
	if img["type"] != "image" || src["type"] != "base64" || src["media_type"] != "image/png" || src["data"] != "QUJD" {
		t.Fatalf("unexpected converted image block: %+v", img)
	}
	if captured.Messages[0].Content[2]["type"] != "text" || !strings.Contains(fmt.Sprint(captured.Messages[0].Content[2]["text"]), "image omitted") {
		t.Fatalf("expected remote image text fallback, got %+v", captured.Messages[0].Content[2])
	}
	// assistant: text + tool_use, reasoning omitted
	assistant := captured.Messages[1]
	if assistant.Role != "assistant" || len(assistant.Content) != 2 {
		t.Fatalf("unexpected assistant message: %+v", assistant)
	}
	if assistant.Content[0]["type"] != "text" || assistant.Content[0]["text"] != "Reading now" {
		t.Fatalf("unexpected assistant text block: %+v", assistant.Content[0])
	}
	toolUse := assistant.Content[1]
	input, _ := toolUse["input"].(map[string]any)
	if toolUse["type"] != "tool_use" || toolUse["id"] != "toolu_1" || toolUse["name"] != "fs_read" || input["path"] != "a.go" {
		t.Fatalf("unexpected tool_use block: %+v", toolUse)
	}
	// consecutive tool results merge into one user message
	merged := captured.Messages[2]
	if merged.Role != "user" || len(merged.Content) != 2 {
		t.Fatalf("expected merged tool_result user message, got %+v", merged)
	}
	if merged.Content[0]["type"] != "tool_result" || merged.Content[0]["tool_use_id"] != "toolu_1" || merged.Content[0]["content"] != "package main" {
		t.Fatalf("unexpected first tool_result: %+v", merged.Content[0])
	}
	if merged.Content[1]["type"] != "tool_result" || merged.Content[1]["tool_use_id"] != "toolu_2" || merged.Content[1]["content"] != "more output" {
		t.Fatalf("unexpected second tool_result: %+v", merged.Content[1])
	}
	if captured.Messages[3].Role != "assistant" || len(captured.Messages[3].Content) != 1 || captured.Messages[3].Content[0]["text"] != "Done" {
		t.Fatalf("unexpected final assistant message: %+v", captured.Messages[3])
	}
	if len(captured.Tools) != 1 || captured.Tools[0].Name != "fs_read" || captured.Tools[0].Description != "Read a file" {
		t.Fatalf("unexpected tools: %+v", captured.Tools)
	}
	if captured.Tools[0].InputSchema["type"] != "object" {
		t.Fatalf("unexpected input_schema: %+v", captured.Tools[0].InputSchema)
	}
	raw, _ := json.Marshal(captured)
	if strings.Contains(string(raw), "secret chain") || strings.Contains(string(raw), "tool-call") || strings.Contains(string(raw), "tool-result") {
		t.Fatalf("anthropic body leaked internal Ruyi fields: %s", string(raw))
	}
}

func TestAnthropicStreamAssemblesToolUsePartialJSON(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		writeAnthropicSSE(w,
			"event: message_start\ndata: {\"type\":\"message_start\",\"message\":{\"id\":\"msg_2\",\"usage\":{\"input_tokens\":50,\"output_tokens\":1}}}\n\n",
			"event: content_block_start\ndata: {\"type\":\"content_block_start\",\"index\":0,\"content_block\":{\"type\":\"text\",\"text\":\"\"}}\n\n",
			"event: content_block_delta\ndata: {\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"text_delta\",\"text\":\"Checking\"}}\n\n",
			"event: content_block_stop\ndata: {\"type\":\"content_block_stop\",\"index\":0}\n\n",
			"event: content_block_start\ndata: {\"type\":\"content_block_start\",\"index\":1,\"content_block\":{\"type\":\"tool_use\",\"id\":\"toolu_A\",\"name\":\"fs_read\",\"input\":{}}}\n\n",
			"event: content_block_delta\ndata: {\"type\":\"content_block_delta\",\"index\":1,\"delta\":{\"type\":\"input_json_delta\",\"partial_json\":\"{\\\"path\\\":\\\"a\"}}\n\n",
			"event: content_block_delta\ndata: {\"type\":\"content_block_delta\",\"index\":1,\"delta\":{\"type\":\"input_json_delta\",\"partial_json\":\".go\\\"}\"}}\n\n",
			"event: content_block_stop\ndata: {\"type\":\"content_block_stop\",\"index\":1}\n\n",
			"event: content_block_start\ndata: {\"type\":\"content_block_start\",\"index\":2,\"content_block\":{\"type\":\"tool_use\",\"id\":\"toolu_B\",\"name\":\"shell\",\"input\":{}}}\n\n",
			"event: content_block_delta\ndata: {\"type\":\"content_block_delta\",\"index\":2,\"delta\":{\"type\":\"input_json_delta\",\"partial_json\":\"{\\\"cmd\\\":\\\"ls\\\"}\"}}\n\n",
			"event: content_block_stop\ndata: {\"type\":\"content_block_stop\",\"index\":2}\n\n",
			"event: message_delta\ndata: {\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\"tool_use\"},\"usage\":{\"output_tokens\":22}}\n\n",
			"event: message_stop\ndata: {\"type\":\"message_stop\"}\n\n",
		)
	}))
	defer srv.Close()

	c := &Client{ProviderName: "Anthropic", BaseURL: srv.URL, APIKey: "sk-ant-test", Protocol: "anthropic"}
	var text strings.Builder
	var finish string
	var outTok int
	var doneCalls []AssembledToolCall
	var deltas []ToolCallDelta
	doneCount := 0
	err := c.Stream(context.Background(), "claude-sonnet-4-5", []Message{{Role: "user", Content: "go"}}, "off", func(ch StreamChunk) {
		text.WriteString(ch.Text)
		if ch.FinishReason != "" {
			finish = ch.FinishReason
		}
		if ch.OutputTokens > 0 {
			outTok = ch.OutputTokens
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
	if text.String() != "Checking" || finish != "tool_calls" || outTok != 22 {
		t.Fatalf("unexpected stream outcome: text=%q finish=%q out=%d", text.String(), finish, outTok)
	}
	if doneCount != 1 {
		t.Fatalf("expected exactly one Done chunk, got %d", doneCount)
	}
	if len(doneCalls) != 2 {
		t.Fatalf("expected 2 tool calls, got %+v", doneCalls)
	}
	if doneCalls[0].ID != "toolu_A" || doneCalls[0].Name != "fs_read" || doneCalls[0].ArgumentsRaw != "{\"path\":\"a.go\"}" {
		t.Fatalf("unexpected call 0: %+v", doneCalls[0])
	}
	if doneCalls[1].ID != "toolu_B" || doneCalls[1].Name != "shell" || doneCalls[1].ArgumentsRaw != "{\"cmd\":\"ls\"}" {
		t.Fatalf("unexpected call 1: %+v", doneCalls[1])
	}
	sawPartial := false
	for _, d := range deltas {
		if d.ID == "toolu_A" && d.Name == "fs_read" {
			sawPartial = true
		}
	}
	if !sawPartial {
		t.Fatalf("expected tool_use start delta to carry id/name, got %+v", deltas)
	}
}

func TestAnthropicStreamThinkingMaxTokensAndCleanEOF(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		// No message_stop: clean EOF must still flush Done with assembled calls.
		writeAnthropicSSE(w,
			"event: content_block_start\ndata: {\"type\":\"content_block_start\",\"index\":0,\"content_block\":{\"type\":\"thinking\",\"thinking\":\"\"}}\n\n",
			"event: content_block_delta\ndata: {\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"thinking_delta\",\"thinking\":\"plan\"}}\n\n",
			"event: content_block_delta\ndata: {\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"signature_delta\",\"signature\":\"sig\"}}\n\n",
			"event: content_block_stop\ndata: {\"type\":\"content_block_stop\",\"index\":0}\n\n",
			"event: message_delta\ndata: {\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\"max_tokens\"},\"usage\":{\"output_tokens\":64}}\n\n",
		)
	}))
	defer srv.Close()

	c := &Client{ProviderName: "Anthropic", BaseURL: srv.URL, APIKey: "sk-ant-test", Protocol: "anthropic"}
	var reasoning strings.Builder
	var finish string
	var outTok int
	sawDone := false
	if err := c.Stream(context.Background(), "claude-sonnet-4-5", []Message{{Role: "user", Content: "hi"}}, "off", func(ch StreamChunk) {
		reasoning.WriteString(ch.Reasoning)
		if ch.FinishReason != "" {
			finish = ch.FinishReason
		}
		if ch.OutputTokens > 0 {
			outTok = ch.OutputTokens
		}
		if ch.Done {
			sawDone = true
		}
	}); err != nil {
		t.Fatalf("Stream failed: %v", err)
	}
	if reasoning.String() != "plan" || finish != "length" || outTok != 64 || !sawDone {
		t.Fatalf("unexpected outcome: reasoning=%q finish=%q out=%d done=%v", reasoning.String(), finish, outTok, sawDone)
	}
}

func TestAnthropicStopReasonMapping(t *testing.T) {
	cases := map[string]string{
		"end_turn":      "stop",
		"stop_sequence": "stop",
		"max_tokens":    "length",
		"tool_use":      "tool_calls",
		"":              "",
	}
	for in, want := range cases {
		if got := mapAnthropicStopReason(in); got != want {
			t.Fatalf("mapAnthropicStopReason(%q)=%q, want %q", in, got, want)
		}
	}
}

func TestAnthropicExtendedThinkingRequestAndReplay(t *testing.T) {
	c := &Client{ProviderName: "Anthropic", Protocol: "anthropic", ThinkingFormat: provider.ThinkingAnthropicBudget}
	messages := []Message{
		{Role: "user", Content: "investigate"},
		{Role: "assistant", Content: []any{
			map[string]any{"type": "reasoning", "thinking": "look at the log", "signature": "sig_1"},
			map[string]any{"type": "text", "text": "Reading"},
			map[string]any{"type": "tool-call", "id": "toolu_1", "name": "read", "argumentsRaw": `{"path":"a.go"}`},
		}},
		{Role: "tool-result", ToolCallID: "toolu_1", Content: "package main"},
	}

	body := c.BuildAnthropicBodyWithThinking("claude-sonnet-4-5", messages, "high")
	if body.Thinking == nil || body.Thinking.Type != "enabled" || body.Thinking.BudgetTokens != 4096 {
		t.Fatalf("mode high: thinking=%+v, want enabled budget 4096", body.Thinking)
	}
	if body.MaxTokens <= body.Thinking.BudgetTokens {
		t.Fatalf("max_tokens=%d must exceed thinking budget %d", body.MaxTokens, body.Thinking.BudgetTokens)
	}
	assistant := body.Messages[1]
	if len(assistant.Content) != 3 {
		t.Fatalf("assistant blocks = %+v, want thinking + text + tool_use", assistant.Content)
	}
	thinking, _ := assistant.Content[0].(map[string]any)
	if thinking["type"] != "thinking" || thinking["thinking"] != "look at the log" || thinking["signature"] != "sig_1" {
		t.Fatalf("unexpected replayed thinking block: %+v", thinking)
	}

	// With thinking off or auto, the thinking parameter is omitted and prior
	// reasoning blocks are not replayed (Anthropic rejects them).
	for _, mode := range []string{"off", "auto", ""} {
		off := c.BuildAnthropicBodyWithThinking("claude-sonnet-4-5", messages, mode)
		if off.Thinking != nil {
			t.Fatalf("mode %q: unexpected thinking param %+v", mode, off.Thinking)
		}
		if len(off.Messages[1].Content) != 2 {
			t.Fatalf("mode %q: reasoning should be omitted, got %+v", mode, off.Messages[1].Content)
		}
	}

	// Unsigned reasoning (e.g. replayed from a non-Anthropic provider) is never
	// sent back as a thinking block.
	unsigned := []Message{
		{Role: "user", Content: "hi"},
		{Role: "assistant", Content: []any{
			map[string]any{"type": "reasoning", "thinking": "no signature"},
			map[string]any{"type": "text", "text": "Done"},
		}},
	}
	ub := c.BuildAnthropicBodyWithThinking("claude-sonnet-4-5", unsigned, "high")
	if len(ub.Messages[1].Content) != 1 || ub.Messages[1].Content[0].(map[string]any)["type"] != "text" {
		t.Fatalf("unsigned reasoning must be omitted, got %+v", ub.Messages[1].Content)
	}
}

func TestAnthropicStreamCapturesThinkingSignature(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		writeAnthropicSSE(w,
			"event: content_block_start\ndata: {\"type\":\"content_block_start\",\"index\":0,\"content_block\":{\"type\":\"thinking\",\"thinking\":\"\"}}\n\n",
			"event: content_block_delta\ndata: {\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"thinking_delta\",\"thinking\":\"think \"}}\n\n",
			"event: content_block_delta\ndata: {\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"signature_delta\",\"signature\":\"sig_a\"}}\n\n",
			"event: content_block_delta\ndata: {\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"thinking_delta\",\"thinking\":\"more\"}}\n\n",
			"event: content_block_delta\ndata: {\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"signature_delta\",\"signature\":\"sig_b\"}}\n\n",
			"event: message_delta\ndata: {\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\"end_turn\"},\"usage\":{\"output_tokens\":5}}\n\n",
			"event: message_stop\ndata: {\"type\":\"message_stop\"}\n\n",
		)
	}))
	defer srv.Close()

	c := &Client{ProviderName: "Anthropic", BaseURL: srv.URL, APIKey: "sk-ant-test", Protocol: "anthropic", ThinkingFormat: provider.ThinkingAnthropicBudget}
	var reasoning, signature strings.Builder
	if err := c.Stream(context.Background(), "claude-sonnet-4-5", []Message{{Role: "user", Content: "hi"}}, "high", func(ch StreamChunk) {
		reasoning.WriteString(ch.Reasoning)
		signature.WriteString(ch.Signature)
	}); err != nil {
		t.Fatalf("Stream failed: %v", err)
	}
	if reasoning.String() != "think more" || signature.String() != "sig_asig_b" {
		t.Fatalf("reasoning=%q signature=%q, want %q / %q", reasoning.String(), signature.String(), "think more", "sig_asig_b")
	}
}

func TestAnthropicInvalidThinkingModeIsRejected(t *testing.T) {
	c := &Client{ProviderName: "Anthropic", BaseURL: "http://127.0.0.1:1", APIKey: "sk-ant-test", Protocol: "anthropic", ThinkingFormat: provider.ThinkingAnthropicBudget}
	err := c.Stream(context.Background(), "claude-sonnet-4-5", nil, "turbo", func(StreamChunk) {})
	var se *StreamError
	if !errors.As(err, &se) || se.Code != "INVALID_REQUEST" || !strings.Contains(se.Message, "thinkingMode") {
		t.Fatalf("expected INVALID_REQUEST *StreamError for invalid thinkingMode, got %T: %v", err, err)
	}
}

func TestAnthropicMaxTokensOverrideAndAuth(t *testing.T) {
	c := &Client{Protocol: "anthropic", MaxTokens: 1234}
	body := c.BuildAnthropicBody("claude-sonnet-4-5", nil)
	if body.MaxTokens != 1234 || !body.Stream {
		t.Fatalf("unexpected anthropic body: %+v", body)
	}
	if got := (&Client{Protocol: "anthropic"}).BuildAnthropicBody("m", nil).MaxTokens; got != defaultAnthropicMaxTokens {
		t.Fatalf("default anthropic max_tokens=%d, want %d", got, defaultAnthropicMaxTokens)
	}
	noKey := &Client{ProviderName: "Anthropic", BaseURL: "http://127.0.0.1:1", Protocol: "anthropic"}
	err := noKey.Stream(context.Background(), "claude-sonnet-4-5", nil, "off", func(StreamChunk) {})
	var se *StreamError
	if !errors.As(err, &se) || se.Code != "AUTH" || !strings.HasPrefix(err.Error(), "AUTH:") {
		t.Fatalf("expected AUTH *StreamError for missing key, got %T: %v", err, err)
	}
}

func countAnthropicCacheBreakpoints(body anthropicRequest) int {
	count := 0
	for _, raw := range body.System {
		if block, ok := raw.(map[string]any); ok {
			if _, has := block["cache_control"]; has {
				count++
			}
		}
	}
	for _, tool := range body.Tools {
		if tool.CacheControl != nil {
			count++
		}
	}
	for _, m := range body.Messages {
		for _, raw := range m.Content {
			if block, ok := raw.(map[string]any); ok {
				if _, has := block["cache_control"]; has {
					count++
				}
			}
		}
	}
	return count
}

func TestAnthropicPromptCacheBreakpointPlacement(t *testing.T) {
	c := &Client{ProviderName: "Anthropic", Protocol: "anthropic"}
	tool := ToolSchema{Type: "function"}
	tool.Function.Name = "read"
	tool.Function.Parameters = map[string]any{"type": "object"}

	// System + tools + messages: the system breakpoint covers tools and system,
	// and the final message block extends the cache over the conversation.
	body := c.BuildAnthropicBody("claude-sonnet-4-5", []Message{
		{Role: "system", Content: "You are ruyi."},
		{Role: "user", Content: "hello"},
	}, tool)
	if len(body.System) != 1 || len(body.Tools) != 1 {
		t.Fatalf("unexpected body: %+v", body)
	}
	if body.Tools[0].CacheControl != nil {
		t.Fatalf("tools should be cached via the system breakpoint, got %+v", body.Tools[0].CacheControl)
	}
	if got := countAnthropicCacheBreakpoints(body); got != 2 {
		t.Fatalf("cache breakpoints = %d, want 2", got)
	}

	// Without a system prompt on a multi-turn conversation, the last tool is
	// marked so tool schemas still cache, plus rolling message boundaries (up
	// to Anthropic's four-breakpoint cap including the tool breakpoint).
	noSystem := c.BuildAnthropicBody("claude-sonnet-4-5", []Message{
		{Role: "user", Content: "first"},
		{Role: "assistant", Content: "reply"},
		{Role: "user", Content: "second"},
	}, tool)
	if noSystem.Tools[0].CacheControl == nil || noSystem.Tools[0].CacheControl.Type != "ephemeral" {
		t.Fatalf("expected last tool cache breakpoint, got %+v", noSystem.Tools[0])
	}
	last := noSystem.Messages[len(noSystem.Messages)-1]
	if last.Content[len(last.Content)-1].(map[string]any)["cache_control"] == nil {
		t.Fatalf("expected final message cache breakpoint, got %+v", last)
	}
	for i, msg := range noSystem.Messages {
		if msg.Content[len(msg.Content)-1].(map[string]any)["cache_control"] == nil {
			t.Fatalf("expected rolling cache breakpoint on message %d, got %+v", i, msg)
		}
	}
	if got := countAnthropicCacheBreakpoints(noSystem); got != 4 {
		t.Fatalf("cache breakpoints without system = %d, want 4", got)
	}

	// Longer histories keep at most three message breakpoints (plus system).
	long := c.BuildAnthropicBody("claude-sonnet-4-5", []Message{
		{Role: "system", Content: "You are ruyi."},
		{Role: "user", Content: "one"},
		{Role: "assistant", Content: "two"},
		{Role: "user", Content: "three"},
		{Role: "assistant", Content: "four"},
		{Role: "user", Content: "five"},
	})
	if got := countAnthropicCacheBreakpoints(long); got != 4 {
		t.Fatalf("anthropic breakpoints on long history = %d, want 4 (system + 3 messages)", got)
	}
	if first := long.Messages[0]; first.Content[len(first.Content)-1].(map[string]any)["cache_control"] != nil {
		t.Fatalf("oldest message must not consume a breakpoint: %+v", first)
	}

	// Single-shot systemless requests (compaction summaries) are never reused,
	// so they must not pay a cache write.
	oneShot := c.BuildAnthropicBody("claude-sonnet-4-5", []Message{
		{Role: "user", Content: "summarize this once"},
	})
	if got := countAnthropicCacheBreakpoints(oneShot); got != 0 {
		t.Fatalf("single-shot cache breakpoints = %d, want 0", got)
	}

	// Thinking blocks are never mutated by cache breakpoints because that would
	// invalidate their signature.
	msgs := []anthropicMessage{{
		Role: "assistant",
		Content: []any{
			map[string]any{"type": "text", "text": "answer"},
			map[string]any{"type": "thinking", "thinking": "chain", "signature": "sig"},
		},
	}}
	if !attachAnthropicMessageCache(msgs) {
		t.Fatal("expected a cacheable block")
	}
	if msgs[0].Content[0].(map[string]any)["cache_control"] == nil {
		t.Fatalf("expected text block breakpoint, got %+v", msgs[0].Content[0])
	}
	if _, mutated := msgs[0].Content[1].(map[string]any)["cache_control"]; mutated {
		t.Fatalf("thinking block must not be mutated: %+v", msgs[0].Content[1])
	}
}

func TestAnthropicHTTPErrorMapping(t *testing.T) {
	cases := []struct {
		name       string
		status     int
		retryAfter string
		body       string
		wantCode   string
		wantText   string
	}{
		{"rate limited", 429, "12", "{\"type\":\"error\",\"error\":{\"type\":\"rate_limit_error\",\"message\":\"rate limited\"}}", "RATE_LIMITED", "HTTP_429 (retry-after=12):"},
		{"auth", 401, "", "{\"type\":\"error\",\"error\":{\"type\":\"authentication_error\",\"message\":\"invalid x-api-key\"}}", "AUTH", "HTTP_401:"},
		{"forbidden", 403, "", "{\"type\":\"error\",\"error\":{\"type\":\"permission_error\",\"message\":\"forbidden\"}}", "AUTH", "HTTP_403:"},
		{"overloaded", 529, "", "{\"type\":\"error\",\"error\":{\"type\":\"overloaded_error\",\"message\":\"Overloaded\"}}", "TRANSPORT", "HTTP_529:"},
		{"server", 500, "", "{\"type\":\"error\",\"error\":{\"type\":\"api_error\",\"message\":\"internal server error\"}}", "TRANSPORT", "HTTP_500:"},
		{"gateway timeout", 504, "", "gateway timeout", "TIMEOUT", "HTTP_504:"},
		{"request timeout", 408, "", "request timeout", "TIMEOUT", "HTTP_408:"},
		{"context", 400, "", "{\"type\":\"error\",\"error\":{\"type\":\"invalid_request_error\",\"message\":\"prompt is too long: 205000 tokens > 200000 maximum\"}}", "CONTEXT_WINDOW_EXCEEDED", "HTTP_400:"},
		{"invalid", 400, "", "{\"type\":\"error\",\"error\":{\"type\":\"invalid_request_error\",\"message\":\"messages: roles must alternate\"}}", "INVALID_REQUEST", "HTTP_400:"},
	}
	for _, tc := range cases {
		tc := tc
		t.Run(tc.name, func(t *testing.T) {
			srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				if r.URL.Path != "/v1/messages" {
					t.Errorf("expected /v1/messages, got %s", r.URL.Path)
				}
				if tc.retryAfter != "" {
					w.Header().Set("Retry-After", tc.retryAfter)
				}
				w.WriteHeader(tc.status)
				_, _ = w.Write([]byte(tc.body))
			}))
			defer srv.Close()
			c := &Client{ProviderName: "Anthropic", BaseURL: srv.URL, APIKey: "sk-ant-test", Protocol: "anthropic"}
			err := c.Stream(context.Background(), "claude-sonnet-4-5", nil, "off", func(StreamChunk) {})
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

func TestAnthropicStreamErrorEventMapping(t *testing.T) {
	cases := []struct {
		name     string
		errType  string
		message  string
		wantCode string
	}{
		{"rate limit", "rate_limit_error", "Number of requests has exceeded your rate limit", "RATE_LIMITED"},
		{"overloaded", "overloaded_error", "Overloaded", "TRANSPORT"},
		{"api", "api_error", "Internal server error", "TRANSPORT"},
		{"auth", "authentication_error", "invalid x-api-key", "AUTH"},
		{"permission", "permission_error", "not allowed", "AUTH"},
		{"timeout", "timeout_error", "request timed out", "TIMEOUT"},
		{"context", "invalid_request_error", "prompt is too long: 205000 tokens > 200000 maximum", "CONTEXT_WINDOW_EXCEEDED"},
		{"invalid", "invalid_request_error", "messages: text content blocks must be non-empty", "INVALID_REQUEST"},
	}
	for _, tc := range cases {
		tc := tc
		t.Run(tc.name, func(t *testing.T) {
			srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
				writeAnthropicSSE(w,
					"event: content_block_delta\ndata: {\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"text_delta\",\"text\":\"before\"}}\n\n",
					fmt.Sprintf("event: error\ndata: {\"type\":\"error\",\"error\":{\"type\":%q,\"message\":%q}}\n\n", tc.errType, tc.message),
					"event: content_block_delta\ndata: {\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"text_delta\",\"text\":\"after\"}}\n\n",
					"event: message_stop\ndata: {\"type\":\"message_stop\"}\n\n",
				)
			}))
			defer srv.Close()
			c := &Client{ProviderName: "Anthropic", BaseURL: srv.URL, APIKey: "sk-ant-test", Protocol: "anthropic"}
			var chunks []StreamChunk
			err := c.Stream(context.Background(), "claude-sonnet-4-5", nil, "off", func(ch StreamChunk) {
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

func TestAnthropicIdleTimeoutCancelsStalledStream(t *testing.T) {
	canceled := make(chan struct{})
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		writeAnthropicSSE(w,
			"event: message_start\ndata: {\"type\":\"message_start\",\"message\":{\"id\":\"msg_3\",\"usage\":{\"input_tokens\":10,\"output_tokens\":1}}}\n\n",
			"event: content_block_delta\ndata: {\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"text_delta\",\"text\":\"hi\"}}\n\n",
		)
		select {
		case <-r.Context().Done():
			close(canceled)
		case <-time.After(3 * time.Second):
		}
	}))
	defer srv.Close()
	c := &Client{ProviderName: "Anthropic", BaseURL: srv.URL, APIKey: "sk-ant-test", Protocol: "anthropic", StreamIdleTimeout: 60 * time.Millisecond}
	start := time.Now()
	err := c.Stream(context.Background(), "claude-sonnet-4-5", []Message{{Role: "user", Content: "hi"}}, "off", func(StreamChunk) {})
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
