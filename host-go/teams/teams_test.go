package teams

import (
	"errors"
	"sync"
	"testing"

	"ruyi.local/host/eventstore"
)

func TestTeamsMessagingAndAtomicTaskBoard(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()

	// Open two real sessions that will collaborate.
	if _, err := store.OpenSession("ses_a", []string{"/tmp/ws"}, "real"); err != nil {
		t.Fatal(err)
	}
	if _, err := store.OpenSession("ses_b", []string{"/tmp/ws"}, "real"); err != nil {
		t.Fatal(err)
	}

	mgr := NewManager(store)
	st, err := mgr.CreateTeam("alpha", "Alpha Team", "parallel coding squad", "ses_a")
	if err != nil {
		t.Fatalf("CreateTeam: %v", err)
	}
	if st.Team.TeamID != "alpha" || len(st.Members) != 1 {
		t.Fatalf("unexpected initial team state: %+v", st)
	}
	if _, err := mgr.AddMember("alpha", "ses_b", "worker"); err != nil {
		t.Fatalf("AddMember: %v", err)
	}

	// Non-member cannot send messages.
	if _, err := mgr.SendMessage("alpha", "ses_x", "ses_a", "intruder"); !errors.Is(err, ErrNotTeamMember) {
		t.Fatalf("expected ErrNotTeamMember, got %v", err)
	}

	// Direct message between ses_a and ses_b is recorded in team log AND recipient session log.
	msg, err := mgr.SendMessage("alpha", "ses_a", "ses_b", "please handle parser")
	if err != nil {
		t.Fatalf("SendMessage: %v", err)
	}
	if msg.Seq <= 0 {
		t.Fatalf("expected positive seq, got %+v", msg)
	}
	msgsB, err := mgr.ListMessages("alpha", "ses_b", 0)
	if err != nil || len(msgsB) != 1 || msgsB[0].Body != "please handle parser" {
		t.Fatalf("ListMessages(ses_b) = %+v, err=%v", msgsB, err)
	}
	sesBEvents, err := store.ReadAfter("ses_b", -1)
	if err != nil {
		t.Fatal(err)
	}
	foundAudit := false
	for _, ev := range sesBEvents {
		if ev.Type == "team/message-received" {
			foundAudit = true
		}
	}
	if !foundAudit {
		t.Fatal("expected team/message-received audit event in recipient session log")
	}

	// Shared task board: concurrent claim lets exactly one member win.
	task, err := mgr.CreateTask("alpha", "ses_a", "Fix parser", "handle empty input")
	if err != nil {
		t.Fatalf("CreateTask: %v", err)
	}
	var wg sync.WaitGroup
	winners := make(chan string, 2)
	for _, sid := range []string{"ses_a", "ses_b"} {
		sid := sid
		wg.Add(1)
		go func() {
			defer wg.Done()
			if _, err := mgr.ClaimTask("alpha", task.TaskID, sid); err == nil {
				winners <- sid
			}
		}()
	}
	wg.Wait()
	close(winners)
	var winner string
	for w := range winners {
		if winner != "" {
			t.Fatalf("expected exactly one claim winner, got %s and %s", winner, w)
		}
		winner = w
	}
	if winner == "" {
		t.Fatal("expected one winner for ClaimTask")
	}

	// Non-owner cannot complete task.
	loser := "ses_b"
	if winner == "ses_b" {
		loser = "ses_a"
	}
	if _, err := mgr.FinishTask("alpha", task.TaskID, loser, "completed", "steal"); !errors.Is(err, ErrTaskNotOwned) {
		t.Fatalf("expected ErrTaskNotOwned for loser, got %v", err)
	}

	// Owner can complete task.
	done, err := mgr.FinishTask("alpha", task.TaskID, winner, "completed", "all tests green")
	if err != nil || done.Status != "completed" {
		t.Fatalf("FinishTask: task=%+v err=%v", done, err)
	}

	// Fresh Manager instance recovers identical state purely from eventstore.
	mgr2 := NewManager(store)
	reloaded, err := mgr2.GetTeam("alpha")
	if err != nil {
		t.Fatal(err)
	}
	if len(reloaded.Members) != 2 || len(reloaded.Messages) != 1 || len(reloaded.Tasks) != 1 || reloaded.Tasks[0].Status != "completed" {
		t.Fatalf("recovered team state mismatch: %+v", reloaded)
	}
}
