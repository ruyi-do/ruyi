package ehabi

import (
	"time"

	"ruyi.local/host/eventstore"
	"ruyi.local/host/jobs"
)

// AttachJobHooks persists background job lifecycle transitions into the append-only log and job table.
func AttachJobHooks(store *eventstore.Store, m *jobs.Manager) {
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
		case jobs.LifecycleExited:
			_ = store.FinishJob(sum.SessionID, sum.JobID, sum.Status, endedAt, sum.ExitCode, "")
			data := map[string]any{"jobId": sum.JobID}
			if sum.ExitCode != nil {
				data["exitCode"] = *sum.ExitCode
			}
			if sum.Status == "timed-out" {
				data["reason"] = "timeout"
			}
			_, _ = store.Append(sum.SessionID, []eventstore.EventInput{{Type: "job/exited", Data: data}})
		case jobs.LifecycleKilled:
			_ = store.FinishJob(sum.SessionID, sum.JobID, "killed", endedAt, nil, "")
			_, _ = store.Append(sum.SessionID, []eventstore.EventInput{{
				Type: "job/killed",
				Data: map[string]any{"jobId": sum.JobID, "reason": "killed"},
			}})
		}
	})
}
