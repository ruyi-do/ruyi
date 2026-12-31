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

// TestRealBloodKernelMemoryTool pins the model-facing memory tool end to end:
// the kernel mints an FsWrite capability (op=memory, resource memory:project),
// calls the Go host over fs.write with op=memory, and the host persists the
// project memory file under RUYI_HOME/memory/<hash>.md.
func TestRealBloodKernelMemoryTool(t *testing.T) {
	kernelBin := filepath.Join("..", "..", ".probe-out", "ruyi_kernel")
	if _, err := os.Stat(kernelBin); err != nil {
		t.Skipf("ruyi_kernel not built at %s; skipping live memory-tool test", kernelBin)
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
				{"c1", "memory", "{\"action\":\"add\",\"content\":\"Use tabs for indentation\"}"},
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
	if _, err := store.OpenSession("ses_memory_live", []string{root}, ModeReal); err != nil {
		t.Fatal(err)
	}
	sm := NewSessionManager(store, reg, snapshot.New(t.TempDir()), kernelBin, "local/mock-1")
	if err := sm.StartSession(context.Background(), "ses_memory_live", []string{root}, "local/mock-1"); err != nil {
		t.Fatal(err)
	}
	defer sm.StopAll()

	if _, _, err := store.AdmitInput("ses_memory_live", "steer", "prompt", "memory1", map[string]string{"text": "remember our indentation preference"}); err != nil {
		t.Fatal(err)
	}
	deadline := time.Now().Add(10 * time.Second)
	for time.Now().Before(deadline) {
		evs, _ := store.ReadAfter("ses_memory_live", -1)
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
	evs, _ := store.ReadAfter("ses_memory_live", -1)

	var callNames []string
	resultText := ""
	resultError := false
	sawMemoryCapability := false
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
			if data["kind"] != "FsWrite" {
				continue
			}
			capMap, ok := data["capability"].(map[string]any)
			if !ok {
				continue
			}
			ops, _ := json.Marshal(capMap["ops"])
			resources, _ := json.Marshal(capMap["resources"])
			if strings.Contains(string(ops), "\"memory\"") && strings.Contains(string(resources), "\"memory:project\"") {
				sawMemoryCapability = true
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
			msg, _ := data["message"].(map[string]any)
			contents, _ := msg["content"].([]any)
			for _, c := range contents {
				if m, ok := c.(map[string]any); ok && m["type"] == "text" && strings.Contains(fmt.Sprint(m["text"]), "done") {
					sawFinalReply = true
				}
			}
		}
	}
	if len(callNames) != 1 || callNames[0] != "memory" {
		t.Fatalf("tool/call names = %v, want [memory]", callNames)
	}
	if !sawFinalReply {
		t.Fatal("missing final assistant reply after memory tool call")
	}
	if resultError {
		t.Fatalf("memory tool result was an error: %q", resultText)
	}
	if !sawMemoryCapability {
		t.Fatal("missing FsWrite memory capability intent")
	}
	got, err := os.ReadFile(MemoryPath(root))
	if err != nil {
		t.Fatalf("memory file was not written at %s: %v", MemoryPath(root), err)
	}
	if string(got) != "- Use tabs for indentation\n" {
		t.Fatalf("memory file = %q", string(got))
	}
	for _, want := range []string{"Memory updated", "Use tabs for indentation"} {
		if !strings.Contains(resultText, want) {
			t.Fatalf("memory tool result missing %q: %q", want, resultText)
		}
	}
}

// TestRealBloodKernelMemoryWriteApproval pins requireWriteApproval coverage for
// persistent project memory: denied updates leave no file, allow-always saves a
// memory:project rule, and later memory calls in the session skip prompting.
func TestRealBloodKernelMemoryWriteApproval(t *testing.T) {
	llm := fakeLLMServer(t, [][][3]string{
		{{"c1", "memory", `{"action":"add","content":"Do not persist"}`}},
		{{"c2", "memory", `{"action":"add","content":"Use tabs"}`}},
		{{"c3", "memory", `{"action":"add","content":"Run go test"}`}},
	})
	sessionID := "ses_memory_write_approval"
	store, sm, root := liveKernelWriteApprovalSession(t, sessionID, llm, func(sm *SessionManager) {
		sm.RequireWriteApproval = true
	})
	if _, _, err := store.AdmitInput(sessionID, "steer", "prompt", "prompt-memory-approval", map[string]string{
		"text": "remember two facts",
	}); err != nil {
		t.Fatal(err)
	}

	asked := make([]PendingApprovalInfo, 0, 2)
	evs := driveWriteApprovalTurn(t, store, sm, sessionID, func(p PendingApprovalInfo, n int) {
		asked = append(asked, p)
		if p.ToolName != "memory" || p.Action != "memory" || p.Resource != memoryCapResource {
			t.Fatalf("unexpected memory approval: %+v", p)
		}
		if p.SuggestedRule == nil || *p.SuggestedRule != (SavedRule{Action: "memory", Resource: memoryCapResource}) {
			t.Fatalf("unexpected memory suggestedRule: %+v", p.SuggestedRule)
		}
		if n == 0 {
			if _, err := sm.GetServer(sessionID).RespondApproval(p.ApprovalID, "deny", nil); err != nil {
				t.Fatalf("RespondApproval deny: %v", err)
			}
			return
		}
		if _, err := sm.GetServer(sessionID).RespondApproval(p.ApprovalID, "allow", p.SuggestedRule); err != nil {
			t.Fatalf("RespondApproval allow: %v", err)
		}
	})

	if len(asked) != 2 {
		t.Fatalf("approvals requested %d times, want 2 (denied then saved): %+v", len(asked), asked)
	}
	results := writeToolResultTexts(evs)
	if !strings.Contains(results["c1"], "PERMISSION_DENIED") {
		t.Fatalf("denied memory result missing PERMISSION_DENIED: %+v", results)
	}
	for _, cid := range []string{"c2", "c3"} {
		if strings.Contains(results[cid], "PERMISSION_DENIED") || !strings.Contains(results[cid], "Memory updated") {
			t.Fatalf("allowed memory call %s failed: %+v", cid, results)
		}
	}
	if n := countEvent(evs, "approval/asked", nil); n != 2 {
		t.Fatalf("approval/asked count = %d, want 2", n)
	}
	if n := countEvent(evs, "effect/intent", func(d string) bool { return strings.Contains(d, "FsWrite") }); n != 2 {
		t.Fatalf("FsWrite intent count = %d, want 2", n)
	}
	got, err := os.ReadFile(MemoryPath(root))
	if err != nil {
		t.Fatalf("memory file was not written: %v", err)
	}
	if string(got) != "- Use tabs\n- Run go test\n" {
		t.Fatalf("memory file = %q", string(got))
	}
}
