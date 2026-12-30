package snapshot

import (
	"errors"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
)

func runTestGit(t *testing.T, dir string, args ...string) string {
	t.Helper()
	cmd := exec.Command("git", append([]string{"-C", dir}, args...)...)
	cmd.Env = append(os.Environ(),
		"GIT_CONFIG_NOSYSTEM=1", "GIT_CONFIG_GLOBAL=/dev/null",
		"GIT_TERMINAL_PROMPT=0",
		"GIT_AUTHOR_NAME=test", "GIT_AUTHOR_EMAIL=test@example.com",
		"GIT_COMMITTER_NAME=test", "GIT_COMMITTER_EMAIL=test@example.com",
	)
	out, err := cmd.CombinedOutput()
	if err != nil {
		t.Fatalf("git %v failed: %v\n%s", args, err, out)
	}
	return strings.TrimSpace(string(out))
}

func initGitOpsRepo(t *testing.T) string {
	t.Helper()
	if _, err := exec.LookPath("git"); err != nil {
		t.Skip("git not available")
	}
	dir := t.TempDir()
	runTestGit(t, dir, "init", "-q", "-b", "main")
	runTestGit(t, dir, "config", "user.name", "test")
	runTestGit(t, dir, "config", "user.email", "test@example.com")
	if err := os.WriteFile(filepath.Join(dir, "a.txt"), []byte("a0\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "b.txt"), []byte("b0\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	runTestGit(t, dir, "add", "-A")
	runTestGit(t, dir, "commit", "-q", "-m", "init")
	return dir
}

func TestCommitWorkspaceSelectedThenRemaining(t *testing.T) {
	dir := initGitOpsRepo(t)
	snaps := New(t.TempDir())
	if err := os.WriteFile(filepath.Join(dir, "a.txt"), []byte("a1\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "b.txt"), []byte("b1\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "c.txt"), []byte("c1\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	res, err := snaps.CommitWorkspace("ses_git", dir, "  update a  ", []string{"a.txt"})
	if err != nil {
		t.Fatalf("commit a failed: %v", err)
	}
	if res.Message != "update a" || res.Branch != "main" || len(res.Files) != 1 || res.Files[0] != "a.txt" || len(res.Commit) < 7 {
		t.Fatalf("unexpected commit result: %+v", res)
	}
	status := runTestGit(t, dir, "status", "--porcelain=v1")
	if !strings.Contains(status, "b.txt") || !strings.Contains(status, "c.txt") || strings.Contains(status, "a.txt") {
		t.Fatalf("only a.txt should be committed, status=%q", status)
	}
	res2, err := snaps.CommitWorkspace("ses_git", dir, "remaining", nil)
	if err != nil {
		t.Fatalf("commit remaining failed: %v", err)
	}
	joined := strings.Join(res2.Files, ",")
	if !strings.Contains(joined, "b.txt") || !strings.Contains(joined, "c.txt") {
		t.Fatalf("expected b.txt and c.txt committed, got %v", res2.Files)
	}
	if _, err := snaps.CommitWorkspace("ses_git", dir, "nothing", nil); !errors.Is(err, ErrGitNothingToCommit) {
		t.Fatalf("expected ErrGitNothingToCommit, got %v", err)
	}
	if _, err := snaps.CommitWorkspace("ses_git", dir, "", nil); !errors.Is(err, ErrGitInvalidMessage) {
		t.Fatalf("expected ErrGitInvalidMessage, got %v", err)
	}
	if _, err := snaps.CommitWorkspace("ses_git", dir, "bad path", []string{"../escape.txt"}); !errors.Is(err, ErrPathDenied) {
		t.Fatalf("expected ErrPathDenied, got %v", err)
	}
	if _, err := snaps.CommitWorkspace("ses_git", t.TempDir(), "not a repo", nil); !errors.Is(err, ErrNotGitRepo) {
		t.Fatalf("expected ErrNotGitRepo, got %v", err)
	}
}

func TestCommitWorkspaceSubdirectoryScopesCommit(t *testing.T) {
	dir := initGitOpsRepo(t)
	sub := filepath.Join(dir, "pkg")
	if err := os.MkdirAll(sub, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(sub, "sub.txt"), []byte("sub\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "outside.txt"), []byte("out\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	snaps := New(t.TempDir())
	res, err := snaps.CommitWorkspace("ses_git", sub, "sub only", nil)
	if err != nil {
		t.Fatalf("subdir commit failed: %v", err)
	}
	if len(res.Files) != 1 || res.Files[0] != "pkg/sub.txt" {
		t.Fatalf("expected only pkg/sub.txt committed, got %v", res.Files)
	}
	status := runTestGit(t, dir, "status", "--porcelain=v1")
	if !strings.Contains(status, "outside.txt") || strings.Contains(status, "sub.txt") {
		t.Fatalf("workspace scope must leave outside.txt uncommitted, status=%q", status)
	}
}

func TestMergeWorktreeHandoff(t *testing.T) {
	dir := initGitOpsRepo(t)
	snaps := New(t.TempDir())
	if _, err := snaps.AddWorktree("ses_wt", dir, ""); err != nil {
		t.Fatalf("add worktree failed: %v", err)
	}
	st, err := snaps.WorktreeStatus("ses_wt")
	if err != nil || !st.Exists || st.BaseBranch != "main" {
		t.Fatalf("unexpected worktree status: %+v err=%v", st, err)
	}
	if err := os.WriteFile(filepath.Join(st.Path, "a.txt"), []byte("a-wt\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(st.Path, "new.txt"), []byte("new\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if _, err := snaps.CommitWorkspace("ses_wt", st.Path, "worktree change", nil); err != nil {
		t.Fatalf("worktree commit failed: %v", err)
	}
	merged, err := snaps.MergeWorktree("ses_wt", "")
	if err != nil {
		t.Fatalf("merge failed: %v", err)
	}
	if !merged.Merged || merged.BaseBranch != "main" || merged.Branch != st.Branch || merged.Commit == "" {
		t.Fatalf("unexpected merge result: %+v", merged)
	}
	got, _ := os.ReadFile(filepath.Join(dir, "a.txt"))
	if string(got) != "a-wt\n" {
		t.Fatalf("main worktree was not updated: %q", got)
	}
	if _, err := os.Stat(filepath.Join(dir, "new.txt")); err != nil {
		t.Fatalf("new file missing after merge: %v", err)
	}
	parents := runTestGit(t, dir, "rev-list", "--parents", "-n", "1", "HEAD")
	if len(strings.Fields(parents)) < 3 {
		t.Fatalf("expected a merge commit, got %q", parents)
	}
	if _, err := snaps.MergeWorktree("ses_wt", ""); !errors.Is(err, ErrGitNothingToMerge) {
		t.Fatalf("expected ErrGitNothingToMerge, got %v", err)
	}
}

func TestMergeWorktreeRejectsDirtyMainAndConflict(t *testing.T) {
	dir := initGitOpsRepo(t)
	snaps := New(t.TempDir())
	if _, err := snaps.AddWorktree("ses_wt", dir, ""); err != nil {
		t.Fatalf("add worktree failed: %v", err)
	}
	st, _ := snaps.WorktreeStatus("ses_wt")
	if err := os.WriteFile(filepath.Join(st.Path, "a.txt"), []byte("wt\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	// Uncommitted worktree changes must block merge.
	if _, err := snaps.MergeWorktree("ses_wt", ""); !errors.Is(err, ErrWorktreeDirty) {
		t.Fatalf("expected ErrWorktreeDirty, got %v", err)
	}
	if _, err := snaps.CommitWorkspace("ses_wt", st.Path, "wt edit", nil); err != nil {
		t.Fatalf("worktree commit failed: %v", err)
	}
	// Dirty main repository must block merge.
	if err := os.WriteFile(filepath.Join(dir, "b.txt"), []byte("dirty\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if _, err := snaps.MergeWorktree("ses_wt", ""); !errors.Is(err, ErrGitMainDirty) {
		t.Fatalf("expected ErrGitMainDirty, got %v", err)
	}
	runTestGit(t, dir, "checkout", "--", "b.txt")
	// Wrong checked-out base branch must block merge.
	runTestGit(t, dir, "checkout", "-q", "-b", "other")
	if _, err := snaps.MergeWorktree("ses_wt", ""); !errors.Is(err, ErrGitNotOnBaseBranch) {
		t.Fatalf("expected ErrGitNotOnBaseBranch, got %v", err)
	}
	runTestGit(t, dir, "checkout", "-q", "main")
	// Conflicting edit on main must be rejected without touching the worktree.
	if err := os.WriteFile(filepath.Join(dir, "a.txt"), []byte("main-conflict\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	runTestGit(t, dir, "commit", "-q", "-am", "main edit")
	headBefore := runTestGit(t, dir, "rev-parse", "HEAD")
	if _, err := snaps.MergeWorktree("ses_wt", ""); !errors.Is(err, ErrGitMergeConflict) {
		t.Fatalf("expected ErrGitMergeConflict, got %v", err)
	}
	if headAfter := runTestGit(t, dir, "rev-parse", "HEAD"); headAfter != headBefore {
		t.Fatalf("conflicting merge must not move HEAD: %s -> %s", headBefore, headAfter)
	}
	if status := runTestGit(t, dir, "status", "--porcelain=v1"); status != "" {
		t.Fatalf("conflicting merge must leave main clean, status=%q", status)
	}
}
