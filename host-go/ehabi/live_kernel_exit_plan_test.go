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

type liveLLMRecorder struct {
	mu     sync.Mutex
	rounds int
	bodies []string
}

func (r *liveLLMRecorder) snapshot() (int, []string) {
	r.mu.Lock()
	defer r.mu.Unlock()
	return r.rounds, append([]string(nil), r.bodies...)
}

func startExitPlanKernelSession(t *testing.T, sid, preset, root string, scriptFn func(n int) [][3]string) (*eventstore.Store, *SessionManager, *liveLLMRecorder) {
	t.Helper()
	kernelBin := filepath.Join("..", "..", ".probe-out", "ruyi_kernel")
	if _, err := os.Stat(kernelBin); err != nil {
		t.Skipf("ruyi_kernel not built at %s; skipping live exit_plan test", kernelBin)
	}
	isolateSkillEnv(t)
	rec := &liveLLMRecorder{}
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		raw, _ := io.ReadAll(r.Body)
		rec.mu.Lock()
		n := rec.rounds
		rec.rounds++
		rec.bodies = append(rec.bodies, string(raw))
		rec.mu.Unlock()
		w.Header().Set("Content-Type", "text/event-stream")
		flusher, _ := w.(http.Flusher)
		var chunks []string
		if calls := scriptFn(n); len(calls) > 0 {
			chunks = sseToolCallChunks(calls)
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
	t.Cleanup(ts.Close)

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
	if _, err := store.OpenSession(sid, []string{root}, ModeReal); err != nil {
		store.Close()
		t.Fatal(err)
	}
	if preset != "build" {
		if _, err := store.Append(sid, []eventstore.EventInput{{Type: "policy/set", Data: map[string]string{"key": "preset", "value": preset}}}); err != nil {
			store.Close()
			t.Fatal(err)
		}
	}
	sm := NewSessionManager(store, reg, snapshot.New(t.TempDir()), kernelBin, "local/mock-1")
	if err := sm.StartSession(context.Background(), sid, []string{root}, "local/mock-1"); err != nil {
		store.Close()
		t.Fatal(err)
	}
	t.Cleanup(func() {
		sm.StopAll()
		_ = store.Close()
	})
	return store, sm, rec
}

func waitExitPlanLive(t *testing.T, timeout time.Duration, cond func() bool) bool {
	t.Helper()
	deadline := time.Now().Add(timeout)
	for time.Now().Before(deadline) {
		if cond() {
			return true
		}
		time.Sleep(25 * time.Millisecond)
	}
	return cond()
}

func exitPlanEvents(t *testing.T, store *eventstore.Store, sid string) []eventstore.Event {
	t.Helper()
	evs, err := store.ReadAfter(sid, -1)
	if err != nil {
		t.Fatal(err)
	}
	return evs
}

func countExitPlanEvent(evs []eventstore.Event, typ string) int {
	n := 0
	for _, e := range evs {
		if e.Type == typ {
			n++
		}
	}
	return n
}

func exitPlanFoldPreset(evs []eventstore.Event) string {
	preset := "build"
	for _, e := range evs {
		if e.Type != "policy/set" {
			continue
		}
		var d map[string]string
		_ = json.Unmarshal(e.Data, &d)
		if d["key"] == "preset" {
			preset = d["value"]
		}
	}
	return preset
}

func exitPlanScriptJSONArgs(m map[string]any) string {
	raw, _ := json.Marshal(m)
	return string(raw)
}

func TestRealBloodKernelExitPlanApprovedContinuesInSameTurn(t *testing.T) {
	const sid = "ses_exit_approve"
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	writeJSON := exitPlanScriptJSONArgs(map[string]any{"path": filepath.Join(root, "out.txt"), "content": "built by exit_plan"})
	store, sm, rec := startExitPlanKernelSession(t, sid, "plan", root, func(n int) [][3]string {
		switch n {
		case 0:
			return [][3]string{{"c1", "plan", "{\"steps\":[{\"content\":\"inspect code\",\"status\":\"completed\"},{\"content\":\"write output\",\"status\":\"pending\"}]}"}}
		case 1:
			return [][3]string{{"c2", "exit_plan", "{\"summary\":\"write output.txt\"}"}}
		case 2:
			return [][3]string{{"c3", "write", writeJSON}}
		default:
			return nil
		}
	})

	if _, _, err := store.AdmitInput(sid, "steer", "prompt", "ep1", map[string]string{"text": "draft plan then exit"}); err != nil {
		t.Fatal(err)
	}
	approved := false
	completed := waitExitPlanLive(t, 15*time.Second, func() bool {
		for _, p := range sm.GetServer(sid).ListPendingApprovals() {
			if p.ToolName == "exit_plan" && !approved {
				if _, err := sm.GetServer(sid).RespondApproval(p.ApprovalID, "allow", nil); err != nil {
					t.Errorf("RespondApproval: %v", err)
				}
				approved = true
			}
		}
		return countExitPlanEvent(exitPlanEvents(t, store, sid), "turn/end") >= 1
	})
	if !completed || !approved {
		_, bodies := rec.snapshot()
		t.Fatalf("turn did not complete (approved=%v rounds=%d)", approved, len(bodies))
	}

	evs := exitPlanEvents(t, store, sid)
	if n := countExitPlanEvent(evs, "turn/end"); n != 1 {
		t.Fatalf("turn/end count = %d, want 1 (must continue in same turn)", n)
	}
	if n := countExitPlanEvent(evs, "user/message"); n != 1 {
		t.Fatalf("user/message count = %d, want 1 (no forged user prompt)", n)
	}
	if p := exitPlanFoldPreset(evs); p != "build" {
		t.Fatalf("folded preset = %s, want build", p)
	}
	raw, err := os.ReadFile(filepath.Join(root, "out.txt"))
	if err != nil || string(raw) != "built by exit_plan" {
		t.Fatalf("write after exit_plan approval failed: content=%q err=%v", string(raw), err)
	}
	rounds, bodies := rec.snapshot()
	if rounds != 4 {
		t.Fatalf("LLM rounds = %d, want 4", rounds)
	}
	if !strings.Contains(bodies[0], "\"name\":\"exit_plan\"") {
		t.Fatal("initial LLM request missing exit_plan tool schema")
	}
	for _, body := range bodies {
		if strings.Contains(body, "Plan approved. Implement the plan above now") {
			t.Fatal("legacy fake user continuation prompt detected")
		}
	}
}

func TestRealBloodKernelExitPlanRejectedStaysInPlan(t *testing.T) {
	const sid = "ses_exit_reject"
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	store, sm, _ := startExitPlanKernelSession(t, sid, "plan", root, func(n int) [][3]string {
		switch n {
		case 0:
			return [][3]string{{"c1", "exit_plan", "{\"summary\":\"attempt 1\"}"}}
		case 1:
			return [][3]string{{"c2", "plan", "{\"steps\":[{\"content\":\"revise plan\",\"status\":\"in_progress\"}]}"}}
		default:
			return nil
		}
	})
	if _, _, err := store.AdmitInput(sid, "steer", "prompt", "ep-rej", map[string]string{"text": "propose plan"}); err != nil {
		t.Fatal(err)
	}
	denied := false
	completed := waitExitPlanLive(t, 15*time.Second, func() bool {
		for _, p := range sm.GetServer(sid).ListPendingApprovals() {
			if p.ToolName == "exit_plan" && !denied {
				if _, err := sm.GetServer(sid).RespondApproval(p.ApprovalID, "deny", nil); err != nil {
					t.Errorf("deny: %v", err)
				}
				denied = true
			}
		}
		return countExitPlanEvent(exitPlanEvents(t, store, sid), "turn/end") >= 1
	})
	if !completed || !denied {
		t.Fatal("rejection turn did not complete")
	}
	evs := exitPlanEvents(t, store, sid)
	if p := exitPlanFoldPreset(evs); p != "plan" {
		t.Fatalf("folded preset after rejection = %s, want plan", p)
	}
	if n := countExitPlanEvent(evs, "policy/set"); n < 1 {
		t.Fatal("missing initial plan policy/set")
	}
	buildSets := 0
	for _, e := range evs {
		if e.Type == "policy/set" && strings.Contains(string(e.Data), `"value":"build"`) {
			buildSets++
		}
	}
	if buildSets != 0 {
		t.Fatalf("rejected exit_plan wrote policy/set build %d times", buildSets)
	}
	rejectedResult := false
	revisedPlan := false
	for _, e := range evs {
		if e.Type == "tool/result" && strings.Contains(string(e.Data), "PLAN_APPROVAL_REJECTED") {
			rejectedResult = true
		}
		if e.Type == "plan/updated" {
			revisedPlan = true
		}
	}
	if !rejectedResult || !revisedPlan {
		t.Fatalf("expected rejection tool error and revised plan (rejected=%v revised=%v)", rejectedResult, revisedPlan)
	}
}

func TestRealBloodKernelExitPlanOutsidePlanRejectedWithoutPrompt(t *testing.T) {
	const sid = "ses_exit_outside"
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	store, _, _ := startExitPlanKernelSession(t, sid, "build", root, func(n int) [][3]string {
		if n == 0 {
			return [][3]string{{"c1", "exit_plan", "{}"}}
		}
		return nil
	})
	if _, _, err := store.AdmitInput(sid, "steer", "prompt", "ep-out", map[string]string{"text": "call exit_plan in build"}); err != nil {
		t.Fatal(err)
	}
	if ok := waitExitPlanLive(t, 12*time.Second, func() bool {
		return countExitPlanEvent(exitPlanEvents(t, store, sid), "turn/end") >= 1
	}); !ok {
		t.Fatal("outside-plan exit_plan turn did not finish without approval")
	}
	evs := exitPlanEvents(t, store, sid)
	if n := countExitPlanEvent(evs, "approval/asked"); n != 0 {
		t.Fatalf("outside-plan exit_plan emitted approval/asked %d times, want 0", n)
	}
	sawNotPlan := false
	for _, e := range evs {
		if e.Type == "tool/result" && strings.Contains(string(e.Data), "NOT_IN_PLAN_MODE") {
			sawNotPlan = true
		}
	}
	if !sawNotPlan {
		t.Fatal("expected NOT_IN_PLAN_MODE tool result")
	}
}