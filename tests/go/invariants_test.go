package tests

import (
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"ruyi.local/host/blob"
	"ruyi.local/host/ehabi"
	"ruyi.local/host/eventstore"
	"ruyi.local/host/workspace"
	"ruyi.local/tests/spec"
)

func TestInvariantEventLogAppendOnly(t *testing.T) {
	s, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	defer s.Close()
	if _, err := s.OpenSession("ses_inv_log", []string{t.TempDir()}, "real"); err != nil {
		t.Fatalf("open session: %v", err)
	}
	if _, err := s.Append("ses_inv_log", []eventstore.EventInput{{Type: "turn/start", Data: map[string]any{"turn": 1}}}); err != nil {
		t.Fatalf("append: %v", err)
	}
	if _, err := s.DB().Exec("UPDATE event SET type = 'turn/end'"); err == nil || !strings.Contains(err.Error(), "append-only") {
		t.Fatalf("expected append-only UPDATE abort, got %v", err)
	}
	if _, err := s.DB().Exec("DELETE FROM event"); err == nil || !strings.Contains(err.Error(), "append-only") {
		t.Fatalf("expected append-only DELETE abort, got %v", err)
	}
}

func TestInvariantWorkspacePathConfinement(t *testing.T) {
	root := t.TempDir()
	realRoot, err := filepath.EvalSymlinks(root)
	if err != nil {
		t.Fatalf("EvalSymlinks: %v", err)
	}
	if err := os.MkdirAll(filepath.Join(realRoot, "sub"), 0o755); err != nil {
		t.Fatalf("mkdir: %v", err)
	}
	outside := t.TempDir()
	if err := os.WriteFile(filepath.Join(outside, "secret.txt"), []byte("secret"), 0o644); err != nil {
		t.Fatalf("write outside: %v", err)
	}
	if err := os.Symlink(outside, filepath.Join(realRoot, "link")); err != nil {
		t.Fatalf("symlink: %v", err)
	}
	if _, err := workspace.ResolvePath([]string{realRoot}, "sub/../../escape.txt", true); !errors.Is(err, workspace.ErrPathDenied) {
		t.Fatalf("expected traversal denial, got %v", err)
	}
	if _, err := workspace.ResolvePath([]string{realRoot}, "link/secret.txt", false); !errors.Is(err, workspace.ErrPathDenied) {
		t.Fatalf("expected symlink escape denial, got %v", err)
	}
	if _, err := workspace.ResolvePath([]string{realRoot}, ".git/config", true); !errors.Is(err, workspace.ErrPathDenied) {
		t.Fatalf("expected sensitive dir denial, got %v", err)
	}
	if resolved, err := workspace.ResolvePath([]string{realRoot}, "sub/new.txt", true); err != nil || !strings.HasPrefix(resolved, realRoot) {
		t.Fatalf("expected in-workspace path allowed, got %q err=%v", resolved, err)
	}
}

func TestInvariantPolicyRevisionStableAndMonotonic(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	defer store.Close()
	if _, err := store.OpenSession("ses_rev", []string{t.TempDir()}, "real"); err != nil {
		t.Fatalf("open session: %v", err)
	}
	base, _, _, _ := ehabi.FoldPolicy(store, "ses_rev", nil)
	if base != "pol.v2:ses_rev:-1" {
		t.Fatalf("unexpected initial revision: %s", base)
	}
	if _, err := store.Append("ses_rev", []eventstore.EventInput{{Type: "turn/start", Data: map[string]any{"turn": 1}}}); err != nil {
		t.Fatalf("append turn/start: %v", err)
	}
	unchanged, _, _, _ := ehabi.FoldPolicy(store, "ses_rev", nil)
	if unchanged != base {
		t.Fatalf("non-policy event must not move revision: %s -> %s", base, unchanged)
	}
	if _, err := store.Append("ses_rev", []eventstore.EventInput{{Type: "policy/set", Data: map[string]any{"key": "preset", "value": "plan"}}}); err != nil {
		t.Fatalf("append policy/set: %v", err)
	}
	next, preset, _, _ := ehabi.FoldPolicy(store, "ses_rev", nil)
	if next != "pol.v2:ses_rev:1" || preset != "plan" || next == base {
		t.Fatalf("policy event must advance revision: %s preset=%s", next, preset)
	}
	if stable, _, _, _ := ehabi.FoldPolicy(store, "ses_rev", nil); stable != next {
		t.Fatalf("revision must be stable across recomputation: %s vs %s", stable, next)
	}
}

func TestInvariantSavedRuleWildcardHardLimits(t *testing.T) {
	if spec.IsShellWildcardAllowed("*") || !spec.IsShellWildcardAllowed("npm *") {
		t.Fatal("shell wildcard hard limit mismatch")
	}
	if spec.IsWriteWildcardAllowed("*") || spec.IsWriteWildcardAllowed("**") || !spec.IsWriteWildcardAllowed("/ws/src/*") {
		t.Fatal("write wildcard hard limit mismatch")
	}
}

func TestInvariantRecoveryIdempotentAndReconciles(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	defer store.Close()
	dir := t.TempDir()
	appliedFile := filepath.Join(dir, "applied.txt")
	unappliedFile := filepath.Join(dir, "unapplied.txt")
	if err := os.WriteFile(appliedFile, []byte("after"), 0o644); err != nil {
		t.Fatalf("write applied: %v", err)
	}
	if err := os.WriteFile(unappliedFile, []byte("before"), 0o644); err != nil {
		t.Fatalf("write unapplied: %v", err)
	}
	if _, err := store.OpenSession("ses_rec", []string{dir}, "real"); err != nil {
		t.Fatalf("open session: %v", err)
	}
	if _, err := store.Append("ses_rec", []eventstore.EventInput{
		{Type: "turn/start", Data: map[string]any{"turn": 1}},
		{Type: "snapshot/created", Data: map[string]any{"snapshotId": "snap_ok"}},
		{Type: "effect/intent", Data: map[string]any{
			"effectId": "eff_w1", "kind": "FsWrite",
			"recovery": map[string]any{"files": []map[string]string{
				{"path": appliedFile, "beforeHash": workspace.SHA256Text("before"), "afterHash": workspace.SHA256Text("after")},
			}},
		}},
		{Type: "effect/intent", Data: map[string]any{
			"effectId": "eff_w2", "kind": "FsWrite",
			"recovery": map[string]any{"files": []map[string]string{
				{"path": unappliedFile, "beforeHash": workspace.SHA256Text("before"), "afterHash": workspace.SHA256Text("after")},
			}},
		}},
		{Type: "effect/intent", Data: map[string]any{"effectId": "eff_snap", "kind": "Snapshot", "recovery": map[string]any{"snapshotId": "snap_ok"}}},
		{Type: "approval/asked", Data: map[string]any{"approvalId": "apr_hang"}},
	}); err != nil {
		t.Fatalf("append recovery events: %v", err)
	}
	rep, err := ehabi.RecoverSession(store, "ses_rec")
	if err != nil {
		t.Fatalf("RecoverSession: %v", err)
	}
	if !rep.Recovered || rep.ClosedTurn == nil || *rep.ClosedTurn != 1 {
		t.Fatalf("unexpected recovery report: %+v", rep)
	}
	if len(rep.Outcomes) != 3 || rep.Outcomes[0].Status != "ok" || rep.Outcomes[1].Status != "not_applied" || rep.Outcomes[2].Status != "ok" {
		t.Fatalf("unexpected outcomes: %+v", rep.Outcomes)
	}
	if len(rep.ApprovalsClosed) != 1 || rep.ApprovalsClosed[0] != "apr_hang" || rep.NoticeInputID == "" {
		t.Fatalf("expected approval closed and notice queued: %+v", rep)
	}
	rep2, err := ehabi.RecoverSession(store, "ses_rec")
	if err != nil || rep2.Recovered || len(rep2.EventsAppended) != 0 {
		t.Fatalf("second recovery must be idempotent: %+v err=%v", rep2, err)
	}
}

func TestInvariantBlobStoreDedupQuotaAndDelete(t *testing.T) {
	s := blob.New(t.TempDir())
	s.SessionQuotaBytes = 16
	rec1, err := s.Put([]byte("hello world"), "job-output")
	if err != nil || rec1.Deduplicated || rec1.Size != 11 || !s.Has(rec1.Hash) {
		t.Fatalf("put 1 failed: %+v err=%v", rec1, err)
	}
	rec2, err := s.Put([]byte("hello world"), "job-output")
	if err != nil || !rec2.Deduplicated || rec2.Hash != rec1.Hash {
		t.Fatalf("dedup failed: %+v err=%v", rec2, err)
	}
	got, err := s.Get(rec1.Hash)
	if err != nil || string(got) != "hello world" {
		t.Fatalf("get failed: %q err=%v", got, err)
	}
	if _, err := s.Put([]byte("01234567890123456789"), "job-output"); !errors.Is(err, blob.ErrQuotaExceeded) {
		t.Fatalf("expected quota error, got %v", err)
	}
	if _, err := s.Get("../escape"); err == nil {
		t.Fatal("expected invalid hash rejection")
	}
	deleted, err := s.Delete(rec1.Hash)
	if err != nil || !deleted || s.Has(rec1.Hash) {
		t.Fatalf("delete failed: deleted=%v err=%v", deleted, err)
	}
}

func TestInvariantRevertProjectionHidesOnlyCommittedRanges(t *testing.T) {
	events := []spec.RevertEventLike{
		{Seq: 0, Type: "turn/start", Data: map[string]any{"turn": 1}},
		{Seq: 1, Type: "user/message", Data: map[string]any{}},
		{Seq: 2, Type: "assistant/message", Data: map[string]any{}},
		{Seq: 3, Type: "revert/staged", Data: map[string]any{"targetSeq": 1.0, "snapshotId": "s1"}},
		{Seq: 4, Type: "revert/committed", Data: map[string]any{"targetSeq": 1.0, "snapshotId": "s1"}},
		{Seq: 5, Type: "user/message", Data: map[string]any{}},
	}
	projected := spec.ProjectConversationEvents(events)
	visible := map[int]bool{}
	for _, ev := range projected {
		visible[ev.Seq] = true
	}
	for _, seq := range []int{0, 1, 5} {
		if !visible[seq] {
			t.Fatalf("expected seq %d visible", seq)
		}
	}
	if visible[2] {
		t.Fatal("expected seq 2 hidden by committed revert")
	}
}
