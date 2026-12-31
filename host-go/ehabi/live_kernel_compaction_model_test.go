package ehabi

import (
	"context"
	"encoding/json"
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

func TestRealBloodKernelCompactionUsesSessionRouteModel(t *testing.T) {
	kernelBin := filepath.Join("..", "..", ".probe-out", "ruyi_kernel")
	if _, err := os.Stat(kernelBin); err != nil {
		t.Skipf("ruyi_kernel not built at %s; skipping live compaction model test", kernelBin)
	}
	isolateSkillEnv(t)
	root, _ := filepath.EvalSymlinks(t.TempDir())
	if err := os.WriteFile(filepath.Join(root, "a.txt"), []byte("alpha\n"), 0o644); err != nil {
		t.Fatal(err)
	}

	var mu sync.Mutex
	var bodies []map[string]any
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		raw, _ := io.ReadAll(r.Body)
		var body map[string]any
		_ = json.Unmarshal(raw, &body)
		mu.Lock()
		bodies = append(bodies, body)
		mu.Unlock()
		w.Header().Set("Content-Type", "text/event-stream")
		flusher, _ := w.(http.Flusher)
		if _, hasTools := body["tools"]; !hasTools {
			writeSSEChunks(w, flusher, []string{
				`data: {"choices":[{"delta":{"content":"## Objective\nFinish the compaction task\n## Open tasks and next steps\nVerify the result"},"finish_reason":"stop"}],"usage":{"prompt_tokens":40,"completion_tokens":20}}` + "\n\n",
				"data: [DONE]\n\n",
			})
			return
		}
		writeSSEChunks(w, flusher, finalStopChunks())
	}))
	defer ts.Close()

	cfgPath := filepath.Join(t.TempDir(), "ruyi.json")
	cfgJSON, _ := json.Marshal(map[string]any{
		"providers": map[string]any{
			"routed": map[string]any{
				"name":         "Routed Mock",
				"baseUrl":      ts.URL,
				"authOptional": true,
				"models": map[string]any{
					"mock-1": map[string]any{"name": "Mock 1", "contextLimit": 200000},
				},
			},
		},
	})
	if err := os.WriteFile(cfgPath, cfgJSON, 0o600); err != nil {
		t.Fatal(err)
	}
	reg := provider.NewRegistry(provider.RegistryOptions{
		AuthFilePath: "/nonexistent/auth.json",
		ConfigPaths:  []string{cfgPath},
		DefaultModel: "deepseek/deepseek-flash",
	})
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	const sid = "ses_compact_route_live"
	if _, err := store.OpenSession(sid, []string{root}, ModeReal); err != nil {
		t.Fatal(err)
	}
	sm := NewSessionManager(store, reg, snapshot.New(t.TempDir()), kernelBin, "deepseek/deepseek-flash")
	if err := sm.StartSession(context.Background(), sid, []string{root}, "routed/mock-1"); err != nil {
		t.Fatal(err)
	}
	defer sm.StopAll()

	if _, _, err := store.AdmitInput(sid, "steer", "prompt", "c1", map[string]string{"text": "hello"}); err != nil {
		t.Fatal(err)
	}
	waitEvent := func(desc string, cond func([]eventstore.Event) bool) []eventstore.Event {
		t.Helper()
		deadline := time.Now().Add(10 * time.Second)
		for time.Now().Before(deadline) {
			evs, _ := store.ReadAfter(sid, -1)
			if cond(evs) {
				return evs
			}
			time.Sleep(25 * time.Millisecond)
		}
		t.Fatalf("timed out waiting for %s", desc)
		return nil
	}
	waitEvent("first turn", func(evs []eventstore.Event) bool {
		for _, ev := range evs {
			if ev.Type == "turn/end" {
				return true
			}
		}
		return false
	})
	if _, _, err := store.AdmitInput(sid, "queue", "control", "", map[string]string{"control": "compact"}); err != nil {
		t.Fatal(err)
	}
	evs := waitEvent("compaction summary", func(evs []eventstore.Event) bool {
		for _, ev := range evs {
			if ev.Type == "compaction/summary" {
				return true
			}
		}
		return false
	})

	var summaryData map[string]any
	for _, ev := range evs {
		if ev.Type != "compaction/summary" {
			continue
		}
		_ = json.Unmarshal(ev.Data, &summaryData)
	}
	if summaryData["strategy"] != "model" {
		t.Fatalf("compaction strategy = %#v, want model; data=%+v", summaryData["strategy"], summaryData)
	}
	if summaryData["usedModel"] != "routed/mock-1" {
		t.Fatalf("compaction usedModel = %#v, want routed/mock-1", summaryData["usedModel"])
	}
	if summary, _ := summaryData["summary"].(string); !strings.Contains(summary, "## Objective") {
		t.Fatalf("compaction did not persist structured model summary: %q", summary)
	}

	mu.Lock()
	defer mu.Unlock()
	sawCompactionRequest := false
	for _, body := range bodies {
		if _, hasTools := body["tools"]; hasTools {
			continue
		}
		sawCompactionRequest = true
		if body["model"] != "mock-1" {
			t.Fatalf("compaction request model = %#v, want mock-1; body=%+v", body["model"], body)
		}
	}
	if !sawCompactionRequest {
		t.Fatalf("no compaction model request captured; bodies=%d", len(bodies))
	}
}
