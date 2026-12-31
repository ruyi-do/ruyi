package ehabi

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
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

// TestRealBloodKernelServeTurnWithGoHost exercises the full zero-TypeScript stack:
// Go SessionManager -> Blood ruyi_kernel (serve) -> Go EHABI -> Go SQLite EventStore
// -> Shadow-Git snapshots -> streaming OpenAI-compatible SSE mock server.
func TestRealBloodKernelServeTurnWithGoHost(t *testing.T) {
	kernelBin := filepath.Join("..", "..", ".probe-out", "ruyi_kernel")
	if _, err := os.Stat(kernelBin); err != nil {
		t.Skipf("ruyi_kernel not built at %s; skipping live serve test", kernelBin)
	}
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	snapRoot := t.TempDir()

	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "text/event-stream")
		flusher, _ := w.(http.Flusher)
		chunks := []string{
			`data: {"choices":[{"delta":{"content":"hello from go host"}}]}`,
			`data: {"choices":[{"delta":{},"finish_reason":"stop"}],"usage":{"prompt_tokens":9,"completion_tokens":4}}`,
			`data: [DONE]`,
		}
		for _, c := range chunks {
			fmt.Fprintf(w, "%s\n\n", c)
			flusher.Flush()
		}
	}))
	defer ts.Close()

	cfgPath := filepath.Join(t.TempDir(), "ruyi.json")
	cfgJSON, _ := json.Marshal(map[string]any{
		"providers": map[string]any{
			"local": map[string]any{
				"name":         "Local Mock",
				"baseUrl":      ts.URL,
				"authOptional": true,
				"models":       map[string]any{"mock-1": map[string]any{"name": "Mock 1"}},
			},
		},
	})
	if err := os.WriteFile(cfgPath, cfgJSON, 0o600); err != nil {
		t.Fatalf("write config failed: %v", err)
	}
	reg := provider.NewRegistry(provider.RegistryOptions{
		AuthFilePath: "/nonexistent/auth.json",
		ConfigPaths:  []string{cfgPath},
		DefaultModel: "local/mock-1",
	})

	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore open failed: %v", err)
	}
	defer store.Close()

	if _, err := store.OpenSession("ses_go_e2e", []string{root}, ModeReal); err != nil {
		t.Fatalf("OpenSession failed: %v", err)
	}

	sm := NewSessionManager(store, reg, snapshot.New(snapRoot), kernelBin, "local/mock-1")
	if err := sm.StartSession(context.Background(), "ses_go_e2e", []string{root}, "local/mock-1"); err != nil {
		t.Fatalf("StartSession failed: %v", err)
	}
	defer sm.StopAll()

	if _, _, err := store.AdmitInput("ses_go_e2e", "steer", "prompt", "idem_e2e", map[string]string{"text": "say hi"}); err != nil {
		t.Fatalf("AdmitInput failed: %v", err)
	}

	deadline := time.Now().Add(8 * time.Second)
	sawTurnEnd := false
	for time.Now().Before(deadline) {
		evs, _ := store.ReadAfter("ses_go_e2e", -1)
		for _, ev := range evs {
			if ev.Type == "turn/end" {
				sawTurnEnd = true
				break
			}
		}
		if sawTurnEnd {
			break
		}
		time.Sleep(25 * time.Millisecond)
	}
	evs, _ := store.ReadAfter("ses_go_e2e", -1)
	if !sawTurnEnd {
		types := make([]string, 0, len(evs))
		for _, ev := range evs {
			types = append(types, ev.Type)
		}
		t.Fatalf("timed out waiting for turn/end from real Blood kernel; observed events=%v", types)
	}
	if len(evs) < 3 {
		t.Fatalf("expected >= 3 persisted events, got %d", len(evs))
	}
	// The claimed input must be promoted so the serve loop waits for new input instead of re-running the turn.
	deadline = time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		admitted, _ := store.ListInputs("ses_go_e2e", "admitted")
		promoted, _ := store.ListInputs("ses_go_e2e", "promoted")
		if len(admitted) == 0 && len(promoted) == 1 {
			break
		}
		time.Sleep(20 * time.Millisecond)
	}
	admitted, _ := store.ListInputs("ses_go_e2e", "admitted")
	promoted, _ := store.ListInputs("ses_go_e2e", "promoted")
	if len(admitted) != 0 || len(promoted) != 1 {
		t.Fatalf("expected input promoted after turn, admitted=%d promoted=%d", len(admitted), len(promoted))
	}
	time.Sleep(300 * time.Millisecond)
	turnStarts := 0
	evs, _ = store.ReadAfter("ses_go_e2e", -1)
	for _, ev := range evs {
		if ev.Type == "turn/start" {
			turnStarts++
		}
	}
	if turnStarts != 1 {
		t.Fatalf("serve loop must not re-run promoted input; observed %d turn/start events", turnStarts)
	}
}

func TestRealBloodKernelServeMultiTurnProjectionAndControl(t *testing.T) {
	kernelBin := filepath.Join("..", "..", ".probe-out", "ruyi_kernel")
	if _, err := os.Stat(kernelBin); err != nil {
		t.Skipf("ruyi_kernel not built at %s; skipping live multi-turn test", kernelBin)
	}
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	snapRoot := t.TempDir()

	var mu sync.Mutex
	var convBodies []string
	var summarizeCalls int
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		raw, _ := io.ReadAll(r.Body)
		body := string(raw)
		reply := "reply"
		mu.Lock()
		if strings.Contains(body, `"tools"`) {
			convBodies = append(convBodies, body)
			reply = fmt.Sprintf("reply %d", len(convBodies))
		} else {
			summarizeCalls++
			reply = "model summary of earlier turns"
		}
		mu.Unlock()
		w.Header().Set("Content-Type", "text/event-stream")
		flusher, _ := w.(http.Flusher)
		chunks := []string{
			fmt.Sprintf(`data: {"choices":[{"delta":{"content":%q}}]}`, reply),
			`data: {"choices":[{"delta":{},"finish_reason":"stop"}],"usage":{"prompt_tokens":5,"completion_tokens":2}}`,
			`data: [DONE]`,
		}
		for _, c := range chunks {
			fmt.Fprintf(w, "%s\n\n", c)
			flusher.Flush()
		}
	}))
	defer ts.Close()

	cfgPath := filepath.Join(t.TempDir(), "ruyi.json")
	cfgJSON, _ := json.Marshal(map[string]any{
		"providers": map[string]any{
			"local": map[string]any{
				"name":         "Local Mock",
				"baseUrl":      ts.URL,
				"authOptional": true,
				"models":       map[string]any{"mock-1": map[string]any{"name": "Mock 1"}},
			},
		},
	})
	if err := os.WriteFile(cfgPath, cfgJSON, 0o600); err != nil {
		t.Fatalf("write config failed: %v", err)
	}
	reg := provider.NewRegistry(provider.RegistryOptions{AuthFilePath: "/nonexistent/auth.json", ConfigPaths: []string{cfgPath}, DefaultModel: "local/mock-1"})
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore open failed: %v", err)
	}
	defer store.Close()
	if _, err := store.OpenSession("ses_multi", []string{root}, ModeReal); err != nil {
		t.Fatalf("OpenSession failed: %v", err)
	}
	sm := NewSessionManager(store, reg, snapshot.New(snapRoot), kernelBin, "local/mock-1")
	if err := sm.StartSession(context.Background(), "ses_multi", []string{root}, "local/mock-1"); err != nil {
		t.Fatalf("StartSession failed: %v", err)
	}
	defer sm.StopAll()

	countEvents := func(evType string) int {
		evs, _ := store.ReadAfter("ses_multi", -1)
		n := 0
		for _, ev := range evs {
			if ev.Type == evType {
				n++
			}
		}
		return n
	}
	waitFor := func(desc string, cond func() bool) {
		deadline := time.Now().Add(8 * time.Second)
		for time.Now().Before(deadline) {
			if cond() {
				return
			}
			time.Sleep(25 * time.Millisecond)
		}
		t.Fatalf("timed out waiting for %s", desc)
	}
	convRequests := func() []string {
		mu.Lock()
		defer mu.Unlock()
		out := make([]string, len(convBodies))
		copy(out, convBodies)
		return out
	}

	if _, _, err := store.AdmitInput("ses_multi", "steer", "prompt", "k1", map[string]string{"text": "hello turn one"}); err != nil {
		t.Fatalf("admit prompt 1 failed: %v", err)
	}
	waitFor("turn 1 end", func() bool { return countEvents("turn/end") >= 1 })
	reqs := convRequests()
	if len(reqs) != 1 {
		t.Fatalf("expected 1 conversation request after turn 1, got %d", len(reqs))
	}
	if !strings.Contains(reqs[0], "hello turn one") || !strings.Contains(reqs[0], "You are ruyi.") {
		t.Fatalf("first request missing system/user history: %s", reqs[0])
	}

	if _, _, err := store.AdmitInput("ses_multi", "steer", "prompt", "k2", map[string]string{"text": "hello turn two"}); err != nil {
		t.Fatalf("admit prompt 2 failed: %v", err)
	}
	waitFor("turn 2 end", func() bool { return countEvents("turn/end") >= 2 })
	reqs = convRequests()
	if len(reqs) != 2 {
		t.Fatalf("expected 2 conversation requests after turn 2, got %d", len(reqs))
	}
	for _, want := range []string{"hello turn one", "reply 1", "hello turn two"} {
		if !strings.Contains(reqs[1], want) {
			t.Fatalf("second request missing %q: %s", want, reqs[1])
		}
	}

	// Header must be inherited across turns in the same series (prefix cache discipline).
	evs, _ := store.ReadAfter("ses_multi", -1)
	headers := 0
	dispatches := 0
	seriesIDs := map[string]bool{}
	headerSeqs := map[string]bool{}
	for _, ev := range evs {
		var data map[string]any
		_ = json.Unmarshal(ev.Data, &data)
		switch ev.Type {
		case "request/header":
			headers++
		case "request/dispatch":
			dispatches++
			if sid, ok := data["seriesId"].(string); ok {
				seriesIDs[sid] = true
			}
			if hs, ok := data["headerSeq"].(float64); ok {
				headerSeqs[fmt.Sprintf("%d", int(hs))] = true
			}
		}
	}
	if headers != 1 || dispatches != 2 || len(seriesIDs) != 1 || len(headerSeqs) != 1 {
		t.Fatalf("expected one inherited header/series across 2 turns, got headers=%d dispatches=%d series=%v headerSeqs=%v", headers, dispatches, seriesIDs, headerSeqs)
	}

	// Control input: compact must be applied without invoking a conversation turn.
	if _, _, err := store.AdmitInput("ses_multi", "queue", "control", "", map[string]string{"control": "compact"}); err != nil {
		t.Fatalf("admit compact control failed: %v", err)
	}
	waitFor("control applied", func() bool { return countEvents("control/applied") >= 1 && countEvents("compaction/summary") >= 1 })
	if len(convRequests()) != 2 || countEvents("turn/start") != 2 {
		t.Fatalf("control compact must not run a model turn: convRequests=%d turnStarts=%d", len(convRequests()), countEvents("turn/start"))
	}
	promoted, _ := store.ListInputs("ses_multi", "promoted")
	controlPromoted := false
	for _, in := range promoted {
		if in.Kind == "control" && in.Status == "promoted" {
			controlPromoted = true
		}
	}
	if !controlPromoted {
		t.Fatalf("expected control input promoted, got %+v", promoted)
	}

	if _, _, err := store.AdmitInput("ses_multi", "steer", "prompt", "k3", map[string]string{"text": "hello turn three"}); err != nil {
		t.Fatalf("admit prompt 3 failed: %v", err)
	}
	waitFor("turn 3 end", func() bool { return countEvents("turn/end") >= 3 })
	reqs = convRequests()
	if len(reqs) != 3 {
		t.Fatalf("expected 3 conversation requests after turn 3, got %d", len(reqs))
	}
	for _, want := range []string{"Compaction summary", "model summary of earlier turns", "hello turn one", "hello turn three"} {
		if !strings.Contains(reqs[2], want) {
			t.Fatalf("third request after compaction missing %q: %s", want, reqs[2])
		}
	}
	if strings.Contains(reqs[2], "hello turn two") {
		t.Fatalf("third request should hide compacted turn two: %s", reqs[2])
	}
	// Compaction is a surface replace -> next request must start a new series/header.
	if countEvents("request/header") != 2 {
		t.Fatalf("expected a new request/header after compaction, got %d", countEvents("request/header"))
	}
	evs, _ = store.ReadAfter("ses_multi", -1)
	var compactHeader map[string]any
	for _, ev := range evs {
		if ev.Type != "request/header" {
			continue
		}
		var data map[string]any
		_ = json.Unmarshal(ev.Data, &data)
		compactHeader = data
	}
	if compactHeader == nil || compactHeader["changeReason"] != "compaction" {
		t.Fatalf("post-compaction header changeReason = %v, want compaction", compactHeader["changeReason"])
	}
}
