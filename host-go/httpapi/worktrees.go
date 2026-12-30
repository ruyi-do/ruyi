package httpapi

import (
	"crypto/rand"
	"encoding/hex"
	"fmt"
	"net/http"
	"strings"
	"time"

	"ruyi.local/host/eventstore"
)

// WorktreeStatus is the HTTP view of a session-scoped git worktree.
type WorktreeStatus struct {
	SessionID    string `json:"sessionId"`
	Path         string `json:"path"`
	RepoRoot     string `json:"repoRoot,omitempty"`
	Branch       string `json:"branch"`
	BaseBranch   string `json:"baseBranch,omitempty"`
	Dirty        bool   `json:"dirty"`
	ChangedCount int    `json:"changedCount"`
	Ahead        int    `json:"ahead"`
	Behind       int    `json:"behind"`
	Exists       bool   `json:"exists"`
}

// WorktreeService is the git worktree lifecycle port used by the HTTP transport layer.
type WorktreeService interface {
	AddWorktree(sessionID, repoRoot, baseBranch string) (WorktreeStatus, error)
	GetWorktreeStatus(sessionID string) (WorktreeStatus, error)
	WorktreeList() ([]WorktreeStatus, error)
	RemoveWorktree(sessionID string, force bool) error
}

// createSessionWorktreeResponse flattens the session summary and adds the
// freshly created worktree descriptor without changing SessionSummary itself.
type createSessionWorktreeResponse struct {
	eventstore.SessionSummary
	Worktree *WorktreeStatus `json:"worktree,omitempty"`
}

func newSessionID() string {
	var b [8]byte
	if _, err := rand.Read(b[:]); err != nil {
		return fmt.Sprintf("ses_%d", time.Now().UnixNano())
	}
	return "ses_" + hex.EncodeToString(b[:])
}

// writeWorktreeError maps the snapshot worktree sentinels to HTTP status codes.
func writeWorktreeError(w http.ResponseWriter, err error) {
	msg := err.Error()
	switch {
	case strings.Contains(msg, "WORKTREE_DIRTY"):
		writeError(w, http.StatusConflict, "WORKTREE_DIRTY", msg)
	case strings.Contains(msg, "WORKTREE_NOT_FOUND"):
		writeError(w, http.StatusNotFound, "WORKTREE_NOT_FOUND", msg)
	case strings.Contains(msg, "NOT_A_GIT_REPO"):
		writeError(w, http.StatusBadRequest, "NOT_A_GIT_REPO", msg)
	case strings.Contains(msg, "INVALID_WORKTREE"):
		writeError(w, http.StatusBadRequest, "INVALID_WORKTREE", msg)
	default:
		writeError(w, http.StatusInternalServerError, "WORKTREE_ERROR", msg)
	}
}

func isWorktreeNotFound(err error) bool {
	return err != nil && strings.Contains(err.Error(), "WORKTREE_NOT_FOUND")
}

// handleGetWorktree reports the branch, dirty count and ahead/behind for a session worktree.
func (s *Server) handleGetWorktree(w http.ResponseWriter, r *http.Request) {
	ses, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return
	}
	if s.worktrees == nil {
		writeError(w, http.StatusServiceUnavailable, "WORKTREES_UNAVAILABLE", "worktree service is not configured")
		return
	}
	st, err := s.worktrees.GetWorktreeStatus(ses.SessionID)
	if err != nil {
		writeWorktreeError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, st)
}

// handleRemoveWorktree safely removes a session worktree; dirty worktrees are
// refused unless force is explicitly set.
func (s *Server) handleRemoveWorktree(w http.ResponseWriter, r *http.Request) {
	ses, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return
	}
	if s.worktrees == nil {
		writeError(w, http.StatusServiceUnavailable, "WORKTREES_UNAVAILABLE", "worktree service is not configured")
		return
	}
	var body struct {
		Force bool `json:"force"`
	}
	if !decodeJSONBody(w, r, 1<<20, &body, true) {
		return
	}
	if err := s.worktrees.RemoveWorktree(ses.SessionID, body.Force); err != nil {
		writeWorktreeError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"ok": true, "removed": ses.SessionID})
}

// handleListWorktrees lists every live managed session worktree.
func (s *Server) handleListWorktrees(w http.ResponseWriter, r *http.Request) {
	if s.worktrees == nil {
		writeJSON(w, http.StatusOK, map[string]any{"worktrees": []WorktreeStatus{}})
		return
	}
	list, err := s.worktrees.WorktreeList()
	if err != nil {
		writeError(w, http.StatusInternalServerError, "WORKTREE_ERROR", err.Error())
		return
	}
	if list == nil {
		list = []WorktreeStatus{}
	}
	writeJSON(w, http.StatusOK, map[string]any{"worktrees": list})
}
