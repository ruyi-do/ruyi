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

func TestTeamsUniqueIDsBroadcastAndValidation(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()

	mgr := NewManager(store)
	mgr.now = func() int64 { return 1000 }

	if _, err := mgr.CreateTeam("../bad", "Bad", "", "ses_a"); !errors.Is(err, ErrInvalidTeamID) {
		t.Fatalf("expected ErrInvalidTeamID, got %v", err)
	}
	st1, err := mgr.CreateTeam("", "One", "", "ses_a")
	if err != nil {
		t.Fatal(err)
	}
	st2, err := mgr.CreateTeam("", "Two", "", "ses_a")
	if err != nil {
		t.Fatal(err)
	}
	if st1.Team.TeamID == st2.Team.TeamID {
		t.Fatalf("auto-generated team IDs collided: %s", st1.Team.TeamID)
	}
	teams, err := mgr.ListTeams()
	if err != nil || len(teams) != 2 {
		t.Fatalf("ListTeams = (%+v, %v), want 2", teams, err)
	}

	// Tight loop under frozen clock must never collide or overwrite tasks/messages.
	seenTasks := map[string]bool{}
	for i := 0; i < 20; i++ {
		task, err := mgr.CreateTask(st1.Team.TeamID, "ses_a", "Task", "")
		if err != nil {
			t.Fatal(err)
		}
		if seenTasks[task.TaskID] {
			t.Fatalf("task ID collided: %s", task.TaskID)
		}
		seenTasks[task.TaskID] = true
	}
	reloaded, err := mgr.GetTeam(st1.Team.TeamID)
	if err != nil || len(reloaded.Tasks) != 20 {
		t.Fatalf("expected 20 distinct tasks, got %d err=%v", len(reloaded.Tasks), err)
	}
	// Open task cannot be finished before claiming.
	if _, err := mgr.FinishTask(st1.Team.TeamID, reloaded.Tasks[0].TaskID, "ses_a", "completed", "done"); !errors.Is(err, ErrTaskInvalidState) {
		t.Fatalf("expected ErrTaskInvalidState for open task, got %v", err)
	}
	// Broadcast message with empty recipient defaults to "*".
	if _, err := mgr.AddMember(st1.Team.TeamID, "ses_b", "worker"); err != nil {
		t.Fatal(err)
	}
	m1, err := mgr.SendMessage(st1.Team.TeamID, "ses_a", "", "hello all")
	if err != nil || m1.ToSessionID != "*" {
		t.Fatalf("broadcast SendMessage = (%+v, %v)", m1, err)
	}
	m2, err := mgr.SendMessage(st1.Team.TeamID, "ses_a", "", "second")
	if err != nil || m2.MessageID == m1.MessageID {
		t.Fatalf("expected distinct message IDs: %q vs %q err=%v", m1.MessageID, m2.MessageID, err)
	}
	after, err := mgr.ListMessages(st1.Team.TeamID, "ses_b", m1.Seq)
	if err != nil || len(after) != 1 || after[0].MessageID != m2.MessageID {
		t.Fatalf("ListMessages afterSeq failed: %+v err=%v", after, err)
	}
}
