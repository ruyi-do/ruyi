package snapshot

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"time"
)

// Worktree lifecycle sentinel errors. HTTP handlers translate these to status codes.
var (
	ErrWorktreeNotFound = errors.New("WORKTREE_NOT_FOUND")
	ErrWorktreeDirty    = errors.New("WORKTREE_DIRTY")
	ErrNotGitRepo       = errors.New("NOT_A_GIT_REPO")
	ErrWorktreeInvalid  = errors.New("INVALID_WORKTREE")
)

// WorktreeStatus describes a session-scoped git worktree under the host worktree root.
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

// worktreeMeta is persisted next to the worktree root so status/ahead-behind survive restarts.
type worktreeMeta struct {
	SessionID  string `json:"sessionId"`
	RepoRoot   string `json:"repoRoot"`
	Branch     string `json:"branch"`
	BaseBranch string `json:"baseBranch,omitempty"`
	BaseCommit string `json:"baseCommit,omitempty"`
	CreatedAt  int64  `json:"createdAt"`
}

func (s *ShadowGit) worktreeRootDir() string {
	if s.WorktreeRoot != "" {
		return s.WorktreeRoot
	}
	if s.RootDir != "" {
		return filepath.Join(filepath.Dir(s.RootDir), "worktrees")
	}
	return filepath.Join(os.TempDir(), "ruyi-worktrees")
}

func (s *ShadowGit) worktreeMetaDir() string {
	return filepath.Join(s.worktreeRootDir(), ".meta")
}

func (s *ShadowGit) worktreeDir(sessionID string) string {
	return filepath.Join(s.worktreeRootDir(), sessionID)
}

func validWorktreeSessionID(id string) bool {
	if id == "" || id == "." || id == ".." || strings.HasPrefix(id, ".") {
		return false
	}
	for i := 0; i < len(id); i++ {
		c := id[i]
		if c == '/' || c == '\\' || c == 0 || c < 0x20 {
			return false
		}
	}
	return true
}

// worktreeGit runs git without the shadow-git repo/index environment, scoped with -C dir.
func (s *ShadowGit) worktreeGit(dir string, args ...string) ([]byte, error) {
	ctx, cancel := context.WithTimeout(context.Background(), defaultGitTimeout)
	defer cancel()
	bin := s.GitBinary
	if bin == "" {
		bin = "git"
	}
	cmd := exec.CommandContext(ctx, bin, append([]string{"-C", dir}, args...)...)
	cmd.Env = []string{
		"PATH=" + os.Getenv("PATH"),
		"GIT_CONFIG_NOSYSTEM=1",
		"GIT_CONFIG_GLOBAL=/dev/null",
		"GIT_TERMINAL_PROMPT=0",
		"GIT_OPTIONAL_LOCKS=0",
		"GIT_AUTHOR_NAME=ruyi",
		"GIT_AUTHOR_EMAIL=ruyi@localhost",
		"GIT_COMMITTER_NAME=ruyi",
		"GIT_COMMITTER_EMAIL=ruyi@localhost",
	}
	var stdout, stderr bytes.Buffer
	cmd.Stdout = &stdout
	cmd.Stderr = &stderr
	if err := cmd.Run(); err != nil {
		return stdout.Bytes(), fmt.Errorf("git %s failed: %s", strings.Join(args, " "), strings.TrimSpace(stderr.String()))
	}
	return stdout.Bytes(), nil
}

func (s *ShadowGit) readWorktreeMeta(sessionID string) (worktreeMeta, bool) {
	raw, err := os.ReadFile(filepath.Join(s.worktreeMetaDir(), sessionID+".json"))
	if err != nil {
		return worktreeMeta{}, false
	}
	var m worktreeMeta
	if json.Unmarshal(raw, &m) != nil || m.SessionID != sessionID {
		return worktreeMeta{}, false
	}
	return m, true
}

func (s *ShadowGit) writeWorktreeMeta(m worktreeMeta) error {
	dir := s.worktreeMetaDir()
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return err
	}
	raw, err := json.Marshal(m)
	if err != nil {
		return err
	}
	tmp, err := os.CreateTemp(dir, ".meta-*")
	if err != nil {
		return err
	}
	tmpName := tmp.Name()
	cleanup := func() { _ = tmp.Close(); _ = os.Remove(tmpName) }
	if err := tmp.Chmod(0o600); err != nil {
		cleanup()
		return err
	}
	if _, err := tmp.Write(raw); err != nil {
		cleanup()
		return err
	}
	if err := tmp.Close(); err != nil {
		_ = os.Remove(tmpName)
		return err
	}
	if err := os.Rename(tmpName, filepath.Join(dir, m.SessionID+".json")); err != nil {
		_ = os.Remove(tmpName)
		return err
	}
	return nil
}

func (s *ShadowGit) cleanupWorktreeAdd(repoRoot, wtPath, branch string) {
	_, _ = s.worktreeGit(repoRoot, "worktree", "remove", "--force", wtPath)
	_ = os.RemoveAll(wtPath)
	_, _ = s.worktreeGit(repoRoot, "worktree", "prune")
	_, _ = s.worktreeGit(repoRoot, "branch", "-D", branch)
}

// AddWorktree creates an isolated git worktree for sessionID with its own branch.
// The worktree lives under the host-controlled worktree root (never caller-chosen).
func (s *ShadowGit) AddWorktree(sessionID, repoRoot, baseBranch string) (WorktreeStatus, error) {
	if !validWorktreeSessionID(sessionID) {
		return WorktreeStatus{}, fmt.Errorf("%w: invalid session id", ErrWorktreeInvalid)
	}
	repoRoot = strings.TrimSpace(repoRoot)
	baseBranch = strings.TrimSpace(baseBranch)
	if strings.HasPrefix(baseBranch, "-") {
		return WorktreeStatus{}, fmt.Errorf("%w: invalid base branch", ErrWorktreeInvalid)
	}
	if repoRoot == "" {
		return WorktreeStatus{}, fmt.Errorf("%w: empty repository root", ErrWorktreeInvalid)
	}
	absRepo, err := filepath.Abs(repoRoot)
	if err != nil {
		return WorktreeStatus{}, err
	}
	realRepo, err := filepath.EvalSymlinks(absRepo)
	if err != nil {
		return WorktreeStatus{}, fmt.Errorf("%w: %v", ErrNotGitRepo, err)
	}
	topOut, err := s.worktreeGit(realRepo, "rev-parse", "--show-toplevel")
	if err != nil {
		return WorktreeStatus{}, fmt.Errorf("%w: %v", ErrNotGitRepo, err)
	}
	topReal, err := filepath.EvalSymlinks(strings.TrimSpace(string(topOut)))
	if err != nil {
		return WorktreeStatus{}, fmt.Errorf("%w: %v", ErrNotGitRepo, err)
	}
	headOut, err := s.worktreeGit(topReal, "rev-parse", "--verify", "HEAD")
	if err != nil {
		return WorktreeStatus{}, fmt.Errorf("%w: repository has no HEAD commit", ErrNotGitRepo)
	}
	baseCommit := strings.TrimSpace(string(headOut))
	baseName := ""
	if baseBranch != "" {
		out, bErr := s.worktreeGit(topReal, "rev-parse", "--verify", baseBranch+"^{commit}")
		if bErr != nil {
			return WorktreeStatus{}, fmt.Errorf("%w: unknown base branch %q", ErrWorktreeInvalid, baseBranch)
		}
		baseCommit = strings.TrimSpace(string(out))
		baseName = baseBranch
	} else if out, bErr := s.worktreeGit(topReal, "rev-parse", "--abbrev-ref", "HEAD"); bErr == nil {
		if b := strings.TrimSpace(string(out)); b != "" && b != "HEAD" {
			baseName = b
		}
	}

	if err := os.MkdirAll(s.worktreeRootDir(), 0o700); err != nil {
		return WorktreeStatus{}, err
	}
	wtPath := s.worktreeDir(sessionID)
	if _, statErr := os.Lstat(wtPath); statErr == nil {
		return WorktreeStatus{}, fmt.Errorf("%w: worktree path already exists: %s", ErrWorktreeInvalid, wtPath)
	}
	branch := "ruyi/wt-" + sessionID
	if _, err := s.worktreeGit(topReal, "worktree", "add", "-b", branch, wtPath, baseCommit); err != nil {
		s.cleanupWorktreeAdd(topReal, wtPath, branch)
		return WorktreeStatus{}, err
	}
	meta := worktreeMeta{
		SessionID:  sessionID,
		RepoRoot:   topReal,
		Branch:     branch,
		BaseBranch: baseName,
		BaseCommit: baseCommit,
		CreatedAt:  time.Now().UnixMilli(),
	}
	if err := s.writeWorktreeMeta(meta); err != nil {
		s.cleanupWorktreeAdd(topReal, wtPath, branch)
		return WorktreeStatus{}, err
	}
	return s.WorktreeStatus(sessionID)
}

// WorktreeStatus reports the branch, dirty count and ahead/behind for a session worktree.
// Exists is false when the session has no managed worktree.
func (s *ShadowGit) WorktreeStatus(sessionID string) (WorktreeStatus, error) {
	st := WorktreeStatus{SessionID: sessionID, Path: s.worktreeDir(sessionID)}
	meta, ok := s.readWorktreeMeta(sessionID)
	if !ok {
		return st, nil
	}
	st.RepoRoot = meta.RepoRoot
	st.Branch = meta.Branch
	st.BaseBranch = meta.BaseBranch
	info, err := os.Stat(st.Path)
	if err != nil || !info.IsDir() {
		return st, nil
	}
	st.Exists = true
	if out, bErr := s.worktreeGit(st.Path, "rev-parse", "--abbrev-ref", "HEAD"); bErr == nil {
		if b := strings.TrimSpace(string(out)); b != "" && b != "HEAD" {
			st.Branch = b
		}
	}
	if out, sErr := s.worktreeGit(st.Path, "status", "--porcelain=v1"); sErr == nil {
		for _, line := range strings.Split(string(out), "\n") {
			if strings.TrimSpace(line) != "" {
				st.ChangedCount++
			}
		}
		st.Dirty = st.ChangedCount > 0
	}
	baseRef := meta.BaseBranch
	if baseRef == "" {
		baseRef = meta.BaseCommit
	}
	if baseRef != "" {
		if out, rErr := s.worktreeGit(st.Path, "rev-list", "--left-right", "--count", baseRef+"...HEAD"); rErr == nil {
			fields := strings.Fields(string(out))
			if len(fields) == 2 {
				st.Behind, _ = strconv.Atoi(fields[0])
				st.Ahead, _ = strconv.Atoi(fields[1])
			}
		}
	}
	return st, nil
}

// ListWorktrees returns every live managed worktree, sorted by session id.
func (s *ShadowGit) ListWorktrees() ([]WorktreeStatus, error) {
	entries, err := os.ReadDir(s.worktreeMetaDir())
	if err != nil {
		if os.IsNotExist(err) {
			return []WorktreeStatus{}, nil
		}
		return nil, err
	}
	out := make([]WorktreeStatus, 0, len(entries))
	for _, e := range entries {
		if e.IsDir() || !strings.HasSuffix(e.Name(), ".json") {
			continue
		}
		sid := strings.TrimSuffix(e.Name(), ".json")
		st, stErr := s.WorktreeStatus(sid)
		if stErr != nil || !st.Exists {
			continue
		}
		out = append(out, st)
	}
	sort.Slice(out, func(i, j int) bool { return out[i].SessionID < out[j].SessionID })
	return out, nil
}

// RemoveWorktree removes a session worktree. Unless force is set it refuses
// to discard uncommitted changes (ErrWorktreeDirty).
func (s *ShadowGit) RemoveWorktree(sessionID string, force bool) error {
	if !validWorktreeSessionID(sessionID) {
		return fmt.Errorf("%w: invalid session id", ErrWorktreeInvalid)
	}
	meta, ok := s.readWorktreeMeta(sessionID)
	if !ok {
		return ErrWorktreeNotFound
	}
	st, err := s.WorktreeStatus(sessionID)
	if err != nil {
		return err
	}
	if !st.Exists {
		_ = os.Remove(filepath.Join(s.worktreeMetaDir(), sessionID+".json"))
		return ErrWorktreeNotFound
	}
	if st.Dirty && !force {
		return fmt.Errorf("%w: %d uncommitted change(s) in %s", ErrWorktreeDirty, st.ChangedCount, st.Path)
	}
	args := []string{"worktree", "remove"}
	if force {
		args = append(args, "--force", "--force")
	}
	args = append(args, st.Path)
	if _, err := s.worktreeGit(meta.RepoRoot, args...); err != nil {
		return err
	}
	_, _ = s.worktreeGit(meta.RepoRoot, "branch", "-D", meta.Branch)
	_ = os.Remove(filepath.Join(s.worktreeMetaDir(), sessionID+".json"))
	_, _ = s.worktreeGit(meta.RepoRoot, "worktree", "prune")
	return nil
}
