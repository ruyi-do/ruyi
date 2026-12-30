package ehabi

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"syscall"
	"time"

	"ruyi.local/host/eventstore"
	"ruyi.local/host/executil"
	"ruyi.local/host/snapshot"
	"ruyi.local/host/workspace"
)

type RecoveryOutcome struct {
	EffectID string `json:"effectId"`
	Kind     string `json:"kind"`
	Status   string `json:"status"`
	Reason   string `json:"reason,omitempty"`
}

type RecoveryOptions struct {
	AutoRestoreSnapshots bool
}

type RecoveryReport struct {
	SessionID       string            `json:"sessionId"`
	Recovered       bool              `json:"recovered"`
	ClosedTurn      *int              `json:"closedTurn,omitempty"`
	Outcomes        []RecoveryOutcome `json:"outcomes"`
	ApprovalsClosed []string          `json:"approvalsClosed"`
	JobsReconciled  []string          `json:"jobsReconciled"`
	AutoRestored    []string          `json:"autoRestored,omitempty"`
	EventsAppended  []int             `json:"eventsAppended"`
	NoticeInputID   string            `json:"noticeInputId,omitempty"`
}

func currentFileSHA256(path string) string {
	data, err := os.ReadFile(path)
	if err != nil {
		return ""
	}
	sum := sha256.Sum256(data)
	return hex.EncodeToString(sum[:])
}

func reconcileFsWrite(data map[string]any, roots []string) (string, string) {
	rec, _ := data["recovery"].(map[string]any)
	rawFiles, _ := rec["files"].([]any)
	type fEntry struct{ path, beforeHash, afterHash string }
	var files []fEntry
	for _, item := range rawFiles {
		m, ok := item.(map[string]any)
		if !ok {
			continue
		}
		p, ok1 := m["path"].(string)
		bh, ok2 := m["beforeHash"].(string)
		ah, ok3 := m["afterHash"].(string)
		if ok1 && ok2 && ok3 {
			files = append(files, fEntry{path: p, beforeHash: bh, afterHash: ah})
		}
	}
	if len(files) == 0 {
		return "unknown", "FsWrite intent has no recovery.files hashes"
	}
	if len(roots) == 0 {
		return "unknown", "FsWrite recovery has no workspace roots configured"
	}
	allAfter, allBefore := true, true
	var conflicts []string
	for _, f := range files {
		resolved, rErr := workspace.ResolvePath(roots, f.path, false)
		if rErr != nil {
			return "unknown", "FsWrite recovery path outside workspace: " + f.path
		}
		cur := currentFileSHA256(resolved)
		if cur != f.afterHash {
			allAfter = false
		}
		if cur != f.beforeHash {
			allBefore = false
		}
		if cur != f.beforeHash && cur != f.afterHash {
			conflicts = append(conflicts, f.path)
		}
	}
	if allAfter {
		return "ok", ""
	}
	if allBefore {
		return "not_applied", ""
	}
	if len(conflicts) > 0 {
		return "unknown", "FsWrite conflict on " + strings.Join(conflicts, ", ")
	}
	return "unknown", "FsWrite content matches neither hash on some files"
}

func reconcileEffect(data map[string]any, snapshotIDs map[string]bool, roots []string) (string, string) {
	kind, _ := data["kind"].(string)
	if kind == "" {
		kind = "unknown"
	}
	switch kind {
	case "FsWrite":
		return reconcileFsWrite(data, roots)
	case "AskPermission", "AskUser":
		return "cancelled", ""
	case "Snapshot":
		rec, _ := data["recovery"].(map[string]any)
		sid, _ := rec["snapshotId"].(string)
		if sid != "" && snapshotIDs[sid] {
			return "ok", ""
		}
		return "unknown", "Snapshot intent has no matching snapshot/created event"
	case "ShellExec":
		capMap, _ := data["capability"].(map[string]any)
		resList, _ := capMap["resources"].([]any)
		cmd := ""
		if len(resList) > 0 {
			cmd, _ = resList[0].(string)
		}
		if cmd != "" {
			return "unknown", "ShellExec may have executed: " + cmd
		}
		return "unknown", "ShellExec may have executed"
	case "LLMCall":
		return "unknown", "LLMCall may have been billed"
	case "NetFetch":
		return "unknown", "NetFetch may have reached the external service"
	case "FsRead":
		return "unknown", "FsRead outcome is unknown; re-request in the next step if needed"
	case "LspQuery":
		return "unknown", "LspQuery outcome is unknown"
	default:
		return "unknown", kind + " outcome is unknown"
	}
}

// RecoverSession performs append-only, idempotent crash reconciliation (§2.4).
// It never re-dispatches effects and leaves workspace files untouched by default.
func RecoverSession(store *eventstore.Store, sessionID string) (RecoveryReport, error) {
	return RecoverSessionWithOptions(store, sessionID, nil, RecoveryOptions{})
}

func conflictedFsWritePaths(data map[string]any, roots []string) []string {
	rec, _ := data["recovery"].(map[string]any)
	rawFiles, _ := rec["files"].([]any)
	if len(rawFiles) == 0 || len(roots) == 0 {
		return nil
	}
	root := roots[0]
	var out []string
	for _, item := range rawFiles {
		m, ok := item.(map[string]any)
		if !ok {
			continue
		}
		p, ok1 := m["path"].(string)
		bh, ok2 := m["beforeHash"].(string)
		ah, ok3 := m["afterHash"].(string)
		if !ok1 || !ok2 || !ok3 {
			continue
		}
		resolved, rErr := workspace.ResolvePath(roots, p, false)
		if rErr != nil {
			continue
		}
		cur := currentFileSHA256(resolved)
		if cur != bh && cur != ah {
			if rel, err := filepath.Rel(root, resolved); err == nil && rel != "." && rel != ".." && !strings.HasPrefix(rel, ".."+string(filepath.Separator)) && !filepath.IsAbs(rel) {
				out = append(out, filepath.ToSlash(rel))
			}
		}
	}
	return out
}

func latestPreSnapshot(store *eventstore.Store, sessionID string) (eventstore.SnapshotRecord, bool) {
	snaps, err := store.ListSnapshots(sessionID)
	if err != nil {
		return eventstore.SnapshotRecord{}, false
	}
	for i := len(snaps) - 1; i >= 0; i-- {
		if snaps[i].Phase == "pre" {
			return snaps[i], true
		}
	}
	return eventstore.SnapshotRecord{}, false
}

// RecoverSessionWithOptions performs append-only crash reconciliation and, when
// opts.AutoRestoreSnapshots is true, restores conflicted FsWrite paths from the
// latest pre-step shadow-git snapshot.
func RecoverSessionWithOptions(store *eventstore.Store, sessionID string, snaps *snapshot.ShadowGit, opts RecoveryOptions) (RecoveryReport, error) {
	report := RecoveryReport{
		SessionID:       sessionID,
		Outcomes:        []RecoveryOutcome{},
		ApprovalsClosed: []string{},
		JobsReconciled:  []string{},
		EventsAppended:  []int{},
	}
	if store == nil || sessionID == "" {
		return report, nil
	}
	events, err := store.ReadAfter(sessionID, -1)
	if err != nil {
		return report, err
	}
	var roots []string
	if ses, ok, sErr := store.GetSession(sessionID); sErr != nil {
		return report, sErr
	} else if ok {
		roots = ses.WorkspaceRoots
	}

	type intentRec struct {
		effectID string
		data     map[string]any
	}
	var intents []intentRec
	seenOutcomes := map[string]bool{}
	snapshotIDs := map[string]bool{}
	askedApprovals := []string{}
	decidedApprovals := map[string]bool{}
	openTurn := -1
	lastSeq := -1

	for _, ev := range events {
		lastSeq = ev.Seq
		var data map[string]any
		if json.Unmarshal(ev.Data, &data) != nil {
			continue
		}
		switch ev.Type {
		case "turn/start":
			if t, ok := data["turn"].(float64); ok {
				openTurn = int(t)
			}
		case "turn/end":
			if t, ok := data["turn"].(float64); ok && int(t) == openTurn {
				openTurn = -1
			}
		case "effect/intent":
			if eid, ok := data["effectId"].(string); ok && eid != "" {
				intents = append(intents, intentRec{effectID: eid, data: data})
			}
		case "effect/outcome":
			if eid, ok := data["effectId"].(string); ok && eid != "" {
				seenOutcomes[eid] = true
			}
		case "snapshot/created":
			if sid, ok := data["snapshotId"].(string); ok && sid != "" {
				snapshotIDs[sid] = true
			}
		case "approval/asked":
			if aid, ok := data["approvalId"].(string); ok && aid != "" {
				askedApprovals = append(askedApprovals, aid)
			}
		case "approval/decided":
			if aid, ok := data["approvalId"].(string); ok && aid != "" {
				decidedApprovals[aid] = true
			}
		}
	}

	var toAppend []eventstore.EventInput
	for _, it := range intents {
		if seenOutcomes[it.effectID] {
			continue
		}
		status, reason := reconcileEffect(it.data, snapshotIDs, roots)
		kind, _ := it.data["kind"].(string)
		outData := map[string]any{
			"effectId":   it.effectID,
			"status":     status,
			"reconciled": true,
		}
		if reason != "" {
			outData["reason"] = reason
		}
		if opts.AutoRestoreSnapshots && snaps != nil && kind == "FsWrite" && status == "unknown" && len(roots) > 0 {
			if paths := conflictedFsWritePaths(it.data, roots); len(paths) > 0 {
				if preSnap, ok := latestPreSnapshot(store, sessionID); ok {
					restored, deleted, rErr := snaps.RestorePaths(sessionID, roots[0], preSnap.RepoOID, paths)
					if rErr == nil && (len(restored) > 0 || len(deleted) > 0) {
						outData["autoRestored"] = true
						outData["snapshotId"] = preSnap.SnapshotID
						outData["restoredPaths"] = append(append([]string(nil), restored...), deleted...)
						report.AutoRestored = append(report.AutoRestored, outData["restoredPaths"].([]string)...)
					}
				}
			}
		}
		toAppend = append(toAppend, eventstore.EventInput{Type: "effect/outcome", Data: outData})
		report.Outcomes = append(report.Outcomes, RecoveryOutcome{
			EffectID: it.effectID,
			Kind:     kind,
			Status:   status,
			Reason:   reason,
		})
	}
	for _, aid := range askedApprovals {
		if decidedApprovals[aid] {
			continue
		}
		toAppend = append(toAppend, eventstore.EventInput{
			Type: "approval/decided",
			Data: map[string]any{"approvalId": aid, "outcome": "cancelled"},
		})
		report.ApprovalsClosed = append(report.ApprovalsClosed, aid)
	}
	if openTurn >= 0 {
		t := openTurn
		report.ClosedTurn = &t
		toAppend = append(toAppend, eventstore.EventInput{
			Type: "turn/end",
			Data: map[string]any{"turn": openTurn, "reason": "interrupted"},
		})
	}
	// Background jobs left 'running' across a host restart belong to dead processes:
	// mark them unknown, terminate leftover process groups, and notify via a job/exited event.
	if jobRows, jErr := store.ListJobs(sessionID); jErr == nil {
		nowMs := time.Now().UnixMilli()
		for _, row := range jobRows {
			if row.Status != "running" {
				continue
			}
			if executil.SafePGID(row.PGID) {
				executil.KillGroup(row.PGID, syscall.SIGTERM)
			}
			blobHash := ""
			if row.OutputBlob != nil {
				blobHash = *row.OutputBlob
			}
			_ = store.FinishJob(sessionID, row.JobID, "unknown", nowMs, nil, blobHash)
			toAppend = append(toAppend, eventstore.EventInput{
				Type: "job/exited",
				Data: map[string]any{"jobId": row.JobID, "reason": "host_restart"},
			})
			report.JobsReconciled = append(report.JobsReconciled, row.JobID)
		}
	}
	if len(toAppend) == 0 {
		return report, nil
	}
	appended, err := store.Append(sessionID, toAppend)
	if err != nil {
		return report, err
	}
	report.Recovered = true
	for _, ev := range appended {
		report.EventsAppended = append(report.EventsAppended, ev.Seq)
	}

	noticeText := fmt.Sprintf("Session recovered after interruption: %d effect(s) reconciled, %d approval(s) cancelled, %d background job(s) marked unknown",
		len(report.Outcomes), len(report.ApprovalsClosed), len(report.JobsReconciled))
	if report.ClosedTurn != nil {
		noticeText += fmt.Sprintf(", turn %d closed as interrupted", *report.ClosedTurn)
	}
	in, _, admErr := store.AdmitInputWithSource(sessionID, "queue", "system", fmt.Sprintf("recovery:%s:%d", sessionID, lastSeq), map[string]string{
		"text": noticeText,
	}, map[string]string{"kind": "recovery-notice"})
	if admErr == nil {
		report.NoticeInputID = in.InputID
	}
	return report, nil
}
