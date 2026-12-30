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

// sseToolCallChunks renders an OpenAI-compatible SSE stream that emits the
// given tool calls (id, name, arguments JSON) and finishes with tool_calls.
func sseToolCallChunks(toolCalls [][3]string) []string {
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

// TestRealBloodKernelParallelReadMixedBatch pins GAP-08: a mixed [read, read,
// edit, read, read] tool batch runs each contiguous read run concurrently
// (both effect intents land before the first outcome) while the edit stays
// strictly serial, and tool/result events keep the original callId order.
func TestRealBloodKernelParallelReadMixedBatch(t *testing.T) {
	kernelBin := filepath.Join("..", "..", ".probe-out", "ruyi_kernel")
	if _, err := os.Stat(kernelBin); err != nil {
		t.Skipf("ruyi_kernel not built at %s; skipping live parallel-read test", kernelBin)
	}
	isolateSkillEnv(t)
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	if err := os.WriteFile(filepath.Join(root, "a.txt"), []byte("alpha-old\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(root, "b.txt"), []byte("beta\n"), 0o644); err != nil {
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
		flusher, _ := w.(http.Flusher)
		var chunks []string
		if n == 0 {
			chunks = sseToolCallChunks([][3]string{
				{"c1", "read", "{\"path\":\"a.txt\"}"},
				{"c2", "read", "{\"path\":\"b.txt\"}"},
				{"c3", "edit", "{\"path\":\"a.txt\",\"oldString\":\"alpha-old\",\"newString\":\"alpha-new\"}"},
				{"c4", "read", "{\"path\":\"a.txt\"}"},
				{"c5", "read", "{\"path\":\"b.txt\"}"},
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
	if _, err := store.OpenSession("ses_par_live", []string{root}, ModeReal); err != nil {
		t.Fatal(err)
	}
	sm := NewSessionManager(store, reg, snapshot.New(t.TempDir()), kernelBin, "local/mock-1")
	if err := sm.StartSession(context.Background(), "ses_par_live", []string{root}, "local/mock-1"); err != nil {
		t.Fatal(err)
	}
	defer sm.StopAll()

	if _, _, err := store.AdmitInput("ses_par_live", "steer", "prompt", "par1", map[string]string{"text": "mixed batch please"}); err != nil {
		t.Fatal(err)
	}
	deadline := time.Now().Add(10 * time.Second)
	for time.Now().Before(deadline) {
		evs, _ := store.ReadAfter("ses_par_live", -1)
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
	evs, _ := store.ReadAfter("ses_par_live", -1)

	var callIDs, resultIDs []string
	intentCall := map[string]string{}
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
				resultIDs = append(resultIDs, cid)
			}
		case "effect/intent":
			if eid, ok := data["effectId"].(string); ok {
				if cid, ok := data["callId"].(string); ok {
					intentCall[eid] = cid
				}
			}
		}
	}

	wantOrder := "c1,c2,c3,c4,c5"
	if strings.Join(callIDs, ",") != wantOrder {
		t.Fatalf("tool/call order = %v, want %s", callIDs, wantOrder)
	}
	if strings.Join(resultIDs, ",") != wantOrder {
		t.Fatalf("tool/result order = %v, want %s (callId ordering must be preserved)", resultIDs, wantOrder)
	}

	// Pipelining evidence: both FsRead effect intents of the first run (c1,c2)
	// must be logged before the first effect/outcome that answers them.
	firstOutcomeIdx := -1
	for i, ev := range evs {
		if ev.Type != "effect/outcome" {
			continue
		}
		var data map[string]any
		_ = json.Unmarshal(ev.Data, &data)
		if cid := intentCall[fmt.Sprint(data["effectId"])]; cid == "c1" || cid == "c2" {
			firstOutcomeIdx = i
			break
		}
	}
	firstRunIntents := 0
	for i, ev := range evs {
		if ev.Type != "effect/intent" || i >= firstOutcomeIdx {
			continue
		}
		var data map[string]any
		_ = json.Unmarshal(ev.Data, &data)
		if data["kind"] == "FsRead" && (data["callId"] == "c1" || data["callId"] == "c2") {
			firstRunIntents++
		}
	}
	if firstOutcomeIdx < 0 || firstRunIntents != 2 {
		t.Fatalf("expected both first-run FsRead intents before their first outcome, got intents=%d firstOutcomeIdx=%d", firstRunIntents, firstOutcomeIdx)
	}

	// c4 reads a.txt after the serial edit: it must observe the new content.
	var c4Text string
	for _, ev := range evs {
		if ev.Type != "tool/result" {
			continue
		}
		var data map[string]any
		_ = json.Unmarshal(ev.Data, &data)
		if data["callId"] != "c4" {
			continue
		}
		if msg, ok := data["message"].(map[string]any); ok {
			if cts, ok := msg["content"].([]any); ok {
				for _, ct := range cts {
					if m, ok := ct.(map[string]any); ok && m["type"] == "text" {
						c4Text += fmt.Sprint(m["text"])
					}
				}
			}
		}
	}
	if !strings.Contains(c4Text, "alpha-new") {
		t.Fatalf("later read c4 must see the edited content, got %q", c4Text)
	}
	disk, _ := os.ReadFile(filepath.Join(root, "a.txt"))
	if string(disk) != "alpha-new\n" {
		t.Fatalf("expected a.txt edited on disk, got %q", string(disk))
	}
}
