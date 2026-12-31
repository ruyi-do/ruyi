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

	"ruyi.local/host/eventstore"
)

// scriptedSubagentServer serves scripted OpenAI-compatible SSE rounds for the
// parent and child loops, routed by the child system-prompt marker, and
// captures each request body for assertions.
func scriptedSubagentServer(
	t *testing.T,
	childMarker string,
	parentRounds [][][3]string,
	childRounds [][][3]string,
	parentFinal, childFinal string,
) (*httptest.Server, func() []string, func() []string) {
	t.Helper()
	var mu sync.Mutex
	parentRound, childRound := 0, 0
	parentBodies := []string{}
	childBodies := []string{}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		raw, _ := io.ReadAll(r.Body)
		body := string(raw)
		mu.Lock()
		var chunks []string
		if strings.Contains(body, childMarker) {
			childBodies = append(childBodies, body)
			n := childRound
			childRound++
			if n < len(childRounds) {
				chunks = sseToolCallChunks(childRounds[n])
			} else {
				chunks = subagentApprovalTextChunks(childFinal)
			}
		} else {
			parentBodies = append(parentBodies, body)
			n := parentRound
			parentRound++
			if n < len(parentRounds) {
				chunks = sseToolCallChunks(parentRounds[n])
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
	snapshot := func(src *[]string) func() []string {
		return func() []string {
			mu.Lock()
			defer mu.Unlock()
			return append([]string{}, (*src)...)
		}
	}
	return srv, snapshot(&parentBodies), snapshot(&childBodies)
}

func subagentEventMaps(t *testing.T, evs []eventstore.Event, kind string) []map[string]any {
	t.Helper()
	var out []map[string]any
	for _, ev := range evs {
		if ev.Type != kind {
			continue
		}
		var data map[string]any
		if err := json.Unmarshal(ev.Data, &data); err != nil {
			t.Fatalf("decode %s event: %v", kind, err)
		}
		out = append(out, data)
	}
	return out
}

func childToolResultByCallID(t *testing.T, evs []eventstore.Event) map[string]map[string]any {
	t.Helper()
	out := map[string]map[string]any{}
	for _, data := range subagentEventMaps(t, evs, "subagent/tool-result") {
		out[fmt.Sprint(data["childCallId"])] = data
	}
	return out
}

// TestRealBloodKernelSubagentReadOnlySearchSkillAndDenial pins read-mode child
// dispatch for list_dir, glob, grep and skill, and that a disallowed write call
// is rejected without touching the workspace.
func TestRealBloodKernelSubagentReadOnlySearchSkillAndDenial(t *testing.T) {
	llm, _, childBodies := scriptedSubagentServer(t,
		"read-only research subagent",
		[][][3]string{{{"c1", "subagent", `{"task":"inspect workspace and load demo skill","maxSteps":6}`}}},
		[][][3]string{{
			{"cc_list", "list_dir", `{"path":"."}`},
			{"cc_glob", "glob", `{"pattern":"*.txt"}`},
			{"cc_grep", "grep", `{"pattern":"needle-token"}`},
			{"cc_skill", "skill", `{"name":"demo"}`},
			{"cc_write", "write", `{"path":"blocked.txt","content":"nope"}`},
		}},
		"parent final: research done", "child summary: found needle-token")
	sessionID := "ses_subagent_ro_coverage"
	store, sm, root := liveKernelWriteApprovalSession(t, sessionID, llm, nil)
	if err := os.WriteFile(filepath.Join(root, "app.txt"), []byte("needle-token\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	skillDir := filepath.Join(root, ".agents", "skills", "demo")
	if err := os.MkdirAll(skillDir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(skillDir, "SKILL.md"), []byte("---\nname: demo\ndescription: Demo skill\n---\n\nSKILL-BODY-MARKER\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if _, _, err := store.AdmitInput(sessionID, "steer", "prompt", "prompt-sub-ro", map[string]string{"text": "use a read subagent to inspect the workspace"}); err != nil {
		t.Fatal(err)
	}
	evs := driveWriteApprovalTurn(t, store, sm, sessionID, func(p PendingApprovalInfo, _ int) {
		t.Fatalf("read-only subagent must not request approval: %+v", p)
	})

	if _, err := os.Stat(filepath.Join(root, "blocked.txt")); !os.IsNotExist(err) {
		t.Fatalf("disallowed write created blocked.txt (err=%v)", err)
	}
	results := childToolResultByCallID(t, evs)
	cases := []struct {
		callID string
		text   string
	}{
		{"cc_list", "app.txt"},
		{"cc_glob", "app.txt"},
		{"cc_grep", "needle-token"},
		{"cc_skill", "SKILL-BODY-MARKER"},
	}
	for _, tc := range cases {
		res, ok := results[tc.callID]
		if !ok {
			t.Fatalf("missing subagent/tool-result for %s: %+v", tc.callID, results)
		}
		if res["ok"] != true || !strings.Contains(fmt.Sprint(res["text"]), tc.text) {
			t.Fatalf("%s result = %+v, want ok with %q", tc.callID, res, tc.text)
		}
	}
	writeRes, ok := results["cc_write"]
	if !ok || writeRes["ok"] != false || writeRes["failureCode"] != "TOOL_ERROR" || !strings.Contains(fmt.Sprint(writeRes["text"]), "not allowed in read-only subagent") {
		t.Fatalf("disallowed write result = %+v", writeRes)
	}
	completed := subagentEventMaps(t, evs, "subagent/completed")
	if len(completed) != 1 || completed[0]["ok"] != true || completed[0]["wrote"] != false {
		t.Fatalf("subagent/completed = %+v", completed)
	}
	bodies := childBodies()
	if len(bodies) == 0 {
		t.Fatal("child never called the model")
	}
	for _, want := range []string{`"name":"list_dir"`, `"name":"glob"`, `"name":"grep"`, `"name":"skill"`} {
		if !strings.Contains(bodies[0], want) {
			t.Fatalf("read-only child request missing %q", want)
		}
	}
	for _, forbidden := range []string{`"name":"write"`, `"name":"edit"`, `"name":"patch"`} {
		if strings.Contains(bodies[0], forbidden) {
			t.Fatalf("read-only child request advertised forbidden tool %q", forbidden)
		}
	}
}

// TestRealBloodKernelSubagentWritePatchPath pins the write-mode patch branch:
// the child reads first, applies a unified diff through fs.patch, and the
// parent receives the summary.
func TestRealBloodKernelSubagentWritePatchPath(t *testing.T) {
	diff := "--- a/target.txt\n+++ b/target.txt\n@@ -1,2 +1,2 @@\n-hello\n+hi\n world\n"
	patchArgs, err := json.Marshal(map[string]string{"patch": diff})
	if err != nil {
		t.Fatal(err)
	}
	llm, _, childBodies := scriptedSubagentServer(t,
		subagentWriteMarker,
		[][][3]string{{{"c1", "subagent", `{"task":"patch target.txt","maxSteps":5,"mode":"write"}`}}},
		[][][3]string{
			{{"cc_read", "read", `{"path":"target.txt"}`}},
			{{"cc_patch", "patch", string(patchArgs)}},
		},
		"parent final: patch applied", "child summary: patched target.txt")
	sessionID := "ses_subagent_patch_live"
	store, sm, root := liveKernelWriteApprovalSession(t, sessionID, llm, func(sm *SessionManager) {
		sm.PatchEnabled = true
	})
	target := filepath.Join(root, "target.txt")
	if err := os.WriteFile(target, []byte("hello\nworld\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if _, _, err := store.AdmitInput(sessionID, "steer", "prompt", "prompt-sub-patch", map[string]string{"text": "use a write subagent to patch target.txt"}); err != nil {
		t.Fatal(err)
	}
	evs := driveWriteApprovalTurn(t, store, sm, sessionID, func(p PendingApprovalInfo, _ int) {
		t.Fatalf("unexpected approval in patch subagent test: %+v", p)
	})
	raw, err := os.ReadFile(target)
	if err != nil {
		t.Fatal(err)
	}
	if string(raw) != "hi\nworld\n" {
		t.Fatalf("target.txt = %q, want patched content", string(raw))
	}
	results := childToolResultByCallID(t, evs)
	patchRes, ok := results["cc_patch"]
	if !ok || patchRes["ok"] != true || !strings.Contains(fmt.Sprint(patchRes["text"]), "patched 1 file(s)") {
		t.Fatalf("patch child result = %+v", patchRes)
	}
	completed := subagentEventMaps(t, evs, "subagent/completed")
	if len(completed) != 1 || completed[0]["ok"] != true || completed[0]["wrote"] != true {
		t.Fatalf("subagent/completed = %+v", completed)
	}
	bodies := childBodies()
	if len(bodies) < 3 || !strings.Contains(bodies[len(bodies)-1], "patched 1 file(s)") {
		t.Fatalf("child never saw the patch result in %d request(s)", len(bodies))
	}
}

// TestRealBloodKernelSubagentMaxStepsFailureReturnsToParent pins that a child
// hitting maxSteps returns a SUBAGENT_FAILED tool error and the parent still
// completes its own final reply.
func TestRealBloodKernelSubagentMaxStepsFailureReturnsToParent(t *testing.T) {
	llm, parentBodies, childBodies := scriptedSubagentServer(t,
		"read-only research subagent",
		[][][3]string{{{"c1", "subagent", `{"task":"keep reading forever","maxSteps":1}`}}},
		[][][3]string{{{"cc1", "read", `{"path":"a.txt"}`}}},
		"parent final: recovered after child limit", "child should not finish")
	sessionID := "ses_subagent_maxsteps_live"
	store, sm, root := liveKernelWriteApprovalSession(t, sessionID, llm, nil)
	if err := os.WriteFile(filepath.Join(root, "a.txt"), []byte("alpha\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if _, _, err := store.AdmitInput(sessionID, "steer", "prompt", "prompt-sub-maxsteps", map[string]string{"text": "use a subagent with one step"}); err != nil {
		t.Fatal(err)
	}
	evs := driveWriteApprovalTurn(t, store, sm, sessionID, func(p PendingApprovalInfo, _ int) {
		t.Fatalf("unexpected approval in maxSteps subagent test: %+v", p)
	})
	completed := subagentEventMaps(t, evs, "subagent/completed")
	if len(completed) != 1 || completed[0]["ok"] != false || completed[0]["code"] != "SUBAGENT_FAILED" || completed[0]["steps"] != float64(1) {
		t.Fatalf("subagent/completed = %+v", completed)
	}
	if summary := fmt.Sprint(completed[0]["summary"]); !strings.Contains(summary, "reached the step limit (1 steps)") {
		t.Fatalf("subagent/completed summary = %q", summary)
	}
	results := writeToolResultTexts(evs)
	if !strings.Contains(results["c1"], "reached the step limit (1 steps)") {
		t.Fatalf("parent tool result = %q", results["c1"])
	}
	sawError := false
	for _, data := range subagentEventMaps(t, evs, "tool/result") {
		if data["callId"] != "c1" {
			continue
		}
		msg, _ := data["message"].(map[string]any)
		if isErr, _ := msg["isError"].(bool); isErr {
			sawError = true
		}
		if errObj, _ := data["error"].(map[string]any); errObj != nil && errObj["code"] != "SUBAGENT_FAILED" {
			t.Fatalf("parent tool error code = %v, want SUBAGENT_FAILED", errObj["code"])
		}
	}
	if !sawError {
		t.Fatalf("parent tool/result not marked isError: %+v", subagentEventMaps(t, evs, "tool/result"))
	}
	sawFinal := false
	for _, data := range subagentEventMaps(t, evs, "assistant/message") {
		if strings.Contains(fmt.Sprint(data), "parent final: recovered after child limit") {
			sawFinal = true
		}
	}
	if !sawFinal {
		t.Fatal("parent did not complete its final reply after child failure")
	}
	if len(childBodies()) != 1 {
		t.Fatalf("child rounds = %d, want 1 (maxSteps=1)", len(childBodies()))
	}
	pb := parentBodies()
	if len(pb) < 2 || !strings.Contains(pb[len(pb)-1], "reached the step limit") {
		t.Fatalf("parent follow-up request did not carry the child failure: %d body(ies)", len(pb))
	}
}

// TestRealBloodKernelSubagentWriteDeniedInPlanPreset pins that a write-mode
// child started in the plan preset is denied by the host capability verifier
// and the denial is audited as a failed subagent tool result.
func TestRealBloodKernelSubagentWriteDeniedInPlanPreset(t *testing.T) {
	llm, _, childBodies := scriptedSubagentServer(t,
		subagentWriteMarker,
		[][][3]string{{{"c1", "subagent", `{"task":"write plan.txt","maxSteps":4,"mode":"write"}`}}},
		[][][3]string{{{"cc1", "write", `{"path":"plan.txt","content":"blocked"}`}}},
		"parent final: denied in plan", "child summary: write denied")
	sessionID := "ses_subagent_plan_denied"
	store, sm, root := liveKernelWriteApprovalSession(t, sessionID, llm, nil)
	if _, err := store.Append(sessionID, []eventstore.EventInput{{
		Type: "policy/set",
		Data: map[string]string{"key": "preset", "value": "plan"},
	}}); err != nil {
		t.Fatal(err)
	}
	if _, _, err := store.AdmitInput(sessionID, "steer", "prompt", "prompt-sub-plan-denied", map[string]string{"text": "use a write subagent while in plan mode"}); err != nil {
		t.Fatal(err)
	}
	evs := driveWriteApprovalTurn(t, store, sm, sessionID, func(p PendingApprovalInfo, _ int) {
		t.Fatalf("plan preset must not prompt for write approval: %+v", p)
	})
	if _, err := os.Stat(filepath.Join(root, "plan.txt")); !os.IsNotExist(err) {
		t.Fatalf("plan preset subagent write created plan.txt (err=%v)", err)
	}
	results := childToolResultByCallID(t, evs)
	writeRes, ok := results["cc1"]
	if !ok || writeRes["ok"] != false || writeRes["failureCode"] != "CAPABILITY_DENIED" || !strings.Contains(fmt.Sprint(writeRes["text"]), "CAPABILITY_DENIED") {
		t.Fatalf("plan preset write result = %+v", writeRes)
	}
	bodies := childBodies()
	if len(bodies) < 2 || !strings.Contains(bodies[len(bodies)-1], "CAPABILITY_DENIED") {
		t.Fatalf("child never saw CAPABILITY_DENIED in %d request(s)", len(bodies))
	}
}
