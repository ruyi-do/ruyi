package eventstore

import (
	"database/sql"
	"encoding/json"
	"errors"
	"path/filepath"
	"reflect"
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

func TestEventStoreSnapshotsRevertsJobsBlobRefsAndDelete(t *testing.T) {
	s, err := Open(":memory:")
	if err != nil {
		t.Fatalf("Open failed: %v", err)
	}
	defer s.Close()

	if _, err := s.OpenSession("ses_keep", []string{"/tmp"}, "real"); err != nil {
		t.Fatalf("OpenSession keep: %v", err)
	}
	if _, err := s.Append("ses_keep", []EventInput{{Type: "turn/start", Data: map[string]any{"turn": 1}}}); err != nil {
		t.Fatalf("Append keep: %v", err)
	}

	if _, err := s.OpenSession("ses_del", []string{"/tmp"}, "dry-run"); err != nil {
		t.Fatalf("OpenSession del: %v", err)
	}
	if err := s.SetSessionParent("ses_del", "ses_keep"); err != nil {
		t.Fatalf("SetSessionParent: %v", err)
	}
	if err := s.SetSessionParent("ses_missing", "ses_keep"); !errors.Is(err, ErrSessionNotFound) {
		t.Fatalf("expected ErrSessionNotFound, got %v", err)
	}
	if got := s.SessionMode("ses_del"); got != "dry-run" {
		t.Fatalf("expected dry-run mode, got %q", got)
	}
	if got := s.SessionMode("ses_missing"); got != "real" {
		t.Fatalf("expected default real mode for missing session, got %q", got)
	}
	ses, ok, err := s.GetSession("ses_del")
	if err != nil || !ok || ses.ParentID == nil || *ses.ParentID != "ses_keep" || ses.Mode != "dry-run" {
		t.Fatalf("GetSession unexpected: ses=%+v ok=%v err=%v", ses, ok, err)
	}
	if _, err := s.Append("ses_del", []EventInput{
		{Type: "user/message", Data: map[string]any{"content": []map[string]any{{"type": "text", "text": "hello world title"}}}},
	}); err != nil {
		t.Fatalf("Append del: %v", err)
	}
	sessions, err := s.ListSessions(true)
	if err != nil || len(sessions) != 2 {
		t.Fatalf("ListSessions failed: len=%d err=%v", len(sessions), err)
	}

	// Snapshots CRUD
	snap := SnapshotRecord{SnapshotID: "snp_1", SessionID: "ses_del", Turn: 1, Step: 0, Phase: "pre", RepoOID: "deadbeef"}
	if err := s.InsertSnapshot(snap); err != nil {
		t.Fatalf("InsertSnapshot: %v", err)
	}
	gotSnap, found, err := s.GetSnapshot("ses_del", "snp_1")
	if err != nil || !found || gotSnap.RepoOID != "deadbeef" {
		t.Fatalf("GetSnapshot: %+v found=%v err=%v", gotSnap, found, err)
	}
	snaps, err := s.ListSnapshots("ses_del")
	if err != nil || len(snaps) != 1 {
		t.Fatalf("ListSnapshots: %+v err=%v", snaps, err)
	}
	if err := s.DeleteSnapshot("ses_del", "snp_1"); err != nil {
		t.Fatalf("DeleteSnapshot: %v", err)
	}
	if _, found, _ := s.GetSnapshot("ses_del", "snp_1"); found {
		t.Fatal("expected deleted snapshot to be absent")
	}

	// Reverts upsert + list
	redo := "snp_redo"
	if err := s.UpsertRevert(RevertRecord{SessionID: "ses_del", TargetSeq: 0, SnapshotID: "snp_1", Status: "staged", RedoSnapshotID: &redo}); err != nil {
		t.Fatalf("UpsertRevert staged: %v", err)
	}
	if err := s.UpsertRevert(RevertRecord{SessionID: "ses_del", TargetSeq: 0, SnapshotID: "snp_1", Status: "committed"}); err != nil {
		t.Fatalf("UpsertRevert committed: %v", err)
	}
	revs, err := s.ListReverts("ses_del")
	if err != nil || len(revs) != 1 || revs[0].Status != "committed" || revs[0].RedoSnapshotID != nil {
		t.Fatalf("ListReverts unexpected: %+v err=%v", revs, err)
	}

	// Jobs CRUD
	if err := s.InsertJob(JobRecord{JobID: "job_1", SessionID: "ses_del", CallID: "c1", Kind: "shell", PGID: 42, Status: "running", StartedAt: 100}); err != nil {
		t.Fatalf("InsertJob: %v", err)
	}
	code := 0
	if err := s.FinishJob("ses_del", "job_1", "exited", 200, &code, strings.Repeat("a", 64)); err != nil {
		t.Fatalf("FinishJob: %v", err)
	}
	job, found, err := s.GetJob("ses_del", "job_1")
	if err != nil || !found || job.Status != "exited" || job.ExitCode == nil || *job.ExitCode != 0 {
		t.Fatalf("GetJob unexpected: %+v found=%v err=%v", job, found, err)
	}
	jobs, err := s.ListJobs("ses_del")
	if err != nil || len(jobs) != 1 {
		t.Fatalf("ListJobs unexpected: %+v err=%v", jobs, err)
	}
	if _, found, _ := s.GetJob("ses_del", "missing"); found {
		t.Fatal("expected missing job to return false")
	}

	// Blob refs
	hash := strings.Repeat("b", 64)
	if err := s.RecordBlobRef("ses_del", 0, hash, 12, "job-output"); err != nil {
		t.Fatalf("RecordBlobRef: %v", err)
	}
	refs, err := s.ReferencedBlobHashes()
	if err != nil || !refs[hash] {
		t.Fatalf("ReferencedBlobHashes unexpected: %+v err=%v", refs, err)
	}

	// DeleteSession must remove related rows AND restore event_no_delete trigger.
	if err := s.DeleteSession("ses_missing"); !errors.Is(err, ErrSessionNotFound) {
		t.Fatalf("expected ErrSessionNotFound on missing delete, got %v", err)
	}
	if err := s.DeleteSession("ses_del"); err != nil {
		t.Fatalf("DeleteSession: %v", err)
	}
	if _, found, _ := s.GetSession("ses_del"); found {
		t.Fatal("deleted session should be absent")
	}
	refsAfter, err := s.ReferencedBlobHashes()
	if err != nil || refsAfter[hash] {
		t.Fatalf("blob refs for deleted session should be gone: %+v err=%v", refsAfter, err)
	}
	if _, err := s.DB().Exec(`DELETE FROM event WHERE session_id = 'ses_keep' AND seq = 0`); err == nil || !strings.Contains(err.Error(), "append-only") {
		t.Fatalf("expected event_no_delete trigger restored after DeleteSession, got %v", err)
	}
}

func TestEventStoreUsesCompositeIndexes(t *testing.T) {
	s, err := Open(":memory:")
	if err != nil {
		t.Fatalf("Open failed: %v", err)
	}
	defer s.Close()
	queries := []struct {
		name  string
		query string
		want  string
	}{
		{"event_by_type", `EXPLAIN QUERY PLAN SELECT payload_json FROM event WHERE session_id = 's' AND type = 'fs/observed' ORDER BY seq DESC`, "idx_event_session_type_seq"},
		{"input_by_status", `EXPLAIN QUERY PLAN SELECT input_id FROM input WHERE session_id = 's' AND status = 'admitted' ORDER BY admitted_at ASC`, "idx_input_session_status_admitted"},
		{"snapshot_by_session", `EXPLAIN QUERY PLAN SELECT id FROM snapshot WHERE session_id = 's'`, "idx_snapshot_session"},
		{"job_by_session_status", `EXPLAIN QUERY PLAN SELECT job_id FROM job WHERE session_id = 's' AND status = 'running'`, "idx_job_session_status"},
	}
	for _, tc := range queries {
		rows, err := s.DB().Query(tc.query)
		if err != nil {
			t.Fatalf("%s explain failed: %v", tc.name, err)
		}
		var plan strings.Builder
		for rows.Next() {
			var id, parent, notused int
			var detail string
			if err := rows.Scan(&id, &parent, &notused, &detail); err != nil {
				_ = rows.Close()
				t.Fatalf("%s scan failed: %v", tc.name, err)
			}
			plan.WriteString(detail)
			plan.WriteByte('\n')
		}
		_ = rows.Close()
		if !strings.Contains(plan.String(), tc.want) {
			t.Fatalf("%s expected index %s in plan:\n%s", tc.name, tc.want, plan.String())
		}
	}
}

func TestEventStoreCorePragmasApplied(t *testing.T) {
	s, err := Open(":memory:")
	if err != nil {
		t.Fatalf("Open failed: %v", err)
	}
	defer s.Close()
	var fk, busy, tempStore, cacheSize int
	if err := s.DB().QueryRow(`PRAGMA foreign_keys;`).Scan(&fk); err != nil || fk != 1 {
		t.Fatalf("expected foreign_keys=1, got %d err=%v", fk, err)
	}
	if err := s.DB().QueryRow(`PRAGMA busy_timeout;`).Scan(&busy); err != nil || busy != 5000 {
		t.Fatalf("expected busy_timeout=5000, got %d err=%v", busy, err)
	}
	if err := s.DB().QueryRow(`PRAGMA temp_store;`).Scan(&tempStore); err != nil || tempStore != 2 {
		t.Fatalf("expected temp_store=2 (MEMORY), got %d err=%v", tempStore, err)
	}
	if err := s.DB().QueryRow(`PRAGMA cache_size;`).Scan(&cacheSize); err != nil || cacheSize != -16000 {
		t.Fatalf("expected cache_size=-16000, got %d err=%v", cacheSize, err)
	}
}

func TestListSessionsTitleFallbackPrecedence(t *testing.T) {
	s, err := Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	for _, id := range []string{"s_explicit", "s_event", "s_input"} {
		if _, err := s.OpenSession(id, []string{"/tmp"}, "real"); err != nil {
			t.Fatal(err)
		}
	}
	if err := s.SetSessionTitle("s_explicit", "Explicit Title"); err != nil {
		t.Fatal(err)
	}
	if _, err := s.Append("s_explicit", []EventInput{{Type: "user/message", Data: map[string]any{"content": "Ignored"}}}); err != nil {
		t.Fatal(err)
	}
	if _, err := s.Append("s_event", []EventInput{{Type: "user/message", Data: map[string]any{"content": "Event Title"}}}); err != nil {
		t.Fatal(err)
	}
	if _, _, err := s.AdmitInput("s_input", "queue", "prompt", "k1", map[string]string{"text": "Input Title"}); err != nil {
		t.Fatal(err)
	}
	list, err := s.ListSessions(true)
	if err != nil {
		t.Fatal(err)
	}
	got := map[string]string{}
	for _, it := range list {
		got[it.SessionID] = it.Title
	}
	if got["s_explicit"] != "Explicit Title" || got["s_event"] != "Event Title" || got["s_input"] != "Input Title" {
		t.Fatalf("unexpected titles: %+v", got)
	}
}

func TestLatestFsObservedHashPushdown(t *testing.T) {
	s, err := Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	if _, err := s.OpenSession("s_obs", []string{"/tmp"}, "real"); err != nil {
		t.Fatal(err)
	}
	if _, err := s.Append("s_obs", []EventInput{
		{Type: "fs/observed", Data: map[string]any{"path": "/tmp/a.go", "contentHash": "h1"}},
		{Type: "fs/observed", Data: map[string]any{"path": "/tmp/b.go", "contentHash": "hb"}},
		{Type: "fs/observed", Data: map[string]any{"path": "/tmp/a.go", "contentHash": "h2"}},
		{Type: "fs/observed", Data: map[string]any{"path": "/tmp/a.go", "contentHash": ""}},
	}); err != nil {
		t.Fatal(err)
	}
	got, ok, err := s.LatestFsObservedHash("s_obs", "/tmp/a.go")
	if err != nil || !ok || got != "h2" {
		t.Fatalf("expected h2, got %q ok=%v err=%v", got, ok, err)
	}
	if _, ok, err := s.LatestFsObservedHash("s_obs", "/tmp/missing.go"); err != nil || ok {
		t.Fatalf("expected missing=false, got ok=%v err=%v", ok, err)
	}
}

func TestAppendRejectsInvalidSurfaceOpJSON(t *testing.T) {
	s, err := Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	if _, err := s.OpenSession("s_badmeta", []string{"/tmp"}, "real"); err != nil {
		t.Fatal(err)
	}
	if _, err := s.Append("s_badmeta", []EventInput{
		{Type: "user/message", Data: map[string]any{}, SurfaceOp: json.RawMessage(`{broken`)},
	}); err == nil || !strings.Contains(err.Error(), "INVALID_EVENT_METADATA_JSON") {
		t.Fatalf("expected INVALID_EVENT_METADATA_JSON, got %v", err)
	}
	if _, err := s.Append("s_badmeta", []EventInput{
		{Type: "user/message", Data: map[string]any{}, SourceEventSeqs: json.RawMessage(`[1,`)},
	}); err == nil || !strings.Contains(err.Error(), "INVALID_EVENT_METADATA_JSON") {
		t.Fatalf("expected INVALID_EVENT_METADATA_JSON, got %v", err)
	}
}

func BenchmarkEventStoreAppend(b *testing.B) {
	s, err := Open(":memory:")
	if err != nil {
		b.Fatal(err)
	}
	defer s.Close()
	if _, err := s.OpenSession("s_bench", []string{"/tmp"}, "real"); err != nil {
		b.Fatal(err)
	}
	ev := []EventInput{{Type: "turn/delta", Data: map[string]any{"text": "hello world"}}}
	b.ReportAllocs()
	b.ResetTimer()
	for i := 0; i < b.N; i++ {
		if _, err := s.Append("s_bench", ev); err != nil {
			b.Fatal(err)
		}
	}
}

func seedReadAfterBenchmark(b *testing.B, count int) *Store {
	b.Helper()
	s, err := Open(":memory:")
	if err != nil {
		b.Fatal(err)
	}
	if _, err := s.OpenSession("s_read_after", []string{"/tmp"}, "real"); err != nil {
		b.Fatal(err)
	}
	payload := strings.Repeat("x", 1024)
	inputs := make([]EventInput, count)
	for i := range inputs {
		inputs[i] = EventInput{
			Type:      "tool/result",
			Data:      map[string]any{"index": i, "text": payload},
			SurfaceOp: json.RawMessage(`"append"`),
		}
	}
	if _, err := s.Append("s_read_after", inputs); err != nil {
		b.Fatal(err)
	}
	return s
}

func BenchmarkEventStoreReadAfterFull1k(b *testing.B) {
	s := seedReadAfterBenchmark(b, 1000)
	defer s.Close()
	b.ReportAllocs()
	b.ResetTimer()
	for i := 0; i < b.N; i++ {
		if _, err := s.ReadAfter("s_read_after", -1); err != nil {
			b.Fatal(err)
		}
	}
}

func BenchmarkEventStoreReadAfterTail1k(b *testing.B) {
	s := seedReadAfterBenchmark(b, 1000)
	defer s.Close()
	b.ReportAllocs()
	b.ResetTimer()
	for i := 0; i < b.N; i++ {
		if _, err := s.ReadAfter("s_read_after", 998); err != nil {
			b.Fatal(err)
		}
	}
}

func TestAdmitInputWithSourcePersistsSourceAndIdempotency(t *testing.T) {
	s, err := Open(":memory:")
	if err != nil {
		t.Fatalf("Open failed: %v", err)
	}
	defer s.Close()
	if _, err := s.OpenSession("ses_src", []string{"/tmp"}, "real"); err != nil {
		t.Fatalf("OpenSession failed: %v", err)
	}

	source := map[string]any{"kind": "job-notice", "jobId": "job_1"}
	in, dup, err := s.AdmitInputWithSource("ses_src", "queue", "system", "job-notice:job_1", map[string]any{"text": "Background job job_1 finished"}, source)
	if err != nil || dup || in.Status != "admitted" {
		t.Fatalf("AdmitInputWithSource failed: %+v dup=%v err=%v", in, dup, err)
	}
	var gotSource map[string]any
	if err := json.Unmarshal(in.Source, &gotSource); err != nil || gotSource["kind"] != "job-notice" || gotSource["jobId"] != "job_1" {
		t.Fatalf("expected source on returned record, got %q err=%v", string(in.Source), err)
	}
	if in.Source == nil {
		t.Fatal("expected Source on returned record")
	}

	stored, found, err := s.GetInput("ses_src", in.InputID)
	if err != nil || !found || !jsonRawEqual(stored.Source, in.Source) {
		t.Fatalf("expected source persisted on input row, got %+v source=%q found=%v err=%v", stored, string(stored.Source), found, err)
	}
	var rawSource sql.NullString
	if err := s.DB().QueryRow(`SELECT source_json FROM input WHERE session_id = ? AND input_id = ?`, "ses_src", in.InputID).Scan(&rawSource); err != nil || !rawSource.Valid || rawSource.String == "" {
		t.Fatalf("expected source_json column populated, got valid=%v value=%q err=%v", rawSource.Valid, rawSource.String, err)
	}

	// Duplicate idempotency key returns the same record and original source.
	dupRec, dupAgain, err := s.AdmitInputWithSource("ses_src", "queue", "system", "job-notice:job_1", map[string]any{"text": "changed"}, map[string]any{"kind": "other"})
	if err != nil || !dupAgain || dupRec.InputID != in.InputID || !jsonRawEqual(dupRec.Source, in.Source) || !jsonRawEqual(dupRec.Content, in.Content) {
		t.Fatalf("expected duplicate to return original record/source, got %+v dup=%v err=%v", dupRec, dupAgain, err)
	}

	listed, err := s.ListInputs("ses_src", "admitted")
	if err != nil || len(listed) != 1 || !jsonRawEqual(listed[0].Source, in.Source) {
		t.Fatalf("expected listed input with source, got %+v err=%v", listed, err)
	}

	// Existing callers keep nil source and the input/admitted event payload stays unchanged.
	legacy, legacyDup, err := s.AdmitInput("ses_src", "steer", "prompt", "legacy_1", map[string]any{"text": "hi"})
	if err != nil || legacyDup || len(legacy.Source) != 0 {
		t.Fatalf("expected legacy AdmitInput to leave source nil, got %+v dup=%v err=%v", legacy, legacyDup, err)
	}
	evs, err := s.ReadAfter("ses_src", -1)
	if err != nil || len(evs) != 2 {
		t.Fatalf("expected 2 input/admitted events, got %+v err=%v", evs, err)
	}
	for _, ev := range evs {
		if ev.Type != "input/admitted" {
			t.Fatalf("unexpected event %+v", ev)
		}
		var payload map[string]any
		if err := json.Unmarshal(ev.Data, &payload); err != nil {
			t.Fatalf("unmarshal input/admitted payload: %v", err)
		}
		if _, has := payload["source"]; has {
			t.Fatalf("input/admitted payload must not gain a source field: %s", string(ev.Data))
		}
	}
}

func jsonRawEqual(a, b json.RawMessage) bool {
	var av, bv any
	if json.Unmarshal(a, &av) != nil || json.Unmarshal(b, &bv) != nil {
		return false
	}
	return reflect.DeepEqual(av, bv)
}
