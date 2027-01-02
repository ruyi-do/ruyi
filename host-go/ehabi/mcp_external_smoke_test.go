package ehabi_test

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"ruyi.local/host/mcpclient"
	"ruyi.local/host/ehabi"
	"ruyi.local/host/eventstore"
	"ruyi.local/host/provider"
	"ruyi.local/host/snapshot"
)

// TestRealMCPServerExternalSmoke exercises kernel -> EHABI mcp.call -> capability
// verifier -> mcpclient.Manager against real @modelcontextprotocol/server-everything
// subprocesses (stdio and Streamable HTTP). Opt-in via RUYI_MCP_SMOKE_ENTRY (stdio
// server dist/index.js path) and RUYI_MCP_SMOKE_HTTP_URL (streamableHttp endpoint).
func TestRealMCPServerExternalSmoke(t *testing.T) {
	entry := strings.TrimSpace(os.Getenv("RUYI_MCP_SMOKE_ENTRY"))
	httpURL := strings.TrimSpace(os.Getenv("RUYI_MCP_SMOKE_HTTP_URL"))
	if entry == "" || httpURL == "" {
		t.Skip("set RUYI_MCP_SMOKE_ENTRY and RUYI_MCP_SMOKE_HTTP_URL to run external MCP smoke")
	}
	kernelBin := filepath.Join("..", "..", ".probe-out", "ruyi_kernel")
	if _, err := os.Stat(kernelBin); err != nil {
		t.Skipf("ruyi_kernel not built at %s", kernelBin)
	}
	nodeBin := strings.TrimSpace(os.Getenv("RUYI_MCP_SMOKE_NODE"))
	if nodeBin == "" {
		nodeBin = "node"
	}
	t.Setenv("HOME", t.TempDir())
	t.Setenv("RUYI_HOME", t.TempDir())

	mcpDir := t.TempDir()
	cfgPath := filepath.Join(mcpDir, "mcp.json")
	cfgJSON, _ := json.Marshal(map[string]any{
		"mcpServers": map[string]any{
			"stdioSrv": map[string]any{"command": nodeBin, "args": []string{entry}, "transport": "stdio"},
			"httpSrv":  map[string]any{"url": httpURL, "transport": "http"},
		},
	})
	if err := os.WriteFile(cfgPath, cfgJSON, 0o600); err != nil {
		t.Fatal(err)
	}
	mgr := mcpclient.NewManager(cfgPath)
	t.Cleanup(mgr.Close)
	ctx, cancel := context.WithTimeout(context.Background(), 60*time.Second)
	defer cancel()
	if err := mgr.Reload(ctx); err != nil {
		t.Fatalf("MCP manager reload against real servers: %v", err)
	}
	for _, name := range []string{"stdioSrv", "httpSrv"} {
		st, ok := mgr.ServerStatus(name)
		if !ok || st.Status != mcpclient.StatusConnected || st.ToolCount == 0 {
			t.Fatalf("server %s status=%+v ok=%v, want connected with tools", name, st, ok)
		}
	}

	findName := func(prefix, suffix string) string {
		fullPrefix := prefix + "__"
		for _, tool := range mgr.ListTools() {
			if strings.HasPrefix(tool.Name, fullPrefix) && strings.HasSuffix(tool.Name, suffix) {
				return tool.Name
			}
		}
		t.Fatalf("tool suffix %q not found under prefix %q", suffix, prefix)
		return ""
	}
	stdioEcho := findName("stdioSrv", "__echo")
	stdioListRes := findName("stdioSrv", "__list_resources")
	stdioReadRes := findName("stdioSrv", "__read_resource")
	stdioListPrompts := findName("stdioSrv", "__list_prompts")
	stdioGetPrompt := findName("stdioSrv", "__get_prompt")
	httpEcho := findName("httpSrv", "__echo")
	t.Logf("discovered real MCP tools: echo=%s listRes=%s readRes=%s listPrompts=%s getPrompt=%s httpEcho=%s", stdioEcho, stdioListRes, stdioReadRes, stdioListPrompts, stdioGetPrompt, httpEcho)

	// Phase A runs a dynamic round-by-round scripted LLM so later calls can reuse
	// a real URI discovered by list_resources from the real server.
	var plannedURI atomic.Value
	plannedURI.Store("demo://resource/static/document/README.md")
	rounds := [][3][]string{
		{{"r1", stdioEcho, mustArgs(map[string]any{"message": "MCP_REAL_STDIO_OK"})}},
		{{"r2", stdioListRes, "{}"}},
		{{"r3", stdioReadRes, "DYN_READ_URI"}},
		{{"r4", stdioListPrompts, "{}"}},
		{{"r5", stdioGetPrompt, "{\"name\":\"simple-prompt\"}"}},
		{{"r6", stdioEcho, "{}"}},
		{{"r7", httpEcho, mustArgs(map[string]any{"message": "MCP_REAL_HTTP_OK"})}},
	}
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = store.Close() })
	sid := "ses_mcp_real"
	if _, err := store.OpenSession(sid, []string{root}, ehabi.ModeReal); err != nil {
		t.Fatal(err)
	}

	var mu sync.Mutex
	round := 0
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, _ = io.ReadAll(r.Body)
		mu.Lock()
		n := round
		round++
		mu.Unlock()
		w.Header().Set("Content-Type", "text/event-stream")
		fl, _ := w.(http.Flusher)
		var chunks []string
		if n < len(rounds) {
			rc := rounds[n][0]
			args := rc[2]
			if args == "DYN_READ_URI" {
				args = mustArgs(map[string]any{"uri": plannedURI.Load().(string)})
			}
			chunks = mcpSmokeSSEChunks([][3]string{{rc[0], rc[1], args}})
		} else {
			chunks = []string{
				"data: {\"choices\":[{\"delta\":{\"content\":\"MCP_MATRIX_DONE\"}}]}\n\n",
				"data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}],\"usage\":{\"prompt_tokens\":10,\"completion_tokens\":2}}\n\n",
				"data: [DONE]\n\n",
			}
		}
		for _, c := range chunks {
			fmt.Fprint(w, c)
			fl.Flush()
		}
	}))
	defer ts.Close()

	cfgP := filepath.Join(t.TempDir(), "ruyi.json")
	cfgB, _ := json.Marshal(map[string]any{"providers": map[string]any{"local": map[string]any{"name": "Local Mock", "baseUrl": ts.URL, "authOptional": true, "models": map[string]any{"mock-1": map[string]any{"name": "Mock 1"}}}}})
	if err := os.WriteFile(cfgP, cfgB, 0o600); err != nil {
		t.Fatal(err)
	}
	reg := provider.NewRegistry(provider.RegistryOptions{AuthFilePath: "/nonexistent/auth.json", ConfigPaths: []string{cfgP}, DefaultModel: "local/mock-1"})
	sm := ehabi.NewSessionManager(store, reg, snapshot.New(t.TempDir()), kernelBin, "local/mock-1")
	sm.MCP = mgr
	if err := sm.StartSession(context.Background(), sid, []string{root}, "local/mock-1"); err != nil {
		t.Fatal(err)
	}
	defer sm.StopAll()

	stopApprove := make(chan struct{})
	var approvals atomic.Int32
	go func() {
		for {
			select {
			case <-stopApprove:
				return
			default:
			}
			srv := sm.GetServer(sid)
			if srv != nil {
				for _, p := range srv.ListPendingApprovals() {
					if _, err := srv.RespondApproval(p.ApprovalID, "allow", nil); err == nil {
						approvals.Add(1)
					}
				}
			}
			time.Sleep(20 * time.Millisecond)
		}
	}()

	if _, _, err := store.AdmitInput(sid, "steer", "prompt", "mcp-matrix-1", map[string]string{"text": "Run the scripted MCP matrix calls in order."}); err != nil {
		t.Fatal(err)
	}

	uriRe := regexp.MustCompile("demo://[^\\s\\]\\)\\[\\\"\x60]+")
	deadline := time.Now().Add(90 * time.Second)
	for time.Now().Before(deadline) {
		evList, _ := store.ReadAfter(sid, -1)
		ended := 0
		for _, ev := range evList {
			if ev.Type == "turn/end" {
				ended++
			}
			if ev.Type == "tool/result" {
				var d map[string]any
				_ = json.Unmarshal(ev.Data, &d)
				if cid, _ := d["callId"].(string); cid == "r2" {
					if u := uriRe.FindString(mcpEventText(d)); u != "" {
						plannedURI.Store(u)
					}
				}
			}
		}
		if ended >= 1 {
			break
		}
		time.Sleep(30 * time.Millisecond)
	}
	close(stopApprove)

	evList, err := store.ReadAfter(sid, -1)
	if err != nil {
		t.Fatal(err)
	}
	results := map[string]map[string]any{}
	endedCount := 0
	for _, ev := range evList {
		if ev.Type == "turn/end" {
			endedCount++
		}
		if ev.Type == "tool/result" {
			var d map[string]any
			_ = json.Unmarshal(ev.Data, &d)
			if cid, _ := d["callId"].(string); cid != "" {
				results[cid] = d
			}
		}
	}
	if endedCount != 1 {
		t.Fatalf("turn/end count = %d, want 1; approvals=%d", endedCount, approvals.Load())
	}
	checkMCPResultOK(t, results, "r1", "MCP_REAL_STDIO_OK")
	checkMCPResultOK(t, results, "r2", "")
	checkMCPResultOK(t, results, "r3", "")
	checkMCPResultOK(t, results, "r4", "")
	checkMCPResultOK(t, results, "r5", "")
	checkMCPResultOK(t, results, "r7", "MCP_REAL_HTTP_OK")

	// r6 sent invalid echo args: real server must reject via isError (or MCP error).
	r6Text := mcpEventText(results["r6"])
	r6IsErr := mcpResultIsError(results["r6"])
	if !r6IsErr {
		t.Fatalf("expected isError on invalid MCP args, got: %s", r6Text)
	}
	t.Logf("r6 invalid args mapped to error result: isError=%v snippet=%s", r6IsErr, shortStr(r6Text, 220))
	t.Logf("real MCP matrix passed: stdio tools, list/read resources, list/get prompts, HTTP streamable tool, isError; kernel approvals granted=%d, resourceURI=%s", approvals.Load(), plannedURI.Load())
}

func mustArgs(v map[string]any) string {
	raw, _ := json.Marshal(v)
	return string(raw)
}

func mcpEventText(d map[string]any) string {
	msg, ok := d["message"].(map[string]any)
	if !ok {
		return fmt.Sprintf("%v", d)
	}
	switch c := msg["content"].(type) {
	case string:
		return c
	case []any:
		parts := []string{}
		for _, item := range c {
			if m, ok := item.(map[string]any); ok {
				if txt, ok := m["text"].(string); ok {
					parts = append(parts, txt)
				}
			}
		}
		if len(parts) > 0 {
			return strings.Join(parts, "\n")
		}
	}
	return fmt.Sprintf("%v", msg["content"])
}

func mcpResultIsError(d map[string]any) bool {
	if msg, ok := d["message"].(map[string]any); ok {
		if b, ok := msg["isError"].(bool); ok {
			return b
		}
	}
	if b, ok := d["isError"].(bool); ok {
		return b
	}
	return false
}

func checkMCPResultOK(t *testing.T, results map[string]map[string]any, callID, wantSubstr string) {
	t.Helper()
	d, ok := results[callID]
	if !ok {
		t.Fatalf("missing tool/result for %s", callID)
	}
	if mcpResultIsError(d) {
		t.Fatalf("tool result %s isError=true: %s", callID, shortStr(mcpEventText(d), 400))
	}
	if wantSubstr != "" && !strings.Contains(mcpEventText(d), wantSubstr) {
		t.Fatalf("tool result %s missing %q: %s", callID, wantSubstr, shortStr(mcpEventText(d), 400))
	}
}

func shortStr(s string, n int) string {
	if len(s) <= n {
		return s
	}
	return s[:n] + "..."
}

func mcpSmokeSSEChunks(toolCalls [][3]string) []string {
	var chunks []string
	for i, tc := range toolCalls {
		argJSON, _ := json.Marshal(tc[2])
		chunks = append(chunks, fmt.Sprintf(
			"data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":%d,\"id\":%q,\"function\":{\"name\":%q,\"arguments\":%s}}]}}]}\n\n",
			i, tc[0], tc[1], argJSON))
	}
	chunks = append(chunks, "data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"tool_calls\"}],\"usage\":{\"prompt_tokens\":10,\"completion_tokens\":5}}\n\n")
	chunks = append(chunks, "data: [DONE]\n\n")
	return chunks
}
