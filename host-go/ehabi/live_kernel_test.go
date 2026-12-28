package ehabi

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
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
