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

// TestRealBloodKernelGoalTool pins the persisted goal tool and auto-continuation
// end to end: the model sets a goal, stops, the kernel logs a continuation round
// and injects a [goal] policy notice, then the model completes the goal and the
// turn finishes normally.
func TestRealBloodKernelGoalTool(t *testing.T) {
	kernelBin := filepath.Join("..", "..", ".probe-out", "ruyi_kernel")
	if _, err := os.Stat(kernelBin); err != nil {
		t.Skipf("ruyi_kernel not built at %s; skipping live goal test", kernelBin)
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
		switch n {
		case 0:
			args, _ := json.Marshal(map[string]any{"action": "set", "text": "ship the feature", "maxRounds": 5})
			chunks = sseToolCallChunks([][3]string{{"c1", "goal", string(args)}})
		case 1:
			chunks = []string{
				"data: {\"choices\":[{\"delta\":{\"content\":\"working\"}}]}\n\n",
				"data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}],\"usage\":{\"prompt_tokens\":5,\"completion_tokens\":2}}\n\n",
				"data: [DONE]\n\n",
			}
		case 2:
			args, _ := json.Marshal(map[string]any{"action": "complete"})
			chunks = sseToolCallChunks([][3]string{{"c2", "goal", string(args)}})
		default:
			chunks = []string{
				"data: {\"choices\":[{\"delta\":{\"content\":\"goal done\"}}]}\n\n",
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
	if _, err := store.OpenSession("ses_goal_live", []string{root}, ModeReal); err != nil {
		t.Fatal(err)
	}
	sm := NewSessionManager(store, reg, snapshot.New(t.TempDir()), kernelBin, "local/mock-1")
	if err := sm.StartSession(context.Background(), "ses_goal_live", []string{root}, "local/mock-1"); err != nil {
		t.Fatal(err)
	}
	defer sm.StopAll()

	if _, _, err := store.AdmitInput("ses_goal_live", "steer", "prompt", "goal1", map[string]string{"text": "persist a goal and finish it"}); err != nil {
		t.Fatal(err)
	}
	deadline := time.Now().Add(20 * time.Second)
	for time.Now().Before(deadline) {
		evs, _ := store.ReadAfter("ses_goal_live", -1)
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
	evs, _ := store.ReadAfter("ses_goal_live", -1)

	mu.Lock()
	gotRound := round
	gotBodies := append([]string(nil), bodies...)
	mu.Unlock()
	if gotRound != 4 {
		t.Fatalf("LLM rounds = %d, want 4 (set goal, stop/continue, complete, final stop): %d bodies", gotRound, len(gotBodies))
	}
	if !strings.Contains(gotBodies[0], "\"name\":\"goal\"") {
		t.Fatalf("initial request missing goal tool schema: %s", gotBodies[0])
	}
	for _, want := range []string{
		"[goal] Continue working toward the goal: ship the feature.",
		"Call the goal tool with action complete when it is done, or action clear to abandon it.",
	} {
		if !strings.Contains(gotBodies[2], want) {
			t.Fatalf("continuation request missing %q: %s", want, gotBodies[2])
		}
	}

	type goalEvent struct {
		goal     string
		active   bool
		rounds   float64
		maxRound float64
	}
	goals := []goalEvent{}
	callNames := []string{}
	resultTexts := map[string]string{}
	resultErrors := map[string]bool{}
	notices := []string{}
	turnEndReasons := []string{}
	for _, ev := range evs {
		var data map[string]any
		_ = json.Unmarshal(ev.Data, &data)
		switch ev.Type {
		case "goal/updated":
			g, _ := data["goal"].(string)
			a, _ := data["active"].(bool)
			r, _ := data["rounds"].(float64)
			m, _ := data["maxRounds"].(float64)
			if turn, _ := data["turn"].(float64); turn < 1 {
				t.Fatalf("goal/updated turn = %v, want current turn >= 1", data["turn"])
			}
			if _, has := data["surfaceOp"]; has {
				t.Fatalf("goal/updated must be non-surface: %s", string(ev.Data))
			}
			goals = append(goals, goalEvent{goal: g, active: a, rounds: r, maxRound: m})
		case "tool/call":
			if name, ok := data["name"].(string); ok {
				callNames = append(callNames, name)
			}
		case "tool/result":
			cid, _ := data["callId"].(string)
			msg, _ := data["message"].(map[string]any)
			if isErr, _ := msg["isError"].(bool); isErr {
				resultErrors[cid] = true
			}
			if cts, ok := msg["content"].([]any); ok {
				for _, ct := range cts {
					if m, ok := ct.(map[string]any); ok && m["type"] == "text" {
						resultTexts[cid] += fmt.Sprint(m["text"])
					}
				}
			}
		case "user/message":
			src, _ := data["source"].(map[string]any)
			if src == nil || src["kind"] != "policy-notice" {
				continue
			}
			content, _ := data["content"].([]any)
			for _, item := range content {
				if m, ok := item.(map[string]any); ok && m["type"] == "text" {
					if text, _ := m["text"].(string); strings.Contains(text, "[goal]") {
						notices = append(notices, text)
					}
				}
			}
		case "turn/end":
			if reason, ok := data["reason"].(string); ok {
				turnEndReasons = append(turnEndReasons, reason)
			}
		}
	}
	if len(callNames) != 2 || callNames[0] != "goal" || callNames[1] != "goal" {
		t.Fatalf("tool/call names = %v, want [goal goal]", callNames)
	}
	if len(goals) != 3 {
		t.Fatalf("goal/updated events = %+v, want 3 (set, continuation, complete)", goals)
	}
	wantGoals := []goalEvent{
		{goal: "ship the feature", active: true, rounds: 0, maxRound: 5},
		{goal: "ship the feature", active: true, rounds: 1, maxRound: 5},
		{goal: "ship the feature", active: false, rounds: 1, maxRound: 5},
	}
	for i, want := range wantGoals {
		if goals[i] != want {
			t.Fatalf("goal/updated[%d] = %+v, want %+v", i, goals[i], want)
		}
	}
	if len(notices) != 1 || notices[0] != "[goal] Continue working toward the goal: ship the feature. Call the goal tool with action complete when it is done, or action clear to abandon it." {
		t.Fatalf("goal notices = %q, want one continuation notice", notices)
	}
	if resultErrors["c1"] || resultErrors["c2"] {
		t.Fatalf("goal tool results had errors: %v (c1=%q c2=%q)", resultErrors, resultTexts["c1"], resultTexts["c2"])
	}
	if resultTexts["c1"] != "Goal set (max 5 rounds): ship the feature" {
		t.Fatalf("set result = %q", resultTexts["c1"])
	}
	if resultTexts["c2"] != "Goal completed." {
		t.Fatalf("complete result = %q", resultTexts["c2"])
	}
	if len(turnEndReasons) != 1 || turnEndReasons[0] != "completed" {
		t.Fatalf("turn/end reasons = %v, want [completed]", turnEndReasons)
	}
}

// TestRealBloodKernelGoalStopMidTurn verifies that a host-side goal clear event
// is observed before the kernel decides to auto-continue, so cancelling a goal
// stops the current turn instead of waiting for maxRounds to run out.
func TestRealBloodKernelGoalStopMidTurn(t *testing.T) {
	kernelBin := filepath.Join("..", "..", ".probe-out", "ruyi_kernel")
	if _, err := os.Stat(kernelBin); err != nil {
		t.Skipf("ruyi_kernel not built at %s; skipping live goal test", kernelBin)
	}
	isolateSkillEnv(t)
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)

	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	const sid = "ses_goal_stop_live"
	if _, err := store.OpenSession(sid, []string{root}, ModeReal); err != nil {
		t.Fatal(err)
	}

	var mu sync.Mutex
	round := 0
	var clearErr error
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, _ = io.ReadAll(r.Body)
		mu.Lock()
		n := round
		round++
		mu.Unlock()
		if n == 1 {
			_, err := store.Append(sid, []eventstore.EventInput{{
				Type: "goal/updated",
				Data: map[string]any{
					"goal":      "",
					"active":    false,
					"rounds":    0,
					"maxRounds": 5,
					"turn":      1,
				},
			}})
			mu.Lock()
			clearErr = err
			mu.Unlock()
		}
		w.Header().Set("Content-Type", "text/event-stream")
		flusher, _ := w.(http.Flusher)
		var chunks []string
		if n == 0 {
			args, _ := json.Marshal(map[string]any{"action": "set", "text": "ship the feature", "maxRounds": 5})
			chunks = sseToolCallChunks([][3]string{{"c1", "goal", string(args)}})
		} else {
			chunks = []string{
				"data: {\"choices\":[{\"delta\":{\"content\":\"working\"}}]}\n\n",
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
	reg := provider.NewRegistry(provider.RegistryOptions{
		AuthFilePath: "/nonexistent/auth.json",
		ConfigPaths:  []string{cfgPath},
		DefaultModel: "local/mock-1",
	})
	sm := NewSessionManager(store, reg, snapshot.New(t.TempDir()), kernelBin, "local/mock-1")
	if err := sm.StartSession(context.Background(), sid, []string{root}, "local/mock-1"); err != nil {
		t.Fatal(err)
	}
	defer sm.StopAll()
	if _, _, err := store.AdmitInput(sid, "steer", "prompt", "goal-stop", map[string]string{"text": "set a goal and keep working"}); err != nil {
		t.Fatal(err)
	}

	deadline := time.Now().Add(20 * time.Second)
	ended := false
	for time.Now().Before(deadline) {
		evs, _ := store.ReadAfter(sid, -1)
		for _, ev := range evs {
			if ev.Type == "turn/end" {
				ended = true
				break
			}
		}
		if ended {
			break
		}
		time.Sleep(25 * time.Millisecond)
	}
	if !ended {
		t.Fatal("goal-cancel turn did not end")
	}
	mu.Lock()
	gotRound := round
	gotClearErr := clearErr
	mu.Unlock()
	if gotClearErr != nil {
		t.Fatalf("append clear event failed: %v", gotClearErr)
	}
	if gotRound != 2 {
		evs, _ := store.ReadAfter(sid, -1)
		var compact []string
		for _, ev := range evs {
			if ev.Type == "goal/updated" || ev.Type == "turn/start" || ev.Type == "turn/end" {
				compact = append(compact, fmt.Sprintf("%d:%s:%s", ev.Seq, ev.Type, string(ev.Data)))
			}
		}
		t.Fatalf("LLM rounds = %d, want 2 (set goal then stop without continuation); events=%v", gotRound, compact)
	}
	evs, _ := store.ReadAfter(sid, -1)
	for _, ev := range evs {
		if strings.Contains(string(ev.Data), "[goal] Continue working") {
			t.Fatalf("cleared goal still received continuation notice: %s", string(ev.Data))
		}
	}
	goal := FoldGoal(store, sid)
	if goal.Active || goal.Text != "" {
		t.Fatalf("goal after mid-turn clear = %+v", goal)
	}
}

// TestRealBloodKernelGoalPauseThenResume verifies the paused flag end to end:
// a paused active goal does not auto-continue when the model stops, and after
// resume the next stop continues the goal until the model completes it.
func TestRealBloodKernelGoalPauseThenResume(t *testing.T) {
	kernelBin := filepath.Join("..", "..", ".probe-out", "ruyi_kernel")
	if _, err := os.Stat(kernelBin); err != nil {
		t.Skipf("ruyi_kernel not built at %s; skipping live goal pause test", kernelBin)
	}
	isolateSkillEnv(t)
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)

	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	const sid = "ses_goal_pause_live"
	if _, err := store.OpenSession(sid, []string{root}, ModeReal); err != nil {
		t.Fatal(err)
	}

	var mu sync.Mutex
	round := 0
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, _ = io.ReadAll(r.Body)
		mu.Lock()
		n := round
		round++
		mu.Unlock()
		if n == 1 {
			// Pause the goal while the first turn is still running.
			_, _ = store.Append(sid, []eventstore.EventInput{{
				Type: "goal/updated",
				Data: map[string]any{
					"goal": "ship the feature", "active": true, "paused": true,
					"rounds": 0, "maxRounds": 5, "turn": 1,
				},
			}})
		}
		w.Header().Set("Content-Type", "text/event-stream")
		flusher, _ := w.(http.Flusher)
		var chunks []string
		switch n {
		case 0:
			args, _ := json.Marshal(map[string]any{"action": "set", "text": "ship the feature", "maxRounds": 5})
			chunks = sseToolCallChunks([][3]string{{"c1", "goal", string(args)}})
		case 3:
			args, _ := json.Marshal(map[string]any{"action": "complete"})
			chunks = sseToolCallChunks([][3]string{{"c2", "goal", string(args)}})
		default:
			chunks = []string{
				"data: {\"choices\":[{\"delta\":{\"content\":\"working\"}}]}\n\n",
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
	reg := provider.NewRegistry(provider.RegistryOptions{
		AuthFilePath: "/nonexistent/auth.json",
		ConfigPaths:  []string{cfgPath},
		DefaultModel: "local/mock-1",
	})
	sm := NewSessionManager(store, reg, snapshot.New(t.TempDir()), kernelBin, "local/mock-1")
	if err := sm.StartSession(context.Background(), sid, []string{root}, "local/mock-1"); err != nil {
		t.Fatal(err)
	}
	defer sm.StopAll()
	if _, _, err := store.AdmitInput(sid, "steer", "prompt", "goal-pause-1", map[string]string{"text": "set a goal and keep working"}); err != nil {
		t.Fatal(err)
	}

	waitTurns := func(want int) {
		t.Helper()
		deadline := time.Now().Add(20 * time.Second)
		for time.Now().Before(deadline) {
			evs, _ := store.ReadAfter(sid, -1)
			ended := 0
			for _, ev := range evs {
				if ev.Type == "turn/end" {
					ended++
				}
			}
			if ended >= want {
				return
			}
			time.Sleep(25 * time.Millisecond)
		}
		t.Fatalf("timed out waiting for %d turn/end events", want)
	}
	waitTurns(1)
	mu.Lock()
	pausedRounds := round
	mu.Unlock()
	if pausedRounds != 2 {
		t.Fatalf("LLM rounds after paused turn = %d, want 2 (set goal + stop, no continuation)", pausedRounds)
	}
	goal := FoldGoal(store, sid)
	if !goal.Active || !goal.Paused || goal.Rounds != 0 {
		t.Fatalf("goal after paused turn = %+v, want active+paused at round 0", goal)
	}

	// Resume the goal, then a new prompt should reach the normal continuation path.
	if _, err := store.Append(sid, []eventstore.EventInput{{
		Type: "goal/updated",
		Data: map[string]any{
			"goal": "ship the feature", "active": true, "paused": false,
			"rounds": 0, "maxRounds": 5, "turn": 1,
		},
	}}); err != nil {
		t.Fatal(err)
	}
	if _, _, err := store.AdmitInput(sid, "steer", "prompt", "goal-pause-2", map[string]string{"text": "continue the goal"}); err != nil {
		t.Fatal(err)
	}
	waitTurns(2)
	mu.Lock()
	totalRounds := round
	mu.Unlock()
	if totalRounds != 5 {
		t.Fatalf("total LLM rounds = %d, want 5 (first turn 2 + resumed turn 3 with one continuation)", totalRounds)
	}
	goal = FoldGoal(store, sid)
	if goal.Active || goal.Paused || goal.Rounds != 1 {
		t.Fatalf("goal after completion = %+v, want inactive, not paused, rounds 1", goal)
	}
	evs, _ := store.ReadAfter(sid, -1)
	notices := 0
	for _, ev := range evs {
		if strings.Contains(string(ev.Data), "[goal] Continue working") {
			notices++
		}
	}
	if notices != 1 {
		t.Fatalf("goal continuation notices = %d, want 1 (only after resume)", notices)
	}
}
