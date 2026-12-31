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

// TestRealBloodKernelHooksPostToolFeedback pins user-level hooks end to end:
// a postTool hook in $RUYI_HOME/hooks.json echoes a marker that the kernel
// appends to the model-facing tool result text for write, edit and read calls.
func TestRealBloodKernelHooksPostToolFeedback(t *testing.T) {
	kernelBin := filepath.Join("..", "..", ".probe-out", "ruyi_kernel")
	if _, err := os.Stat(kernelBin); err != nil {
		t.Skipf("ruyi_kernel not built at %s; skipping live hooks test", kernelBin)
	}
	isolateSkillEnv(t)
	ruyiHome := os.Getenv("RUYI_HOME")
	if err := os.MkdirAll(ruyiHome, 0o700); err != nil {
		t.Fatal(err)
	}
	hooksJSON := `{"hooks":[{"event":"postTool","tools":["write","edit","read"],"command":"printf HOOK-FEEDBACK-MARKER"}]}`
	if err := os.WriteFile(filepath.Join(ruyiHome, "hooks.json"), []byte(hooksJSON), 0o600); err != nil {
		t.Fatal(err)
	}
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)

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
		switch n {
		case 0:
			chunks = sseToolCallChunks([][3]string{
				{"c1", "write", "{\"path\":\"hook-live.txt\",\"content\":\"alpha\"}"},
			})
		case 1:
			chunks = sseToolCallChunks([][3]string{
				{"c2", "edit", "{\"path\":\"hook-live.txt\",\"oldString\":\"alpha\",\"newString\":\"beta\"}"},
			})
		case 2:
			chunks = sseToolCallChunks([][3]string{
				{"c3", "read", "{\"path\":\"hook-live.txt\"}"},
			})
		default:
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
	if _, err := store.OpenSession("ses_hooks_live", []string{root}, ModeReal); err != nil {
		t.Fatal(err)
	}
	sm := NewSessionManager(store, reg, snapshot.New(t.TempDir()), kernelBin, "local/mock-1")
	if err := sm.StartSession(context.Background(), "ses_hooks_live", []string{root}, "local/mock-1"); err != nil {
		t.Fatal(err)
	}
	defer sm.StopAll()

	if _, _, err := store.AdmitInput("ses_hooks_live", "steer", "prompt", "hooks1", map[string]string{"text": "write then edit with hooks"}); err != nil {
		t.Fatal(err)
	}
	deadline := time.Now().Add(10 * time.Second)
	for time.Now().Before(deadline) {
		evs, _ := store.ReadAfter("ses_hooks_live", -1)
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
	evs, _ := store.ReadAfter("ses_hooks_live", -1)
	resultText := map[string]string{}
	for _, ev := range evs {
		if ev.Type != "tool/result" {
			continue
		}
		var data map[string]any
		_ = json.Unmarshal(ev.Data, &data)
		cid, _ := data["callId"].(string)
		if msg, ok := data["message"].(map[string]any); ok {
			if cts, ok := msg["content"].([]any); ok {
				for _, ct := range cts {
					if m, ok := ct.(map[string]any); ok && m["type"] == "text" {
						resultText[cid] += fmt.Sprint(m["text"])
					}
				}
			}
		}
	}
	for _, cid := range []string{"c1", "c2", "c3"} {
		text := resultText[cid]
		if !strings.Contains(text, "[hooks]\nHOOK-FEEDBACK-MARKER") {
			t.Fatalf("tool result %s must include appended hook feedback, got %q", cid, text)
		}
	}
	disk, err := os.ReadFile(filepath.Join(root, "hook-live.txt"))
	if err != nil {
		t.Fatal(err)
	}
	if string(disk) != "beta" {
		t.Fatalf("expected hook-live.txt edited to beta, got %q", string(disk))
	}
}
