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

// TestRealBloodKernelSearchTools pins GAP-07 end to end: list_dir / glob / grep
// are native read-only tools (no shell.exec), dispatched through the extended
// fs.read op field and answered by the Go host.
func TestRealBloodKernelSearchTools(t *testing.T) {
	kernelBin := filepath.Join("..", "..", ".probe-out", "ruyi_kernel")
	if _, err := os.Stat(kernelBin); err != nil {
		t.Skipf("ruyi_kernel not built at %s; skipping live search-tools test", kernelBin)
	}
	isolateSkillEnv(t)
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	if err := os.MkdirAll(filepath.Join(root, "sub"), 0o755); err != nil {
		t.Fatal(err)
	}
	_ = os.WriteFile(filepath.Join(root, "sub", "a.go"), []byte("package sub\nneedle here\n"), 0o644)
	_ = os.WriteFile(filepath.Join(root, "top.txt"), []byte("needle top\n"), 0o644)
	_ = os.WriteFile(filepath.Join(root, ".gitignore"), []byte("skip/\n"), 0o644)
	_ = os.MkdirAll(filepath.Join(root, "skip"), 0o755)
	_ = os.WriteFile(filepath.Join(root, "skip", "s.txt"), []byte("needle skipped\n"), 0o644)

	var mu sync.Mutex
	round := 0
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, _ = io.ReadAll(r.Body)
		mu.Lock()
		n := round
		round++
		mu.Unlock()
		w.Header().Set("Content-Type", "text/event-stream")
		flusher, _ := w.(http.Flusher)
		var chunks []string
		if n == 0 {
			chunks = sseToolCallChunks([][3]string{
				{"c1", "list_dir", "{\"path\":\".\"}"},
				{"c2", "glob", "{\"pattern\":\"**/*.go\"}"},
				{"c3", "grep", "{\"pattern\":\"needle\"}"},
			})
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
		t.Fatal(err)
	}
	reg := provider.NewRegistry(provider.RegistryOptions{AuthFilePath: "/nonexistent/auth.json", ConfigPaths: []string{cfgPath}, DefaultModel: "local/mock-1"})
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	if _, err := store.OpenSession("ses_search_live", []string{root}, ModeReal); err != nil {
		t.Fatal(err)
	}
	sm := NewSessionManager(store, reg, snapshot.New(t.TempDir()), kernelBin, "local/mock-1")
	if err := sm.StartSession(context.Background(), "ses_search_live", []string{root}, "local/mock-1"); err != nil {
		t.Fatal(err)
	}
	defer sm.StopAll()

	if _, _, err := store.AdmitInput("ses_search_live", "steer", "prompt", "search1", map[string]string{"text": "search please"}); err != nil {
		t.Fatal(err)
	}
	deadline := time.Now().Add(10 * time.Second)
	for time.Now().Before(deadline) {
		evs, _ := store.ReadAfter("ses_search_live", -1)
		ended := 0
		for _, ev := range evs {
			if ev.Type == "turn/end" {
				ended++
			}
		}
		if ended >= 1 {
			break
		}
		time.Sleep(25 * time.Millisecond)
	}
	evs, _ := store.ReadAfter("ses_search_live", -1)

	var callIDs []string
	results := map[string]string{}
	for _, ev := range evs {
		var data map[string]any
		_ = json.Unmarshal(ev.Data, &data)
		switch ev.Type {
		case "tool/call":
			if cid, ok := data["callId"].(string); ok {
				callIDs = append(callIDs, cid)
			}
		case "tool/result":
			if cid, ok := data["callId"].(string); ok {
				if msg, ok := data["message"].(map[string]any); ok {
					if cts, ok := msg["content"].([]any); ok {
						for _, ct := range cts {
							if m, ok := ct.(map[string]any); ok && m["type"] == "text" {
								results[cid] += fmt.Sprint(m["text"])
							}
						}
					}
				}
			}
		}
	}
	if strings.Join(callIDs, ",") != "c1,c2,c3" {
		t.Fatalf("tool/call order = %v, want c1,c2,c3", callIDs)
	}
	if !strings.Contains(results["c1"], "sub/") || !strings.Contains(results["c1"], "top.txt") {
		t.Fatalf("list_dir result missing entries: %q", results["c1"])
	}
	if !strings.Contains(results["c2"], "sub/a.go") || strings.Contains(results["c2"], "skip/") {
		t.Fatalf("glob result unexpected: %q", results["c2"])
	}
	if !strings.Contains(results["c3"], "needle here") || strings.Contains(results["c3"], "skipped") {
		t.Fatalf("grep result unexpected: %q", results["c3"])
	}
	for _, ev := range evs {
		if ev.Type == "tool/call" {
			var data map[string]any
			_ = json.Unmarshal(ev.Data, &data)
			if data["name"] == "shell" {
				t.Fatal("search tools must not go through shell.exec")
			}
		}
	}
}
