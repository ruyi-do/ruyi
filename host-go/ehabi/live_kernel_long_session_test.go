package ehabi

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"

	"ruyi.local/host/eventstore"
	"ruyi.local/host/provider"
	"ruyi.local/host/snapshot"
)

type longSessionHarness struct {
	t       *testing.T
	store   *eventstore.Store
	sm      *SessionManager
	root    string
	sid     string
	mu      sync.Mutex
	bodies  []string
	rootDir string
}

func (h *longSessionHarness) capturedBodies() []string {
	h.mu.Lock()
	defer h.mu.Unlock()
	out := make([]string, len(h.bodies))
	copy(out, h.bodies)
	return out
}

func (h *longSessionHarness) waitForTurnEnd(timeout time.Duration) []eventstore.Event {
	h.t.Helper()
	deadline := time.Now().Add(timeout)
	for {
		evs, _ := h.store.ReadAfter(h.sid, -1)
		for _, ev := range evs {
			if ev.Type == "turn/end" {
				return evs
			}
		}
		if time.Now().After(deadline) {
			var tail []string
			for i := len(evs) - 15; i < len(evs); i++ {
				if i >= 0 {
					tail = append(tail, fmt.Sprintf("%d:%s", evs[i].Seq, evs[i].Type))
				}
			}
			h.t.Fatalf("timed out waiting for turn/end; events=%d tail=%v", len(evs), tail)
		}
		time.Sleep(20 * time.Millisecond)
	}
}

func startLongSessionHarness(
	t *testing.T,
	sid, kernelBin string,
	turnTokenBudget uint64,
	approvalNever bool,
	respond func(h *longSessionHarness, round int, w http.ResponseWriter, flusher http.Flusher),
) *longSessionHarness {
	t.Helper()
	isolateSkillEnv(t)
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	if err := os.WriteFile(filepath.Join(root, "a.txt"), []byte("alpha\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	h := &longSessionHarness{t: t, root: root, sid: sid, rootDir: ws}
	var mu sync.Mutex
	round := 0
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		raw, _ := io.ReadAll(r.Body)
		h.mu.Lock()
		h.bodies = append(h.bodies, string(raw))
		h.mu.Unlock()
		w.Header().Set("Content-Type", "text/event-stream")
		flusher, _ := w.(http.Flusher)
		mu.Lock()
		n := round
		round++
		mu.Unlock()
		respond(h, n, w, flusher)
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
	reg := provider.NewRegistry(provider.RegistryOptions{
		AuthFilePath: "/nonexistent/auth.json",
		ConfigPaths:  []string{cfgPath},
		DefaultModel: "local/mock-1",
	})
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { store.Close() })
	if _, err := store.OpenSession(sid, []string{root}, ModeReal); err != nil {
		t.Fatal(err)
	}
	if approvalNever {
		if _, err := store.Append(sid, []eventstore.EventInput{{
			Type: "policy/set",
			Data: map[string]any{"key": "approval", "value": "never"},
		}}); err != nil {
			t.Fatal(err)
		}
	}
	h.store = store
	sm := NewSessionManager(store, reg, snapshot.New(t.TempDir()), kernelBin, "local/mock-1")
	sm.TurnTokenBudget = turnTokenBudget
	h.sm = sm
	if err := sm.StartSession(context.Background(), sid, []string{root}, "local/mock-1"); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(sm.StopAll)
	return h
}

func decodeEventData(t *testing.T, ev eventstore.Event) map[string]any {
	t.Helper()
	var data map[string]any
	if err := json.Unmarshal(ev.Data, &data); err != nil {
		t.Fatalf("decode %s event: %v", ev.Type, err)
	}
	return data
}

// TestRealBloodKernelLongTurnContinuesPastSoftStepCheckpoint pins the
// long-session behavior: a productive turn is not terminated at the 24-step
// checkpoint and has no per-turn step hard cap. It keeps running past the old
// 64-step limit until the model finishes (70 tool rounds + final text), with
// no budget end.
func TestRealBloodKernelLongTurnContinuesPastSoftStepCheckpoint(t *testing.T) {
	kernelBin := filepath.Join("..", "..", ".probe-out", "ruyi_kernel")
	if _, err := os.Stat(kernelBin); err != nil {
		t.Skipf("ruyi_kernel not built at %s; skipping live long-session test", kernelBin)
	}
	const sid = "ses_long_session_live"
	const toolRounds = 70
	h := startLongSessionHarness(t, sid, kernelBin, 0, false, func(h *longSessionHarness, n int, w http.ResponseWriter, flusher http.Flusher) {
		if n < toolRounds {
			name := fmt.Sprintf("step%d.txt", n)
			if err := os.WriteFile(filepath.Join(h.root, name), []byte(fmt.Sprintf("content %d\n", n)), 0o644); err != nil {
				h.t.Errorf("write %s: %v", name, err)
				return
			}
			args := fmt.Sprintf(`{"path":%q}`, name)
			writeSSEChunks(w, flusher, sseToolCallChunks([][3]string{{fmt.Sprintf("c%d", n), "read", args}}))
			return
		}
		writeSSEChunks(w, flusher, finalStopChunks())
	})
	if _, _, err := h.store.AdmitInput(sid, "steer", "prompt", "long1", map[string]string{"text": "finish the long task"}); err != nil {
		t.Fatal(err)
	}
	evs := h.waitForTurnEnd(60 * time.Second)

	var turnEndReason string
	var stepStarts, checkpoints, budgetTrips, turnEnds int
	for _, ev := range evs {
		data := decodeEventData(t, ev)
		switch ev.Type {
		case "step/start":
			stepStarts++
		case "turn/end":
			turnEnds++
			turnEndReason, _ = data["reason"].(string)
		case "loop/tripped":
			budgetTrips++
		case "user/message":
			src, _ := data["source"].(map[string]any)
			if src != nil && src["kind"] == "policy-notice" &&
				strings.Contains(string(ev.Data), "Step checkpoint reached") {
				checkpoints++
			}
		}
	}
	if turnEnds != 1 {
		t.Fatalf("turn/end count = %d, want 1", turnEnds)
	}
	if turnEndReason != "completed" {
		t.Fatalf("turn/end reason = %q, want completed; events=%d", turnEndReason, len(evs))
	}
	if budgetTrips != 0 {
		t.Fatalf("loop/tripped count = %d, want 0", budgetTrips)
	}
	if stepStarts < toolRounds+1 {
		t.Fatalf("step/start count = %d, want >= %d", stepStarts, toolRounds+1)
	}
	if checkpoints < 2 {
		t.Fatalf("expected checkpoint policy-notices at 24 and 48 steps, got %d", checkpoints)
	}
}

func largeUsageToolCallChunks(promptTokens, completionTokens int) []string {
	return []string{
		`data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"c1","function":{"name":"read","arguments":"{\"path\":\"a.txt\"}"}}]}}]}` + "\n\n",
		fmt.Sprintf(
			"data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"tool_calls\"}],\"usage\":{\"prompt_tokens\":%d,\"completion_tokens\":%d,\"prompt_cache_hit_tokens\":0}}\n\n",
			promptTokens, completionTokens,
		),
		"data: [DONE]\n\n",
	}
}

// TestRealBloodKernelTokenBudgetIsOptIn pins the §12.4 default: token budget
// enforcement is off unless configured. A huge-usage step completes normally
// by default; configuring turnTokenBudget makes the same step trip L3.
func TestRealBloodKernelTokenBudgetIsOptIn(t *testing.T) {
	kernelBin := filepath.Join("..", "..", ".probe-out", "ruyi_kernel")
	if _, err := os.Stat(kernelBin); err != nil {
		t.Skipf("ruyi_kernel not built at %s; skipping live token-budget test", kernelBin)
	}

	t.Run("disabled_by_default", func(t *testing.T) {
		const sid = "ses_token_budget_off_live"
		h := startLongSessionHarness(t, sid, kernelBin, 0, false, func(h *longSessionHarness, n int, w http.ResponseWriter, flusher http.Flusher) {
			if n == 0 {
				writeSSEChunks(w, flusher, largeUsageToolCallChunks(900000, 40000))
				return
			}
			writeSSEChunks(w, flusher, finalStopChunks())
		})
		if _, _, err := h.store.AdmitInput(sid, "steer", "prompt", "budget-off", map[string]string{"text": "long task"}); err != nil {
			t.Fatal(err)
		}
		evs := h.waitForTurnEnd(20 * time.Second)
		var reason string
		var trips int
		for _, ev := range evs {
			data := decodeEventData(t, ev)
			if ev.Type == "turn/end" {
				reason, _ = data["reason"].(string)
			}
			if ev.Type == "loop/tripped" {
				trips++
			}
		}
		if reason != "completed" {
			t.Fatalf("turn/end reason = %q, want completed (token budget must be opt-in)", reason)
		}
		if trips != 0 {
			t.Fatalf("loop/tripped count = %d, want 0", trips)
		}
	})

	t.Run("enabled_when_configured", func(t *testing.T) {
		const sid = "ses_token_budget_on_live"
		h := startLongSessionHarness(t, sid, kernelBin, 1000, false, func(h *longSessionHarness, n int, w http.ResponseWriter, flusher http.Flusher) {
			writeSSEChunks(w, flusher, largeUsageToolCallChunks(900000, 40000))
		})
		if _, _, err := h.store.AdmitInput(sid, "steer", "prompt", "budget-on", map[string]string{"text": "long task"}); err != nil {
			t.Fatal(err)
		}
		evs := h.waitForTurnEnd(20 * time.Second)
		var reason, trippedRule string
		for _, ev := range evs {
			data := decodeEventData(t, ev)
			switch ev.Type {
			case "turn/end":
				reason, _ = data["reason"].(string)
			case "loop/tripped":
				trippedRule, _ = data["rule"].(string)
			}
		}
		if reason != "budget" {
			t.Fatalf("turn/end reason = %q, want budget when configured", reason)
		}
		if trippedRule != "token_budget" {
			t.Fatalf("loop/tripped rule = %q, want token_budget", trippedRule)
		}
	})
}

// TestRealBloodKernelApprovalNeverAddsPolicyNotice pins the approval=never
// guard: the model sees a policy notice before its first request so it stops
// burning steps retrying shell commands that will be denied.
func TestRealBloodKernelApprovalNeverAddsPolicyNotice(t *testing.T) {
	kernelBin := filepath.Join("..", "..", ".probe-out", "ruyi_kernel")
	if _, err := os.Stat(kernelBin); err != nil {
		t.Skipf("ruyi_kernel not built at %s; skipping approval-never test", kernelBin)
	}
	const sid = "ses_approval_never_notice_live"
	h := startLongSessionHarness(t, sid, kernelBin, 0, true, func(h *longSessionHarness, n int, w http.ResponseWriter, flusher http.Flusher) {
		if n == 0 {
			writeSSEChunks(w, flusher, sseToolCallChunks([][3]string{{"c1", "shell", `{"command":"git status"}`}}))
			return
		}
		writeSSEChunks(w, flusher, finalStopChunks())
	})
	if _, _, err := h.store.AdmitInput(sid, "steer", "prompt", "never1", map[string]string{"text": "run tests"}); err != nil {
		t.Fatal(err)
	}
	evs := h.waitForTurnEnd(20 * time.Second)

	bodies := h.capturedBodies()
	if len(bodies) == 0 || !strings.Contains(bodies[0], "Approval policy is never") {
		t.Fatalf("first LLM request missing approval=never policy notice")
	}
	var toolResult string
	for _, ev := range evs {
		if ev.Type == "tool/result" {
			toolResult += string(ev.Data)
		}
	}
	if !strings.Contains(toolResult, "PERMISSION_DENIED") || !strings.Contains(toolResult, "This action was not executed") {
		t.Fatalf("denied shell result missing explicit no-retry explanation: %s", toolResult)
	}

	// A second turn under the same policy must not accumulate duplicate notices.
	if _, _, err := h.store.AdmitInput(sid, "steer", "prompt", "never2", map[string]string{"text": "again"}); err != nil {
		t.Fatal(err)
	}
	deadline := time.Now().Add(20 * time.Second)
	for {
		all, _ := h.store.ReadAfter(sid, -1)
		ends := 0
		notices := 0
		for _, ev := range all {
			if ev.Type == "turn/end" {
				ends++
			}
			if ev.Type == "user/message" && strings.Contains(string(ev.Data), "[policy] Approval policy is never") {
				notices++
			}
		}
		if ends >= 2 {
			if notices != 1 {
				t.Fatalf("approval=never policy notices = %d across 2 turns, want 1", notices)
			}
			break
		}
		if time.Now().After(deadline) {
			t.Fatalf("timed out waiting for second turn/end")
		}
		time.Sleep(20 * time.Millisecond)
	}
}

// TestRealBloodKernelLongHistoryToolTurnsPreserveHistory seeds a long model
// history (300 assistant messages) and runs a multi-step tool turn. Every LLM
// request must still carry the earlier seeded history; the kernel's in-place
// history builder must not drop or truncate prior nodes across steps.
func TestRealBloodKernelLongHistoryToolTurnsPreserveHistory(t *testing.T) {
	kernelBin := filepath.Join("..", "..", ".probe-out", "ruyi_kernel")
	if _, err := os.Stat(kernelBin); err != nil {
		t.Skipf("ruyi_kernel not built at %s; skipping live long-history test", kernelBin)
	}
	const sid = "ses_long_history_live"
	const seedCount = 300
	const toolRounds = 8
	h := startLongSessionHarness(t, sid, kernelBin, 0, false, func(h *longSessionHarness, n int, w http.ResponseWriter, flusher http.Flusher) {
		if n < toolRounds {
			name := fmt.Sprintf("lh%d.txt", n)
			if err := os.WriteFile(filepath.Join(h.root, name), []byte(fmt.Sprintf("long-history round %d\n", n)), 0o644); err != nil {
				h.t.Errorf("write %s: %v", name, err)
				return
			}
			args := fmt.Sprintf(`{"path":%q}`, name)
			writeSSEChunks(w, flusher, sseToolCallChunks([][3]string{{fmt.Sprintf("lh%d", n), "read", args}}))
			return
		}
		writeSSEChunks(w, flusher, finalStopChunks())
	})

	seed := make([]eventstore.EventInput, 0, seedCount)
	pad := strings.Repeat("x", 400)
	for i := 0; i < seedCount; i++ {
		seed = append(seed, eventstore.EventInput{
			Type: "assistant/message",
			Data: map[string]any{
				"message": map[string]any{
					"id":   fmt.Sprintf("msg_seed_%d", i),
					"role": "assistant",
					"content": []map[string]any{{
						"type": "text",
						"text": fmt.Sprintf("seed-history-marker-%d %s", i, pad),
					}},
				},
			},
			Time: int64(1000 + i),
		})
	}
	if _, err := h.store.Append(sid, seed); err != nil {
		t.Fatal(err)
	}
	if _, _, err := h.store.AdmitInput(sid, "steer", "prompt", "longhist1", map[string]string{"text": "inspect a.txt"}); err != nil {
		t.Fatal(err)
	}
	evs := h.waitForTurnEnd(30 * time.Second)

	var turnEndReason string
	for _, ev := range evs {
		if ev.Type == "turn/end" {
			data := decodeEventData(t, ev)
			turnEndReason, _ = data["reason"].(string)
		}
	}
	if turnEndReason != "completed" {
		t.Fatalf("turn/end reason = %q, want completed; events=%d", turnEndReason, len(evs))
	}
	bodies := h.capturedBodies()
	if len(bodies) < toolRounds+1 {
		t.Fatalf("captured %d LLM calls, want >= %d", len(bodies), toolRounds+1)
	}
	for i, body := range bodies {
		if !strings.Contains(body, "seed-history-marker-0 ") ||
			!strings.Contains(body, fmt.Sprintf("seed-history-marker-%d ", seedCount-1)) {
			t.Fatalf("LLM call %d dropped seeded long history (len=%d)", i, len(body))
		}
	}
}

// TestLongSessionEndToEndBaseline is an opt-in baseline for a 10,000-event
// session: resume/fold the log, run a mock-model turn (which also exercises
// compaction on the oversized history), and report wall time. Run with:
//
//	RUYI_BENCH_LONG_SESSION=1 go test ./ehabi -run TestLongSessionEndToEndBaseline -v -count=1
func TestLongSessionEndToEndBaseline(t *testing.T) {
	if os.Getenv("RUYI_BENCH_LONG_SESSION") != "1" {
		t.Skip("set RUYI_BENCH_LONG_SESSION=1 to run the long-session baseline")
	}
	kernelBin := filepath.Join("..", "..", ".probe-out", "ruyi_kernel")
	if _, err := os.Stat(kernelBin); err != nil {
		t.Skipf("ruyi_kernel not built at %s; skipping long-session baseline", kernelBin)
	}
	const sid = "ses_long_session_baseline"
	const seedCount = 10000
	h := startLongSessionHarness(t, sid, kernelBin, 0, true, func(h *longSessionHarness, n int, w http.ResponseWriter, flusher http.Flusher) {
		writeSSEChunks(w, flusher, finalStopChunks())
	})
	initDeadline := time.Now().Add(3 * time.Second)
	kernelPID := 0
	for time.Now().Before(initDeadline) {
		srv := h.sm.GetServer(sid)
		if srv != nil {
			srv.mu.Lock()
			initialized := srv.initialized
			pid := srv.kernelPID
			srv.mu.Unlock()
			if initialized && pid != 0 {
				kernelPID = pid
				break
			}
		}
		time.Sleep(10 * time.Millisecond)
	}
	if kernelPID == 0 {
		t.Fatal("kernel did not initialize for long-session baseline")
	}
	rssBeforeKB := processRSSKB(kernelPID)
	base := time.Now().UnixMilli()
	seed := make([]eventstore.EventInput, 0, seedCount)
	for i := 0; i < seedCount; i++ {
		seed = append(seed, eventstore.EventInput{
			Type: "assistant/message",
			Time: base + int64(i),
			Data: map[string]any{
				"message": map[string]any{
					"id":   fmt.Sprintf("msg_seed_%d", i),
					"role": "assistant",
					"content": []map[string]any{{
						"type": "text",
						"text": fmt.Sprintf("seeded message %d", i),
					}},
				},
			},
		})
	}
	if _, err := h.store.Append(sid, seed); err != nil {
		t.Fatal(err)
	}
	start := time.Now()
	if _, _, err := h.store.AdmitInput(sid, "steer", "prompt", "baseline1", map[string]string{"text": "summarize the session"}); err != nil {
		t.Fatal(err)
	}
	evs := h.waitForTurnEnd(60 * time.Second)
	elapsed := time.Since(start)
	if len(evs) < seedCount {
		t.Fatalf("events=%d, want >= %d", len(evs), seedCount)
	}
	rssAfterKB := processRSSKB(kernelPID)
	t.Logf("10k-event long session turn: %v (events=%d, llm-calls=%d, kernelPid=%d, kernelRSSBeforeKB=%d, kernelRSSAfterKB=%d)",
		elapsed, len(evs), len(h.capturedBodies()), kernelPID, rssBeforeKB, rssAfterKB)
}

func processRSSKB(pid int) int64 {
	if pid <= 0 {
		return 0
	}
	out, err := exec.Command("ps", "-o", "rss=", "-p", strconv.Itoa(pid)).Output()
	if err != nil {
		return 0
	}
	kb, _ := strconv.ParseInt(strings.TrimSpace(string(out)), 10, 64)
	return kb
}
