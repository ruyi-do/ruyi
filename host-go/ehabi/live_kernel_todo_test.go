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

// TestRealBloodKernelTodoTool pins the model-facing todo tool end to end: the
// kernel validates the list, logs a non-surface todo/updated event for the
// desktop Plan card, and returns a checkbox checklist in the tool result.
func TestRealBloodKernelTodoTool(t *testing.T) {
	kernelBin := filepath.Join("..", "..", ".probe-out", "ruyi_kernel")
	if _, err := os.Stat(kernelBin); err != nil {
		t.Skipf("ruyi_kernel not built at %s; skipping live todo-tool test", kernelBin)
	}
	isolateSkillEnv(t)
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
		if n == 0 {
			chunks = sseToolCallChunks([][3]string{
				{"c1", "todo", "{\"todos\":[{\"content\":\"write plan\",\"status\":\"completed\"},{\"content\":\"run tests\",\"status\":\"in_progress\"}]}"},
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
	if _, err := store.OpenSession("ses_todo_live", []string{root}, ModeReal); err != nil {
		t.Fatal(err)
	}
	sm := NewSessionManager(store, reg, snapshot.New(t.TempDir()), kernelBin, "local/mock-1")
	if err := sm.StartSession(context.Background(), "ses_todo_live", []string{root}, "local/mock-1"); err != nil {
		t.Fatal(err)
	}
	defer sm.StopAll()

	if _, _, err := store.AdmitInput("ses_todo_live", "steer", "prompt", "todo1", map[string]string{"text": "track the work with todo"}); err != nil {
		t.Fatal(err)
	}
	deadline := time.Now().Add(10 * time.Second)
	for time.Now().Before(deadline) {
		evs, _ := store.ReadAfter("ses_todo_live", -1)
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
	evs, _ := store.ReadAfter("ses_todo_live", -1)

	var callNames []string
	resultText := ""
	resultError := false
	sawTodoUpdated := false
	sawFinalReply := false
	for _, ev := range evs {
		var data map[string]any
		_ = json.Unmarshal(ev.Data, &data)
		switch ev.Type {
		case "tool/call":
			if name, ok := data["name"].(string); ok {
				callNames = append(callNames, name)
			}
		case "effect/intent":
			if strings.Contains(string(ev.Data), "\"callId\":\"c1\"") {
				t.Fatalf("todo tool must not mint a host effect intent: %s", string(ev.Data))
			}
		case "tool/result":
			if cid, ok := data["callId"].(string); ok && cid == "c1" {
				if msg, ok := data["message"].(map[string]any); ok {
					if isErr, _ := msg["isError"].(bool); isErr {
						resultError = true
					}
					if cts, ok := msg["content"].([]any); ok {
						for _, ct := range cts {
							if m, ok := ct.(map[string]any); ok && m["type"] == "text" {
								resultText += fmt.Sprint(m["text"])
							}
						}
					}
				}
			}
		case "todo/updated":
			sawTodoUpdated = true
			if turn, _ := data["turn"].(float64); turn < 1 {
				t.Fatalf("todo/updated turn = %v, want current turn >= 1", data["turn"])
			}
			todos, _ := data["todos"].([]any)
			if len(todos) != 2 {
				t.Fatalf("todo/updated todos = %#v, want 2 items", data["todos"])
			}
			first, _ := todos[0].(map[string]any)
			second, _ := todos[1].(map[string]any)
			if first["content"] != "write plan" || first["status"] != "completed" {
				t.Fatalf("todo/updated first item = %#v", todos[0])
			}
			if second["content"] != "run tests" || second["status"] != "in_progress" {
				t.Fatalf("todo/updated second item = %#v", todos[1])
			}
		case "assistant/message":
			msg, _ := data["message"].(map[string]any)
			contents, _ := msg["content"].([]any)
			for _, c := range contents {
				if m, ok := c.(map[string]any); ok && m["type"] == "text" && strings.Contains(fmt.Sprint(m["text"]), "done") {
					sawFinalReply = true
				}
			}
		}
	}
	if len(callNames) != 1 || callNames[0] != "todo" {
		t.Fatalf("tool/call names = %v, want [todo]", callNames)
	}
	if !sawTodoUpdated {
		t.Fatal("missing todo/updated event in event store")
	}
	if resultError {
		t.Fatalf("todo tool result was an error: %q", resultText)
	}
	for _, want := range []string{
		"Todo list updated (1/2 completed):",
		"- [x] write plan",
		"- [>] run tests",
	} {
		if !strings.Contains(resultText, want) {
			t.Fatalf("todo tool result missing %q: %q", want, resultText)
		}
	}
	if !sawFinalReply {
		t.Fatal("missing final assistant reply after todo tool call")
	}
}
