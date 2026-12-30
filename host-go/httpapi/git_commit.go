package httpapi

import (
	"net/http"
	"strings"

	"ruyi.local/host/ehabi"
	"ruyi.local/host/eventstore"
)

// GitService is the host-controlled git commit/merge port used by the HTTP
// transport layer. The concrete implementation lives in host-go/snapshot and
// is adapted in cmd/ruyi-host (httpapi must not import snapshot, guard A2).
type GitService interface {
	CommitWorkspace(sessionID, workspaceRoot, message string, paths []string) (GitCommitResult, error)
	MergeWorktree(sessionID, message string) (GitMergeResult, error)
}

// GitCommitResult is the HTTP view of a host-controlled workspace commit.
type GitCommitResult struct {
	Commit  string   `json:"commit"`
	Branch  string   `json:"branch,omitempty"`
	Message string   `json:"message"`
	Files   []string `json:"files"`
}

// GitMergeResult is the HTTP view of a worktree handoff merge.
type GitMergeResult struct {
	Merged     bool   `json:"merged"`
	Commit     string `json:"commit,omitempty"`
	Branch     string `json:"branch,omitempty"`
	BaseBranch string `json:"baseBranch,omitempty"`
	Message    string `json:"message,omitempty"`
}

func writeGitError(w http.ResponseWriter, err error) {
	msg := err.Error()
	switch {
	case strings.Contains(msg, "INVALID_MESSAGE"):
		writeError(w, http.StatusBadRequest, "INVALID_MESSAGE", msg)
	case strings.Contains(msg, "PATH_DENIED"):
		writeError(w, http.StatusBadRequest, "PATH_DENIED", msg)
	case strings.Contains(msg, "NOT_A_GIT_REPO"):
		writeError(w, http.StatusBadRequest, "NOT_A_GIT_REPO", msg)
	case strings.Contains(msg, "NOTHING_TO_COMMIT"):
		writeError(w, http.StatusConflict, "NOTHING_TO_COMMIT", msg)
	case strings.Contains(msg, "NOTHING_TO_MERGE"):
		writeError(w, http.StatusConflict, "NOTHING_TO_MERGE", msg)
	case strings.Contains(msg, "MAIN_WORKTREE_DIRTY"):
		writeError(w, http.StatusConflict, "MAIN_WORKTREE_DIRTY", msg)
	case strings.Contains(msg, "NOT_ON_BASE_BRANCH"):
		writeError(w, http.StatusConflict, "NOT_ON_BASE_BRANCH", msg)
	case strings.Contains(msg, "MERGE_CONFLICT"):
		writeError(w, http.StatusConflict, "MERGE_CONFLICT", msg)
	case strings.Contains(msg, "GIT_MERGE_FAILED"):
		writeError(w, http.StatusConflict, "GIT_MERGE_FAILED", msg)
	case strings.Contains(msg, "WORKTREE_DIRTY"):
		writeError(w, http.StatusConflict, "WORKTREE_DIRTY", msg)
	case strings.Contains(msg, "WORKTREE_NOT_FOUND"):
		writeError(w, http.StatusNotFound, "WORKTREE_NOT_FOUND", msg)
	case strings.Contains(msg, "INVALID_WORKTREE"):
		writeError(w, http.StatusBadRequest, "INVALID_WORKTREE", msg)
	default:
		writeError(w, http.StatusInternalServerError, "GIT_ERROR", msg)
	}
}

// requireGitSession resolves a real-mode session with a workspace root for
// host-controlled git operations. Dry-run/replay sessions never touch the
// working tree.
func (s *Server) requireGitSession(w http.ResponseWriter, r *http.Request) (eventstore.SessionSummary, string, bool) {
	ses, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return eventstore.SessionSummary{}, "", false
	}
	if s.git == nil {
		writeError(w, http.StatusServiceUnavailable, "GIT_UNAVAILABLE", "git service is not configured")
		return eventstore.SessionSummary{}, "", false
	}
	if ses.Mode == ehabi.ModeDryRun || ses.Mode == ehabi.ModeReplay {
		writeError(w, http.StatusConflict, "SESSION_READ_ONLY", "git operations require a real-mode session")
		return eventstore.SessionSummary{}, "", false
	}
	root := s.revertWorktree(ses)
	if root == "" {
		writeError(w, http.StatusConflict, "WORKSPACE_UNAVAILABLE", "session has no workspace root")
		return eventstore.SessionSummary{}, "", false
	}
	return ses, root, true
}

// appendGitAudit appends a best-effort audit event; the git operation has
// already succeeded, so a store failure is surfaced as a warning field instead
// of turning a completed commit into an apparent failure.
func (s *Server) appendGitAudit(sessionID, eventType string, data map[string]any) string {
	if s.store == nil {
		return ""
	}
	if _, err := s.store.Append(sessionID, []eventstore.EventInput{{Type: eventType, Data: data}}); err != nil {
		return err.Error()
	}
	return ""
}

// handleGitCommit stages and commits selected workspace-relative paths (or the
// whole session workspace when paths is empty) through the host.
func (s *Server) handleGitCommit(w http.ResponseWriter, r *http.Request) {
	ses, root, ok := s.requireGitSession(w, r)
	if !ok {
		return
	}
	var body struct {
		Message string   `json:"message"`
		Paths   []string `json:"paths"`
	}
	if !decodeJSONBody(w, r, 1<<20, &body, false) {
		return
	}
	res, err := s.git.CommitWorkspace(ses.SessionID, root, body.Message, body.Paths)
	if err != nil {
		writeGitError(w, err)
		return
	}
	auditErr := s.appendGitAudit(ses.SessionID, "git/committed", map[string]any{
		"commit":  res.Commit,
		"branch":  res.Branch,
		"message": res.Message,
		"files":   res.Files,
	})
	resp := map[string]any{
		"ok":      true,
		"commit":  res.Commit,
		"branch":  res.Branch,
		"message": res.Message,
		"files":   res.Files,
	}
	if auditErr != "" {
		resp["auditError"] = auditErr
	}
	writeJSON(w, http.StatusOK, resp)
}

// handleWorktreeMerge merges the session's committed worktree branch back into
// its base branch. Conflicts and dirty repositories are rejected before the
// main worktree is touched.
func (s *Server) handleWorktreeMerge(w http.ResponseWriter, r *http.Request) {
	ses, _, ok := s.requireGitSession(w, r)
	if !ok {
		return
	}
	var body struct {
		Message string `json:"message"`
	}
	if !decodeJSONBody(w, r, 1<<20, &body, true) {
		return
	}
	res, err := s.git.MergeWorktree(ses.SessionID, body.Message)
	if err != nil {
		writeGitError(w, err)
		return
	}
	auditErr := s.appendGitAudit(ses.SessionID, "git/merged", map[string]any{
		"commit":     res.Commit,
		"branch":     res.Branch,
		"baseBranch": res.BaseBranch,
		"message":    res.Message,
	})
	resp := map[string]any{
		"ok":         true,
		"merged":     res.Merged,
		"commit":     res.Commit,
		"branch":     res.Branch,
		"baseBranch": res.BaseBranch,
		"message":    res.Message,
	}
	if auditErr != "" {
		resp["auditError"] = auditErr
	}
	writeJSON(w, http.StatusOK, resp)
}
