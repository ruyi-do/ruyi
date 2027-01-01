package mcpclient

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"sync"
	"testing"

	"ruyi.local/host/ehabi"
)

type syntheticRPCRequest struct {
	Method string
	Params map[string]any
}

type scriptedMCPServer struct {
	*httptest.Server
	mu           sync.Mutex
	requests     []syntheticRPCRequest
	capabilities map[string]any
}

func newScriptedMCPServer(t *testing.T, handle func(method string, params map[string]any) (any, *rpcError)) *scriptedMCPServer {
	t.Helper()
	s := &scriptedMCPServer{capabilities: map[string]any{
		"resources": map[string]any{},
		"prompts":   map[string]any{},
	}}
	s.Server = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var req struct {
			ID     json.RawMessage `json:"id"`
			Method string          `json:"method"`
			Params json.RawMessage `json:"params"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			http.Error(w, err.Error(), http.StatusBadRequest)
			return
		}
		if len(req.ID) == 0 {
			w.WriteHeader(http.StatusAccepted)
			return
		}
		params := map[string]any{}
		if len(req.Params) > 0 && string(req.Params) != "null" {
			_ = json.Unmarshal(req.Params, &params)
		}
		s.mu.Lock()
		s.requests = append(s.requests, syntheticRPCRequest{Method: req.Method, Params: params})
		s.mu.Unlock()
		w.Header().Set("Content-Type", "application/json")
		if req.Method == "initialize" {
			caps := s.capabilities
			if caps == nil {
				caps = map[string]any{}
			}
			result, _ := json.Marshal(map[string]any{"protocolVersion": "2024-11-05", "capabilities": caps})
			fmt.Fprintf(w, `{"jsonrpc":"2.0","id":%s,"result":%s}`, req.ID, result)
			return
		}
		if handle == nil {
			fmt.Fprintf(w, `{"jsonrpc":"2.0","id":%s,"error":{"code":-32601,"message":"method not found"}}`, req.ID)
			return
		}
		result, rpcErr := handle(req.Method, params)
		if rpcErr != nil {
			payload, _ := json.Marshal(rpcErr)
			fmt.Fprintf(w, `{"jsonrpc":"2.0","id":%s,"error":%s}`, req.ID, payload)
			return
		}
		payload, err := json.Marshal(result)
		if err != nil {
			http.Error(w, err.Error(), http.StatusInternalServerError)
			return
		}
		fmt.Fprintf(w, `{"jsonrpc":"2.0","id":%s,"result":%s}`, req.ID, payload)
	}))
	t.Cleanup(s.Close)
	return s
}

func (s *scriptedMCPServer) calls(method string) []map[string]any {
	s.mu.Lock()
	defer s.mu.Unlock()
	out := []map[string]any{}
	for _, req := range s.requests {
		if req.Method == method {
			out = append(out, req.Params)
		}
	}
	return out
}

func echoToolsList(method string, _ map[string]any) (any, *rpcError) {
	if method == "tools/list" {
		return map[string]any{"tools": []map[string]any{
			{"name": "echo", "description": "echo text", "inputSchema": map[string]any{"type": "object"}},
		}}, nil
	}
	return nil, &rpcError{Code: -32601, Message: "method not found"}
}

func toolByName(tools []ehabi.McpTool, name string) (ehabi.McpTool, bool) {
	for _, tool := range tools {
		if tool.Name == name {
			return tool, true
		}
	}
	return ehabi.McpTool{}, false
}

func TestManagerSyntheticToolsExposedOnlyWhenConnected(t *testing.T) {
	srv := newScriptedMCPServer(t, echoToolsList)
	cfgPath := filepath.Join(t.TempDir(), "mcp.json")
	if err := UpsertServerAt(cfgPath, "alpha", map[string]any{"url": srv.URL}); err != nil {
		t.Fatal(err)
	}
	if err := UpsertServerAt(cfgPath, "off", map[string]any{"url": srv.URL, "disabled": true}); err != nil {
		t.Fatal(err)
	}
	mgr := NewManager(cfgPath)
	defer mgr.Close()

	if tools := mgr.ListTools(); len(tools) != 0 {
		t.Fatalf("expected no tools before connect, got %+v", tools)
	}
	if err := mgr.Reload(context.Background()); err != nil {
		t.Fatalf("Reload failed: %v", err)
	}
	tools := mgr.ListTools()
	names := []string{}
	for _, tool := range tools {
		names = append(names, tool.Name)
	}
	want := []string{"alpha__echo", "alpha__get_prompt", "alpha__list_prompts", "alpha__list_resources", "alpha__read_resource"}
	if strings.Join(names, ",") != strings.Join(want, ",") {
		t.Fatalf("expected tools %v, got %v", want, names)
	}
	st, ok := mgr.ServerStatus("alpha")
	if !ok || st.Status != StatusConnected || st.ToolCount != len(want) || strings.Join(st.ToolNames, ",") != strings.Join(want, ",") {
		t.Fatalf("alpha status = %+v (ok=%v), want %d tools %v", st, ok, len(want), want)
	}
	stOff, ok := mgr.ServerStatus("off")
	if !ok || stOff.ToolCount != 0 || len(stOff.ToolNames) != 0 {
		t.Fatalf("disabled server status = %+v (ok=%v), want no tools", stOff, ok)
	}
	for _, name := range []string{"alpha__list_resources", "alpha__read_resource", "alpha__list_prompts", "alpha__get_prompt"} {
		tool, ok := toolByName(tools, name)
		if !ok {
			t.Fatalf("missing synthetic tool %s", name)
		}
		if !strings.Contains(strings.ToLower(tool.Description), "untrusted external data") {
			t.Fatalf("description for %s must flag untrusted external data: %q", name, tool.Description)
		}
		var schema map[string]any
		if err := json.Unmarshal([]byte(tool.ParametersJSON), &schema); err != nil || schema["type"] != "object" {
			t.Fatalf("schema for %s must be a JSON object schema: %q (%v)", name, tool.ParametersJSON, err)
		}
	}
	readTool, _ := toolByName(tools, "alpha__read_resource")
	if !strings.Contains(readTool.ParametersJSON, `"uri"`) || !strings.Contains(readTool.ParametersJSON, `"required"`) {
		t.Fatalf("read_resource schema missing required uri: %q", readTool.ParametersJSON)
	}
	getTool, _ := toolByName(tools, "alpha__get_prompt")
	if !strings.Contains(getTool.ParametersJSON, `"name"`) || !strings.Contains(getTool.ParametersJSON, `"arguments"`) {
		t.Fatalf("get_prompt schema missing name/arguments: %q", getTool.ParametersJSON)
	}

	// Disabled server contributes no synthetic tools.
	for _, tool := range tools {
		if strings.HasPrefix(tool.Name, "off__") {
			t.Fatalf("disabled server leaked tool %s", tool.Name)
		}
	}

	mgr.Close()
	if tools := mgr.ListTools(); len(tools) != 0 {
		t.Fatalf("expected no tools after Close, got %+v", tools)
	}
	if _, _, err := mgr.CallTool(context.Background(), "alpha__list_resources", json.RawMessage(`{}`)); err == nil || !strings.Contains(err.Error(), "not found or server is not connected") {
		t.Fatalf("expected disconnected error for synthetic call, got %v", err)
	}
}

func TestManagerSyntheticToolsRespectDeclaredCapabilities(t *testing.T) {
	resOnly := newScriptedMCPServer(t, echoToolsList)
	resOnly.capabilities = map[string]any{"resources": map[string]any{}}
	none := newScriptedMCPServer(t, echoToolsList)
	none.capabilities = map[string]any{}

	cfgPath := filepath.Join(t.TempDir(), "mcp.json")
	if err := UpsertServerAt(cfgPath, "res", map[string]any{"url": resOnly.URL}); err != nil {
		t.Fatal(err)
	}
	if err := UpsertServerAt(cfgPath, "none", map[string]any{"url": none.URL}); err != nil {
		t.Fatal(err)
	}
	mgr := NewManager(cfgPath)
	defer mgr.Close()
	if err := mgr.Reload(context.Background()); err != nil {
		t.Fatalf("Reload failed: %v", err)
	}
	tools := mgr.ListTools()
	names := []string{}
	for _, tool := range tools {
		names = append(names, tool.Name)
	}
	want := []string{"none__echo", "res__echo", "res__list_resources", "res__read_resource"}
	if strings.Join(names, ",") != strings.Join(want, ",") {
		t.Fatalf("tools = %v, want %v", names, want)
	}
	if st, _ := mgr.ServerStatus("res"); st.ToolCount != 3 {
		t.Fatalf("res tool count = %d, want 3", st.ToolCount)
	}
	if st, _ := mgr.ServerStatus("none"); st.ToolCount != 1 {
		t.Fatalf("none tool count = %d, want 1", st.ToolCount)
	}
	if _, _, err := mgr.CallTool(context.Background(), "res__list_prompts", json.RawMessage(`{}`)); err == nil || !strings.Contains(err.Error(), "not found") {
		t.Fatalf("undeclared prompt tool must not be routable, got %v", err)
	}
	if _, _, err := mgr.CallTool(context.Background(), "none__read_resource", json.RawMessage(`{"uri":"x"}`)); err == nil || !strings.Contains(err.Error(), "not found") {
		t.Fatalf("server without capabilities must not expose synthetic tools, got %v", err)
	}
}

func TestManagerSyntheticResourcesPromptsRoutingAndPagination(t *testing.T) {
	alpha := newScriptedMCPServer(t, func(method string, params map[string]any) (any, *rpcError) {
		switch method {
		case "tools/list":
			return map[string]any{"tools": []map[string]any{
				{"name": "echo", "description": "echo text", "inputSchema": map[string]any{"type": "object"}},
			}}, nil
		case "resources/list":
			cursor, _ := params["cursor"].(string)
			switch cursor {
			case "":
				return map[string]any{
					"resources":  []map[string]any{{"uri": "file:///one", "name": "one", "description": "first resource"}},
					"nextCursor": "page2",
				}, nil
			case "page2":
				return map[string]any{
					"resources":  []map[string]any{{"uri": "file:///two", "name": "two", "mimeType": "text/plain"}},
					"nextCursor": "",
				}, nil
			default:
				return nil, &rpcError{Code: -32602, Message: "bad cursor"}
			}
		case "resources/read":
			uri, _ := params["uri"].(string)
			switch uri {
			case "file:///doc":
				return map[string]any{"contents": []map[string]any{{"uri": uri, "mimeType": "text/plain", "text": "resource body"}}}, nil
			case "file:///bin":
				return map[string]any{"contents": []map[string]any{{"uri": uri, "mimeType": "application/octet-stream", "blob": "AQIDBA=="}}}, nil
			case "file:///note":
				return map[string]any{"contents": []map[string]any{{"uri": uri, "mimeType": "text/plain; charset=utf-8", "blob": "aGVsbG8gYmxvYg=="}}}, nil
			default:
				return nil, &rpcError{Code: -32602, Message: "resource not found"}
			}
		case "prompts/list":
			cursor, _ := params["cursor"].(string)
			switch cursor {
			case "":
				return map[string]any{
					"prompts": []map[string]any{{
						"name":        "review",
						"description": "review code",
						"arguments": []map[string]any{{
							"name": "topic", "description": "what to review", "required": true,
						}},
					}},
					"nextCursor": "prompts2",
				}, nil
			case "prompts2":
				return map[string]any{
					"prompts":    []map[string]any{{"name": "summary", "description": "summarize"}},
					"nextCursor": "",
				}, nil
			default:
				return nil, &rpcError{Code: -32602, Message: "bad cursor"}
			}
		case "prompts/get":
			name, _ := params["name"].(string)
			if name != "review" {
				return nil, &rpcError{Code: -32602, Message: "unknown prompt"}
			}
			if args, ok := params["arguments"].(map[string]any); !ok || args["topic"] != "go" {
				return nil, &rpcError{Code: -32602, Message: "missing prompt argument"}
			}
			return map[string]any{
				"description": "review code",
				"messages": []map[string]any{
					{"role": "user", "content": map[string]any{"type": "text", "text": "Review go"}},
					{"role": "assistant", "content": map[string]any{"type": "text", "text": "Looks good"}},
				},
			}, nil
		default:
			return nil, &rpcError{Code: -32601, Message: "method not found"}
		}
	})
	beta := newScriptedMCPServer(t, func(method string, params map[string]any) (any, *rpcError) {
		switch method {
		case "tools/list":
			return map[string]any{"tools": []map[string]any{}}, nil
		case "resources/list":
			return map[string]any{"resources": []map[string]any{{"uri": "beta://only", "name": "beta"}}}, nil
		default:
			return nil, &rpcError{Code: -32601, Message: "method not found"}
		}
	})
	cfgPath := filepath.Join(t.TempDir(), "mcp.json")
	if err := UpsertServerAt(cfgPath, "alpha", map[string]any{"url": alpha.URL}); err != nil {
		t.Fatal(err)
	}
	if err := UpsertServerAt(cfgPath, "beta", map[string]any{"url": beta.URL}); err != nil {
		t.Fatal(err)
	}
	mgr := NewManager(cfgPath)
	defer mgr.Close()
	if err := mgr.Reload(context.Background()); err != nil {
		t.Fatalf("Reload failed: %v", err)
	}

	out, isErr, err := mgr.CallTool(context.Background(), "alpha__list_resources", nil)
	if err != nil || isErr {
		t.Fatalf("list_resources failed: out=%q isErr=%v err=%v", out, isErr, err)
	}
	if !strings.Contains(out, "file:///one") || !strings.Contains(out, "file:///two") || !strings.Contains(out, "first resource") || strings.Contains(out, "beta://only") {
		t.Fatalf("unexpected list_resources output: %s", out)
	}
	listCalls := alpha.calls("resources/list")
	if len(listCalls) != 2 {
		t.Fatalf("expected 2 resources/list pages, got %d (%+v)", len(listCalls), listCalls)
	}
	if _, hasCursor := listCalls[0]["cursor"]; hasCursor {
		t.Fatalf("first resources/list call should omit cursor: %+v", listCalls[0])
	}
	if listCalls[1]["cursor"] != "page2" {
		t.Fatalf("second resources/list call should send cursor page2: %+v", listCalls[1])
	}

	out, isErr, err = mgr.CallTool(context.Background(), "alpha__read_resource", json.RawMessage(`{"uri":"file:///doc"}`))
	if err != nil || isErr || out != "resource body" {
		t.Fatalf("read_resource text got out=%q isErr=%v err=%v", out, isErr, err)
	}
	readCalls := alpha.calls("resources/read")
	if len(readCalls) != 1 || readCalls[0]["uri"] != "file:///doc" {
		t.Fatalf("unexpected resources/read params: %+v", readCalls)
	}

	out, isErr, err = mgr.CallTool(context.Background(), "alpha__read_resource", json.RawMessage(`{"uri":"file:///bin"}`))
	if err != nil || isErr {
		t.Fatalf("read_resource blob failed: out=%q isErr=%v err=%v", out, isErr, err)
	}
	if !strings.Contains(out, "base64") || !strings.Contains(out, "4 bytes") ||
		!strings.Contains(out, "sha256 9f64a747e1b9") ||
		!strings.Contains(out, "file:///bin") || !strings.Contains(out, "application/octet-stream") || strings.Contains(out, "AQIDBA==") {
		t.Fatalf("expected blob base64 notice without raw blob payload, got %q", out)
	}

	out, isErr, err = mgr.CallTool(context.Background(), "alpha__read_resource", json.RawMessage(`{"uri":"file:///note"}`))
	if err != nil || isErr {
		t.Fatalf("read_resource text blob failed: out=%q isErr=%v err=%v", out, isErr, err)
	}
	if !strings.Contains(out, "binary resource decoded from base64") ||
		!strings.Contains(out, "10 bytes") ||
		!strings.Contains(out, "text preview decoded") ||
		!strings.Contains(out, "hello blob") ||
		strings.Contains(out, "aGVsbG8gYmxvYg==") {
		t.Fatalf("expected decoded text blob preview, got %q", out)
	}

	out, isErr, err = mgr.CallTool(context.Background(), "alpha__list_prompts", json.RawMessage(`{}`))
	if err != nil || isErr {
		t.Fatalf("list_prompts failed: out=%q isErr=%v err=%v", out, isErr, err)
	}
	if !strings.Contains(out, "review") || !strings.Contains(out, "summary") || !strings.Contains(out, "topic") || !strings.Contains(out, "review code") {
		t.Fatalf("unexpected list_prompts output: %s", out)
	}
	promptListCalls := alpha.calls("prompts/list")
	if len(promptListCalls) != 2 || promptListCalls[1]["cursor"] != "prompts2" {
		t.Fatalf("expected paginated prompts/list calls, got %+v", promptListCalls)
	}

	out, isErr, err = mgr.CallTool(context.Background(), "alpha__get_prompt", json.RawMessage(`{"name":"review","arguments":{"topic":"go"}}`))
	if err != nil || isErr {
		t.Fatalf("get_prompt failed: out=%q isErr=%v err=%v", out, isErr, err)
	}
	if !strings.Contains(out, "Description: review code") || !strings.Contains(out, "[user]") || !strings.Contains(out, "Review go") || !strings.Contains(out, "[assistant]") || !strings.Contains(out, "Looks good") {
		t.Fatalf("unexpected get_prompt output: %q", out)
	}
	promptGetCalls := alpha.calls("prompts/get")
	if len(promptGetCalls) != 1 || promptGetCalls[0]["name"] != "review" {
		t.Fatalf("unexpected prompts/get params: %+v", promptGetCalls)
	}
	args, _ := promptGetCalls[0]["arguments"].(map[string]any)
	if args["topic"] != "go" {
		t.Fatalf("expected prompts/get arguments topic=go, got %+v", promptGetCalls[0])
	}

	out, isErr, err = mgr.CallTool(context.Background(), "beta__list_resources", json.RawMessage(`{}`))
	if err != nil || isErr {
		t.Fatalf("beta list_resources failed: out=%q isErr=%v err=%v", out, isErr, err)
	}
	if !strings.Contains(out, "beta://only") || strings.Contains(out, "file:///one") {
		t.Fatalf("synthetic call routed to wrong server: %s", out)
	}
}

func TestFormatPromptMessagesStructuredContent(t *testing.T) {
	got := formatPromptMessages("review code", []mcpPromptMessage{
		{Role: "user", Content: json.RawMessage(`{"type":"text","text":"Review go"}`)},
		{Role: "user", Content: json.RawMessage(`{"type":"image","mimeType":"image/png","data":"AQIDBA=="}`)},
		{Role: "assistant", Content: json.RawMessage(`{"type":"audio","mimeType":"audio/wav","data":"AQIDBA=="}`)},
		{Role: "user", Content: json.RawMessage(`{"type":"resource_link","uri":"file:///spec","name":"spec","mimeType":"text/markdown","description":"spec doc"}`)},
		{Role: "user", Content: json.RawMessage(`{"type":"resource","resource":{"uri":"file:///spec","mimeType":"text/plain","text":"embedded body"}}`)},
		{Role: "user", Content: json.RawMessage(`{"type":"resource","resource":{"uri":"file:///bin","mimeType":"application/octet-stream","blob":"AQIDBA=="}}`)},
		{Role: "user", Content: json.RawMessage(`{"type":"resource","resource":{"uri":"file:///note","mimeType":"text/plain","blob":"aGVsbG8gYmxvYg=="}}`)},
		{Role: "user", Content: json.RawMessage(`{"type":"future","payload":"secret"}`)},
	})
	for _, want := range []string{
		"Description: review code",
		"Review go",
		"[image content: base64 8 chars, 4 bytes, sha256 9f64a747e1b9, mimeType=image/png]",
		"[audio content: base64 8 chars, 4 bytes, sha256 9f64a747e1b9, mimeType=audio/wav]",
		"[resource link, uri=file:///spec, name=spec, mimeType=text/markdown, description=spec doc]",
		"[embedded resource: uri=file:///spec, mimeType=text/plain]\nembedded body",
		"[embedded binary resource omitted: base64 8 chars, 4 bytes, sha256 9f64a747e1b9, uri=file:///bin, mimeType=application/octet-stream]",
		"[embedded resource blob decoded from base64: base64 16 chars, 10 bytes, sha256 e997afd18e5f, text preview decoded, uri=file:///note, mimeType=text/plain]\nhello blob",
		"[unsupported prompt content type=future]",
	} {
		if !strings.Contains(got, want) {
			t.Fatalf("formatted prompt missing %q:\n%s", want, got)
		}
	}
	if strings.Contains(got, "AQIDBA==") || strings.Contains(got, "secret") {
		t.Fatalf("formatted prompt leaked binary or unsupported payload:\n%s", got)
	}
}

func TestManagerSyntheticToolErrors(t *testing.T) {
	srv := newScriptedMCPServer(t, func(method string, params map[string]any) (any, *rpcError) {
		switch method {
		case "tools/list":
			return map[string]any{"tools": []map[string]any{}}, nil
		case "resources/read":
			if uri, _ := params["uri"].(string); uri == "file:///missing" {
				return nil, &rpcError{Code: -32602, Message: "resource not found"}
			}
			return map[string]any{"contents": []map[string]any{}}, nil
		default:
			return nil, &rpcError{Code: -32601, Message: "method not found"}
		}
	})
	cfgPath := filepath.Join(t.TempDir(), "mcp.json")
	if err := UpsertServerAt(cfgPath, "alpha", map[string]any{"url": srv.URL}); err != nil {
		t.Fatal(err)
	}
	mgr := NewManager(cfgPath)
	defer mgr.Close()
	if err := mgr.Reload(context.Background()); err != nil {
		t.Fatalf("Reload failed: %v", err)
	}

	out, isErr, err := mgr.CallTool(context.Background(), "alpha__list_resources", json.RawMessage(`{}`))
	if !isErr || err == nil || !strings.Contains(out, "resources/list failed") || !strings.Contains(out, "method not found") {
		t.Fatalf("expected unsupported resources/list error result, got out=%q isErr=%v err=%v", out, isErr, err)
	}

	out, isErr, err = mgr.CallTool(context.Background(), "alpha__read_resource", json.RawMessage(`{}`))
	if !isErr || err == nil || !strings.Contains(out, "uri") {
		t.Fatalf("expected missing uri error, got out=%q isErr=%v err=%v", out, isErr, err)
	}
	out, isErr, err = mgr.CallTool(context.Background(), "alpha__read_resource", json.RawMessage(`{"uri":`))
	if !isErr || err == nil || !strings.Contains(out, "invalid tool arguments JSON") {
		t.Fatalf("expected invalid JSON error, got out=%q isErr=%v err=%v", out, isErr, err)
	}
	out, isErr, err = mgr.CallTool(context.Background(), "alpha__read_resource", json.RawMessage(`{"uri":"file:///missing"}`))
	if !isErr || err == nil || !strings.Contains(out, "resources/read failed") || !strings.Contains(out, "resource not found") {
		t.Fatalf("expected server error on read, got out=%q isErr=%v err=%v", out, isErr, err)
	}
	out, isErr, err = mgr.CallTool(context.Background(), "alpha__get_prompt", json.RawMessage(`{"name":""}`))
	if !isErr || err == nil || !strings.Contains(out, "name") {
		t.Fatalf("expected required name error, got out=%q isErr=%v err=%v", out, isErr, err)
	}
	out, isErr, err = mgr.CallTool(context.Background(), "alpha__get_prompt", json.RawMessage(`{"name":"review"}`))
	if !isErr || err == nil || !strings.Contains(out, "prompts/get failed") || !strings.Contains(out, "method not found") {
		t.Fatalf("expected unsupported prompts/get error, got out=%q isErr=%v err=%v", out, isErr, err)
	}
}

func TestManagerSyntheticToolCollisionDoesNotShadowRealTool(t *testing.T) {
	srv := newScriptedMCPServer(t, func(method string, params map[string]any) (any, *rpcError) {
		switch method {
		case "tools/list":
			return map[string]any{"tools": []map[string]any{
				{"name": "list_resources", "description": "real tool", "inputSchema": map[string]any{"type": "object"}},
			}}, nil
		case "tools/call":
			return map[string]any{"content": []map[string]any{{"type": "text", "text": "real tool result"}}}, nil
		case "resources/list":
			return map[string]any{"resources": []map[string]any{{"uri": "alpha://resource", "name": "alpha"}}}, nil
		default:
			return nil, &rpcError{Code: -32601, Message: "method not found"}
		}
	})
	cfgPath := filepath.Join(t.TempDir(), "mcp.json")
	if err := UpsertServerAt(cfgPath, "alpha", map[string]any{"url": srv.URL}); err != nil {
		t.Fatal(err)
	}
	mgr := NewManager(cfgPath)
	defer mgr.Close()
	if err := mgr.Reload(context.Background()); err != nil {
		t.Fatalf("Reload failed: %v", err)
	}
	tools := mgr.ListTools()
	if len(tools) != 5 {
		t.Fatalf("expected 5 tools (1 real + 4 synthetic), got %d (%+v)", len(tools), tools)
	}
	syntheticName := withHashSuffix("alpha__list_resources", "alpha\x00synthetic\x00list_resources")
	if _, ok := toolByName(tools, syntheticName); !ok {
		t.Fatalf("expected colliding synthetic tool at %s, got %+v", syntheticName, tools)
	}
	st, ok := mgr.ServerStatus("alpha")
	if !ok || st.ToolCount != 5 || !strings.Contains(strings.Join(st.ToolNames, ","), syntheticName) {
		t.Fatalf("collision status = %+v (ok=%v), want 5 tools including %s", st, ok, syntheticName)
	}

	out, isErr, err := mgr.CallTool(context.Background(), "alpha__list_resources", json.RawMessage(`{}`))
	if err != nil || isErr || out != "real tool result" {
		t.Fatalf("real tool route shadowed: out=%q isErr=%v err=%v", out, isErr, err)
	}
	out, isErr, err = mgr.CallTool(context.Background(), syntheticName, json.RawMessage(`{}`))
	if err != nil || isErr || !strings.Contains(out, "alpha://resource") {
		t.Fatalf("synthetic colliding route failed: out=%q isErr=%v err=%v", out, isErr, err)
	}
}
