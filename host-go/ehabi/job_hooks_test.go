package ehabi

import (
	"encoding/json"
	"strings"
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
	if err != nil || len(evs) != 9 {
		t.Fatalf("expected 6 job lifecycle events plus 3 admitted system inputs, got %d err=%v", len(evs), err)
	}
	lifecycleCounts := map[string]int{}
	lifecycleData := map[string]map[string]any{}
	for _, ev := range evs {
		if ev.Type != "job/started" && ev.Type != "job/exited" && ev.Type != "job/killed" {
			continue
		}
		lifecycleCounts[ev.Type]++
		var data map[string]any
		if err := json.Unmarshal(ev.Data, &data); err != nil {
			t.Fatalf("unmarshal %s event: %v", ev.Type, err)
		}
		if jobID, _ := data["jobId"].(string); jobID != "" && ev.Type != "job/started" {
			lifecycleData[jobID] = data
		}
	}
	if lifecycleCounts["job/started"] != 3 || lifecycleCounts["job/exited"] != 2 || lifecycleCounts["job/killed"] != 1 {
		t.Fatalf("expected 3 job lifecycle pairs (3 started, 2 exited, 1 killed), got %+v", lifecycleCounts)
	}
	exitData := lifecycleData["job_exit"]
	if exitData == nil || exitData["exitCode"] != float64(0) || exitData["outputBlob"] == nil {
		t.Fatalf("expected job/exited for job_exit with exitCode and outputBlob, got %+v", exitData)
	}
	timeoutData := lifecycleData["job_to"]
	if timeoutData == nil || timeoutData["reason"] != "timeout" || timeoutData["exitCode"] != float64(-1) {
		t.Fatalf("expected job/exited for job_to with timeout reason and exitCode, got %+v", timeoutData)
	}
	killedData := lifecycleData["job_kill"]
	if killedData == nil || killedData["reason"] != "killed" {
		t.Fatalf("expected job/killed for job_kill, got %+v", killedData)
	}
	outputBlob, _ := exitData["outputBlob"].(string)
	if outputBlob == "" {
		t.Fatalf("expected outputBlob on job_exit, got %+v", exitData)
	}
	rows, err := store.ListJobs("ses_jh")
	if err != nil || len(rows) != 3 {
		t.Fatalf("expected 3 persisted job rows, got %d err=%v", len(rows), err)
	}
	refs, err := store.ReferencedBlobHashes()
	if err != nil || len(refs) != 1 || !refs[outputBlob] {
		t.Fatalf("expected blob_ref recorded for job_exit output %q, got %+v err=%v", outputBlob, refs, err)
	}

	inputs, err := store.ListInputs("ses_jh", "admitted")
	if err != nil || len(inputs) != 3 {
		t.Fatalf("expected 3 admitted job-notice system inputs, got %+v err=%v", inputs, err)
	}
	notices := map[string]eventstore.InputRecord{}
	for _, in := range inputs {
		if in.Kind != "system" || in.Delivery != "queue" {
			t.Fatalf("expected queued system input, got kind=%q delivery=%q", in.Kind, in.Delivery)
		}
		var src map[string]any
		if err := json.Unmarshal(in.Source, &src); err != nil {
			t.Fatalf("unmarshal source %q: %v", string(in.Source), err)
		}
		if src["kind"] != "job-notice" {
			t.Fatalf("expected source kind job-notice, got %+v", src)
		}
		jobID, _ := src["jobId"].(string)
		if jobID == "" {
			t.Fatalf("expected source jobId, got %+v", src)
		}
		notices[jobID] = in
	}
	noticeText := func(t *testing.T, jobID string) string {
		t.Helper()
		in, ok := notices[jobID]
		if !ok {
			t.Fatalf("missing notice for %s in %+v", jobID, inputs)
		}
		var content struct {
			Text string `json:"text"`
		}
		if err := json.Unmarshal(in.Content, &content); err != nil {
			t.Fatalf("unmarshal content for %s: %v", jobID, err)
		}
		return content.Text
	}

	exitText := noticeText(t, "job_exit")
	if !strings.Contains(exitText, "job_exit") || !strings.Contains(exitText, "exited") || !strings.Contains(exitText, "0") || !strings.Contains(exitText, "blob://"+outputBlob) {
		t.Fatalf("expected job_exit notice to include jobId, status, exit code and blob://%s, got %q", outputBlob, exitText)
	}
	timeoutText := noticeText(t, "job_to")
	if !strings.Contains(timeoutText, "job_to") || !strings.Contains(timeoutText, "timed-out") || !strings.Contains(timeoutText, "-1") {
		t.Fatalf("expected job_to notice to include jobId, timed-out status and exit code, got %q", timeoutText)
	}
	if strings.Contains(timeoutText, "blob://") {
		t.Fatalf("expected no blob ref in job_to notice without output, got %q", timeoutText)
	}
	killedText := noticeText(t, "job_kill")
	if !strings.Contains(killedText, "job_kill") || !strings.Contains(killedText, "killed") {
		t.Fatalf("expected job_kill notice to include jobId and killed status, got %q", killedText)
	}

	// Idempotency: re-admitting the deterministic notice key keeps the original input.
	dupRec, dup, err := store.AdmitInputWithSource("ses_jh", "queue", "system", jobNoticeKey("job_exit", "exited"), map[string]string{"text": "duplicate"}, map[string]string{"kind": "job-notice", "jobId": "job_exit"})
	if err != nil || !dup || dupRec.InputID != notices["job_exit"].InputID || !strings.Contains(string(dupRec.Content), "job_exit") {
		t.Fatalf("expected duplicate notice to return original input, got %+v dup=%v err=%v", dupRec, dup, err)
	}
	inputsAfter, err := store.ListInputs("ses_jh", "admitted")
	if err != nil || len(inputsAfter) != 3 {
		t.Fatalf("expected duplicate notice not to add an input, got %d err=%v", len(inputsAfter), err)
	}
}
