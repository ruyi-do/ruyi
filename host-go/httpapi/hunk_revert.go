package httpapi

import (
	"net/http"
	"strings"

	"ruyi.local/host/eventstore"
)

// handleRevertHunk applies a single-hunk reverse patch to a workspace file
// through the host instead of the desktop client shelling out to git.
// Request body: {"path": "<workspace-relative path>", "patch": "<unified diff>"}.
func (s *Server) handleRevertHunk(w http.ResponseWriter, r *http.Request) {
	ses, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return
	}
	var body struct {
		Path  string `json:"path"`
		Patch string `json:"patch"`
	}
	if !decodeJSONBody(w, r, 1<<20, &body, false) {
		return
	}
	relPath := strings.TrimSpace(body.Path)
	if relPath == "" {
		writeError(w, http.StatusBadRequest, "INVALID_PATH", "path is required")
		return
	}
	if strings.TrimSpace(body.Patch) == "" {
		writeError(w, http.StatusBadRequest, "INVALID_PATCH", "patch is required")
		return
	}
	if s.snapshots == nil {
		writeError(w, http.StatusConflict, "SNAPSHOTS_UNAVAILABLE", "snapshot service is not configured")
		return
	}
	worktree := s.revertWorktree(ses)
	if worktree == "" {
		writeError(w, http.StatusConflict, "WORKSPACE_UNAVAILABLE", "session has no workspace root for hunk revert")
		return
	}
	simulate := ses.Mode == "dry-run" || ses.Mode == "replay"
	applied, simulated, beforeHash, afterHash, err := s.snapshots.RevertHunk(
		ses.SessionID, worktree, relPath, body.Patch, simulate,
	)
	if err != nil {
		msg := err.Error()
		if strings.Contains(msg, "PATH_DENIED") {
			writeError(w, http.StatusBadRequest, "PATH_DENIED", msg)
			return
		}
		writeError(w, http.StatusBadRequest, "PATCH_FAILED", msg)
		return
	}
	if !simulated && s.store != nil {
		// Best-effort audit trail: record the hunk revert as an event.
		if _, aErr := s.store.Append(ses.SessionID, []eventstore.EventInput{{
			Type: "revert/hunk",
			Data: map[string]any{
				"path":       relPath,
				"applied":    applied,
				"beforeHash": beforeHash,
				"afterHash":  afterHash,
			},
		}}); aErr != nil {
			writeError(w, http.StatusInternalServerError, "STORE_ERROR", aErr.Error())
			return
		}
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"ok":         true,
		"path":       relPath,
		"applied":    applied,
		"simulated":  simulated,
		"beforeHash": beforeHash,
		"afterHash":  afterHash,
	})
}
