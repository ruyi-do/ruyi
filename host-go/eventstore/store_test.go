package eventstore

import (
	"encoding/json"
	"errors"
	"path/filepath"
	"strings"
	"testing"
)

func TestEventStoreAppendOnlyTriggersInboxAndReopen(t *testing.T) {
	dbPath := filepath.Join(t.TempDir(), "sessions.db")
	s, err := Open(dbPath)
	if err != nil {
		t.Fatalf("Open failed: %v", err)
	}

	ses, err := s.OpenSession("ses_go", []string{"/tmp"}, "real")
	if err != nil || ses.SessionID != "ses_go" {
		t.Fatalf("OpenSession failed: %+v err=%v", ses, err)
	}

	var notified []int
	unsub := s.OnEvent(func(_ string, ev Event) {
		notified = append(notified, ev.Seq)
	})
	evs, err := s.Append("ses_go", []EventInput{
		{Type: "turn/start", Data: map[string]any{"turn": 1}},
		{Type: "turn/end", Data: map[string]any{"turn": 1, "reason": "completed"}},
	})
	unsub()
	if err != nil || len(evs) != 2 || evs[0].Seq != 0 || evs[1].Seq != 1 || len(notified) != 2 {
		t.Fatalf("Append failed: evs=%+v notified=%v err=%v", evs, notified, err)
	}

	// Verify append-only SQLite triggers reject UPDATE and DELETE directly.
	if _, err := s.DB().Exec(`UPDATE event SET type = 'tampered' WHERE session_id = 'ses_go' AND seq = 0`); err == nil || !strings.Contains(err.Error(), "append-only") {
		t.Fatalf("expected append-only UPDATE abort, got %v", err)
	}
	if _, err := s.DB().Exec(`DELETE FROM event WHERE session_id = 'ses_go' AND seq = 0`); err == nil || !strings.Contains(err.Error(), "append-only") {
		t.Fatalf("expected append-only DELETE abort, got %v", err)
	}

	// Verify durable idempotent Inbox admission.
	in1, dup1, err := s.AdmitInput("ses_go", "steer", "prompt", "idem_1", map[string]string{"text": "hi"})
	if err != nil || dup1 || in1.Status != "admitted" {
		t.Fatalf("AdmitInput 1 failed: %+v dup=%v err=%v", in1, dup1, err)
	}
	in2, dup2, err := s.AdmitInput("ses_go", "steer", "prompt", "idem_1", map[string]string{"text": "hi"})
	if err != nil || !dup2 || in2.InputID != in1.InputID {
		t.Fatalf("expected duplicate hit, got %+v dup=%v err=%v", in2, dup2, err)
	}
	if ok, err := s.CancelInput("ses_go", in1.InputID, "test"); err != nil || !ok {
		t.Fatalf("CancelInput failed: ok=%v err=%v", ok, err)
	}

	if err := s.ArchiveSession("ses_go", true); err != nil {
		t.Fatalf("ArchiveSession failed: %v", err)
	}
	active, _ := s.ListSessions(false)
	if len(active) != 0 {
		t.Fatalf("expected archived session hidden, got %+v", active)
	}
	_ = s.Close()

	// Reopen and confirm durability.
	s2, err := Open(dbPath)
	if err != nil {
		t.Fatalf("Reopen failed: %v", err)
	}
	defer s2.Close()
	all, err := s2.ReadAfter("ses_go", -1)
	if err != nil || len(all) != 4 {
		t.Fatalf("expected 4 durable events after reopen (incl. input/cancelled), got %d err=%v", len(all), err)
	}
	if all[3].Type != "input/cancelled" || !strings.Contains(string(all[3].Data), in1.InputID) {
		t.Fatalf("expected input/cancelled event for %s, got %+v", in1.InputID, all[3])
	}
}

func TestEventStoreRejectsOrphanEventsAndDistinguishesErrors(t *testing.T) {
	s, err := Open(":memory:")
	if err != nil {
		t.Fatalf("Open failed: %v", err)
	}
	if _, err := s.Append("missing_session", []EventInput{{Type: "turn/start", Data: map[string]any{"turn": 1}}}); !errors.Is(err, ErrSessionNotFound) {
		t.Fatalf("expected ErrSessionNotFound for orphan append, got %v", err)
	}
	if evs, err := s.ReadAfter("missing_session", -1); err != nil || len(evs) != 0 {
		t.Fatalf("orphan events must not be persisted: evs=%v err=%v", evs, err)
	}
	if _, err := s.OpenSession("ses_dup", []string{"/tmp"}, "real"); err != nil {
		t.Fatalf("OpenSession failed: %v", err)
	}
	if _, err := s.OpenSession("ses_dup", []string{"/tmp"}, "real"); !errors.Is(err, ErrSessionExists) {
		t.Fatalf("expected ErrSessionExists on duplicate, got %v", err)
	}
	if err := s.Close(); err != nil {
		t.Fatalf("Close: %v", err)
	}
	if _, err := s.OpenSession("ses_closed", []string{"/tmp"}, "real"); err == nil || errors.Is(err, ErrSessionExists) {
		t.Fatalf("expected non-conflict DB error on closed store, got %v", err)
	}
}

func TestCancelInputEmitsEventOnce(t *testing.T) {
	s, err := Open(":memory:")
	if err != nil {
		t.Fatalf("Open failed: %v", err)
	}
	defer s.Close()
	if _, err := s.OpenSession("ses_cancel", []string{"/tmp"}, "real"); err != nil {
		t.Fatalf("OpenSession: %v", err)
	}
	in, _, err := s.AdmitInput("ses_cancel", "steer", "prompt", "k1", map[string]string{"text": "hi"})
	if err != nil {
		t.Fatalf("AdmitInput: %v", err)
	}
	var events []Event
	unsub := s.OnEvent(func(_ string, ev Event) { events = append(events, ev) })
	ok, err := s.CancelInput("ses_cancel", in.InputID, "interrupted")
	if err != nil || !ok {
		t.Fatalf("CancelInput failed: ok=%v err=%v", ok, err)
	}
	ok2, err := s.CancelInput("ses_cancel", in.InputID, "interrupted")
	if err != nil || ok2 {
		t.Fatalf("second CancelInput should be no-op: ok=%v err=%v", ok2, err)
	}
	unsub()
	if len(events) != 1 || events[0].Type != "input/cancelled" || !strings.Contains(string(events[0].Data), "interrupted") {
		t.Fatalf("expected single input/cancelled event, got %+v", events)
	}
}

func TestAppendUserMessagePromotesInboxInput(t *testing.T) {
	s, err := Open(":memory:")
	if err != nil {
		t.Fatalf("Open failed: %v", err)
	}
	defer s.Close()
	if _, err := s.OpenSession("ses_promote", []string{"/tmp"}, "real"); err != nil {
		t.Fatalf("OpenSession: %v", err)
	}
	in, _, err := s.AdmitInput("ses_promote", "steer", "prompt", "k1", map[string]string{"text": "hi"})
	if err != nil {
		t.Fatalf("AdmitInput: %v", err)
	}
	evs, err := s.Append("ses_promote", []EventInput{
		{Type: "user/message", Data: map[string]any{"inputId": in.InputID, "content": []any{}}},
	})
	if err != nil || len(evs) != 1 {
		t.Fatalf("Append: evs=%v err=%v", evs, err)
	}
	admitted, _ := s.ListInputs("ses_promote", "admitted")
	if len(admitted) != 0 {
		t.Fatalf("expected promoted input removed from admitted queue, got %+v", admitted)
	}
	promoted, _ := s.ListInputs("ses_promote", "promoted")
	if len(promoted) != 1 || promoted[0].InputID != in.InputID || promoted[0].PromotedSeq == nil || *promoted[0].PromotedSeq != evs[0].Seq {
		t.Fatalf("expected promoted input with promotedSeq=%d, got %+v", evs[0].Seq, promoted)
	}
}

func TestEventStorePersistsSurfaceMetadataAndPromotesControlInput(t *testing.T) {
	s, err := Open(":memory:")
	if err != nil {
		t.Fatalf("Open failed: %v", err)
	}
	defer s.Close()
	if _, err := s.OpenSession("ses_meta", []string{"/tmp"}, "real"); err != nil {
		t.Fatalf("OpenSession: %v", err)
	}
	in, _, err := s.AdmitInput("ses_meta", "queue", "control", "", map[string]string{"control": "compact"})
	if err != nil {
		t.Fatalf("AdmitInput control: %v", err)
	}
	if _, err := s.Append("ses_meta", []EventInput{
		{Type: "system/message", Data: map[string]any{"message": map[string]any{"id": "msg_sys"}}, SurfaceOp: json.RawMessage(`"append"`)},
		{Type: "control/applied", Data: map[string]any{"inputId": in.InputID, "control": "compact", "outcome": "compacted"}},
		{Type: "user/message", Data: map[string]any{"content": []any{}, "source": map[string]string{"kind": "user"}}, SurfaceOp: json.RawMessage(`"append"`), SourceEventSeqs: json.RawMessage(`[0]`)},
	}); err != nil {
		t.Fatalf("Append: %v", err)
	}
	evs, err := s.ReadAfter("ses_meta", -1)
	if err != nil || len(evs) != 4 {
		t.Fatalf("ReadAfter: evs=%+v err=%v", evs, err)
	}
	byType := map[string]Event{}
	for _, ev := range evs {
		byType[ev.Type] = ev
	}
	if string(byType["system/message"].SurfaceOp) != `"append"` {
		t.Fatalf("expected surfaceOp persisted, got %q", string(byType["system/message"].SurfaceOp))
	}
	if len(byType["system/message"].SourceEventSeqs) != 0 {
		t.Fatalf("expected no sourceEventSeqs on first event, got %q", string(byType["system/message"].SourceEventSeqs))
	}
	if string(byType["user/message"].SourceEventSeqs) != `[0]` {
		t.Fatalf("expected sourceEventSeqs persisted, got %q", string(byType["user/message"].SourceEventSeqs))
	}
	promoted, _ := s.ListInputs("ses_meta", "promoted")
	if len(promoted) != 1 || promoted[0].InputID != in.InputID {
		t.Fatalf("expected control input promoted by control/applied, got %+v", promoted)
	}
}
