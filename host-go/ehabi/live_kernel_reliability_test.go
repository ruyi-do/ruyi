package ehabi

import (
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"

	"ruyi.local/host/eventstore"
)

// plainRoundLLM serves one scripted SSE round per request and records every
// request body so callers can assert what the model actually saw.
func plainRoundLLM(t *testing.T, rounds [][]string, fallback string) (*httptest.Server, func() []string) {
	t.Helper()
	var mu sync.Mutex
	round := 0
	bodies := []string{}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		raw, _ := io.ReadAll(r.Body)
		mu.Lock()
		bodies = append(bodies, string(raw))
		n := round
		round++
		mu.Unlock()
		chunks := subagentApprovalTextChunks(fallback)
		if n < len(rounds) {
			chunks = rounds[n]
		}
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
		return append([]string{}, bodies...)
	}
}

func reliabilityEvents(t *testing.T, evs []eventstore.Event) (policyNotices []string, goalUpdates []map[string]any, turnEndReason string) {
	t.Helper()
	for _, ev := range evs {
		var data map[string]any
		_ = json.Unmarshal(ev.Data, &data)
		switch ev.Type {
		case "user/message":
			src, _ := data["source"].(map[string]any)
			if src == nil || src["kind"] != "policy-notice" {
				continue
			}
			content, _ := data["content"].([]any)
			for _, item := range content {
				if m, ok := item.(map[string]any); ok && m["type"] == "text" {
					if text, _ := m["text"].(string); text != "" {
						policyNotices = append(policyNotices, text)
					}
				}
			}
		case "goal/updated":
			goalUpdates = append(goalUpdates, data)
		case "turn/end":
			turnEndReason, _ = data["reason"].(string)
		}
	}
	return policyNotices, goalUpdates, turnEndReason
}

// TestRealBloodKernelGoalMaxRoundsExhaustion pins that a persisted goal stops
// auto-continuing once maxRounds is reached, leaves the goal active at the
// limit, and still finishes the turn instead of looping forever.
func TestRealBloodKernelGoalMaxRoundsExhaustion(t *testing.T) {
	goalArgs, _ := json.Marshal(map[string]any{"action": "set", "text": "ship the feature", "maxRounds": 1})
	llm, bodies := plainRoundLLM(t, [][]string{
		sseToolCallChunks([][3]string{{"c1", "goal", string(goalArgs)}}),
		subagentApprovalTextChunks("working on it"),
		subagentApprovalTextChunks("still working without completing"),
	}, "unexpected extra round")
	sessionID := "ses_goal_max_rounds_live"
	store, sm, _ := liveKernelWriteApprovalSession(t, sessionID, llm, nil)
	if _, _, err := store.AdmitInput(sessionID, "steer", "prompt", "goal-max-1", map[string]string{"text": "persist a goal with one continuation round"}); err != nil {
		t.Fatal(err)
	}
	evs := driveWriteApprovalTurn(t, store, sm, sessionID, func(p PendingApprovalInfo, _ int) {
		t.Fatalf("goal exhaustion test must not request approval: %+v", p)
	})
	gotBodies := bodies()
	if len(gotBodies) != 3 {
		t.Fatalf("LLM rounds = %d, want 3 (set goal, stop, one continuation then stop)", len(gotBodies))
	}
	if !strings.Contains(gotBodies[2], "[goal] Continue working toward the goal: ship the feature.") {
		t.Fatalf("continuation request missing goal notice: %s", gotBodies[2])
	}
	_, goalUpdates, turnEndReason := reliabilityEvents(t, evs)
	if len(goalUpdates) != 2 {
		t.Fatalf("goal/updated count = %d, want 2 (set + one continuation): %+v", len(goalUpdates), goalUpdates)
	}
	if goalUpdates[0]["rounds"] != float64(0) || goalUpdates[0]["maxRounds"] != float64(1) || goalUpdates[0]["active"] != true {
		t.Fatalf("initial goal/updated = %+v", goalUpdates[0])
	}
	if goalUpdates[1]["rounds"] != float64(1) || goalUpdates[1]["maxRounds"] != float64(1) || goalUpdates[1]["active"] != true {
		t.Fatalf("continued goal/updated = %+v", goalUpdates[1])
	}
	if turnEndReason != "completed" {
		t.Fatalf("turn/end reason = %q, want completed after maxRounds exhaustion", turnEndReason)
	}
}

// TestRealBloodKernelVerifyFailureCap pins the verify retry budget end to end:
// when verification keeps failing, the kernel runs it exactly twice, logs the
// exhausted notice, and finishes the turn instead of retrying forever.
func TestRealBloodKernelVerifyFailureCap(t *testing.T) {
	writeArgs, _ := json.Marshal(map[string]any{"path": "verify.txt", "content": "BROKEN\n"})
	llm, bodies := plainRoundLLM(t, [][]string{
		sseToolCallChunks([][3]string{{"c1", "write", string(writeArgs)}}),
		subagentApprovalTextChunks("done"),
		subagentApprovalTextChunks("still done"),
	}, "unexpected extra round")
	sessionID := "ses_verify_failure_cap_live"
	store, sm, _ := liveKernelWriteApprovalSession(t, sessionID, llm, func(sm *SessionManager) {
		sm.VerifyCommand = `echo verify-still-broken; exit 4`
	})
	if _, _, err := store.AdmitInput(sessionID, "steer", "prompt", "verify-cap-1", map[string]string{"text": "write a file that never verifies"}); err != nil {
		t.Fatal(err)
	}
	evs := driveWriteApprovalTurn(t, store, sm, sessionID, func(p PendingApprovalInfo, _ int) {
		t.Fatalf("verify cap test must not request approval: %+v", p)
	})
	gotBodies := bodies()
	if len(gotBodies) != 3 {
		t.Fatalf("LLM rounds = %d, want 3 (write, stop, retry stop)", len(gotBodies))
	}
	if !strings.Contains(gotBodies[2], "[verify] command failed (exit 4):") || !strings.Contains(gotBodies[2], "verify-still-broken") {
		t.Fatalf("retry request missing verify failure notice: %s", gotBodies[2])
	}
	verifyIntents := []string{}
	outcomes := map[string]map[string]any{}
	for _, ev := range evs {
		var data map[string]any
		_ = json.Unmarshal(ev.Data, &data)
		switch ev.Type {
		case "effect/intent":
			if data["kind"] != "ShellExec" {
				continue
			}
			capMap, _ := data["capability"].(map[string]any)
			if capMap == nil {
				continue
			}
			ops, _ := json.Marshal(capMap["ops"])
			resources, _ := json.Marshal(capMap["resources"])
			if !strings.Contains(string(ops), "\"verify\"") || !strings.Contains(string(resources), "\"verify\"") {
				continue
			}
			eid, _ := data["effectId"].(string)
			verifyIntents = append(verifyIntents, eid)
		case "effect/outcome":
			eid, _ := data["effectId"].(string)
			if strings.HasPrefix(eid, "eff_verify_") {
				outcomes[eid] = data
			}
		}
	}
	if len(verifyIntents) != 2 {
		t.Fatalf("verify effect/intent count = %d, want 2: %v", len(verifyIntents), verifyIntents)
	}
	for _, eid := range verifyIntents {
		out, ok := outcomes[eid]
		if !ok || out["status"] != "error" {
			t.Fatalf("verify outcome %s = %+v, want error", eid, out)
		}
		if errObj, _ := out["error"].(map[string]any); errObj == nil || errObj["code"] != "VERIFY_FAILED" {
			t.Fatalf("verify outcome %s error = %+v, want VERIFY_FAILED", eid, out["error"])
		}
	}
	notices, _, turnEndReason := reliabilityEvents(t, evs)
	verifyNotices := []string{}
	for _, n := range notices {
		if strings.Contains(n, "[verify]") {
			verifyNotices = append(verifyNotices, n)
		}
	}
	if len(verifyNotices) != 2 {
		t.Fatalf("verify notices = %q, want 2", verifyNotices)
	}
	if !strings.Contains(verifyNotices[0], "[verify] command failed (exit 4):") {
		t.Fatalf("first verify notice = %q", verifyNotices[0])
	}
	if !strings.Contains(verifyNotices[1], "[verify] status: exhausted — verification still fails after 2 attempts (exit 4):") || !strings.Contains(verifyNotices[1], "Turn ended as verify_failed (not completed).") {
		t.Fatalf("exhausted verify notice = %q", verifyNotices[1])
	}
	if turnEndReason != "verify_failed" {
		t.Fatalf("turn/end reason = %q, want verify_failed after verify exhaustion", turnEndReason)
	}
}
