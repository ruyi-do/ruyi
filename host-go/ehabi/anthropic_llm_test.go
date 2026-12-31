package ehabi

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"ruyi.local/host/adapter"
	"ruyi.local/host/eventstore"
	"ruyi.local/host/provider"
)

func writeAnthropicTestSSE(w http.ResponseWriter, events ...string) {
	w.Header().Set("Content-Type", "text/event-stream")
	flusher, _ := w.(http.Flusher)
	for _, evt := range events {
		_, _ = w.Write([]byte(evt))
		if flusher != nil {
			flusher.Flush()
		}
	}
}

// newAnthropicProtocolTestServer wires a custom ruyi.json provider with
// protocol "anthropic" pointing at the supplied httptest handler.
func newAnthropicProtocolTestServer(t *testing.T, handler http.HandlerFunc) *Server {
	t.Helper()
	ts := httptest.NewServer(handler)
	t.Cleanup(ts.Close)
	cfgPath := filepath.Join(t.TempDir(), "ruyi.json")
	cfgJSON, _ := json.Marshal(map[string]any{
		"providers": map[string]any{
			"local": map[string]any{
				"name":           "Local Anthropic",
				"baseUrl":        ts.URL,
				"protocol":       "anthropic",
				"thinkingFormat": "anthropic-budget",
				"env":            []string{"LOCAL_ANTHROPIC_KEY"},
				"models": map[string]any{
					"claude-mock": map[string]any{
						"name": "Claude Mock", "contextLimit": 200000, "outputLimit": 16384,
						"vision": true, "toolCall": true, "reasoning": true,
					},
				},
			},
		},
	})
	if err := os.WriteFile(cfgPath, cfgJSON, 0o600); err != nil {
		t.Fatalf("write config failed: %v", err)
	}
	reg := provider.NewRegistry(provider.RegistryOptions{
		Env:          map[string]string{"LOCAL_ANTHROPIC_KEY": "sk-ant-local"},
		AuthFilePath: "/nonexistent/auth.json",
		ConfigPaths:  []string{cfgPath},
	})
	if def, ok := reg.GetProvider("local"); !ok || def.Protocol != "anthropic" {
		t.Fatalf("custom provider protocol not applied: def=%+v ok=%v", def, ok)
	}
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore open: %v", err)
	}
	t.Cleanup(func() { store.Close() })
	sess := "ses_anthropic_protocol"
	if _, err := store.OpenSession(sess, []string{t.TempDir()}, "real"); err != nil {
		t.Fatalf("OpenSession: %v", err)
	}
	srv := NewServer(Options{Store: store, Providers: reg, WorkspaceRoots: []string{t.TempDir()}})
	initResp := srv.Handle(context.Background(), []byte("{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"ehabi.initialize\",\"params\":{\"protocolVersion\":\"1\",\"sessionId\":\""+sess+"\"}}"))
	if initResp == nil || initResp.Error != nil {
		t.Fatalf("initialize failed: %+v", initResp)
	}
	return srv
}

type capturedAnthropicCall struct {
	Method  string
	Path    string
	APIKey  string
	Version string
	Body    map[string]any
}

func TestHandleLlmCallAnthropicProtocolStreamsTools(t *testing.T) {
	capturedCh := make(chan capturedAnthropicCall, 1)
	srv := newAnthropicProtocolTestServer(t, func(w http.ResponseWriter, r *http.Request) {
		var body map[string]any
		_ = json.NewDecoder(r.Body).Decode(&body)
		capturedCh <- capturedAnthropicCall{
			Method:  r.Method,
			Path:    r.URL.Path,
			APIKey:  r.Header.Get("x-api-key"),
			Version: r.Header.Get("anthropic-version"),
			Body:    body,
		}
		writeAnthropicTestSSE(w,
			"event: message_start\ndata: {\"type\":\"message_start\",\"message\":{\"id\":\"msg_e1\",\"usage\":{\"input_tokens\":44,\"cache_read_input_tokens\":12,\"cache_creation_input_tokens\":5,\"output_tokens\":1}}}\n\n",
			"event: content_block_start\ndata: {\"type\":\"content_block_start\",\"index\":0,\"content_block\":{\"type\":\"text\",\"text\":\"\"}}\n\n",
			"event: content_block_delta\ndata: {\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"text_delta\",\"text\":\"Reading README.\"}}\n\n",
			"event: content_block_stop\ndata: {\"type\":\"content_block_stop\",\"index\":0}\n\n",
			"event: content_block_start\ndata: {\"type\":\"content_block_start\",\"index\":1,\"content_block\":{\"type\":\"tool_use\",\"id\":\"toolu_1\",\"name\":\"read\",\"input\":{}}}\n\n",
			"event: content_block_delta\ndata: {\"type\":\"content_block_delta\",\"index\":1,\"delta\":{\"type\":\"input_json_delta\",\"partial_json\":\"{\\\"path\\\":\\\"READ\"}}\n\n",
			"event: content_block_delta\ndata: {\"type\":\"content_block_delta\",\"index\":1,\"delta\":{\"type\":\"input_json_delta\",\"partial_json\":\"ME.md\\\"}\"}}\n\n",
			"event: content_block_stop\ndata: {\"type\":\"content_block_stop\",\"index\":1}\n\n",
			"event: message_delta\ndata: {\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\"tool_use\"},\"usage\":{\"output_tokens\":9}}\n\n",
			"event: message_stop\ndata: {\"type\":\"message_stop\"}\n\n",
		)
	})

	messages := []map[string]any{
		{"role": "system", "content": "You are a test."},
		{"role": "user", "content": "please read a.go"},
		{"role": "assistant", "content": []map[string]any{
			{"type": "text", "text": "Reading"},
			{"type": "tool-call", "id": "toolu_0", "name": "read", "argumentsRaw": "{\"path\":\"a.go\"}"},
		}},
		{"role": "tool-result", "toolCallId": "toolu_0", "content": []map[string]any{{"type": "text", "text": "package main"}}},
		{"role": "user", "content": "now summarize"},
	}
	tools := []map[string]any{{
		"name":        "read",
		"description": "Read a file",
		"parameters": map[string]any{
			"type":       "object",
			"properties": map[string]any{"path": map[string]any{"type": "string"}},
		},
	}}
	reqJSON, _ := json.Marshal(map[string]any{
		"jsonrpc": "2.0", "id": 2, "method": "llm.call",
		"params": map[string]any{
			"effectId": "eff_anthropic_tools",
			"request": map[string]any{
				"config":   map[string]string{"model": "local/claude-mock", "thinkingMode": "off"},
				"messages": messages,
				"tools":    tools,
			},
		},
	})
	resp := srv.Handle(context.Background(), reqJSON)
	if resp == nil || resp.Error != nil {
		t.Fatalf("llm.call rpc error: %+v", resp)
	}
	res, ok := resp.Result.(map[string]any)
	if !ok {
		t.Fatalf("unexpected llm.call result type %T", resp.Result)
	}
	if res["finishReason"] != "tool_calls" {
		t.Fatalf("finishReason=%v, want tool_calls (result=%+v)", res["finishReason"], res)
	}
	blocksJSON, _ := res["blocksJson"].(string)
	var blocks []map[string]any
	if err := json.Unmarshal([]byte(blocksJSON), &blocks); err != nil {
		t.Fatalf("decode blocksJson: %v (%s)", err, blocksJSON)
	}
	sawText, sawToolCall := false, false
	for _, b := range blocks {
		switch b["type"] {
		case "text":
			if b["text"] == "Reading README." {
				sawText = true
			}
		case "tool-call":
			if b["id"] == "toolu_1" && b["name"] == "read" && b["argumentsRaw"] == "{\"path\":\"README.md\"}" {
				sawToolCall = true
			}
		}
	}
	if !sawText || !sawToolCall {
		t.Fatalf("unexpected blocksJson: %s", blocksJSON)
	}
	calls, ok := res["toolCalls"].([]adapter.AssembledToolCall)
	if !ok || len(calls) != 1 {
		t.Fatalf("unexpected toolCalls: %#v", res["toolCalls"])
	}
	if calls[0].ID != "toolu_1" || calls[0].Name != "read" || calls[0].ArgumentsRaw != "{\"path\":\"README.md\"}" {
		t.Fatalf("unexpected tool call: %+v", calls[0])
	}
	usage, ok := res["usage"].(map[string]any)
	if !ok {
		t.Fatalf("unexpected usage: %#v", res["usage"])
	}
	if usage["inputTokens"] != 61 || usage["cacheReadTokens"] != 12 || usage["cacheWriteTokens"] != 5 || usage["outputTokens"] != 9 {
		t.Fatalf("unexpected usage: %+v", usage)
	}

	var captured capturedAnthropicCall
	select {
	case captured = <-capturedCh:
	case <-time.After(2 * time.Second):
		t.Fatal("anthropic endpoint was not called")
	}
	if captured.Method != http.MethodPost || captured.Path != "/v1/messages" {
		t.Fatalf("unexpected method/path: %s %s", captured.Method, captured.Path)
	}
	if captured.APIKey != "sk-ant-local" || captured.Version != "2023-06-01" {
		t.Fatalf("unexpected auth headers: x-api-key=%q anthropic-version=%q", captured.APIKey, captured.Version)
	}
	body := captured.Body
	if body["model"] != "claude-mock" || body["stream"] != true || body["max_tokens"] != float64(16384) {
		t.Fatalf("unexpected anthropic body meta: %+v", body)
	}
	sysBlocks, _ := body["system"].([]any)
	if len(sysBlocks) != 1 {
		t.Fatalf("unexpected system: %#v", body["system"])
	}
	sysBlock, _ := sysBlocks[0].(map[string]any)
	sysCache, _ := sysBlock["cache_control"].(map[string]any)
	if sysBlock["type"] != "text" || sysBlock["text"] != "You are a test." || sysCache["type"] != "ephemeral" {
		t.Fatalf("unexpected system block: %#v", sysBlock)
	}
	rawMessages, _ := body["messages"].([]any)
	if len(rawMessages) != 4 {
		t.Fatalf("expected 4 converted messages (system hoisted + 2 tool_results), got %d: %+v", len(rawMessages), rawMessages)
	}
	roles := make([]string, 0, len(rawMessages))
	for _, raw := range rawMessages {
		m, _ := raw.(map[string]any)
		role, _ := m["role"].(string)
		roles = append(roles, role)
	}
	if strings.Join(roles, ",") != "user,assistant,user,user" {
		t.Fatalf("unexpected converted roles: %v", roles)
	}
	assistant, _ := rawMessages[1].(map[string]any)
	assistantBlocks, _ := assistant["content"].([]any)
	if len(assistantBlocks) != 2 {
		t.Fatalf("expected text + tool_use assistant blocks, got %+v", assistantBlocks)
	}
	toolUse, _ := assistantBlocks[1].(map[string]any)
	input, _ := toolUse["input"].(map[string]any)
	if toolUse["type"] != "tool_use" || toolUse["id"] != "toolu_0" || toolUse["name"] != "read" || input["path"] != "a.go" {
		t.Fatalf("unexpected converted tool_use: %+v", toolUse)
	}
	toolResultMsg, _ := rawMessages[2].(map[string]any)
	toolResultBlocks, _ := toolResultMsg["content"].([]any)
	if len(toolResultBlocks) != 1 {
		t.Fatalf("unexpected tool_result message: %+v", toolResultMsg)
	}
	resultBlock, _ := toolResultBlocks[0].(map[string]any)
	if resultBlock["type"] != "tool_result" || resultBlock["tool_use_id"] != "toolu_0" || resultBlock["content"] != "package main" {
		t.Fatalf("unexpected tool_result block: %+v", resultBlock)
	}
	rawTools, _ := body["tools"].([]any)
	if len(rawTools) != 1 {
		t.Fatalf("expected 1 converted tool, got %+v", rawTools)
	}
	tool, _ := rawTools[0].(map[string]any)
	schema, _ := tool["input_schema"].(map[string]any)
	if tool["name"] != "read" || tool["description"] != "Read a file" || schema["type"] != "object" {
		t.Fatalf("unexpected converted tool: %+v", tool)
	}
}

func TestHandleCompactSummarizeAnthropicProtocol(t *testing.T) {
	capturedCh := make(chan capturedAnthropicCall, 1)
	srv := newAnthropicProtocolTestServer(t, func(w http.ResponseWriter, r *http.Request) {
		var body map[string]any
		_ = json.NewDecoder(r.Body).Decode(&body)
		capturedCh <- capturedAnthropicCall{Method: r.Method, Path: r.URL.Path, APIKey: r.Header.Get("x-api-key"), Version: r.Header.Get("anthropic-version"), Body: body}
		writeAnthropicTestSSE(w,
			"event: message_start\ndata: {\"type\":\"message_start\",\"message\":{\"id\":\"msg_c1\",\"usage\":{\"input_tokens\":30,\"output_tokens\":1}}}\n\n",
			"event: content_block_start\ndata: {\"type\":\"content_block_start\",\"index\":0,\"content_block\":{\"type\":\"text\",\"text\":\"\"}}\n\n",
			"event: content_block_delta\ndata: {\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"text_delta\",\"text\":\"model\"}}\n\n",
			"event: content_block_delta\ndata: {\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"text_delta\",\"text\":\" summary\"}}\n\n",
			"event: content_block_stop\ndata: {\"type\":\"content_block_stop\",\"index\":0}\n\n",
			"event: message_delta\ndata: {\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\"end_turn\"},\"usage\":{\"output_tokens\":2}}\n\n",
			"event: message_stop\ndata: {\"type\":\"message_stop\"}\n\n",
		)
	})
	reqJSON, _ := json.Marshal(map[string]any{
		"jsonrpc": "2.0", "id": 3, "method": "compact.summarize",
		"params": map[string]any{"texts": []string{"hello context"}, "model": "local/claude-mock"},
	})
	resp := srv.Handle(context.Background(), reqJSON)
	if resp == nil || resp.Error != nil {
		t.Fatalf("compact.summarize rpc error: %+v", resp)
	}
	res := resp.Result.(map[string]any)
	if res["strategy"] != "model" || res["summary"] != "model summary" {
		t.Fatalf("unexpected compact result: %+v", res)
	}
	var captured capturedAnthropicCall
	select {
	case captured = <-capturedCh:
	case <-time.After(2 * time.Second):
		t.Fatal("anthropic endpoint was not called for compact.summarize")
	}
	if captured.Method != http.MethodPost || captured.Path != "/v1/messages" || captured.APIKey != "sk-ant-local" || captured.Version != "2023-06-01" {
		t.Fatalf("unexpected compact request: %+v", captured)
	}
	if captured.Body["model"] != "claude-mock" || captured.Body["stream"] != true || captured.Body["max_tokens"] != float64(16384) {
		t.Fatalf("unexpected compact anthropic body: %+v", captured.Body)
	}
	if _, hasSystem := captured.Body["system"]; hasSystem {
		t.Fatalf("compact request should not carry a system prompt, got %#v", captured.Body["system"])
	}
	rawMessages, _ := captured.Body["messages"].([]any)
	if len(rawMessages) != 1 {
		t.Fatalf("expected single user prompt message, got %+v", rawMessages)
	}
	msg, _ := rawMessages[0].(map[string]any)
	content, _ := msg["content"].([]any)
	if len(content) != 1 {
		t.Fatalf("unexpected compact message content: %+v", content)
	}
	block, _ := content[0].(map[string]any)
	text, _ := block["text"].(string)
	if block["type"] != "text" || !strings.Contains(text, "structured summary") || !strings.Contains(text, "hello context") {
		t.Fatalf("unexpected compact prompt text block: %.200s", text)
	}
	if _, hasCache := block["cache_control"]; hasCache {
		t.Fatalf("compaction request must not pay a cache write: %#v", block)
	}
}

func TestHandleLlmCallAnthropicThinkingReplayAndSignature(t *testing.T) {
	capturedCh := make(chan capturedAnthropicCall, 1)
	srv := newAnthropicProtocolTestServer(t, func(w http.ResponseWriter, r *http.Request) {
		var body map[string]any
		_ = json.NewDecoder(r.Body).Decode(&body)
		capturedCh <- capturedAnthropicCall{Method: r.Method, Path: r.URL.Path, APIKey: r.Header.Get("x-api-key"), Version: r.Header.Get("anthropic-version"), Body: body}
		writeAnthropicTestSSE(w,
			"event: message_start\ndata: {\"type\":\"message_start\",\"message\":{\"id\":\"msg_t1\",\"usage\":{\"input_tokens\":80,\"output_tokens\":1}}}\n\n",
			"event: content_block_start\ndata: {\"type\":\"content_block_start\",\"index\":0,\"content_block\":{\"type\":\"thinking\",\"thinking\":\"\"}}\n\n",
			"event: content_block_delta\ndata: {\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"thinking_delta\",\"thinking\":\"step \"}}\n\n",
			"event: content_block_delta\ndata: {\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"thinking_delta\",\"thinking\":\"through\"}}\n\n",
			"event: content_block_delta\ndata: {\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"signature_delta\",\"signature\":\"sig_e1\"}}\n\n",
			"event: content_block_stop\ndata: {\"type\":\"content_block_stop\",\"index\":0}\n\n",
			"event: content_block_start\ndata: {\"type\":\"content_block_start\",\"index\":1,\"content_block\":{\"type\":\"text\",\"text\":\"\"}}\n\n",
			"event: content_block_delta\ndata: {\"type\":\"content_block_delta\",\"index\":1,\"delta\":{\"type\":\"text_delta\",\"text\":\"Answer\"}}\n\n",
			"event: content_block_stop\ndata: {\"type\":\"content_block_stop\",\"index\":1}\n\n",
			"event: message_delta\ndata: {\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\"end_turn\"},\"usage\":{\"output_tokens\":12}}\n\n",
			"event: message_stop\ndata: {\"type\":\"message_stop\"}\n\n",
		)
	})
	messages := []map[string]any{
		{"role": "system", "content": "You are a test."},
		{"role": "user", "content": "continue"},
		{"role": "assistant", "content": []map[string]any{
			{"type": "reasoning", "thinking": "prior thought", "signature": "sig_prev"},
			{"type": "text", "text": "Checking"},
			{"type": "tool-call", "id": "toolu_p", "name": "read", "argumentsRaw": "{\"path\":\"a.go\"}"},
		}},
		{"role": "tool-result", "toolCallId": "toolu_p", "content": []map[string]any{{"type": "text", "text": "package main"}}},
	}
	tools := []map[string]any{{
		"name":        "read",
		"description": "Read a file",
		"parameters": map[string]any{
			"type":       "object",
			"properties": map[string]any{"path": map[string]any{"type": "string"}},
		},
	}}
	reqJSON, _ := json.Marshal(map[string]any{
		"jsonrpc": "2.0", "id": 2, "method": "llm.call",
		"params": map[string]any{
			"effectId": "eff_anthropic_thinking",
			"request": map[string]any{
				"config":   map[string]string{"model": "local/claude-mock", "thinkingMode": "high"},
				"messages": messages,
				"tools":    tools,
			},
		},
	})
	resp := srv.Handle(context.Background(), reqJSON)
	if resp == nil || resp.Error != nil {
		t.Fatalf("llm.call rpc error: %+v", resp)
	}
	res, ok := resp.Result.(map[string]any)
	if !ok {
		t.Fatalf("unexpected llm.call result type %T", resp.Result)
	}
	if res["finishReason"] != "stop" {
		t.Fatalf("finishReason=%v, want stop (result=%+v)", res["finishReason"], res)
	}
	blocksJSON, _ := res["blocksJson"].(string)
	var blocks []map[string]any
	if err := json.Unmarshal([]byte(blocksJSON), &blocks); err != nil {
		t.Fatalf("decode blocksJson: %v (%s)", err, blocksJSON)
	}
	sawReasoning, sawText := false, false
	for _, b := range blocks {
		switch b["type"] {
		case "reasoning":
			if b["thinking"] == "step through" && b["signature"] == "sig_e1" {
				sawReasoning = true
			}
		case "text":
			if b["text"] == "Answer" {
				sawText = true
			}
		}
	}
	if !sawReasoning || !sawText {
		t.Fatalf("expected reasoning with signature and text in blocksJson: %s", blocksJSON)
	}

	var captured capturedAnthropicCall
	select {
	case captured = <-capturedCh:
	case <-time.After(2 * time.Second):
		t.Fatal("anthropic endpoint was not called")
	}
	body := captured.Body
	thinkingParam, _ := body["thinking"].(map[string]any)
	if thinkingParam["type"] != "enabled" || thinkingParam["budget_tokens"] != float64(4096) {
		t.Fatalf("unexpected thinking param: %#v", body["thinking"])
	}
	maxTokens, _ := body["max_tokens"].(float64)
	if maxTokens <= 4096 {
		t.Fatalf("max_tokens=%v must exceed thinking budget", body["max_tokens"])
	}
	rawMessages, _ := body["messages"].([]any)
	if len(rawMessages) != 3 {
		t.Fatalf("expected 3 converted messages, got %d: %+v", len(rawMessages), rawMessages)
	}
	assistant, _ := rawMessages[1].(map[string]any)
	assistantBlocks, _ := assistant["content"].([]any)
	if len(assistantBlocks) != 3 {
		t.Fatalf("expected thinking + text + tool_use blocks, got %+v", assistantBlocks)
	}
	thinkBlock, _ := assistantBlocks[0].(map[string]any)
	if thinkBlock["type"] != "thinking" || thinkBlock["thinking"] != "prior thought" || thinkBlock["signature"] != "sig_prev" {
		t.Fatalf("unexpected replayed thinking block: %+v", thinkBlock)
	}
}
