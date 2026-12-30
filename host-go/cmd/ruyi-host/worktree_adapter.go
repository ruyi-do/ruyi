package main

import (
	"ruyi.local/host/httpapi"
	"ruyi.local/host/snapshot"
)

// shadowWorktreeService adapts snapshot.ShadowGit's worktree lifecycle to the
// httpapi.WorktreeService port. httpapi must not import snapshot (guard A2),
// so the adapter lives in the command package next to the wiring.
type shadowWorktreeService struct{ snaps *snapshot.ShadowGit }

func toHTTPWorktreeStatus(st snapshot.WorktreeStatus) httpapi.WorktreeStatus {
	return httpapi.WorktreeStatus{
		SessionID:    st.SessionID,
		Path:         st.Path,
		RepoRoot:     st.RepoRoot,
		Branch:       st.Branch,
		BaseBranch:   st.BaseBranch,
		Dirty:        st.Dirty,
		ChangedCount: st.ChangedCount,
		Ahead:        st.Ahead,
		Behind:       st.Behind,
		Exists:       st.Exists,
	}
}

func (a shadowWorktreeService) AddWorktree(sessionID, repoRoot, baseBranch string) (httpapi.WorktreeStatus, error) {
	st, err := a.snaps.AddWorktree(sessionID, repoRoot, baseBranch)
	return toHTTPWorktreeStatus(st), err
}

func (a shadowWorktreeService) GetWorktreeStatus(sessionID string) (httpapi.WorktreeStatus, error) {
	st, err := a.snaps.WorktreeStatus(sessionID)
	return toHTTPWorktreeStatus(st), err
}

func (a shadowWorktreeService) WorktreeList() ([]httpapi.WorktreeStatus, error) {
	list, err := a.snaps.ListWorktrees()
	if err != nil {
		return nil, err
	}
	out := make([]httpapi.WorktreeStatus, 0, len(list))
	for _, st := range list {
		out = append(out, toHTTPWorktreeStatus(st))
	}
	return out, nil
}

func (a shadowWorktreeService) RemoveWorktree(sessionID string, force bool) error {
	return a.snaps.RemoveWorktree(sessionID, force)
}

// CommitWorkspace adapts snapshot.ShadowGit.CommitWorkspace to httpapi.GitService.
func (a shadowWorktreeService) CommitWorkspace(sessionID, workspaceRoot, message string, paths []string) (httpapi.GitCommitResult, error) {
	res, err := a.snaps.CommitWorkspace(sessionID, workspaceRoot, message, paths)
	if err != nil {
		return httpapi.GitCommitResult{}, err
	}
	return httpapi.GitCommitResult{
		Commit:  res.Commit,
		Branch:  res.Branch,
		Message: res.Message,
		Files:   res.Files,
	}, nil
}

// MergeWorktree adapts snapshot.ShadowGit.MergeWorktree to httpapi.GitService.
func (a shadowWorktreeService) MergeWorktree(sessionID, message string) (httpapi.GitMergeResult, error) {
	res, err := a.snaps.MergeWorktree(sessionID, message)
	if err != nil {
		return httpapi.GitMergeResult{}, err
	}
	return httpapi.GitMergeResult{
		Merged:     res.Merged,
		Commit:     res.Commit,
		Branch:     res.Branch,
		BaseBranch: res.BaseBranch,
		Message:    res.Message,
	}, nil
}
