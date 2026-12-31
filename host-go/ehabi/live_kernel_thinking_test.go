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

// TestRealBloodKernelThinkingPolicyFlowsIntoHeaderAndWire pins GAP-02 end to end:
// switching policy/set thinking from auto -> high triggers a new request/header
// with reason "change" + startsSeries (a cold start), the new header.config
// records thinkingMode=high, and the HTTP body sent to the provider actually
// carries thinking {type:"enabled"}.
func TestRealBloodKernelThinkingPolicyFlowsIntoHeaderAndWire(t *testing.T) {
	kernelBin := filepath.Join("..", "..", ".probe-out", "ruyi_kernel")
	if _, err := os.Stat(kernelBin); err != nil {
		t.Skipf("ruyi_kernel not built at %s; skipping live thinking test", kernelBin)
	}
	isolateSkillEnv(t)
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)

	var mu sync.Mutex
	var bodies []string
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		raw, _ := io.ReadAll(r.Body)
		mu.Lock()
		bodies = append(bodies, string(raw))
		mu.Unlock()
		w.Header().Set("Content-Type", "text/event-stream")
		flusher, _ := w.(http.Flusher)
		chunks := []string{
			`data: {"choices":[{"delta":{"content":"ok"}}]}`,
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
				"name":           "Local Mock",
				"baseUrl":        ts.URL,
				"authOptional":   true,
				"thinkingFormat": "deepseek-object",
				"models":         map[string]any{"mock-1": map[string]any{"name": "Mock 1"}},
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
	defer store.Close()
	if _, err := store.OpenSession("ses_think_live", []string{root}, ModeReal); err != nil {
		t.Fatal(err)
	}
	sm := NewSessionManager(store, reg, snapshot.New(t.TempDir()), kernelBin, "local/mock-1")
	if err := sm.StartSession(context.Background(), "ses_think_live", []string{root}, "local/mock-1"); err != nil {
		t.Fatal(err)
	}
	defer sm.StopAll()

	count := func(evType string) int {
		evs, _ := store.ReadAfter("ses_think_live", -1)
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
	getBody := func(i int) string {
		mu.Lock()
		defer mu.Unlock()
		if i < len(bodies) {
			return bodies[i]
		}
		return ""
	}

	// Turn 1: no thinking policy yet -> thinkingMode auto in header, no thinking field.
	if _, _, err := store.AdmitInput("ses_think_live", "steer", "prompt", "t1", map[string]string{"text": "turn one"}); err != nil {
		t.Fatal(err)
	}
	waitFor("turn 1 end", func() bool { return count("turn/end") >= 1 })
	if got := getBody(0); strings.Contains(got, `"thinking"`) {
		t.Fatalf("turn 1 (auto) should not send thinking field: %s", got)
	}

	// Switch thinking -> high (same path POST /sessions/{id}/mode uses: policy/set).
	if _, err := store.Append("ses_think_live", []eventstore.EventInput{
		{Type: "policy/set", Data: map[string]string{"key": "thinking", "value": "high"}},
	}); err != nil {
		t.Fatal(err)
	}
	if _, _, err := store.AdmitInput("ses_think_live", "steer", "prompt", "t2", map[string]string{"text": "turn two"}); err != nil {
		t.Fatal(err)
	}
	waitFor("turn 2 end", func() bool { return count("turn/end") >= 2 })

	if got := getBody(1); !strings.Contains(got, `"thinking":{"type":"enabled"}`) {
		t.Fatalf("turn 2 (thinking=high) must send thinking enabled on the wire: %s", got)
	}

	evs, _ := store.ReadAfter("ses_think_live", -1)
	var headers []map[string]any
	for _, ev := range evs {
		if ev.Type != "request/header" {
			continue
		}
		var data map[string]any
		_ = json.Unmarshal(ev.Data, &data)
		headers = append(headers, data)
	}
	if len(headers) != 2 {
		t.Fatalf("expected 2 request/header (initial + change), got %d", len(headers))
	}
	if headers[0]["reason"] != "initial" {
		t.Fatalf("first header reason = %v, want initial", headers[0]["reason"])
	}
	if headers[0]["changeReason"] != "initial" {
		t.Fatalf("first header changeReason = %v, want initial", headers[0]["changeReason"])
	}
	if headers[1]["reason"] != "change" {
		t.Fatalf("second header reason = %v, want change", headers[1]["reason"])
	}
	if headers[1]["changeReason"] != "route" {
		t.Fatalf("second header changeReason = %v, want route", headers[1]["changeReason"])
	}
	if headers[1]["startsSeries"] != true {
		t.Fatalf("second header must start a new series (cold start), got %+v", headers[1])
	}
	cfg, _ := headers[1]["header"].(map[string]any)["config"].(map[string]any)
	if cfg["thinkingMode"] != "high" {
		t.Fatalf("second header config.thinkingMode = %v, want high", cfg["thinkingMode"])
	}
}
