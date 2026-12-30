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

func writeProtocolTestSSE(w http.ResponseWriter, events ...string) {
	w.Header().Set("Content-Type", "text/event-stream")
	flusher, _ := w.(http.Flusher)
	for _, evt := range events {
		_, _ = w.Write([]byte("data: " + evt + "\n\n"))
		if flusher != nil {
			flusher.Flush()
		}
	}
}

// newProtocolTestServer wires a custom ruyi.json provider with the given
// protocol value pointing at the supplied httptest handler.
func newProtocolTestServer(t *testing.T, protocol string, handler http.HandlerFunc) *Server {
	t.Helper()
	ts := httptest.NewServer(handler)
	t.Cleanup(ts.Close)
	cfgPath := filepath.Join(t.TempDir(), "ruyi.json")
	cfgJSON, _ := json.Marshal(map[string]any{
		"providers": map[string]any{
			"local": map[string]any{
				"name":     "Local Custom",
				"baseUrl":  ts.URL,
				"protocol": protocol,
				"env":      []string{"LOCAL_PROTOCOL_KEY"},
				"models": map[string]any{
					"mock-model": map[string]any{
						"name": "Mock Model", "contextLimit": 200000, "outputLimit": 8192,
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
		Env:          map[string]string{"LOCAL_PROTOCOL_KEY": "sk-local"},
		AuthFilePath: "/nonexistent/auth.json",
		ConfigPaths:  []string{cfgPath},
	})
	if def, ok := reg.GetProvider("local"); !ok || def.Protocol != protocol {
		t.Fatalf("custom provider protocol %q not applied: def=%+v ok=%v", protocol, def, ok)
	}
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore open: %v", err)
	}
	t.Cleanup(func() { store.Close() })
	sess := "ses_" + protocol + "_protocol"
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

type capturedProtocolCall struct {
	Method        string
	Path          string
	RawQuery      string
	Authorization string
	GoogAPIKey    string
	Body          map[string]any
}

func protocolTestMessages() []map[string]any {
	return []map[string]any{
		{"role": "system", "content": "You are a test."},
		{"role": "user", "content": "please read a.go"},
		{"role": "assistant", "content": []map[string]any{
			{"type": "text", "text": "Reading"},
			{"type": "tool-call", "id": "call_prev", "name": "read", "argumentsRaw": "{\"path\":\"a.go\"}"},
		}},
		{"role": "tool-result", "toolCallId": "call_prev", "content": []map[string]any{{"type": "text", "text": "package main"}}},
		{"role": "user", "content": "now summarize"},
	}
}

func protocolTestTools() []map[string]any {
	return []map[string]any{{
		"name":        "read",
		"description": "Read a file",
		"parameters": map[string]any{
			"type":       "object",
			"properties": map[string]any{"path": map[string]any{"type": "string"}},
		},
	}}
}

func assertProtocolBlocks(t *testing.T, res map[string]any, wantCallID string) {
	t.Helper()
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
			if b["id"] == wantCallID && b["name"] == "read" && b["argumentsRaw"] == "{\"path\":\"README.md\"}" {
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
	if calls[0].ID != wantCallID || calls[0].Name != "read" || calls[0].ArgumentsRaw != "{\"path\":\"README.md\"}" {
		t.Fatalf("unexpected tool call: %+v", calls[0])
	}
	usage, ok := res["usage"].(map[string]any)
	if !ok {
		t.Fatalf("unexpected usage: %#v", res["usage"])
	}
	if usage["inputTokens"] != 44 || usage["cacheReadTokens"] != 12 || usage["outputTokens"] != 9 {
		t.Fatalf("unexpected usage: %+v", usage)
	}
}

func TestHandleLlmCallResponsesProtocolStreamsTools(t *testing.T) {
	capturedCh := make(chan capturedProtocolCall, 1)
	srv := newProtocolTestServer(t, "responses", func(w http.ResponseWriter, r *http.Request) {
		var body map[string]any
		_ = json.NewDecoder(r.Body).Decode(&body)
		capturedCh <- capturedProtocolCall{
			Method:        r.Method,
			Path:          r.URL.Path,
			Authorization: r.Header.Get("Authorization"),
			Body:          body,
		}
		writeProtocolTestSSE(w,
			`{"type":"response.output_text.delta","item_id":"msg_e1","output_index":0,"delta":"Reading README."}`,
			`{"type":"response.output_item.added","output_index":1,"item":{"id":"fc_e1","type":"function_call","call_id":"call_resp_1","name":"read","arguments":""}}`,
			`{"type":"response.function_call_arguments.delta","item_id":"fc_e1","output_index":1,"delta":"{\"path\":\"README"}`,
			`{"type":"response.function_call_arguments.delta","item_id":"fc_e1","output_index":1,"delta":".md\"}"}`,
			`{"type":"response.output_item.done","output_index":1,"item":{"id":"fc_e1","type":"function_call","call_id":"call_resp_1","name":"read","arguments":"{\"path\":\"README.md\"}"}}`,
			`{"type":"response.completed","response":{"status":"completed","usage":{"input_tokens":44,"output_tokens":9,"input_tokens_details":{"cached_tokens":12}}}}`,
		)
	})
	reqJSON, _ := json.Marshal(map[string]any{
		"jsonrpc": "2.0", "id": 2, "method": "llm.call",
		"params": map[string]any{
			"effectId": "eff_responses_tools",
			"request": map[string]any{
				"config":   map[string]string{"model": "local/mock-model", "thinkingMode": "off"},
				"messages": protocolTestMessages(),
				"tools":    protocolTestTools(),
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
	assertProtocolBlocks(t, res, "call_resp_1")

	var captured capturedProtocolCall
	select {
	case captured = <-capturedCh:
	case <-time.After(2 * time.Second):
		t.Fatal("responses endpoint was not called")
	}
	if captured.Method != http.MethodPost || captured.Path != "/responses" {
		t.Fatalf("unexpected method/path: %s %s", captured.Method, captured.Path)
	}
	if captured.Authorization != "Bearer sk-local" {
		t.Fatalf("unexpected Authorization: %q", captured.Authorization)
	}
	body := captured.Body
	if body["model"] != "mock-model" || body["stream"] != true {
		t.Fatalf("unexpected responses body meta: %+v", body)
	}
	items, _ := body["input"].([]any)
	if len(items) != 6 {
		t.Fatalf("expected 6 responses input items, got %d: %+v", len(items), items)
	}
	roles := make([]string, 0, len(items))
	for _, raw := range items {
		m, _ := raw.(map[string]any)
		if role, _ := m["role"].(string); role != "" {
			roles = append(roles, role)
		}
	}
	if strings.Join(roles, ",") != "system,user,assistant,user" {
		t.Fatalf("unexpected message item roles: %v", roles)
	}
	callItem, _ := items[2].(map[string]any)
	if callItem["role"] != "assistant" {
		t.Fatalf("expected assistant message before function_call: %+v", callItem)
	}
	fcItem, _ := items[3].(map[string]any)
	if fcItem["type"] != "function_call" || fcItem["call_id"] != "call_prev" || fcItem["name"] != "read" || fcItem["arguments"] != "{\"path\":\"a.go\"}" {
		t.Fatalf("unexpected function_call item: %+v", fcItem)
	}
	outItem, _ := items[4].(map[string]any)
	if outItem["type"] != "function_call_output" || outItem["call_id"] != "call_prev" || outItem["output"] != "package main" {
		t.Fatalf("unexpected function_call_output item: %+v", outItem)
	}
	trailing, _ := items[5].(map[string]any)
	trailingContent, _ := trailing["content"].([]any)
	if trailing["role"] != "user" || len(trailingContent) != 1 || trailingContent[0].(map[string]any)["text"] != "now summarize" {
		t.Fatalf("unexpected trailing user item: %+v", trailing)
	}
	rawTools, _ := body["tools"].([]any)
	if len(rawTools) != 1 {
		t.Fatalf("expected 1 tool, got %+v", rawTools)
	}
	tool, _ := rawTools[0].(map[string]any)
	if tool["type"] != "function" || tool["name"] != "read" || tool["description"] != "Read a file" {
		t.Fatalf("unexpected converted tool: %+v", tool)
	}
}

func TestHandleLlmCallGeminiProtocolStreamsTools(t *testing.T) {
	capturedCh := make(chan capturedProtocolCall, 1)
	srv := newProtocolTestServer(t, "gemini", func(w http.ResponseWriter, r *http.Request) {
		var body map[string]any
		_ = json.NewDecoder(r.Body).Decode(&body)
		capturedCh <- capturedProtocolCall{
			Method:        r.Method,
			Path:          r.URL.Path,
			RawQuery:      r.URL.RawQuery,
			Authorization: r.Header.Get("Authorization"),
			GoogAPIKey:    r.Header.Get("x-goog-api-key"),
			Body:          body,
		}
		writeProtocolTestSSE(w,
			`{"candidates":[{"content":{"role":"model","parts":[{"text":"Reading README."}]}}]}`,
			`{"candidates":[{"content":{"role":"model","parts":[{"functionCall":{"name":"read","args":{"path":"README.md"}}}]},"finishReason":"STOP"}],"usageMetadata":{"promptTokenCount":44,"candidatesTokenCount":9,"cachedContentTokenCount":12}}`,
		)
	})
	reqJSON, _ := json.Marshal(map[string]any{
		"jsonrpc": "2.0", "id": 3, "method": "llm.call",
		"params": map[string]any{
			"effectId": "eff_gemini_tools",
			"request": map[string]any{
				"config":   map[string]string{"model": "local/mock-model", "thinkingMode": "off"},
				"messages": protocolTestMessages(),
				"tools":    protocolTestTools(),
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
	assertProtocolBlocks(t, res, "call_1")

	var captured capturedProtocolCall
	select {
	case captured = <-capturedCh:
	case <-time.After(2 * time.Second):
		t.Fatal("gemini endpoint was not called")
	}
	if captured.Method != http.MethodPost || captured.Path != "/v1beta/models/mock-model:streamGenerateContent" || captured.RawQuery != "alt=sse" {
		t.Fatalf("unexpected method/path/query: %s %s?%s", captured.Method, captured.Path, captured.RawQuery)
	}
	if captured.GoogAPIKey != "sk-local" || captured.Authorization != "" {
		t.Fatalf("unexpected auth headers: x-goog-api-key=%q authorization=%q", captured.GoogAPIKey, captured.Authorization)
	}
	body := captured.Body
	if _, hasModel := body["model"]; hasModel {
		t.Fatalf("gemini body must not carry model field: %+v", body)
	}
	sys, _ := body["systemInstruction"].(map[string]any)
	sysParts, _ := sys["parts"].([]any)
	if len(sysParts) != 1 {
		t.Fatalf("unexpected systemInstruction: %+v", sys)
	}
	if p, _ := sysParts[0].(map[string]any); p["text"] != "You are a test." {
		t.Fatalf("unexpected system text: %+v", p)
	}
	contents, _ := body["contents"].([]any)
	if len(contents) != 3 {
		t.Fatalf("expected 3 gemini contents, got %d: %+v", len(contents), contents)
	}
	modelContent, _ := contents[1].(map[string]any)
	modelParts, _ := modelContent["parts"].([]any)
	if modelContent["role"] != "model" || len(modelParts) != 2 {
		t.Fatalf("unexpected model content: %+v", modelContent)
	}
	fc, _ := modelParts[1].(map[string]any)["functionCall"].(map[string]any)
	fcArgs, _ := fc["args"].(map[string]any)
	if fc["name"] != "read" || fcArgs["path"] != "a.go" {
		t.Fatalf("unexpected model functionCall: %+v", modelParts[1])
	}
	userContent, _ := contents[2].(map[string]any)
	userParts, _ := userContent["parts"].([]any)
	if userContent["role"] != "user" || len(userParts) != 2 {
		t.Fatalf("unexpected tool result/user content: %+v", userContent)
	}
	fr, _ := userParts[0].(map[string]any)["functionResponse"].(map[string]any)
	frResp, _ := fr["response"].(map[string]any)
	if fr["name"] != "read" || frResp["result"] != "package main" {
		t.Fatalf("unexpected functionResponse: %+v", userParts[0])
	}
	if p, _ := userParts[1].(map[string]any); p["text"] != "now summarize" {
		t.Fatalf("unexpected trailing user text part: %+v", userParts[1])
	}
	rawTools, _ := body["tools"].([]any)
	if len(rawTools) != 1 {
		t.Fatalf("expected 1 tool group, got %+v", rawTools)
	}
	decls, _ := rawTools[0].(map[string]any)["functionDeclarations"].([]any)
	if len(decls) != 1 {
		t.Fatalf("expected 1 function declaration, got %+v", decls)
	}
	decl, _ := decls[0].(map[string]any)
	if decl["name"] != "read" || decl["description"] != "Read a file" {
		t.Fatalf("unexpected function declaration: %+v", decl)
	}
}

func TestHandleCompactSummarizeResponsesAndGeminiProtocols(t *testing.T) {
	cases := []struct {
		protocol string
		events   []string
	}{
		{
			protocol: "responses",
			events: []string{
				`{"type":"response.output_text.delta","item_id":"msg_c1","output_index":0,"delta":"model"}`,
				`{"type":"response.output_text.delta","item_id":"msg_c1","output_index":0,"delta":" summary"}`,
				`{"type":"response.completed","response":{"status":"completed","usage":{"input_tokens":30,"output_tokens":2}}}`,
			},
		},
		{
			protocol: "gemini",
			events: []string{
				`{"candidates":[{"content":{"role":"model","parts":[{"text":"model"}]}}]}`,
				`{"candidates":[{"content":{"role":"model","parts":[{"text":" summary"}]},"finishReason":"STOP"}],"usageMetadata":{"promptTokenCount":30,"candidatesTokenCount":2}}`,
			},
		},
	}
	for _, tc := range cases {
		tc := tc
		t.Run(tc.protocol, func(t *testing.T) {
			capturedCh := make(chan capturedProtocolCall, 1)
			srv := newProtocolTestServer(t, tc.protocol, func(w http.ResponseWriter, r *http.Request) {
				var body map[string]any
				_ = json.NewDecoder(r.Body).Decode(&body)
				capturedCh <- capturedProtocolCall{
					Method:        r.Method,
					Path:          r.URL.Path,
					RawQuery:      r.URL.RawQuery,
					Authorization: r.Header.Get("Authorization"),
					GoogAPIKey:    r.Header.Get("x-goog-api-key"),
					Body:          body,
				}
				writeProtocolTestSSE(w, tc.events...)
			})
			reqJSON, _ := json.Marshal(map[string]any{
				"jsonrpc": "2.0", "id": 4, "method": "compact.summarize",
				"params": map[string]any{"texts": []string{"hello context"}, "model": "local/mock-model"},
			})
			resp := srv.Handle(context.Background(), reqJSON)
			if resp == nil || resp.Error != nil {
				t.Fatalf("compact.summarize rpc error: %+v", resp)
			}
			res := resp.Result.(map[string]any)
			if res["strategy"] != "model" || res["summary"] != "model summary" {
				t.Fatalf("unexpected compact result: %+v", res)
			}
			var captured capturedProtocolCall
			select {
			case captured = <-capturedCh:
			case <-time.After(2 * time.Second):
				t.Fatalf("%s endpoint was not called for compact.summarize", tc.protocol)
			}
			if captured.Method != http.MethodPost {
				t.Fatalf("unexpected method: %s", captured.Method)
			}
			rawBody, _ := json.Marshal(captured.Body)
			if !strings.Contains(string(rawBody), "hello context") {
				t.Fatalf("compact prompt missing input text: %s", string(rawBody))
			}
			switch tc.protocol {
			case "responses":
				if captured.Path != "/responses" || captured.Authorization != "Bearer sk-local" {
					t.Fatalf("unexpected responses compact request: %+v", captured)
				}
				items, _ := captured.Body["input"].([]any)
				if len(items) != 1 {
					t.Fatalf("expected single responses input item, got %+v", items)
				}
				msg, _ := items[0].(map[string]any)
				if msg["role"] != "user" {
					t.Fatalf("expected user role in compact input, got %+v", msg)
				}
				if _, hasTools := captured.Body["tools"]; hasTools {
					t.Fatalf("compact request should not carry tools: %+v", captured.Body["tools"])
				}
			case "gemini":
				if captured.Path != "/v1beta/models/mock-model:streamGenerateContent" || captured.RawQuery != "alt=sse" || captured.GoogAPIKey != "sk-local" {
					t.Fatalf("unexpected gemini compact request: %+v", captured)
				}
				contents, _ := captured.Body["contents"].([]any)
				if len(contents) != 1 {
					t.Fatalf("expected single gemini content, got %+v", contents)
				}
				content, _ := contents[0].(map[string]any)
				parts, _ := content["parts"].([]any)
				if content["role"] != "user" || len(parts) != 1 {
					t.Fatalf("unexpected gemini compact content: %+v", content)
				}
				if p, _ := parts[0].(map[string]any); !strings.Contains(p["text"].(string), "hello context") {
					t.Fatalf("unexpected gemini compact prompt: %+v", p)
				}
				if _, hasSystem := captured.Body["systemInstruction"]; hasSystem {
					t.Fatalf("compact gemini request should not carry systemInstruction: %+v", captured.Body["systemInstruction"])
				}
			}
		})
	}
}
