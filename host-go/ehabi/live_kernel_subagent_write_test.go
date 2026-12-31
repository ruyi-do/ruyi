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

// TestRealBloodKernelSubagentWriteMode pins the writable subagent mode end to
// end: the parent delegates with mode=write, the child creates a file with
// write and edits an existing file after reading it through FsWrite capability
// tokens, only the child summary returns to the parent, child tool calls are not
// logged as parent events, and the child write triggers the parent verify gate.
func TestRealBloodKernelSubagentWriteMode(t *testing.T) {
	kernelBin := filepath.Join("..", "..", ".probe-out", "ruyi_kernel")
	if _, err := os.Stat(kernelBin); err != nil {
		t.Skipf("ruyi_kernel not built at %s; skipping live writable-subagent test", kernelBin)
	}
	isolateSkillEnv(t)
	ws := t.TempDir()
	root, err := filepath.EvalSymlinks(ws)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(root, "note.txt"), []byte("before-content\n"), 0o644); err != nil {
		t.Fatal(err)
	}

	const childMarker = "workspace subagent with write access"
	const childSummary = "child summary: created created.txt and updated note.txt"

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
		if strings.Contains(body, childMarker) {
			childBodies = append(childBodies, body)
			n := childRound
			childRound++
			switch n {
			case 0:
				// The edit runs before the child has read note.txt, so the host must
				// return STALE_READ as child tool-result text; the child then reads and
				// retries.
				chunks = sseToolCallChunks([][3]string{
					{"cc1", "write", `{"path":"created.txt","content":"new file\n"}`},
					{"cc2", "edit", `{"path":"note.txt","oldString":"before-content","newString":"after-content"}`},
				})
			case 1:
				chunks = sseToolCallChunks([][3]string{
					{"cc3", "read", `{"path":"note.txt"}`},
				})
			case 2:
				chunks = sseToolCallChunks([][3]string{
					{"cc4", "edit", `{"path":"note.txt","oldString":"before-content","newString":"after-content"}`},
				})
			case 3:
				chunks = []string{
					"data: {\"choices\":[{\"delta\":{\"content\":\"" + childSummary + "\"}}]}\n\n",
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
					{"c1", "subagent", `{"task":"create created.txt and update note.txt","maxSteps":5,"mode":"write"}`},
				})
			case 1:
				chunks = []string{
					"data: {\"choices\":[{\"delta\":{\"content\":\"parent final: subagent wrote files\"}}]}\n\n",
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
	if _, err := store.OpenSession("ses_subagent_write_live", []string{root}, ModeReal); err != nil {
		t.Fatal(err)
	}
	sm := NewSessionManager(store, reg, snapshot.New(t.TempDir()), kernelBin, "local/mock-1")
	sm.VerifyCommand = `if grep -q after-content note.txt && grep -q "new file" created.txt; then echo subagent-write-verified; else echo subagent-write-missing; exit 3; fi`
	if err := sm.StartSession(context.Background(), "ses_subagent_write_live", []string{root}, "local/mock-1"); err != nil {
		t.Fatal(err)
	}
	defer sm.StopAll()

	if _, _, err := store.AdmitInput("ses_subagent_write_live", "steer", "prompt", "subagent-write1", map[string]string{"text": "use a write subagent to create created.txt and update note.txt"}); err != nil {
		t.Fatal(err)
	}
	deadline := time.Now().Add(20 * time.Second)
	for time.Now().Before(deadline) {
		evs, _ := store.ReadAfter("ses_subagent_write_live", -1)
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
	evs, _ := store.ReadAfter("ses_subagent_write_live", -1)

	if raw, err := os.ReadFile(filepath.Join(root, "created.txt")); err != nil || string(raw) != "new file\n" {
		t.Fatalf("workspace created.txt = %q (err=%v), want new file", string(raw), err)
	}
	if raw, err := os.ReadFile(filepath.Join(root, "note.txt")); err != nil || string(raw) != "after-content\n" {
		t.Fatalf("workspace note.txt = %q (err=%v), want after-content", string(raw), err)
	}

	var callNames []string
	var toolResultCallIDs []string
	resultText := ""
	resultError := false
	sawFinalReply := false
	assistantCount := 0
	fsWriteEffects := 0
	var verifyIntentIDs []string
	effectOutcomes := map[string]map[string]any{}
	var fsObservedPaths []string
	turnEndReason := ""
	for _, ev := range evs {
		var data map[string]any
		_ = json.Unmarshal(ev.Data, &data)
		switch ev.Type {
		case "tool/call":
			if name, ok := data["name"].(string); ok {
				callNames = append(callNames, name)
			}
		case "tool/result":
			if cid, ok := data["callId"].(string); ok {
				toolResultCallIDs = append(toolResultCallIDs, cid)
				if cid == "c1" {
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
			}
		case "assistant/message":
			assistantCount++
			if msg, ok := data["message"].(map[string]any); ok {
				if cts, ok := msg["content"].([]any); ok {
					for _, ct := range cts {
						if m, ok := ct.(map[string]any); ok && m["type"] == "text" {
							text := fmt.Sprint(m["text"])
							if strings.Contains(text, "parent final: subagent wrote files") {
								sawFinalReply = true
							}
							if strings.Contains(text, "child summary") {
								t.Fatalf("child findings leaked into parent assistant events: %s", string(ev.Data))
							}
						}
					}
				}
			}
		case "effect/intent":
			if data["kind"] == "FsWrite" {
				fsWriteEffects++
			}
			if data["kind"] == "ShellExec" {
				if capMap, _ := data["capability"].(map[string]any); capMap != nil {
					ops, _ := json.Marshal(capMap["ops"])
					if strings.Contains(string(ops), "\"verify\"") {
						if eid, ok := data["effectId"].(string); ok {
							verifyIntentIDs = append(verifyIntentIDs, eid)
						}
					}
				}
			}
		case "effect/outcome":
			if eid, ok := data["effectId"].(string); ok {
				effectOutcomes[eid] = data
			}
		case "fs/observed":
			if p, ok := data["path"].(string); ok {
				fsObservedPaths = append(fsObservedPaths, p)
			}
		case "turn/end":
			if reason, ok := data["reason"].(string); ok {
				turnEndReason = reason
			}
		}
	}

	if len(callNames) != 1 || callNames[0] != "subagent" {
		t.Fatalf("tool/call names = %v, want [subagent] (child tool calls must not be logged)", callNames)
	}
	if len(toolResultCallIDs) != 1 || toolResultCallIDs[0] != "c1" {
		t.Fatalf("tool/result callIds = %v, want [c1]", toolResultCallIDs)
	}
	if resultError {
		t.Fatalf("subagent tool result was an error: %q", resultText)
	}
	if !strings.Contains(resultText, childSummary) {
		t.Fatalf("subagent tool result missing child summary: %q", resultText)
	}
	if !sawFinalReply {
		t.Fatal("missing final parent assistant reply after subagent tool result")
	}
	if assistantCount != 2 {
		t.Fatalf("assistant/message count = %d, want 2 (child turns must not be logged)", assistantCount)
	}
	if fsWriteEffects != 0 {
		t.Fatalf("subagent must not log child FsWrite effect intents; saw %d", fsWriteEffects)
	}
	if len(fsObservedPaths) != 3 {
		t.Fatalf("fs/observed count = %d (%v), want 3 (child write, child read, child edit)", len(fsObservedPaths), fsObservedPaths)
	}
	obsCreated, obsNote := false, false
	for _, p := range fsObservedPaths {
		if p == filepath.Join(root, "created.txt") {
			obsCreated = true
		}
		if p == filepath.Join(root, "note.txt") {
			obsNote = true
		}
	}
	if !obsCreated || !obsNote {
		t.Fatalf("fs/observed paths = %v, want created.txt and note.txt", fsObservedPaths)
	}
	if len(verifyIntentIDs) != 1 {
		t.Fatalf("verify effect/intent count = %d, want 1 (child write must trigger verify gate): %v", len(verifyIntentIDs), verifyIntentIDs)
	}
	if out, ok := effectOutcomes[verifyIntentIDs[0]]; !ok || out["status"] != "ok" {
		t.Fatalf("verify outcome = %+v, want ok (verify command should pass after child writes)", out)
	}
	if turnEndReason != "completed" {
		t.Fatalf("turn/end reason = %q, want completed", turnEndReason)
	}

	mu.Lock()
	gotParentRound, gotChildRound := parentRound, childRound
	gotParentBodies := append([]string(nil), parentBodies...)
	gotChildBodies := append([]string(nil), childBodies...)
	mu.Unlock()
	if gotParentRound != 2 || gotChildRound != 4 {
		t.Fatalf("llm rounds parent=%d child=%d, want 2/4", gotParentRound, gotChildRound)
	}
	if len(gotChildBodies) != 4 || len(gotParentBodies) != 2 {
		t.Fatalf("captured bodies child=%d parent=%d, want 4/2", len(gotChildBodies), len(gotParentBodies))
	}
	child0 := gotChildBodies[0]
	for _, want := range []string{childMarker, `"name":"read"`, `"name":"write"`, `"name":"edit"`, `"name":"patch"`} {
		if !strings.Contains(child0, want) {
			t.Fatalf("child write-mode request missing %q: %s", want, child0)
		}
	}
	for _, forbidden := range []string{`"name":"shell"`, `"name":"subagent"`, `"name":"memory"`, `"name":"question"`} {
		if strings.Contains(child0, forbidden) {
			t.Fatalf("child write-mode request advertised forbidden tool %q: %s", forbidden, child0)
		}
	}
	if !strings.Contains(gotChildBodies[1], "wrote created.txt (9B)") {
		t.Fatalf("child second request missing write result: %s", gotChildBodies[1])
	}
	if !strings.Contains(gotChildBodies[1], "STALE_READ: file must be read before editing") {
		t.Fatalf("child second request missing host STALE_READ error: %s", gotChildBodies[1])
	}
	if !strings.Contains(gotChildBodies[2], "before-content") {
		t.Fatalf("child third request missing read file content: %s", gotChildBodies[2])
	}
	if !strings.Contains(gotChildBodies[3], "edited note.txt (1x)") {
		t.Fatalf("child fourth request missing edit result: %s", gotChildBodies[3])
	}
	if !strings.Contains(gotParentBodies[1], childSummary) {
		t.Fatalf("parent second request missing child summary: %s", gotParentBodies[1])
	}
	for i, body := range gotParentBodies {
		if strings.Contains(body, "before-content") || strings.Contains(body, "after-content") {
			t.Fatalf("parent request %d leaked raw child file content", i)
		}
	}
}
