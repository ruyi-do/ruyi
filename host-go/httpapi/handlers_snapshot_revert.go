package httpapi

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"os/exec"
	"path/filepath"
	"sort"
	"strings"
	"time"

	"ruyi.local/host/blob"
	"ruyi.local/host/eventstore"
)

func (s *Server) handleListSnapshots(w http.ResponseWriter, r *http.Request) {
	ses, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return
	}
	snaps, err := s.store.ListSnapshots(ses.SessionID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"snapshots": snaps})
}

func (s *Server) handleSnapshotDiff(w http.ResponseWriter, r *http.Request) {
	ses, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return
	}
	fromID := strings.TrimSpace(r.URL.Query().Get("from"))
	toID := strings.TrimSpace(r.URL.Query().Get("to"))
	scope := strings.TrimSpace(r.URL.Query().Get("scope"))
	if scope == "worktree" || toID == "worktree" {
		worktree := s.revertWorktree(ses)
		if worktree == "" {
			writeError(w, http.StatusConflict, "WORKSPACE_UNAVAILABLE", "session has no workspace root for worktree diff")
			return
		}
		ctx, cancel := context.WithTimeout(r.Context(), 20*time.Second)
		defer cancel()
		diffCmd := exec.CommandContext(ctx, "git", "-C", worktree, "diff", "--no-color", "--no-ext-diff", "--unified=3", "HEAD")
		rawDiff, err := diffCmd.Output()
		if err != nil {
			if ctx.Err() != nil {
				writeError(w, http.StatusGatewayTimeout, "DIFF_TIMEOUT", "git diff timed out")
				return
			}
			writeError(w, http.StatusConflict, "NOT_A_GIT_REPO", "workspace is not a git repository with a HEAD commit")
			return
		}
		nameCmd := exec.CommandContext(ctx, "git", "-C", worktree, "diff", "--name-only", "HEAD")
		nameOut, _ := nameCmd.Output()
		paths := []string{}
		for _, line := range strings.Split(strings.TrimSpace(string(nameOut)), "\n") {
			if t := strings.TrimSpace(line); t != "" {
				paths = append(paths, t)
			}
		}
		untrackedCmd := exec.CommandContext(ctx, "git", "-C", worktree, "ls-files", "--others", "--exclude-standard")
		untrackedOut, _ := untrackedCmd.Output()
		for _, line := range strings.Split(strings.TrimSpace(string(untrackedOut)), "\n") {
			if t := strings.TrimSpace(line); t != "" {
				paths = append(paths, t)
			}
		}
		diffText := string(rawDiff)
		truncated := false
		if len(diffText) > 1<<20 {
			diffText = diffText[:1<<20]
			truncated = true
		}
		sort.Strings(paths)
		writeJSON(w, http.StatusOK, map[string]any{
			"fromSnapshotId": "HEAD",
			"toSnapshotId":   "WORKTREE",
			"scope":          "worktree",
			"paths":          paths,
			"diff":           diffText,
			"truncated":      truncated,
		})
		return
	}
	if s.snapshots == nil {
		writeError(w, http.StatusConflict, "SNAPSHOTS_UNAVAILABLE", "snapshot service is not configured")
		return
	}
	if fromID == "" {
		writeError(w, http.StatusBadRequest, "INVALID_QUERY", "from snapshotId is required")
		return
	}
	fromRec, found, err := s.store.GetSnapshot(ses.SessionID, fromID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	if !found {
		writeError(w, http.StatusNotFound, "SNAPSHOT_NOT_FOUND", "unknown from snapshot")
		return
	}
	var toRec eventstore.SnapshotRecord
	if toID != "" {
		rec, found, err := s.store.GetSnapshot(ses.SessionID, toID)
		if err != nil {
			writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
			return
		}
		if !found {
			writeError(w, http.StatusNotFound, "SNAPSHOT_NOT_FOUND", "unknown to snapshot")
			return
		}
		toRec = rec
	} else {
		snaps, err := s.store.ListSnapshots(ses.SessionID)
		if err != nil {
			writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
			return
		}
		if len(snaps) == 0 {
			writeError(w, http.StatusNotFound, "SNAPSHOT_NOT_FOUND", "no snapshots recorded")
			return
		}
		toRec = snaps[len(snaps)-1]
	}
	worktree := s.revertWorktree(ses)
	if worktree == "" {
		writeError(w, http.StatusConflict, "WORKSPACE_UNAVAILABLE", "session has no workspace root for snapshot diff")
		return
	}
	paths, err := s.snapshots.DiffPaths(ses.SessionID, worktree, fromRec.RepoOID, toRec.RepoOID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "DIFF_FAILED", "diff snapshots: "+err.Error())
		return
	}
	diffText, truncated, err := s.snapshots.DiffUnified(ses.SessionID, worktree, fromRec.RepoOID, toRec.RepoOID, 1<<20)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "DIFF_FAILED", "unified diff: "+err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"fromSnapshotId": fromRec.SnapshotID,
		"toSnapshotId":   toRec.SnapshotID,
		"paths":          paths,
		"diff":           diffText,
		"truncated":      truncated,
	})
}

func (s *Server) handleBlobsGC(w http.ResponseWriter, r *http.Request) {
	if s.blobs == nil {
		writeJSON(w, http.StatusOK, blob.GCReport{Deleted: []string{}})
		return
	}
	var body struct {
		DryRun bool `json:"dryRun"`
	}
	if !decodeJSONBody(w, r, 1<<20, &body, true) {
		return
	}
	referenced := map[string]bool{}
	if s.store != nil {
		if ref, err := s.store.ReferencedBlobHashes(); err == nil {
			referenced = ref
		}
	}
	report, err := s.blobs.CollectGarbage(referenced, body.DryRun)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "BLOB_GC_ERROR", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, report)
}

func (s *Server) handleSnapshotsGC(w http.ResponseWriter, r *http.Request) {
	ses, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return
	}
	var body struct {
		RetainSteps int `json:"retainSteps"`
	}
	if !decodeJSONBody(w, r, 1<<20, &body, true) {
		return
	}
	retain := body.RetainSteps
	if retain <= 0 {
		retain = 10
	}
	snaps, err := s.store.ListSnapshots(ses.SessionID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	reverts, _ := s.store.ListReverts(ses.SessionID)
	pinned := map[string]bool{}
	for _, rv := range reverts {
		pinned[rv.SnapshotID] = true
		if rv.RedoSnapshotID != nil {
			pinned[*rv.RedoSnapshotID] = true
		}
	}
	deleted := []string{}
	if len(snaps) > retain {
		for _, sn := range snaps[:len(snaps)-retain] {
			if pinned[sn.SnapshotID] {
				continue
			}
			if s.store.DeleteSnapshot(ses.SessionID, sn.SnapshotID) == nil {
				deleted = append(deleted, sn.SnapshotID)
			}
		}
	}
	writeJSON(w, http.StatusOK, map[string]any{"ok": true, "scanned": len(snaps), "deleted": deleted, "retainSteps": retain})
}

func (s *Server) handleListReverts(w http.ResponseWriter, r *http.Request) {
	ses, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return
	}
	reverts, err := s.store.ListReverts(ses.SessionID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"reverts": reverts})
}

func (s *Server) snapshotForTarget(sid string, targetSeq int) (eventstore.SnapshotRecord, bool, error) {
	events, err := s.store.ReadAfter(sid, -1)
	if err != nil {
		return eventstore.SnapshotRecord{}, false, err
	}
	var snapID string
	for _, ev := range events {
		if ev.Seq > targetSeq {
			break
		}
		if ev.Type != "snapshot/created" {
			continue
		}
		var data struct {
			SnapshotID string `json:"snapshotId"`
		}
		if json.Unmarshal(ev.Data, &data) == nil && data.SnapshotID != "" {
			snapID = data.SnapshotID
		}
	}
	if snapID == "" {
		return eventstore.SnapshotRecord{}, false, nil
	}
	return s.store.GetSnapshot(sid, snapID)
}

func (s *Server) revertWorktree(ses eventstore.SessionSummary) string {
	if len(ses.WorkspaceRoots) > 0 {
		return ses.WorkspaceRoots[0]
	}
	if len(s.defaultRoots) > 0 {
		return s.defaultRoots[0]
	}
	return ""
}

func (s *Server) handleStageRevert(w http.ResponseWriter, r *http.Request) {
	ses, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return
	}
	var body struct {
		TargetSeq  int      `json:"targetSeq"`
		SnapshotID string   `json:"snapshotId"`
		Paths      []string `json:"paths"`
	}
	if !decodeJSONBody(w, r, 1<<20, &body, false) {
		return
	}
	if body.SnapshotID == "" && body.TargetSeq < 0 {
		writeError(w, http.StatusBadRequest, "INVALID_BODY", "stage revert requires snapshotId or targetSeq >= 0")
		return
	}
	var snap eventstore.SnapshotRecord
	if body.SnapshotID != "" {
		rec, found, err := s.store.GetSnapshot(ses.SessionID, body.SnapshotID)
		if err != nil {
			writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
			return
		}
		if !found {
			writeError(w, http.StatusNotFound, "SNAPSHOT_NOT_FOUND", "unknown snapshot")
			return
		}
		snap = rec
	} else {
		rec, found, err := s.snapshotForTarget(ses.SessionID, body.TargetSeq)
		if err != nil {
			writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
			return
		}
		if !found {
			writeError(w, http.StatusNotFound, "SNAPSHOT_NOT_FOUND", "no snapshot recorded at or before targetSeq")
			return
		}
		snap = rec
	}
	rec := eventstore.RevertRecord{SessionID: ses.SessionID, TargetSeq: body.TargetSeq, SnapshotID: snap.SnapshotID, Status: "staged"}
	restored, deleted := []string{}, []string{}
	if s.snapshots != nil && s.store != nil {
		worktree := s.revertWorktree(ses)
		if worktree == "" {
			writeError(w, http.StatusConflict, "WORKSPACE_UNAVAILABLE", "session has no workspace root for file revert")
			return
		}
		redoOid, err := s.snapshots.CreateSnapshot(ses.SessionID, worktree, fmt.Sprintf("revert redo before target %d", body.TargetSeq))
		if err != nil {
			writeError(w, http.StatusInternalServerError, "REVERT_FAILED", "capture redo snapshot: "+err.Error())
			return
		}
		redoID := fmt.Sprintf("snap_redo_%d", time.Now().UnixNano())
		if err := s.store.InsertSnapshot(eventstore.SnapshotRecord{SnapshotID: redoID, SessionID: ses.SessionID, Turn: 0, Step: 0, Phase: "redo", RepoOID: redoOid}); err != nil {
			writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
			return
		}
		rec.RedoSnapshotID = &redoID
		paths, err := s.snapshots.DiffPaths(ses.SessionID, worktree, snap.RepoOID, redoOid)
		if err != nil {
			writeError(w, http.StatusInternalServerError, "REVERT_FAILED", "diff snapshots: "+err.Error())
			return
		}
		if len(body.Paths) > 0 {
			changed := make(map[string]bool, len(paths))
			for _, pth := range paths {
				changed[strings.TrimPrefix(filepath.Clean(pth), "./")] = true
			}
			filtered := make([]string, 0, len(body.Paths))
			seen := map[string]bool{}
			for _, rawPath := range body.Paths {
				clean := strings.TrimPrefix(filepath.ToSlash(filepath.Clean(strings.TrimSpace(rawPath))), "./")
				if clean == "" || clean == "." || strings.HasPrefix(clean, "../") || strings.HasPrefix(clean, "/") {
					writeError(w, http.StatusBadRequest, "INVALID_PATH", "paths must be workspace-relative without traversal")
					return
				}
				if changed[clean] && !seen[clean] {
					seen[clean] = true
					filtered = append(filtered, clean)
				}
			}
			if len(filtered) == 0 {
				writeError(w, http.StatusBadRequest, "NO_MATCHING_PATHS", "none of the requested paths differ from the target snapshot")
				return
			}
			paths = filtered
		}
		if len(paths) > 0 {
			restored, deleted, err = s.snapshots.RestorePaths(ses.SessionID, worktree, snap.RepoOID, paths)
			if err != nil {
				writeError(w, http.StatusInternalServerError, "REVERT_FAILED", "restore snapshot: "+err.Error())
				return
			}
		}
	}
	if err := s.store.UpsertRevert(rec); err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	stagedData := map[string]any{"targetSeq": body.TargetSeq, "snapshotId": snap.SnapshotID}
	if len(body.Paths) > 0 {
		stagedData["paths"] = body.Paths
	}
	if _, err := s.store.Append(ses.SessionID, []eventstore.EventInput{
		{Type: "revert/staged", Data: stagedData},
	}); err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"ok": true, "revert": rec, "restored": restored, "deleted": deleted})
}

func (s *Server) handleCommitRevert(w http.ResponseWriter, r *http.Request) {
	s.transitionRevert(w, r, "committed", "revert/committed")
}

func (s *Server) handleCancelRevert(w http.ResponseWriter, r *http.Request) {
	s.transitionRevert(w, r, "cancelled", "revert/cancelled")
}

func (s *Server) transitionRevert(w http.ResponseWriter, r *http.Request, nextStatus, eventType string) {
	ses, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return
	}
	var body struct {
		TargetSeq *int `json:"targetSeq"`
	}
	if !decodeJSONBody(w, r, 1<<20, &body, true) {
		return
	}
	reverts, err := s.store.ListReverts(ses.SessionID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	var chosen *eventstore.RevertRecord
	for i := len(reverts) - 1; i >= 0; i-- {
		if reverts[i].Status != "staged" {
			continue
		}
		if body.TargetSeq != nil && reverts[i].TargetSeq != *body.TargetSeq {
			continue
		}
		cp := reverts[i]
		chosen = &cp
		break
	}
	if chosen == nil {
		writeError(w, http.StatusNotFound, "REVERT_NOT_FOUND", "no matching staged revert")
		return
	}
	restored, deleted := []string{}, []string{}
	if nextStatus == "cancelled" && s.snapshots != nil && s.store != nil && chosen.RedoSnapshotID != nil {
		worktree := s.revertWorktree(ses)
		if worktree != "" {
			redoRec, found, gErr := s.store.GetSnapshot(ses.SessionID, *chosen.RedoSnapshotID)
			if gErr == nil && found {
				curOid, cErr := s.snapshots.CreateSnapshot(ses.SessionID, worktree, "revert cancel current")
				if cErr == nil {
					paths, dErr := s.snapshots.DiffPaths(ses.SessionID, worktree, redoRec.RepoOID, curOid)
					if dErr == nil && len(paths) > 0 {
						restored, deleted, err = s.snapshots.RestorePaths(ses.SessionID, worktree, redoRec.RepoOID, paths)
						if err != nil {
							writeError(w, http.StatusInternalServerError, "REVERT_FAILED", "restore redo snapshot: "+err.Error())
							return
						}
					}
				}
			}
		}
	}
	chosen.Status = nextStatus
	if err := s.store.UpsertRevert(*chosen); err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	if _, err := s.store.Append(ses.SessionID, []eventstore.EventInput{
		{Type: eventType, Data: map[string]any{"targetSeq": chosen.TargetSeq, "snapshotId": chosen.SnapshotID}},
	}); err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"ok": true, "revert": chosen, "restored": restored, "deleted": deleted})
}
