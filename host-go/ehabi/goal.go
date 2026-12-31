package ehabi

import (
	"encoding/json"

	"ruyi.local/host/eventstore"
)

type GoalState struct {
	Text      string
	Active    bool
	Paused    bool
	Rounds    int
	MaxRounds int
	Turn      int
	Found     bool
}

func FoldGoal(store *eventstore.Store, sessionID string) GoalState {
	var state GoalState
	if store == nil || sessionID == "" {
		return state
	}
	events, err := store.ReadAfter(sessionID, -1)
	if err != nil {
		return state
	}
	for _, ev := range events {
		switch ev.Type {
		case "turn/start":
			var data struct {
				Turn int `json:"turn"`
			}
			if json.Unmarshal(ev.Data, &data) == nil && data.Turn > state.Turn {
				state.Turn = data.Turn
			}
		case "goal/updated":
			var data struct {
				Goal      string `json:"goal"`
				Active    bool   `json:"active"`
				Paused    bool   `json:"paused"`
				Rounds    int    `json:"rounds"`
				MaxRounds int    `json:"maxRounds"`
				Turn      int    `json:"turn"`
			}
			if json.Unmarshal(ev.Data, &data) != nil {
				continue
			}
			state.Found = true
			state.Text = data.Goal
			state.Active = data.Active
			state.Paused = data.Paused
			state.Rounds = data.Rounds
			state.MaxRounds = data.MaxRounds
			if data.Turn > state.Turn {
				state.Turn = data.Turn
			}
		}
	}
	return state
}
