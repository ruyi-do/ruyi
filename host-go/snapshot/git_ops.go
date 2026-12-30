package snapshot

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"
)

// Git operation sentinel errors. HTTP handlers translate these to status codes.
var (
	ErrGitInvalidMessage  = errors.New("INVALID_MESSAGE")
	ErrGitNothingToCommit = errors.New("NOTHING_TO_COMMIT")
	ErrGitNothingToMerge  = errors.New("NOTHING_TO_MERGE")
	ErrGitMainDirty       = errors.New("MAIN_WORKTREE_DIRTY")
	ErrGitNotOnBaseBranch = errors.New("NOT_ON_BASE_BRANCH")
	ErrGitMergeConflict   = errors.New("MERGE_CONFLICT")
)

// GitCommitResult describes a host-controlled commit of workspace changes.
type GitCommitResult struct {
	Commit  string   `json:"commit"`
	Branch  string   `json:"branch,omitempty"`
	Message string   `json:"message"`
	Files   []string `json:"files"`
}

// GitMergeResult describes a host-controlled merge of a managed worktree branch
// back into its recorded base branch.
type GitMergeResult struct {
	Merged     bool   `json:"merged"`
	Commit     string `json:"commit,omitempty"`
	Branch     string `json:"branch,omitempty"`
	BaseBranch string `json:"baseBranch,omitempty"`
	Message    string `json:"message,omitempty"`
}

func (s *ShadowGit) gitTimeout() time.Duration {
	if s.GitTimeout > 0 {
		return s.GitTimeout
	}
	return defaultGitTimeout
}

// userGit runs git against dir with the caller's git identity config, while
// ignoring any inherited GIT_DIR/GIT_WORK_TREE and disabling repository hooks.
// Hooks are arbitrary executable code; user-initiated commits/merges in Ruyi
// must not silently execute them.
func (s *ShadowGit) userGit(dir string, args ...string) ([]byte, error) {
	ctx, cancel := context.WithTimeout(context.Background(), s.gitTimeout())
	defer cancel()
	bin := s.GitBinary
	if bin == "" {
		bin = "git"
	}
	full := append([]string{"-C", dir, "-c", "core.hooksPath=/dev/null"}, args...)
	cmd := exec.CommandContext(ctx, bin, full...)
	env := []string{
		"PATH=" + os.Getenv("PATH"),
		"HOME=" + os.Getenv("HOME"),
		"TMPDIR=" + os.Getenv("TMPDIR"),
		"GIT_TERMINAL_PROMPT=0",
		"GIT_OPTIONAL_LOCKS=0",
	}
	if x := os.Getenv("XDG_CONFIG_HOME"); x != "" {
		env = append(env, "XDG_CONFIG_HOME="+x)
	}
	cmd.Env = env
	var stdout, stderr bytes.Buffer
	cmd.Stdout = &stdout
	cmd.Stderr = &stderr
	if err := cmd.Run(); err != nil {
		return stdout.Bytes(), fmt.Errorf("git %s failed: %s", strings.Join(args, " "), strings.TrimSpace(stderr.String()))
	}
	return stdout.Bytes(), nil
}

// identityArgs supplies a deterministic fallback identity only when the user's
// git config does not define one, so commits work in fresh repositories too.
func (s *ShadowGit) identityArgs(dir string) []string {
	args := []string{}
	if out, err := s.userGit(dir, "config", "user.name"); err != nil || strings.TrimSpace(string(out)) == "" {
		args = append(args, "-c", "user.name=ruyi")
	}
	if out, err := s.userGit(dir, "config", "user.email"); err != nil || strings.TrimSpace(string(out)) == "" {
		args = append(args, "-c", "user.email=ruyi@localhost")
	}
	return args
}

func (s *ShadowGit) resolveGitTop(workspaceRoot string) (top, prefix string, err error) {
	workspaceRoot = strings.TrimSpace(workspaceRoot)
	if workspaceRoot == "" {
		return "", "", fmt.Errorf("%w: empty workspace root", ErrNotGitRepo)
	}
	realWS, err := filepath.EvalSymlinks(workspaceRoot)
	if err != nil {
		return "", "", fmt.Errorf("%w: %v", ErrNotGitRepo, err)
	}
	out, err := s.userGit(realWS, "rev-parse", "--show-toplevel")
	if err != nil {
		return "", "", fmt.Errorf("%w: %v", ErrNotGitRepo, err)
	}
	realTop, err := filepath.EvalSymlinks(strings.TrimSpace(string(out)))
	if err != nil {
		return "", "", fmt.Errorf("%w: %v", ErrNotGitRepo, err)
	}
	rel, err := filepath.Rel(realTop, realWS)
	if err != nil || rel == ".." || strings.HasPrefix(rel, ".."+string(filepath.Separator)) {
		return "", "", fmt.Errorf("%w: workspace is outside repository", ErrNotGitRepo)
	}
	if rel == "." {
		rel = ""
	}
	return realTop, filepath.ToSlash(rel), nil
}

// CommitWorkspace stages and commits workspace changes. When paths is empty
// every change under the session workspace root is committed; otherwise only
// the listed workspace-relative paths are staged and committed. Unrelated
// staged changes outside the pathspec are left untouched.
func (s *ShadowGit) CommitWorkspace(sessionID, workspaceRoot, message string, paths []string) (GitCommitResult, error) {
	_ = sessionID
	message = strings.TrimSpace(message)
	if message == "" || len(message) > 8192 {
		return GitCommitResult{}, fmt.Errorf("%w: commit message is required (max 8192 bytes)", ErrGitInvalidMessage)
	}
	top, prefix, err := s.resolveGitTop(workspaceRoot)
	if err != nil {
		return GitCommitResult{}, err
	}
	specs := make([]string, 0, len(paths)+1)
	if len(paths) == 0 {
		if prefix == "" {
			specs = append(specs, ".")
		} else {
			specs = append(specs, prefix)
		}
	} else {
		seen := map[string]bool{}
		for _, raw := range paths {
			rel, ok := safeRelPath(strings.TrimSpace(raw))
			if !ok {
				return GitCommitResult{}, fmt.Errorf("%w: invalid path %q", ErrPathDenied, raw)
			}
			full := rel
			if prefix != "" {
				full = prefix + "/" + rel
			}
			if !seen[full] {
				seen[full] = true
				specs = append(specs, full)
			}
		}
	}
	addArgs := append([]string{"add", "-A", "--"}, specs...)
	if _, err := s.userGit(top, addArgs...); err != nil {
		return GitCommitResult{}, fmt.Errorf("GIT_ADD_FAILED: %v", err)
	}
	diffArgs := append([]string{"diff", "--cached", "--name-only", "-z", "--"}, specs...)
	stagedOut, err := s.userGit(top, diffArgs...)
	if err != nil {
		return GitCommitResult{}, fmt.Errorf("GIT_STATUS_FAILED: %v", err)
	}
	files := make([]string, 0)
	for _, part := range strings.Split(string(stagedOut), "\x00") {
		if p := strings.TrimSpace(part); p != "" {
			files = append(files, p)
		}
	}
	if len(files) == 0 {
		return GitCommitResult{}, fmt.Errorf("%w: no staged changes under %s", ErrGitNothingToCommit, strings.Join(specs, ", "))
	}
	commitArgs := append(s.identityArgs(top), "commit", "-m", message, "--")
	commitArgs = append(commitArgs, specs...)
	if _, err := s.userGit(top, commitArgs...); err != nil {
		return GitCommitResult{}, fmt.Errorf("GIT_COMMIT_FAILED: %v", err)
	}
	hashOut, err := s.userGit(top, "rev-parse", "HEAD")
	if err != nil {
		return GitCommitResult{}, fmt.Errorf("GIT_COMMIT_FAILED: %v", err)
	}
	branch := ""
	if out, bErr := s.userGit(top, "symbolic-ref", "--short", "-q", "HEAD"); bErr == nil {
		branch = strings.TrimSpace(string(out))
	}
	return GitCommitResult{
		Commit:  strings.TrimSpace(string(hashOut)),
		Branch:  branch,
		Message: message,
		Files:   files,
	}, nil
}

// MergeWorktree merges a clean, committed managed worktree branch back into
// the base branch recorded when the worktree was created. The main repository
// must be on that base branch and have no uncommitted changes. Conflicts are
// detected with merge-tree before touching the main worktree; if the real
// merge still fails it is aborted.
func (s *ShadowGit) MergeWorktree(sessionID, message string) (GitMergeResult, error) {
	if !validWorktreeSessionID(sessionID) {
		return GitMergeResult{}, fmt.Errorf("%w: invalid session id", ErrWorktreeInvalid)
	}
	meta, ok := s.readWorktreeMeta(sessionID)
	if !ok {
		return GitMergeResult{}, ErrWorktreeNotFound
	}
	st, err := s.WorktreeStatus(sessionID)
	if err != nil {
		return GitMergeResult{}, err
	}
	if !st.Exists {
		return GitMergeResult{}, ErrWorktreeNotFound
	}
	if st.Dirty {
		return GitMergeResult{}, fmt.Errorf("%w: %d uncommitted change(s) in worktree; commit them first", ErrWorktreeDirty, st.ChangedCount)
	}
	base := strings.TrimSpace(meta.BaseBranch)
	if base == "" || base == "HEAD" {
		return GitMergeResult{}, fmt.Errorf("%w: worktree base branch is not a named branch", ErrWorktreeInvalid)
	}
	if strings.HasPrefix(base, "-") || strings.HasPrefix(meta.Branch, "-") {
		return GitMergeResult{}, fmt.Errorf("%w: invalid branch name", ErrWorktreeInvalid)
	}
	mainDirty, err := s.worktreeGit(meta.RepoRoot, "status", "--porcelain=v1")
	if err != nil {
		return GitMergeResult{}, err
	}
	if strings.TrimSpace(string(mainDirty)) != "" {
		return GitMergeResult{}, fmt.Errorf("%w: main repository has uncommitted changes", ErrGitMainDirty)
	}
	curOut, err := s.worktreeGit(meta.RepoRoot, "rev-parse", "--abbrev-ref", "HEAD")
	if err != nil {
		return GitMergeResult{}, err
	}
	if cur := strings.TrimSpace(string(curOut)); cur != base {
		return GitMergeResult{}, fmt.Errorf("%w: main repository is on %q, expected %q", ErrGitNotOnBaseBranch, cur, base)
	}
	aheadOut, err := s.worktreeGit(meta.RepoRoot, "rev-list", "--count", base+".."+meta.Branch)
	if err != nil {
		return GitMergeResult{}, err
	}
	if strings.TrimSpace(string(aheadOut)) == "0" {
		return GitMergeResult{}, fmt.Errorf("%w: branch %s has no commits ahead of %s", ErrGitNothingToMerge, meta.Branch, base)
	}
	if _, err := s.worktreeGit(meta.RepoRoot, "merge-tree", "--write-tree", "--no-messages", base, meta.Branch); err != nil {
		return GitMergeResult{}, fmt.Errorf("%w: %v", ErrGitMergeConflict, err)
	}
	msg := strings.TrimSpace(message)
	if msg == "" {
		msg = fmt.Sprintf("Merge worktree branch %s into %s", meta.Branch, base)
	}
	if len(msg) > 8192 {
		return GitMergeResult{}, fmt.Errorf("%w: merge message exceeds 8192 bytes", ErrGitInvalidMessage)
	}
	mergeArgs := append(s.identityArgs(meta.RepoRoot), "merge", "--no-ff", "-m", msg, meta.Branch)
	if _, err := s.userGit(meta.RepoRoot, mergeArgs...); err != nil {
		_, _ = s.userGit(meta.RepoRoot, "merge", "--abort")
		return GitMergeResult{}, fmt.Errorf("GIT_MERGE_FAILED: %v", err)
	}
	hashOut, err := s.userGit(meta.RepoRoot, "rev-parse", "HEAD")
	if err != nil {
		return GitMergeResult{}, fmt.Errorf("GIT_MERGE_FAILED: %v", err)
	}
	return GitMergeResult{
		Merged:     true,
		Commit:     strings.TrimSpace(string(hashOut)),
		Branch:     meta.Branch,
		BaseBranch: base,
		Message:    msg,
	}, nil
}
