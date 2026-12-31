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

// TestRealBloodKernelSubagentTool pins the model-facing subagent tool end to
// end: the parent delegates to an isolated child loop with its own message
// history, the child reads a workspace file via a read-only FsRead capability,
// and only the child's final findings summary returns to the parent history.
func TestRealBloodKernelSubagentTool(t *testing.T) {
	kernelBin := filepath.Join("..", "..", ".probe-out", "ruyi_kernel")
	if _, err := os.Stat(kernelBin); err != nil {
		t.Skipf("ruyi_kernel not built at %s; skipping live subagent-tool test", kernelBin)
	}
	isolateSkillEnv(t)
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	const rawSecret = "RAW-SECRET-CONTENT-987654"
	if err := os.WriteFile(filepath.Join(root, "secret.txt"), []byte(rawSecret+"\n"), 0o600); err != nil {
		t.Fatal(err)
	}

	var mu sync.Mutex
	parentRound := 0
	childRound := 0
	parentBodies := []string{}
	childBodies := []string{}
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		raw, _ := io.ReadAll(r.Body)
		body := string(raw)
		mu.Lock()
		var chunks []string
		if strings.Contains(body, "read-only research subagent") {
			childBodies = append(childBodies, body)
			n := childRound
			childRound++
			switch n {
			case 0:
				chunks = sseToolCallChunks([][3]string{
					{"cc1", "read", `{"path":"secret.txt"}`},
				})
			case 1:
				chunks = []string{
					"data: {\"choices\":[{\"delta\":{\"content\":\"child summary: secret.txt says the answer is 42\"}}]}\n\n",
					"data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}],\"usage\":{\"prompt_tokens\":5,\"completion_tokens\":2}}\n\n",
					"data: [DONE]\n\n",
				}
			default:
				chunks = []string{
					"data: {\"choices\":[{\"delta\":{\"content\":\"unexpected child round\"}}]}\n\n",
					"data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}]}\n\n",
					"data: [DONE]\n\n",
				}
			}
		} else {
			parentBodies = append(parentBodies, body)
			n := parentRound
			parentRound++
			switch n {
			case 0:
				chunks = sseToolCallChunks([][3]string{
					{"c1", "subagent", `{"task":"find the answer in secret.txt","maxSteps":4}`},
				})
			case 1:
				chunks = []string{
					"data: {\"choices\":[{\"delta\":{\"content\":\"parent final: delegated and summarized\"}}]}\n\n",
					"data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}],\"usage\":{\"prompt_tokens\":5,\"completion_tokens\":2}}\n\n",
					"data: [DONE]\n\n",
				}
			default:
				chunks = []string{
					"data: {\"choices\":[{\"delta\":{\"content\":\"unexpected parent round\"}}]}\n\n",
					"data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}]}\n\n",
					"data: [DONE]\n\n",
				}
			}
		}
		mu.Unlock()
		w.Header().Set("Content-Type", "text/event-stream")
		flusher, _ := w.(http.Flusher)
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
	if _, err := store.OpenSession("ses_subagent_live", []string{root}, ModeReal); err != nil {
		t.Fatal(err)
	}
	sm := NewSessionManager(store, reg, snapshot.New(t.TempDir()), kernelBin, "local/mock-1")
	if err := sm.StartSession(context.Background(), "ses_subagent_live", []string{root}, "local/mock-1"); err != nil {
		t.Fatal(err)
	}
	defer sm.StopAll()

	if _, _, err := store.AdmitInput("ses_subagent_live", "steer", "prompt", "subagent1", map[string]string{"text": "use a subagent to find the answer"}); err != nil {
		t.Fatal(err)
	}
	deadline := time.Now().Add(10 * time.Second)
	for time.Now().Before(deadline) {
		evs, _ := store.ReadAfter("ses_subagent_live", -1)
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
	evs, _ := store.ReadAfter("ses_subagent_live", -1)

	var callNames []string
	resultText := ""
	resultError := false
	sawFinalReply := false
	assistantCount := 0
	fsReadEffects := 0
	fsObserved := 0
	type subagentEvent struct {
		eventType string
		data      map[string]any
	}
	var subagentEvents []subagentEvent
	for _, ev := range evs {
		var data map[string]any
		_ = json.Unmarshal(ev.Data, &data)
		switch ev.Type {
		case "tool/call":
			if name, ok := data["name"].(string); ok {
				callNames = append(callNames, name)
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
		case "assistant/message":
			assistantCount++
			if msg, ok := data["message"].(map[string]any); ok {
				if cts, ok := msg["content"].([]any); ok {
					for _, ct := range cts {
						if m, ok := ct.(map[string]any); ok && m["type"] == "text" {
							if strings.Contains(fmt.Sprint(m["text"]), "parent final: delegated and summarized") {
								sawFinalReply = true
							}
							if strings.Contains(fmt.Sprint(m["text"]), "child summary") {
								t.Fatalf("child findings leaked into parent assistant events: %s", string(ev.Data))
							}
						}
					}
				}
			}
		case "effect/intent":
			if data["kind"] == "FsRead" {
				fsReadEffects++
			}
		case "fs/observed":
			fsObserved++
		default:
			if strings.HasPrefix(ev.Type, "subagent/") {
				subagentEvents = append(subagentEvents, subagentEvent{
					eventType: ev.Type,
					data:      data,
				})
			}
		}
	}
	if len(callNames) != 1 || callNames[0] != "subagent" {
		t.Fatalf("tool/call names = %v, want [subagent]", callNames)
	}
	if resultError {
		t.Fatalf("subagent tool result was an error: %q", resultText)
	}
	if !strings.Contains(resultText, "child summary: secret.txt says the answer is 42") {
		t.Fatalf("subagent tool result missing child summary: %q", resultText)
	}
	if !sawFinalReply {
		t.Fatal("missing final parent assistant reply after subagent tool result")
	}
	if assistantCount != 2 {
		t.Fatalf("assistant/message count = %d, want 2 (child turns must not be logged)", assistantCount)
	}
	if fsReadEffects != 0 {
		t.Fatalf("subagent must not log child FsRead effect intents; saw %d", fsReadEffects)
	}
	if fsObserved != 0 {
		t.Fatalf("subagent child reads must not append fs/observed; saw %d", fsObserved)
	}
	counts := map[string]int{}
	childToolCallName := ""
	childToolResultText := ""
	childToolResultOK := false
	completedOK := false
	completedSummary := ""
	for _, ev := range subagentEvents {
		counts[ev.eventType]++
		if ev.data["parentCallId"] != "c1" {
			t.Fatalf("%s parentCallId = %v, want c1", ev.eventType, ev.data["parentCallId"])
		}
		if taskID, _ := ev.data["taskId"].(string); taskID == "" {
			t.Fatalf("%s missing taskId", ev.eventType)
		}
		switch ev.eventType {
		case "subagent/tool-call":
			childToolCallName, _ = ev.data["name"].(string)
		case "subagent/tool-result":
			childToolResultOK, _ = ev.data["ok"].(bool)
			childToolResultText, _ = ev.data["text"].(string)
		case "subagent/completed":
			completedOK, _ = ev.data["ok"].(bool)
			completedSummary, _ = ev.data["summary"].(string)
		}
	}
	for _, typ := range []string{
		"subagent/started",
		"subagent/step",
		"subagent/tool-call",
		"subagent/tool-result",
		"subagent/completed",
	} {
		if counts[typ] == 0 {
			t.Fatalf("missing %s audit event; counts=%v", typ, counts)
		}
	}
	if counts["subagent/step"] != 2 {
		t.Fatalf("subagent/step count = %d, want 2", counts["subagent/step"])
	}
	if childToolCallName != "read" {
		t.Fatalf("child tool-call name = %q, want read", childToolCallName)
	}
	if !childToolResultOK || !strings.Contains(childToolResultText, rawSecret) {
		t.Fatalf("child tool-result = ok:%v text:%q", childToolResultOK, childToolResultText)
	}
	if !completedOK || !strings.Contains(completedSummary, "child summary") {
		t.Fatalf("subagent/completed = ok:%v summary:%q", completedOK, completedSummary)
	}
	mu.Lock()
	gotParentRound, gotChildRound := parentRound, childRound
	gotParentBodies := append([]string(nil), parentBodies...)
	gotChildBodies := append([]string(nil), childBodies...)
	mu.Unlock()
	if gotParentRound != 2 || gotChildRound != 2 {
		t.Fatalf("llm rounds parent=%d child=%d, want 2/2", gotParentRound, gotChildRound)
	}
	if len(gotChildBodies) != 2 || len(gotParentBodies) != 2 {
		t.Fatalf("captured bodies child=%d parent=%d, want 2/2", len(gotChildBodies), len(gotParentBodies))
	}
	if !strings.Contains(gotChildBodies[1], rawSecret) {
		t.Fatalf("child second request missing file content: %q", gotChildBodies[1])
	}
	if strings.Contains(gotChildBodies[0], `"name":"subagent"`) || strings.Contains(gotChildBodies[0], `"name":"write"`) || strings.Contains(gotChildBodies[0], `"name":"shell"`) {
		t.Fatalf("child request advertised non-child tools: %s", gotChildBodies[0])
	}
	if !strings.Contains(gotChildBodies[0], `"name":"read"`) {
		t.Fatalf("child request missing read tool: %s", gotChildBodies[0])
	}
	for i, body := range gotParentBodies {
		if strings.Contains(body, rawSecret) {
			t.Fatalf("parent request %d leaked raw child file content", i)
		}
	}
	if !strings.Contains(gotParentBodies[1], "child summary: secret.txt says the answer is 42") {
		t.Fatalf("parent second request missing child summary: %s", gotParentBodies[1])
	}
}
