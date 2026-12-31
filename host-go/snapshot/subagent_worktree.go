package snapshot

import (
	"fmt"
	"regexp"
	"strings"
)

var validSubagentIDRe = regexp.MustCompile(`^[A-Za-z0-9][A-Za-z0-9_-]{0,47}$`)

// SubagentWorktreeID returns the managed worktree identifier for a subagent
// scoped to sessionID. Both segments are strictly validated to prevent path
// traversal or collisions with regular session worktrees.
func SubagentWorktreeID(sessionID, subID string) (string, error) {
	sid := strings.TrimSpace(sessionID)
	sub := strings.TrimSpace(subID)
	if !validWorktreeSessionID(sid) || strings.Contains(sid, "__sub__") {
		return "", fmt.Errorf("%w: invalid session id", ErrWorktreeInvalid)
	}
	if !validSubagentIDRe.MatchString(sub) {
		return "", fmt.Errorf("%w: invalid subagent id", ErrWorktreeInvalid)
	}
	return sid + "__sub__" + sub, nil
}

// AddSubagentWorktree creates an isolated git worktree and branch for a single
// write-mode subagent invocation under the host-managed worktree root.
func (s *ShadowGit) AddSubagentWorktree(sessionID, subID, repoRoot string) (WorktreeStatus, error) {
	wtID, err := SubagentWorktreeID(sessionID, subID)
	if err != nil {
		return WorktreeStatus{}, err
	}
	return s.AddWorktree(wtID, repoRoot, "")
}

// CommitAndMergeSubagentWorktree commits any uncommitted changes in the
// subagent's worktree, merges its branch back into the recorded base branch
// (with merge-tree pre-check and automatic abort on conflict), and optionally
// removes the worktree and branch afterwards.
func (s *ShadowGit) CommitAndMergeSubagentWorktree(sessionID, subID, message string, removeAfter bool) (GitMergeResult, error) {
	wtID, err := SubagentWorktreeID(sessionID, subID)
	if err != nil {
		return GitMergeResult{}, err
	}
	st, err := s.WorktreeStatus(wtID)
	if err != nil {
		return GitMergeResult{}, err
	}
	if !st.Exists {
		return GitMergeResult{}, ErrWorktreeNotFound
	}
	msg := strings.TrimSpace(message)
	if msg == "" {
		msg = fmt.Sprintf("subagent(%s): apply changes", subID)
	}
	if st.Dirty {
		if _, err := s.CommitWorkspace(wtID, st.Path, msg, nil); err != nil {
			return GitMergeResult{}, err
		}
	}
	res, err := s.MergeWorktree(wtID, msg)
	if err != nil {
		return GitMergeResult{}, err
	}
	if removeAfter {
		_ = s.RemoveWorktree(wtID, true)
	}
	return res, nil
}

// RemoveSubagentWorktree deletes a subagent's managed worktree and branch.
// When force is true, uncommitted changes are discarded (used for cleanup after
// a failed or canceled subagent).
func (s *ShadowGit) RemoveSubagentWorktree(sessionID, subID string, force bool) error {
	wtID, err := SubagentWorktreeID(sessionID, subID)
	if err != nil {
		return err
	}
	return s.RemoveWorktree(wtID, force)
}
