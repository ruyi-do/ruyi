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

	"ruyi.local/host/blob"
	"ruyi.local/host/eventstore"
	"ruyi.local/host/provider"
	"ruyi.local/host/snapshot"
)

// TestRealBloodKernelAttachmentFlowsToImageURL drives the whole GAP-09 chain:
// admitted prompt input carries a blobHash attachment block -> inbox.claim ->
// kernel user/message content includes the attachment block -> llm.call
// resolves blobHash into a data: image_url content part in the request body.
func TestRealBloodKernelAttachmentFlowsToImageURL(t *testing.T) {
	kernelBin := filepath.Join("..", "..", ".probe-out", "ruyi_kernel")
	if _, err := os.Stat(kernelBin); err != nil {
		t.Skipf("ruyi_kernel not built at %s; skipping live attachment test", kernelBin)
	}
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	snapRoot := t.TempDir()

	var mu sync.Mutex
	var convBodies []string
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		raw, _ := io.ReadAll(r.Body)
		mu.Lock()
		convBodies = append(convBodies, string(raw))
		mu.Unlock()
		w.Header().Set("Content-Type", "text/event-stream")
		flusher, _ := w.(http.Flusher)
		for _, c := range []string{
			`data: {"choices":[{"delta":{"content":"ok"}}]}` ,
			`data: {"choices":[{"delta":{},"finish_reason":"stop"}],"usage":{"prompt_tokens":5,"completion_tokens":2}}`,
			`data: [DONE]`,
		} {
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
				"models": map[string]any{"mock-1": map[string]any{"name": "Mock 1", "vision": true}},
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
	if _, err := store.OpenSession("ses_att_e2e", []string{root}, ModeReal); err != nil {
		t.Fatalf("OpenSession failed: %v", err)
	}

	blobs := blob.New(t.TempDir())
	png := []byte("\x89PNG\r\n\x1a\n-fake-image")
	rec, err := blobs.Put(png, "attachment")
	if err != nil {
		t.Fatalf("blob put: %v", err)
	}

	sm := NewSessionManager(store, reg, snapshot.New(snapRoot), kernelBin, "local/mock-1")
	sm.Blobs = blobs
	if err := sm.StartSession(context.Background(), "ses_att_e2e", []string{root}, "local/mock-1"); err != nil {
		t.Fatalf("StartSession failed: %v", err)
	}
	defer sm.StopAll()

	content := map[string]any{
		"text": "what is this image?",
		"attachments": []any{
			map[string]any{"type": "image_url", "blobHash": rec.Hash, "mimeType": "image/png", "name": "shot.png"},
		},
	}
	if _, _, err := store.AdmitInput("ses_att_e2e", "steer", "prompt", "idem_att", content); err != nil {
		t.Fatalf("AdmitInput failed: %v", err)
	}

	deadline := time.Now().Add(8 * time.Second)
	sawTurnEnd := false
	for time.Now().Before(deadline) {
		evs, _ := store.ReadAfter("ses_att_e2e", -1)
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
	if !sawTurnEnd {
		t.Fatal("timed out waiting for turn/end with attachment prompt")
	}

	// The user/message content must carry the attachment blob reference.
	evs, _ := store.ReadAfter("ses_att_e2e", -1)
	foundBlock := false
	for _, ev := range evs {
		if ev.Type == "user/message" && strings.Contains(string(ev.Data), rec.Hash) {
			foundBlock = true
		}
	}
	if !foundBlock {
		t.Fatalf("user/message content should carry blobHash %s", rec.Hash)
	}

	mu.Lock()
	bodies := append([]string(nil), convBodies...)
	mu.Unlock()
	if len(bodies) == 0 {
		t.Fatal("expected at least one LLM request body")
	}
	if !strings.Contains(bodies[0], "data:image/png;base64,") {
		t.Fatalf("expected resolved data URL image_url content in request body, got %s", bodies[0])
	}
}
