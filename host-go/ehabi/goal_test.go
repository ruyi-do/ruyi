package ehabi

import (
	"testing"

	"ruyi.local/host/eventstore"
)

func TestFoldGoalTracksLatestGoalEventAndTurn(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	if _, err := store.OpenSession("ses_goal_fold", []string{"/tmp"}, ModeReal); err != nil {
		t.Fatal(err)
	}
	if _, err := store.Append("ses_goal_fold", []eventstore.EventInput{
		{Type: "turn/start", Data: map[string]any{"turn": 2}},
		{Type: "goal/updated", Data: map[string]any{
			"goal":      "ship it",
			"active":    true,
			"rounds":    1,
			"maxRounds": 5,
			"turn":      2,
		}},
		{Type: "goal/updated", Data: map[string]any{
			"goal":      "",
			"active":    false,
			"rounds":    2,
			"maxRounds": 5,
			"turn":      2,
		}},
	}); err != nil {
		t.Fatal(err)
	}
	got := FoldGoal(store, "ses_goal_fold")
	if !got.Found || got.Active || got.Text != "" || got.Rounds != 2 || got.MaxRounds != 5 || got.Turn != 2 {
		t.Fatalf("FoldGoal = %+v, want cleared goal at round 2 with max 5 and turn 2", got)
	}
}
