package ehabi

import (
	"context"
	"encoding/json"
	"fmt"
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

func liveWebFetchServer(t *testing.T) (*httptest.Server, map[string]int) {
	t.Helper()
	var mu sync.Mutex
	hits := map[string]int{}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		hits[r.URL.Path]++
		mu.Unlock()
		w.Header().Set("Content-Type", "text/plain; charset=utf-8")
		switch r.URL.Path {
		case "/one":
			_, _ = w.Write([]byte("hello one"))
		case "/two":
			_, _ = w.Write([]byte("hello two"))
		default:
			_, _ = w.Write([]byte("blocked page"))
		}
	}))
	t.Cleanup(srv.Close)
	return srv, hits
}

func fakeLLMServer(t *testing.T, calls [][][3]string) *httptest.Server {
	t.Helper()
	var mu sync.Mutex
	round := 0
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, _ = io.ReadAll(r.Body)
		mu.Lock()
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
	return srv
}

func liveWebFetchSession(t *testing.T, sessionID string, llm *httptest.Server, fetchSrv *httptest.Server) (*eventstore.Store, *SessionManager, string) {
	t.Helper()
	kernelBin := filepath.Join("..", "..", ".probe-out", "ruyi_kernel")
	if _, err := os.Stat(kernelBin); err != nil {
		t.Skipf("ruyi_kernel not built at %s; skipping live webfetch test", kernelBin)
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
	sm.WebfetchEnabled = true
	sm.webFetchResolver = publicFetchResolver()
	fetchURL, err := url.Parse(fetchSrv.URL)
	if err != nil {
		t.Fatal(err)
	}
	sm.webFetchDial = func(ctx context.Context, network, _ string) (net.Conn, error) {
		return (&net.Dialer{Timeout: 2 * time.Second}).DialContext(ctx, network, fetchURL.Host)
	}
	if err := sm.StartSession(context.Background(), sessionID, []string{root}, "local/mock-1"); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(sm.StopAll)
	return store, sm, root
}

func waitForTurnEndOrApproval(t *testing.T, store *eventstore.Store, sm *SessionManager, sessionID string, onApproval func(PendingApprovalInfo)) []eventstore.Event {
	t.Helper()
	deadline := time.Now().Add(12 * time.Second)
	responded := false
	for time.Now().Before(deadline) {
		if onApproval != nil && !responded {
			if srv := sm.GetServer(sessionID); srv != nil {
				pending := srv.ListPendingApprovals()
				if len(pending) > 0 {
					onApproval(pending[0])
					responded = true
				}
			}
		}
		evs, _ := store.ReadAfter(sessionID, -1)
		for _, ev := range evs {
			if ev.Type == "turn/end" {
				return evs
			}
		}
		time.Sleep(20 * time.Millisecond)
	}
	t.Fatalf("timed out waiting for turn/end in %s", sessionID)
	return nil
}

func TestRealBloodKernelWebFetchApprovalAndSavedRule(t *testing.T) {
	fetchSrv, hits := liveWebFetchServer(t)
	fetchURL, _ := url.Parse(fetchSrv.URL)
	base := "http://public.test:" + fetchURL.Port()
	llm := fakeLLMServer(t, [][][3]string{
		{{"c1", "webfetch", fmt.Sprintf(`{"url":"%s/one"}`, base)}},
		{{"c2", "webfetch", fmt.Sprintf(`{"url":"%s/two"}`, base)}},
	})
	sessionID := "ses_webfetch_live_allow"
	store, sm, _ := liveWebFetchSession(t, sessionID, llm, fetchSrv)

	if _, _, err := store.AdmitInput(sessionID, "steer", "prompt", "prompt-get", map[string]string{"text": "fetch pages"}); err != nil {
		t.Fatal(err)
	}
	approvalCount := 0
	var suggested SavedRule
	_ = waitForTurnEndOrApproval(t, store, sm, sessionID, func(p PendingApprovalInfo) {
		approvalCount++
		if p.Action != "webfetch" {
			t.Errorf("approval action = %q, want webfetch", p.Action)
		}
		if p.Resource != base+"/one" {
			t.Errorf("approval resource = %q, want %q", p.Resource, base+"/one")
		}
		if p.SuggestedRule == nil {
			t.Fatalf("webfetch approval missing suggestedRule: %+v", p)
		}
		suggested = *p.SuggestedRule
		if suggested.Action != "webfetch" || suggested.Resource != base+"/*" {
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
		t.Fatalf("approval requested %d times, want 1", approvalCount)
	}
	if hits["/one"] != 1 || hits["/two"] != 1 {
		t.Fatalf("fetch hits = %+v, want /one=1 and /two=1", hits)
	}

	var approvalAsked, approvalDecided, netIntent, netOutcome, webCalls int
	resultText := map[string]string{}
	all, _ := store.ReadAfter(sessionID, -1)
	for _, ev := range all {
		switch ev.Type {
		case "approval/asked":
			approvalAsked++
		case "approval/decided":
			approvalDecided++
		case "effect/intent":
			if strings.Contains(string(ev.Data), "NetFetch") {
				netIntent++
			}
		case "effect/outcome":
			var d map[string]any
			_ = json.Unmarshal(ev.Data, &d)
			if id, ok := d["effectId"].(string); ok && strings.HasPrefix(id, "eff_net_") {
				netOutcome++
			}
		case "tool/call":
			var d map[string]any
			_ = json.Unmarshal(ev.Data, &d)
			if d["name"] == "webfetch" {
				webCalls++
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
	if webCalls != 2 {
		t.Fatalf("webfetch tool/call count = %d, want 2", webCalls)
	}
	if netIntent != 2 || netOutcome != 2 {
		t.Fatalf("NetFetch effect events = intent %d outcome %d, want 2/2", netIntent, netOutcome)
	}
	if !strings.Contains(resultText["c1"], "hello one") || !strings.Contains(resultText["c2"], "hello two") {
		t.Fatalf("webfetch results missing expected content: %+v", resultText)
	}
}

func TestRealBloodKernelWebFetchDenied(t *testing.T) {
	fetchSrv, hits := liveWebFetchServer(t)
	fetchURL, _ := url.Parse(fetchSrv.URL)
	base := "http://public.test:" + fetchURL.Port()
	llm := fakeLLMServer(t, [][][3]string{
		{{"c1", "webfetch", fmt.Sprintf(`{"url":"%s/blocked"}`, base)}},
	})
	sessionID := "ses_webfetch_live_deny"
	store, sm, _ := liveWebFetchSession(t, sessionID, llm, fetchSrv)
	if _, _, err := store.AdmitInput(sessionID, "steer", "prompt", "prompt-deny", map[string]string{"text": "fetch page"}); err != nil {
		t.Fatal(err)
	}
	waitForTurnEndOrApproval(t, store, sm, sessionID, func(p PendingApprovalInfo) {
		if _, err := sm.GetServer(sessionID).RespondApproval(p.ApprovalID, "deny", nil); err != nil {
			t.Fatalf("RespondApproval deny: %v", err)
		}
	})
	if hits["/blocked"] != 0 {
		t.Fatalf("denied fetch reached the network: %+v", hits)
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
		t.Fatalf("denied webfetch logged %d NetFetch intents, want 0", netIntent)
	}
	if !strings.Contains(result, "PERMISSION_DENIED") {
		t.Fatalf("tool result missing PERMISSION_DENIED: %s", result)
	}
}
