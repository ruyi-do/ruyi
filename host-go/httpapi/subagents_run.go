package httpapi

import (
	"encoding/json"
	"net/http"

	"ruyi.local/host/ehabi"
)

func (s *Server) handleSubagentsRun(w http.ResponseWriter, r *http.Request) {
	ses, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return
	}
	var req ehabi.ParallelSubagentsRequest
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<20)).Decode(&req); err != nil {
		writeError(w, http.StatusBadRequest, "INVALID_BODY", "body must be a JSON object with tasks")
		return
	}
	if len(req.Tasks) == 0 {
		writeError(w, http.StatusBadRequest, "INVALID_TASKS", "tasks must not be empty")
		return
	}
	if len(req.Tasks) > 16 {
		writeError(w, http.StatusBadRequest, "INVALID_TASKS", "at most 16 tasks per batch")
		return
	}
	wtManager, _ := s.snapshots.(ehabi.SubagentWorktreeManager)
	resp, err := ehabi.RunParallelSubagentsWithWorktrees(
		r.Context(),
		s.store,
		s.providers,
		wtManager,
		ses.WorkspaceRoots,
		ses.SessionID,
		req,
	)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "SUBAGENT_RUN_FAILED", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, resp)
}
