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

// TestRealBloodKernelGoalPersistsAcrossHostRestart exercises a real kernel
// process boundary: a goal is persisted to a file-backed SQLite store, its
// kernel is stopped, the store is reopened, and a fresh kernel resumes the
// paused goal from the event log, continues it, and completes it.
func TestRealBloodKernelGoalPersistsAcrossHostRestart(t *testing.T) {
	kernelBin := filepath.Join("..", "..", ".probe-out", "ruyi_kernel")
	if _, err := os.Stat(kernelBin); err != nil {
		t.Skipf("ruyi_kernel not built at %s; skipping live goal restart test", kernelBin)
	}
	isolateSkillEnv(t)
	ws := t.TempDir()
	root, err := filepath.EvalSymlinks(ws)
	if err != nil {
		t.Fatal(err)
	}
	dbPath := filepath.Join(t.TempDir(), "sessions.db")
	const sid = "ses_goal_restart_live"

	store, err := eventstore.Open(dbPath)
	if err != nil {
		t.Fatal(err)
	}
	storeClosed := false
	defer func() {
		if !storeClosed {
			_ = store.Close()
		}
	}()
	if _, err := store.OpenSession(sid, []string{root}, ModeReal); err != nil {
		t.Fatal(err)
	}

	var mu sync.Mutex
	round := 0
	bodies := []string{}
	llm := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		raw, _ := io.ReadAll(r.Body)
		mu.Lock()
		n := round
		round++
		bodies = append(bodies, string(raw))
		mu.Unlock()

		var chunks []string
		switch n {
		case 0:
			args, _ := json.Marshal(map[string]any{"action": "set", "text": "ship the feature", "maxRounds": 2})
			chunks = sseToolCallChunks([][3]string{{"c1", "goal", string(args)}})
		case 1:
			chunks = subagentApprovalTextChunks("first round done")
		case 2:
			state := FoldGoal(store, sid)
			if !state.Active || state.Paused || state.Rounds != 1 || state.MaxRounds != 2 {
				t.Errorf("state before pause event = %+v, want active round 1/2", state)
			}
			if _, err := store.Append(sid, []eventstore.EventInput{{
				Type: "goal/updated",
				Data: map[string]any{
					"goal":      state.Text,
					"active":    true,
					"paused":    true,
					"rounds":    state.Rounds,
					"maxRounds": state.MaxRounds,
					"turn":      state.Turn,
				},
			}}); err != nil {
				t.Errorf("append paused goal: %v", err)
			}
			chunks = subagentApprovalTextChunks("paused after first round")
		case 3:
			chunks = subagentApprovalTextChunks("continuing after restart")
		case 4:
			args, _ := json.Marshal(map[string]any{"action": "complete"})
			chunks = sseToolCallChunks([][3]string{{"c2", "goal", string(args)}})
		default:
			chunks = subagentApprovalTextChunks("goal done after restart")
		}
		w.Header().Set("Content-Type", "text/event-stream")
		flusher, _ := w.(http.Flusher)
		for _, chunk := range chunks {
			fmt.Fprint(w, chunk)
			flusher.Flush()
		}
	}))
	defer llm.Close()

	cfgPath := filepath.Join(t.TempDir(), "ruyi.json")
	cfgJSON, _ := json.Marshal(map[string]any{
		"providers": map[string]any{
			"local": map[string]any{
				"name":         "Local Mock",
				"baseUrl":      llm.URL,
				"authOptional": true,
				"models":       map[string]any{"mock-1": map[string]any{"name": "Mock 1"}},
			},
		},
	})
	if err := os.WriteFile(cfgPath, cfgJSON, 0o600); err != nil {
		t.Fatal(err)
	}
	newRegistry := func() *provider.Registry {
		return provider.NewRegistry(provider.RegistryOptions{
			AuthFilePath: filepath.Join(t.TempDir(), "auth.json"),
			ConfigPaths:  []string{cfgPath},
			DefaultModel: "local/mock-1",
		})
	}

	sm1 := NewSessionManager(store, newRegistry(), snapshot.New(t.TempDir()), kernelBin, "local/mock-1")
	sm1Stopped := false
	defer func() {
		if !sm1Stopped {
			sm1.StopAll()
		}
	}()
	if err := sm1.StartSession(context.Background(), sid, []string{root}, "local/mock-1"); err != nil {
		t.Fatal(err)
	}
	if _, _, err := store.AdmitInput(sid, "steer", "prompt", "goal-restart-1", map[string]string{"text": "start a goal"}); err != nil {
		t.Fatal(err)
	}
	waitFor := func(want func(GoalState, []eventstore.Event) bool, label string) []eventstore.Event {
		t.Helper()
		deadline := time.Now().Add(20 * time.Second)
		for time.Now().Before(deadline) {
			evs, readErr := store.ReadAfter(sid, -1)
			if readErr == nil && want(FoldGoal(store, sid), evs) {
				return evs
			}
			time.Sleep(20 * time.Millisecond)
		}
		evs, _ := store.ReadAfter(sid, -1)
		t.Fatalf("timeout waiting for %s; goal=%+v events=%d", label, FoldGoal(store, sid), len(evs))
		return nil
	}
	countTurnEnds := func(evs []eventstore.Event, reason string) int {
		t.Helper()
		count := 0
		for _, ev := range evs {
			if ev.Type != "turn/end" {
				continue
			}
			var data map[string]any
			_ = json.Unmarshal(ev.Data, &data)
			if data["reason"] == reason {
				count++
			}
		}
		return count
	}

	waitFor(func(state GoalState, evs []eventstore.Event) bool {
		return countTurnEnds(evs, "completed") >= 1 && state.Active && state.Paused
	}, "phase-one paused turn end")
	phaseOne := FoldGoal(store, sid)
	if !phaseOne.Active || !phaseOne.Paused || phaseOne.Text != "ship the feature" || phaseOne.Rounds != 1 || phaseOne.MaxRounds != 2 {
		t.Fatalf("phase-one goal = %+v", phaseOne)
	}
	mu.Lock()
	gotRound := round
	gotBodies := append([]string(nil), bodies...)
	mu.Unlock()
	if gotRound != 3 {
		t.Fatalf("phase-one LLM rounds = %d, want 3", gotRound)
	}
	if !strings.Contains(gotBodies[2], "[goal] Continue working toward the goal: ship the feature.") {
		t.Fatalf("phase-one continuation request missing goal notice: %s", gotBodies[2])
	}

	sm1.StopAll()
	sm1Stopped = true
	if err := store.Close(); err != nil {
		t.Fatal(err)
	}
	storeClosed = true

	reopened, err := eventstore.Open(dbPath)
	if err != nil {
		t.Fatalf("reopen store: %v", err)
	}
	defer reopened.Close()
	persisted := FoldGoal(reopened, sid)
	if !persisted.Active || !persisted.Paused || persisted.Text != "ship the feature" || persisted.Rounds != 1 || persisted.MaxRounds != 2 {
		t.Fatalf("persisted goal after reopen = %+v", persisted)
	}

	sm2 := NewSessionManager(reopened, newRegistry(), snapshot.New(t.TempDir()), kernelBin, "local/mock-1")
	defer sm2.StopAll()
	if err := sm2.StartSession(context.Background(), sid, []string{root}, "local/mock-1"); err != nil {
		t.Fatal(err)
	}
	if _, err := reopened.Append(sid, []eventstore.EventInput{{
		Type: "goal/updated",
		Data: map[string]any{
			"goal":      persisted.Text,
			"active":    true,
			"paused":    false,
			"rounds":    persisted.Rounds,
			"maxRounds": persisted.MaxRounds,
			"turn":      persisted.Turn,
		},
	}}); err != nil {
		t.Fatalf("resume persisted goal: %v", err)
	}
	if _, _, err := reopened.AdmitInput(sid, "steer", "prompt", "goal-restart-2", map[string]string{"text": "continue after restart"}); err != nil {
		t.Fatal(err)
	}

	deadline := time.Now().Add(20 * time.Second)
	var phaseTwoEvents []eventstore.Event
	for time.Now().Before(deadline) {
		evs, readErr := reopened.ReadAfter(sid, -1)
		if readErr == nil && countTurnEnds(evs, "completed") >= 2 {
			phaseTwoEvents = evs
			break
		}
		time.Sleep(20 * time.Millisecond)
	}
	if phaseTwoEvents == nil {
		evs, _ := reopened.ReadAfter(sid, -1)
		t.Fatalf("timeout waiting for phase-two turn end; goal=%+v events=%d", FoldGoal(reopened, sid), len(evs))
	}
	finalGoal := FoldGoal(reopened, sid)
	if finalGoal.Active || finalGoal.Paused || finalGoal.Text != "ship the feature" || finalGoal.Rounds != 2 || finalGoal.MaxRounds != 2 {
		t.Fatalf("final goal after restart = %+v", finalGoal)
	}

	goalNotices := 0
	for _, ev := range phaseTwoEvents {
		if ev.Type != "user/message" {
			continue
		}
		var data map[string]any
		_ = json.Unmarshal(ev.Data, &data)
		src, _ := data["source"].(map[string]any)
		if src == nil || src["kind"] != "policy-notice" {
			continue
		}
		content, _ := data["content"].([]any)
		for _, item := range content {
			m, _ := item.(map[string]any)
			text, _ := m["text"].(string)
			if strings.Contains(text, "[goal] Continue working toward the goal: ship the feature.") {
				goalNotices++
			}
		}
	}
	if goalNotices != 2 {
		t.Fatalf("goal continuation notices = %d, want 2 (one before restart, one after)", goalNotices)
	}

	mu.Lock()
	gotRound = round
	gotBodies = append([]string(nil), bodies...)
	mu.Unlock()
	if gotRound != 6 {
		t.Fatalf("total LLM rounds = %d, want 6", gotRound)
	}
	if !strings.Contains(gotBodies[3], "continue after restart") || !strings.Contains(gotBodies[3], `"name":"goal"`) {
		t.Fatalf("post-restart request missing user prompt or goal schema: %s", gotBodies[3])
	}
	if !strings.Contains(gotBodies[4], "[goal] Continue working toward the goal: ship the feature.") {
		t.Fatalf("post-restart continuation request missing goal notice: %s", gotBodies[4])
	}
}
