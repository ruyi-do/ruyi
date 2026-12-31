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

// TestRealBloodKernelPlanTool pins the model-facing plan tool end to end: the
// kernel validates the structured plan, logs a non-surface plan/updated event
// for the desktop Plan card, and returns a checkbox checklist in the tool result.
func TestRealBloodKernelPlanTool(t *testing.T) {
	kernelBin := filepath.Join("..", "..", ".probe-out", "ruyi_kernel")
	if _, err := os.Stat(kernelBin); err != nil {
		t.Skipf("ruyi_kernel not built at %s; skipping live plan-tool test", kernelBin)
	}
	isolateSkillEnv(t)
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)

	var mu sync.Mutex
	round := 0
	bodies := []string{}
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		raw, _ := io.ReadAll(r.Body)
		mu.Lock()
		n := round
		round++
		bodies = append(bodies, string(raw))
		mu.Unlock()
		w.Header().Set("Content-Type", "text/event-stream")
		flusher, _ := w.(http.Flusher)
		var chunks []string
		if n == 0 {
			chunks = sseToolCallChunks([][3]string{
				{"c1", "plan", `{"steps":[{"content":"inspect code","status":"completed"},{"content":"write fix","status":"in_progress"},{"content":"run tests","status":"pending"}],"explanation":"ship it safely"}`},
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
	if _, err := store.OpenSession("ses_plan_live", []string{root}, ModeReal); err != nil {
		t.Fatal(err)
	}
	sm := NewSessionManager(store, reg, snapshot.New(t.TempDir()), kernelBin, "local/mock-1")
	if err := sm.StartSession(context.Background(), "ses_plan_live", []string{root}, "local/mock-1"); err != nil {
		t.Fatal(err)
	}
	defer sm.StopAll()

	if _, _, err := store.AdmitInput("ses_plan_live", "steer", "prompt", "plan1", map[string]string{"text": "publish the plan with the plan tool"}); err != nil {
		t.Fatal(err)
	}
	deadline := time.Now().Add(10 * time.Second)
	for time.Now().Before(deadline) {
		evs, _ := store.ReadAfter("ses_plan_live", -1)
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
	evs, _ := store.ReadAfter("ses_plan_live", -1)

	mu.Lock()
	gotRound := round
	gotBodies := append([]string(nil), bodies...)
	mu.Unlock()
	if gotRound != 2 {
		t.Fatalf("LLM rounds = %d, want 2 (plan tool call, final stop)", gotRound)
	}
	if len(gotBodies) == 0 || !strings.Contains(gotBodies[0], "\"name\":\"plan\"") {
		t.Fatalf("initial request missing plan tool schema: %v", gotBodies)
	}

	var callNames []string
	resultText := ""
	resultError := false
	sawPlanUpdated := false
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
				t.Fatalf("plan tool must not mint a host effect intent: %s", string(ev.Data))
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
		case "plan/updated":
			sawPlanUpdated = true
			if len(ev.SurfaceOp) != 0 {
				t.Fatalf("plan/updated must be non-surface, got surfaceOp %s", string(ev.SurfaceOp))
			}
			if _, has := data["surfaceOp"]; has {
				t.Fatalf("plan/updated must be non-surface: %s", string(ev.Data))
			}
			if turn, _ := data["turn"].(float64); turn < 1 {
				t.Fatalf("plan/updated turn = %v, want current turn >= 1", data["turn"])
			}
			if data["explanation"] != "ship it safely" {
				t.Fatalf("plan/updated explanation = %#v, want %q", data["explanation"], "ship it safely")
			}
			steps, _ := data["steps"].([]any)
			if len(steps) != 3 {
				t.Fatalf("plan/updated steps = %#v, want 3 items", data["steps"])
			}
			first, _ := steps[0].(map[string]any)
			second, _ := steps[1].(map[string]any)
			third, _ := steps[2].(map[string]any)
			if first["content"] != "inspect code" || first["status"] != "completed" {
				t.Fatalf("plan/updated first step = %#v", steps[0])
			}
			if second["content"] != "write fix" || second["status"] != "in_progress" {
				t.Fatalf("plan/updated second step = %#v", steps[1])
			}
			if third["content"] != "run tests" || third["status"] != "pending" {
				t.Fatalf("plan/updated third step = %#v", steps[2])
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
	if len(callNames) != 1 || callNames[0] != "plan" {
		t.Fatalf("tool/call names = %v, want [plan]", callNames)
	}
	if !sawPlanUpdated {
		t.Fatal("missing plan/updated event in event store")
	}
	if resultError {
		t.Fatalf("plan tool result was an error: %q", resultText)
	}
	for _, want := range []string{
		"Plan updated (1/3 completed):",
		"- [x] inspect code",
		"- [>] write fix",
		"- [ ] run tests",
	} {
		if !strings.Contains(resultText, want) {
			t.Fatalf("plan tool result missing %q: %q", want, resultText)
		}
	}
	if !sawFinalReply {
		t.Fatal("missing final assistant reply after plan tool call")
	}
}
