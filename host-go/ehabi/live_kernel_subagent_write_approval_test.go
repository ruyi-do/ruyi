package ehabi

import (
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
)

const subagentWriteMarker = "workspace subagent with write access"

func subagentApprovalTextChunks(text string) []string {
	raw, _ := json.Marshal(text)
	return []string{
		fmt.Sprintf("data: {\"choices\":[{\"delta\":{\"content\":%s}}]}\n\n", raw),
		"data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}],\"usage\":{\"prompt_tokens\":5,\"completion_tokens\":2}}\n\n",
		"data: [DONE]\n\n",
	}
}

// subagentApprovalLLM serves scripted parent and child rounds, separated by the
// child system prompt marker, and exposes the child request bodies so tests can
// assert what tool results the subagent actually saw.
func subagentApprovalLLM(t *testing.T, parentCalls, childCalls [][][3]string, parentFinal, childFinal string) (*httptest.Server, func() []string) {
	t.Helper()
	var mu sync.Mutex
	parentRound, childRound := 0, 0
	childBodies := []string{}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		raw, _ := io.ReadAll(r.Body)
		body := string(raw)
		mu.Lock()
		var chunks []string
		if strings.Contains(body, subagentWriteMarker) {
			childBodies = append(childBodies, body)
			n := childRound
			childRound++
			if n < len(childCalls) {
				chunks = sseToolCallChunks(childCalls[n])
			} else {
				chunks = subagentApprovalTextChunks(childFinal)
			}
		} else {
			n := parentRound
			parentRound++
			if n < len(parentCalls) {
				chunks = sseToolCallChunks(parentCalls[n])
			} else {
				chunks = subagentApprovalTextChunks(parentFinal)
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
	t.Cleanup(srv.Close)
	return srv, func() []string {
		mu.Lock()
		defer mu.Unlock()
		return append([]string{}, childBodies...)
	}
}

// TestRealBloodKernelSubagentWriteApprovalDenied pins that a write-mode child's
// write honors requireWriteApproval: denial leaves the file untouched, the
// child sees PERMISSION_DENIED instead of a write result, and the approval card
// carries the same action/resource/suggestedRule as a top-level write.
func TestRealBloodKernelSubagentWriteApprovalDenied(t *testing.T) {
	llm, childBodies := subagentApprovalLLM(t,
		[][][3]string{{{"c1", "subagent", `{"task":"write denied.txt","maxSteps":4,"mode":"write"}`}}},
		[][][3]string{{{"cc1", "write", `{"path":"denied.txt","content":"changed"}`}}},
		"parent final: denied", "child summary: write denied")
	sessionID := "ses_subagent_write_approval_deny"
	store, sm, root := liveKernelWriteApprovalSession(t, sessionID, llm, func(sm *SessionManager) {
		sm.RequireWriteApproval = true
	})
	target := filepath.Join(root, "denied.txt")
	if err := os.WriteFile(target, []byte("original"), 0o600); err != nil {
		t.Fatal(err)
	}
	if _, _, err := store.AdmitInput(sessionID, "steer", "prompt", "prompt-sub-deny", map[string]string{"text": "use a write subagent on denied.txt"}); err != nil {
		t.Fatal(err)
	}
	var asked PendingApprovalInfo
	evs := driveWriteApprovalTurn(t, store, sm, sessionID, func(p PendingApprovalInfo, _ int) {
		asked = p
		if _, err := sm.GetServer(sessionID).RespondApproval(p.ApprovalID, "deny", nil); err != nil {
			t.Fatalf("RespondApproval deny: %v", err)
		}
	})
	if asked.ToolName != "write" || asked.Action != "write" || asked.Resource != target {
		t.Fatalf("unexpected subagent approval info: %+v", asked)
	}
	if asked.SuggestedRule == nil || *asked.SuggestedRule != (SavedRule{Action: "write", Resource: target}) {
		t.Fatalf("unexpected subagent suggestedRule: %+v", asked.SuggestedRule)
	}
	data, err := os.ReadFile(target)
	if err != nil {
		t.Fatal(err)
	}
	if string(data) != "original" {
		t.Fatalf("denied subagent write modified file: %q", string(data))
	}
	if n := countEvent(evs, "approval/asked", nil); n != 1 {
		t.Fatalf("approval/asked count = %d, want 1", n)
	}
	if n := countEvent(evs, "approval/decided", nil); n != 1 {
		t.Fatalf("approval/decided count = %d, want 1", n)
	}
	bodies := childBodies()
	sawDenied := false
	for _, b := range bodies {
		if strings.Contains(b, "PERMISSION_DENIED") {
			sawDenied = true
		}
	}
	if !sawDenied {
		t.Fatalf("child never saw PERMISSION_DENIED in %d request(s)", len(bodies))
	}
}

// TestRealBloodKernelSubagentWriteApprovalAllowed pins that allowing the child's
// write approval lets the child write the file and return a normal summary.
func TestRealBloodKernelSubagentWriteApprovalAllowed(t *testing.T) {
	llm, childBodies := subagentApprovalLLM(t,
		[][][3]string{{{"c1", "subagent", `{"task":"write allowed.txt","maxSteps":4,"mode":"write"}`}}},
		[][][3]string{{{"cc1", "write", `{"path":"allowed.txt","content":"from child\n"}`}}},
		"parent final: allowed", "child summary: wrote allowed.txt")
	sessionID := "ses_subagent_write_approval_allow"
	store, sm, root := liveKernelWriteApprovalSession(t, sessionID, llm, func(sm *SessionManager) {
		sm.RequireWriteApproval = true
	})
	target := filepath.Join(root, "allowed.txt")
	if _, _, err := store.AdmitInput(sessionID, "steer", "prompt", "prompt-sub-allow", map[string]string{"text": "use a write subagent on allowed.txt"}); err != nil {
		t.Fatal(err)
	}
	asked := []PendingApprovalInfo{}
	evs := driveWriteApprovalTurn(t, store, sm, sessionID, func(p PendingApprovalInfo, _ int) {
		asked = append(asked, p)
		if p.SuggestedRule == nil {
			t.Fatalf("subagent write approval missing suggestedRule: %+v", p)
		}
		if _, err := sm.GetServer(sessionID).RespondApproval(p.ApprovalID, "allow", p.SuggestedRule); err != nil {
			t.Fatalf("RespondApproval allow: %v", err)
		}
	})
	if len(asked) != 1 {
		t.Fatalf("approvals requested %d times, want 1: %+v", len(asked), asked)
	}
	if asked[0].ToolName != "write" || asked[0].Action != "write" || asked[0].Resource != target {
		t.Fatalf("unexpected subagent approval info: %+v", asked[0])
	}
	data, err := os.ReadFile(target)
	if err != nil {
		t.Fatal(err)
	}
	if string(data) != "from child\n" {
		t.Fatalf("allowed subagent write = %q, want %q", string(data), "from child\n")
	}
	results := writeToolResultTexts(evs)
	if !strings.Contains(results["c1"], "child summary: wrote allowed.txt") {
		t.Fatalf("parent result missing child summary: %+v", results)
	}
	bodies := childBodies()
	if len(bodies) < 2 || !strings.Contains(bodies[len(bodies)-1], "wrote allowed.txt (11B)") {
		t.Fatalf("child never saw the write result: %d body(ies)", len(bodies))
	}
}

// TestRealBloodKernelSubagentWriteApprovalSavedRule pins that saving the rule on
// the first child write suppresses the approval prompt for a second child write
// in the same batch, so the child's local saved_rules list is updated.
func TestRealBloodKernelSubagentWriteApprovalSavedRule(t *testing.T) {
	llm, childBodies := subagentApprovalLLM(t,
		[][][3]string{{{"c1", "subagent", `{"task":"write twice.txt twice","maxSteps":4,"mode":"write"}`}}},
		[][][3]string{{
			{"cc1", "write", `{"path":"twice.txt","content":"one"}`},
			{"cc2", "write", `{"path":"twice.txt","content":"two"}`},
		}},
		"parent final: twice", "child summary: wrote twice.txt twice")
	sessionID := "ses_subagent_write_approval_saved_rule"
	store, sm, root := liveKernelWriteApprovalSession(t, sessionID, llm, func(sm *SessionManager) {
		sm.RequireWriteApproval = true
	})
	if _, _, err := store.AdmitInput(sessionID, "steer", "prompt", "prompt-sub-saved", map[string]string{"text": "use a write subagent to write twice.txt twice"}); err != nil {
		t.Fatal(err)
	}
	asked := []PendingApprovalInfo{}
	evs := driveWriteApprovalTurn(t, store, sm, sessionID, func(p PendingApprovalInfo, _ int) {
		asked = append(asked, p)
		if p.SuggestedRule == nil {
			t.Fatalf("subagent write approval missing suggestedRule: %+v", p)
		}
		if _, err := sm.GetServer(sessionID).RespondApproval(p.ApprovalID, "allow", p.SuggestedRule); err != nil {
			t.Fatalf("RespondApproval allow: %v", err)
		}
	})
	if len(asked) != 1 {
		t.Fatalf("approvals requested %d times, want 1 (saved rule should cover the second write): %+v", len(asked), asked)
	}
	if n := countEvent(evs, "approval/asked", nil); n != 1 {
		t.Fatalf("approval/asked count = %d, want 1", n)
	}
	data, err := os.ReadFile(filepath.Join(root, "twice.txt"))
	if err != nil {
		t.Fatal(err)
	}
	if string(data) != "two" {
		t.Fatalf("twice.txt = %q, want two", string(data))
	}
	bodies := childBodies()
	if len(bodies) < 2 || strings.Count(bodies[len(bodies)-1], "wrote twice.txt (3B)") != 2 {
		t.Fatalf("child should see both write results after one approval; bodies=%d", len(bodies))
	}
}

// TestRealBloodKernelSubagentWriteApprovalParentSavedRule pins that a saved
// rule from a top-level write approval is threaded into a later subagent run,
// so the child write needs no second approval.
func TestRealBloodKernelSubagentWriteApprovalParentSavedRule(t *testing.T) {
	llm, _ := subagentApprovalLLM(t,
		[][][3]string{
			{{"c1", "write", `{"path":"shared.txt","content":"parent"}`}},
			{{"c2", "subagent", `{"task":"write shared.txt","maxSteps":4,"mode":"write"}`}},
		},
		[][][3]string{{{"cc1", "write", `{"path":"shared.txt","content":"child"}`}}},
		"parent final: shared", "child summary: wrote shared.txt")
	sessionID := "ses_subagent_write_approval_parent_rule"
	store, sm, root := liveKernelWriteApprovalSession(t, sessionID, llm, func(sm *SessionManager) {
		sm.RequireWriteApproval = true
	})
	if _, _, err := store.AdmitInput(sessionID, "steer", "prompt", "prompt-sub-parent-rule", map[string]string{"text": "write shared.txt then let a subagent write it"}); err != nil {
		t.Fatal(err)
	}
	asked := []PendingApprovalInfo{}
	evs := driveWriteApprovalTurn(t, store, sm, sessionID, func(p PendingApprovalInfo, _ int) {
		asked = append(asked, p)
		if p.SuggestedRule == nil {
			t.Fatalf("write approval missing suggestedRule: %+v", p)
		}
		if _, err := sm.GetServer(sessionID).RespondApproval(p.ApprovalID, "allow", p.SuggestedRule); err != nil {
			t.Fatalf("RespondApproval allow: %v", err)
		}
	})
	if len(asked) != 1 {
		t.Fatalf("approvals requested %d times, want 1: %+v", len(asked), asked)
	}
	if n := countEvent(evs, "approval/asked", nil); n != 1 {
		t.Fatalf("approval/asked count = %d, want 1", n)
	}
	data, err := os.ReadFile(filepath.Join(root, "shared.txt"))
	if err != nil {
		t.Fatal(err)
	}
	if string(data) != "child" {
		t.Fatalf("shared.txt = %q, want child", string(data))
	}
}
