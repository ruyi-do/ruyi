package ehabi

import (
	"context"
	"encoding/json"
	"fmt"
	"html"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"ruyi.local/host/eventstore"
	"ruyi.local/host/provider"
	"ruyi.local/host/snapshot"
)

func liveWebSearchServer(t *testing.T) (*httptest.Server, func() map[string]int) {
	t.Helper()
	var mu sync.Mutex
	hits := map[string]int{}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/search" {
			http.NotFound(w, r)
			return
		}
		q := r.URL.Query().Get("q")
		mu.Lock()
		hits[q]++
		mu.Unlock()
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		fmt.Fprintf(w, `<html><body><div class="result"><h2><a class="result__a" href="https://example.com/result?q=%s">Result %s</a></h2><div class="result__snippet">Snippet %s</div></div></body></html>`,
			url.QueryEscape(q), html.EscapeString(q), html.EscapeString(q))
	}))
	t.Cleanup(srv.Close)
	return srv, func() map[string]int {
		mu.Lock()
		defer mu.Unlock()
		out := map[string]int{}
		for k, v := range hits {
			out[k] = v
		}
		return out
	}
}

func fakeLLMServerCapture(t *testing.T, calls [][][3]string) (*httptest.Server, func() []string) {
	t.Helper()
	var mu sync.Mutex
	round := 0
	bodies := []string{}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		raw, _ := io.ReadAll(r.Body)
		mu.Lock()
		bodies = append(bodies, string(raw))
		n := round
		round++
		mu.Unlock()
		w.Header().Set("Content-Type", "text/event-stream")
		flusher, _ := w.(http.Flusher)
		var chunks []string
		if n < len(calls) {
			chunks = sseToolCallChunks(calls[n])
		} else {
			chunks = []string{
				"data: {\"choices\":[{\"delta\":{\"content\":\"done\"}}]}\n\n",
				"data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}],\"usage\":{\"prompt_tokens\":5,\"completion_tokens\":2}}\n\n",
				"data: [DONE]\n\n",
			}
		}
		for _, c := range chunks {
			fmt.Fprint(w, c)
			flusher.Flush()
		}
	}))
	t.Cleanup(srv.Close)
	return srv, func() []string {
		mu.Lock()
		defer mu.Unlock()
		return append([]string{}, bodies...)
	}
}

func liveWebSearchSession(t *testing.T, sessionID string, llm *httptest.Server, searchSrv *httptest.Server, webfetchEnabled bool) (*eventstore.Store, *SessionManager, string) {
	t.Helper()
	kernelBin := filepath.Join("..", "..", ".probe-out", "ruyi_kernel")
	if _, err := os.Stat(kernelBin); err != nil {
		t.Skipf("ruyi_kernel not built at %s; skipping live websearch test", kernelBin)
	}
	isolateSkillEnv(t)
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	cfgPath := filepath.Join(t.TempDir(), "ruyi.json")
	cfgJSON, _ := json.Marshal(map[string]any{
		"providers": map[string]any{
			"local": map[string]any{
				"name":         "Local Mock",
				"baseUrl":      llm.URL,
				"authOptional": true,
				"models":       map[string]any{"mock-1": map[string]any{"name": "Mock 1"}},
			},
		},
	})
	if err := os.WriteFile(cfgPath, cfgJSON, 0o600); err != nil {
		t.Fatal(err)
	}
	reg := provider.NewRegistry(provider.RegistryOptions{AuthFilePath: "/nonexistent/auth.json", ConfigPaths: []string{cfgPath}, DefaultModel: "local/mock-1"})
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { store.Close() })
	if _, err := store.OpenSession(sessionID, []string{root}, ModeReal); err != nil {
		t.Fatal(err)
	}
	sm := NewSessionManager(store, reg, snapshot.New(t.TempDir()), kernelBin, "local/mock-1")
	sm.WebfetchEnabled = webfetchEnabled
	searchURL, err := url.Parse(searchSrv.URL)
	if err != nil {
		t.Fatal(err)
	}
	sm.WebSearchEndpoint = "http://public.test:" + searchURL.Port() + "/search?q={query}"
	sm.webFetchResolver = publicFetchResolver()
	sm.webFetchDial = func(ctx context.Context, network, _ string) (net.Conn, error) {
		return (&net.Dialer{Timeout: 2 * time.Second}).DialContext(ctx, network, searchURL.Host)
	}
	if err := sm.StartSession(context.Background(), sessionID, []string{root}, "local/mock-1"); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(sm.StopAll)
	return store, sm, root
}

func TestRealBloodKernelWebSearchApprovalAndSavedRule(t *testing.T) {
	searchSrv, hitsFn := liveWebSearchServer(t)
	llm, bodies := fakeLLMServerCapture(t, [][][3]string{
		{{"c1", "websearch", `{"query":"first query","maxResults":2}`}},
		{{"c2", "websearch", `{"query":"second query"}`}},
	})
	sessionID := "ses_websearch_live_allow"
	store, sm, _ := liveWebSearchSession(t, sessionID, llm, searchSrv, true)
	if _, _, err := store.AdmitInput(sessionID, "steer", "prompt", "prompt-search", map[string]string{"text": "search the web"}); err != nil {
		t.Fatal(err)
	}
	approvalCount := 0
	_ = waitForTurnEndOrApproval(t, store, sm, sessionID, func(p PendingApprovalInfo) {
		approvalCount++
		if p.ToolName != "websearch" || p.Action != "websearch" || p.Resource != "websearch" {
			t.Errorf("unexpected websearch approval: %+v", p)
		}
		if p.SuggestedRule == nil {
			t.Fatalf("websearch approval missing suggestedRule: %+v", p)
		}
		suggested := *p.SuggestedRule
		if suggested.Action != "websearch" || suggested.Resource != "websearch" {
			t.Fatalf("unexpected suggestedRule: %+v", suggested)
		}
		res, err := sm.GetServer(sessionID).RespondApproval(p.ApprovalID, "allow", &suggested)
		if err != nil {
			t.Fatalf("RespondApproval: %v", err)
		}
		if res.Outcome != "allowed-once" {
			t.Fatalf("unexpected approval outcome: %+v", res)
		}
	})
	if approvalCount != 1 {
		t.Fatalf("websearch approval requested %d times, want 1 (saved rule must cover the second query)", approvalCount)
	}
	hits := hitsFn()
	if hits["first query"] != 1 || hits["second query"] != 1 {
		t.Fatalf("search endpoint hits = %+v, want both queries once", hits)
	}

	var approvalAsked, approvalDecided, netIntent, netOutcome, searchCalls int
	resultText := map[string]string{}
	all, _ := store.ReadAfter(sessionID, -1)
	for _, ev := range all {
		switch ev.Type {
		case "approval/asked":
			approvalAsked++
		case "approval/decided":
			approvalDecided++
		case "effect/intent":
			if strings.Contains(string(ev.Data), "NetFetch") && strings.Contains(string(ev.Data), "search:first query") {
				netIntent++
			}
			if strings.Contains(string(ev.Data), "NetFetch") && strings.Contains(string(ev.Data), "search:second query") {
				netIntent++
			}
		case "effect/outcome":
			var d map[string]any
			_ = json.Unmarshal(ev.Data, &d)
			if id, ok := d["effectId"].(string); ok && strings.HasPrefix(id, "eff_search_") {
				netOutcome++
			}
		case "tool/call":
			var d map[string]any
			_ = json.Unmarshal(ev.Data, &d)
			if d["name"] == "websearch" {
				searchCalls++
			}
		case "tool/result":
			var d map[string]any
			_ = json.Unmarshal(ev.Data, &d)
			cid, _ := d["callId"].(string)
			if msg, ok := d["message"].(map[string]any); ok {
				if cts, ok := msg["content"].([]any); ok {
					for _, ct := range cts {
						if m, ok := ct.(map[string]any); ok && m["type"] == "text" {
							resultText[cid] += fmt.Sprint(m["text"])
						}
					}
				}
			}
		}
	}
	if approvalAsked != 1 || approvalDecided != 1 {
		t.Fatalf("approval events = asked %d decided %d, want 1/1", approvalAsked, approvalDecided)
	}
	if searchCalls != 2 {
		t.Fatalf("websearch tool/call count = %d, want 2", searchCalls)
	}
	if netIntent != 2 || netOutcome != 2 {
		t.Fatalf("NetFetch effect events = intent %d outcome %d, want 2/2", netIntent, netOutcome)
	}
	if !strings.Contains(resultText["c1"], "1. Result first query") || !strings.Contains(resultText["c1"], "Snippet first query") {
		t.Fatalf("c1 websearch result missing expected content: %+v", resultText)
	}
	if !strings.Contains(resultText["c2"], "1. Result second query") || !strings.Contains(resultText["c2"], "Snippet second query") {
		t.Fatalf("c2 websearch result missing expected content: %+v", resultText)
	}
	if len(resultText) != 2 {
		t.Fatalf("expected exactly two tool results, got %+v", resultText)
	}
	reqBodies := bodies()
	if len(reqBodies) == 0 || !strings.Contains(reqBodies[0], `"name":"websearch"`) || !strings.Contains(reqBodies[0], `"maxResults"`) || !strings.Contains(reqBodies[0], `"minimum":1`) {
		t.Fatalf("first LLM request body missing websearch schema: %s", strings.Join(reqBodies, "\n"))
	}
}

func TestRealBloodKernelWebSearchDenied(t *testing.T) {
	searchSrv, hitsFn := liveWebSearchServer(t)
	llm := fakeLLMServer(t, [][][3]string{
		{{"c1", "websearch", `{"query":"denied query"}`}},
	})
	sessionID := "ses_websearch_live_deny"
	store, sm, _ := liveWebSearchSession(t, sessionID, llm, searchSrv, true)
	if _, _, err := store.AdmitInput(sessionID, "steer", "prompt", "prompt-deny", map[string]string{"text": "search the web"}); err != nil {
		t.Fatal(err)
	}
	_ = waitForTurnEndOrApproval(t, store, sm, sessionID, func(p PendingApprovalInfo) {
		if _, err := sm.GetServer(sessionID).RespondApproval(p.ApprovalID, "deny", nil); err != nil {
			t.Fatalf("RespondApproval deny: %v", err)
		}
	})
	if hits := hitsFn(); len(hits) != 0 {
		t.Fatalf("denied websearch reached the network: %+v", hits)
	}
	all, _ := store.ReadAfter(sessionID, -1)
	var netIntent int
	var result string
	for _, ev := range all {
		if ev.Type == "effect/intent" && strings.Contains(string(ev.Data), "NetFetch") {
			netIntent++
		}
		if ev.Type == "tool/result" {
			result += string(ev.Data)
		}
	}
	if netIntent != 0 {
		t.Fatalf("denied websearch logged %d NetFetch intents, want 0", netIntent)
	}
	if !strings.Contains(result, "PERMISSION_DENIED") {
		t.Fatalf("tool result missing PERMISSION_DENIED: %s", result)
	}
}

func TestRealBloodKernelWebSearchInvalidArgs(t *testing.T) {
	searchSrv, hitsFn := liveWebSearchServer(t)
	llm, bodies := fakeLLMServerCapture(t, [][][3]string{
		{{"c1", "websearch", `{"query":""}`}},
		{{"c2", "websearch", `{"query":"ok","maxResults":11}`}},
		{{"c3", "websearch", `{"query":"   "}`}},
	})
	sessionID := "ses_websearch_live_invalid"
	store, sm, _ := liveWebSearchSession(t, sessionID, llm, searchSrv, true)
	if _, _, err := store.AdmitInput(sessionID, "steer", "prompt", "prompt-invalid", map[string]string{"text": "search"}); err != nil {
		t.Fatal(err)
	}
	_ = waitForTurnEndOrApproval(t, store, sm, sessionID, func(p PendingApprovalInfo) {
		t.Errorf("unexpected approval request: %+v", p)
		_, _ = sm.GetServer(sessionID).RespondApproval(p.ApprovalID, "deny", nil)
	})
	if hits := hitsFn(); len(hits) != 0 {
		t.Fatalf("invalid websearch reached the network: %+v", hits)
	}
	all, _ := store.ReadAfter(sessionID, -1)
	var result string
	var netIntent int
	for _, ev := range all {
		if ev.Type == "effect/intent" && strings.Contains(string(ev.Data), "NetFetch") {
			netIntent++
		}
		if ev.Type == "tool/result" {
			result += string(ev.Data)
		}
	}
	if netIntent != 0 {
		t.Fatalf("invalid websearch logged %d NetFetch intents, want 0", netIntent)
	}
	if strings.Count(result, "INVALID_ARGS:") != 3 {
		t.Fatalf("expected three INVALID_ARGS tool results: %s", result)
	}
	reqBodies := bodies()
	if len(reqBodies) == 0 || !strings.Contains(reqBodies[0], `"name":"websearch"`) {
		t.Fatalf("websearch schema must be exposed when webfetch is enabled")
	}
}

func TestRealBloodKernelWebSearchDisabledGate(t *testing.T) {
	searchSrv, hitsFn := liveWebSearchServer(t)
	llm, bodies := fakeLLMServerCapture(t, [][][3]string{
		{{"c1", "websearch", `{"query":"disabled query"}`}},
	})
	sessionID := "ses_websearch_live_disabled"
	store, sm, _ := liveWebSearchSession(t, sessionID, llm, searchSrv, false)
	if _, _, err := store.AdmitInput(sessionID, "steer", "prompt", "prompt-disabled", map[string]string{"text": "search"}); err != nil {
		t.Fatal(err)
	}
	_ = waitForTurnEndOrApproval(t, store, sm, sessionID, func(p PendingApprovalInfo) {
		t.Errorf("unexpected approval request: %+v", p)
		_, _ = sm.GetServer(sessionID).RespondApproval(p.ApprovalID, "deny", nil)
	})
	if hits := hitsFn(); len(hits) != 0 {
		t.Fatalf("disabled websearch reached the network: %+v", hits)
	}
	all, _ := store.ReadAfter(sessionID, -1)
	var result string
	var netIntent int
	for _, ev := range all {
		if ev.Type == "effect/intent" && strings.Contains(string(ev.Data), "NetFetch") {
			netIntent++
		}
		if ev.Type == "tool/result" {
			result += string(ev.Data)
		}
	}
	if netIntent != 0 {
		t.Fatalf("disabled websearch logged %d NetFetch intents, want 0", netIntent)
	}
	if !strings.Contains(result, "WEBFETCH_DISABLED") {
		t.Fatalf("tool results missing WEBFETCH_DISABLED: %s", result)
	}
	reqBodies := bodies()
	if len(reqBodies) == 0 || strings.Contains(reqBodies[0], `"name":"websearch"`) {
		t.Fatalf("websearch schema must be hidden when webfetch is disabled")
	}
}
