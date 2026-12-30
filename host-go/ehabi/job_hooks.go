package ehabi

import (
	"fmt"
	"time"

	"ruyi.local/host/blob"
	"ruyi.local/host/eventstore"
	"ruyi.local/host/jobs"
)

func jobNoticeKey(jobID, status string) string {
	return "job-notice:" + jobID + ":" + status
}

func jobNoticeText(jobID, status string, exitCode *int, outputBlob string) string {
	text := fmt.Sprintf("Background job %s finished with status %s", jobID, status)
	if exitCode != nil {
		text += fmt.Sprintf(" (exit code %d)", *exitCode)
	}
	if outputBlob != "" {
		text += fmt.Sprintf("; output: blob://%s", outputBlob)
	}
	return text
}

// AttachJobHooks persists background job lifecycle transitions and final output blobs.
func AttachJobHooks(store *eventstore.Store, m *jobs.Manager, blobs *blob.Store) {
	if store == nil || m == nil {
		return
	}
	m.SetHook(func(evt jobs.LifecycleEvent, sum jobs.JobSummary) {
		endedAt := time.Now().UnixMilli()
		if sum.EndedAt != nil {
			endedAt = *sum.EndedAt
		}
		switch evt {
		case jobs.LifecycleStarted:
			_ = store.InsertJob(eventstore.JobRecord{
				JobID: sum.JobID, SessionID: sum.SessionID, CallID: sum.CallID, Kind: sum.Kind,
				PGID: sum.PGID, Status: sum.Status, StartedAt: sum.StartedAt,
			})
			_, _ = store.Append(sum.SessionID, []eventstore.EventInput{{
				Type: "job/started",
				Data: map[string]any{"jobId": sum.JobID, "callId": sum.CallID, "kind": sum.Kind},
			}})
		case jobs.LifecycleExited, jobs.LifecycleKilled:
			status := sum.Status
			outputBlob := ""
			var outBytes []byte
			if blobs != nil {
				outBytes = m.OutputBytes(sum.JobID)
				if len(outBytes) > 0 {
					if rec, err := blobs.Put(outBytes, "job-output"); err == nil {
						outputBlob = rec.Hash
						m.SetOutputBlob(sum.JobID, outputBlob)
					}
				}
			}
			_ = store.FinishJob(sum.SessionID, sum.JobID, status, endedAt, sum.ExitCode, outputBlob)
			var data map[string]any
			eventType := "job/exited"
			if evt == jobs.LifecycleKilled {
				status = "killed"
				eventType = "job/killed"
				data = map[string]any{"jobId": sum.JobID, "reason": "killed"}
			} else {
				data = map[string]any{"jobId": sum.JobID}
				if sum.ExitCode != nil {
					data["exitCode"] = *sum.ExitCode
				}
				if status == "timed-out" {
					data["reason"] = "timeout"
				}
			}
			if outputBlob != "" {
				data["outputBlob"] = outputBlob
			}
			appended, err := store.Append(sum.SessionID, []eventstore.EventInput{{Type: eventType, Data: data}})
			if err == nil && outputBlob != "" && len(appended) > 0 {
				_ = store.RecordBlobRef(sum.SessionID, appended[0].Seq, outputBlob, int64(len(outBytes)), "job-output")
			}
			// Best-effort completion notice so the model sees the finished job on its next step.
			noticeText := jobNoticeText(sum.JobID, status, sum.ExitCode, outputBlob)
			_, _, _ = store.AdmitInputWithSource(
				sum.SessionID,
				"queue",
				"system",
				jobNoticeKey(sum.JobID, status),
				map[string]string{"text": noticeText},
				map[string]string{"kind": "job-notice", "jobId": sum.JobID},
			)
		}
	})
}
