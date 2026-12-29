package ehabi

import (
	"testing"

	"ruyi.local/host/blob"
	"ruyi.local/host/eventstore"
	"ruyi.local/host/jobs"
)

func TestAttachJobHooksPersistsLifecycleAndBlobs(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	defer store.Close()
	if _, err := store.OpenSession("ses_jh", []string{t.TempDir()}, "real"); err != nil {
		t.Fatalf("open session: %v", err)
	}
	blobs := blob.New(t.TempDir())
	mgr := jobs.NewManager()
	AttachJobHooks(nil, nil, nil) // nil-safe no-op
	AttachJobHooks(store, mgr, blobs)

	j1, err := mgr.Register("job_exit", "ses_jh", "shell", 991001, nil)
	if err != nil {
		t.Fatalf("register j1: %v", err)
	}
	j1.SetCallID("call_1")
	j1.AppendOutput([]byte("job output bytes"), 1024)
	mgr.MarkDone("job_exit", 0)

	if _, err := mgr.Register("job_to", "ses_jh", "shell", 991002, nil); err != nil {
		t.Fatalf("register j2: %v", err)
	}
	mgr.MarkTimedOut("job_to", -1)

	if _, err := mgr.Register("job_kill", "ses_jh", "pty", 991003, nil); err != nil {
		t.Fatalf("register j3: %v", err)
	}
	mgr.Kill("job_kill")

	evs, err := store.ReadAfter("ses_jh", -1)
	if err != nil || len(evs) != 6 {
		t.Fatalf("expected 6 job lifecycle events, got %d err=%v", len(evs), err)
	}
	rows, err := store.ListJobs("ses_jh")
	if err != nil || len(rows) != 3 {
		t.Fatalf("expected 3 persisted job rows, got %d err=%v", len(rows), err)
	}
	refs, err := store.ReferencedBlobHashes()
	if err != nil || len(refs) != 1 {
		t.Fatalf("expected 1 blob_ref recorded for job_exit output, got %+v err=%v", refs, err)
	}
}
