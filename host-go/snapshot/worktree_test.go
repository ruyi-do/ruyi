package snapshot

import (
	"errors"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
)

func runWorktreeGitTest(t *testing.T, dir string, args ...string) string {
	t.Helper()
	cmd := exec.Command("git", append([]string{"-C", dir}, args...)...)
	cmd.Env = append(os.Environ(), "GIT_CONFIG_NOSYSTEM=1", "GIT_CONFIG_GLOBAL=/dev/null", "GIT_TERMINAL_PROMPT=0")
	out, err := cmd.CombinedOutput()
	if err != nil {
		t.Fatalf("git %v failed: %v\n%s", args, err, out)
	}
	return strings.TrimSpace(string(out))
}

func newWorktreeTestRepo(t *testing.T) string {
	t.Helper()
	if _, err := exec.LookPath("git"); err != nil {
		t.Skip("git not available")
	}
	dir := t.TempDir()
	runWorktreeGitTest(t, dir, "init", "-q", "-b", "main")
	runWorktreeGitTest(t, dir, "config", "user.email", "test@example.com")
	runWorktreeGitTest(t, dir, "config", "user.name", "test")
	if err := os.WriteFile(filepath.Join(dir, "a.txt"), []byte("base\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	runWorktreeGitTest(t, dir, "add", "a.txt")
	runWorktreeGitTest(t, dir, "commit", "-q", "-m", "init")
	return dir
}

func newWorktreeTestShadowGit(t *testing.T) *ShadowGit {
	t.Helper()
	sg := New(t.TempDir())
	sg.WorktreeRoot = filepath.Join(t.TempDir(), "worktrees")
	return sg
}

func TestWorktreeAddStatusRemoveLifecycle(t *testing.T) {
	repo := newWorktreeTestRepo(t)
	sg := newWorktreeTestShadowGit(t)

	st, err := sg.AddWorktree("ses_wt1", repo, "")
	if err != nil {
		t.Fatalf("AddWorktree failed: %v", err)
	}
	if !st.Exists || st.Branch != "ruyi/wt-ses_wt1" || st.BaseBranch != "main" {
		t.Fatalf("unexpected status: %+v", st)
	}
	if st.Dirty || st.ChangedCount != 0 || st.Ahead != 0 || st.Behind != 0 {
		t.Fatalf("fresh worktree must be clean: %+v", st)
	}
	if !strings.HasPrefix(st.Path, sg.WorktreeRoot+string(filepath.Separator)) {
		t.Fatalf("worktree path not under root: %s", st.Path)
	}
	got, err := os.ReadFile(filepath.Join(st.Path, "a.txt"))
	if err != nil || string(got) != "base\n" {
		t.Fatalf("worktree file missing: %q err=%v", got, err)
	}
	if out := runWorktreeGitTest(t, repo, "branch", "--list", "ruyi/wt-ses_wt1"); !strings.Contains(out, "ruyi/wt-ses_wt1") {
		t.Fatalf("expected branch to exist: %q", out)
	}

	if err := os.WriteFile(filepath.Join(st.Path, "a.txt"), []byte("changed\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	dirty, err := sg.WorktreeStatus("ses_wt1")
	if err != nil {
		t.Fatal(err)
	}
	if !dirty.Dirty || dirty.ChangedCount != 1 {
		t.Fatalf("expected dirty worktree, got %+v", dirty)
	}
	if err := sg.RemoveWorktree("ses_wt1", false); !errors.Is(err, ErrWorktreeDirty) {
		t.Fatalf("dirty remove must refuse with ErrWorktreeDirty, got %v", err)
	}
	if _, err := os.Stat(st.Path); err != nil {
		t.Fatal("dirty worktree must survive refused remove")
	}
	if err := sg.RemoveWorktree("ses_wt1", true); err != nil {
		t.Fatalf("force remove failed: %v", err)
	}
	after, _ := sg.WorktreeStatus("ses_wt1")
	if after.Exists {
		t.Fatalf("expected worktree gone after remove: %+v", after)
	}
	if _, err := os.Stat(st.Path); !os.IsNotExist(err) {
		t.Fatal("worktree directory should be removed")
	}

	// Re-create the same session after removal (branch was deleted too).
	again, err := sg.AddWorktree("ses_wt1", repo, "")
	if err != nil {
		t.Fatalf("re-add after remove failed: %v", err)
	}
	if !again.Exists {
		t.Fatal("re-added worktree should exist")
	}
}

func TestWorktreeValidationErrors(t *testing.T) {
	repo := newWorktreeTestRepo(t)
	sg := newWorktreeTestShadowGit(t)

	if _, err := sg.AddWorktree("../escape", repo, ""); !errors.Is(err, ErrWorktreeInvalid) {
		t.Fatalf("session id traversal must be invalid: %v", err)
	}
	if _, err := sg.AddWorktree("ses_x", t.TempDir(), ""); !errors.Is(err, ErrNotGitRepo) {
		t.Fatalf("non-repo must be ErrNotGitRepo: %v", err)
	}
	if _, err := sg.AddWorktree("ses_x", repo, "no-such-branch"); !errors.Is(err, ErrWorktreeInvalid) {
		t.Fatalf("unknown base branch must be ErrWorktreeInvalid: %v", err)
	}
	if err := sg.RemoveWorktree("ses_missing", false); !errors.Is(err, ErrWorktreeNotFound) {
		t.Fatalf("missing worktree must be ErrWorktreeNotFound: %v", err)
	}
	st, _ := sg.WorktreeStatus("ses_missing")
	if st.Exists {
		t.Fatal("unknown session must report Exists=false")
	}
}

func TestWorktreesIsolateTwoSessionsAndShadowSnapshots(t *testing.T) {
	repo := newWorktreeTestRepo(t)
	sg := newWorktreeTestShadowGit(t)

	a, err := sg.AddWorktree("ses_a", repo, "")
	if err != nil {
		t.Fatal(err)
	}
	b, err := sg.AddWorktree("ses_b", repo, "")
	if err != nil {
		t.Fatal(err)
	}
	if a.Path == b.Path {
		t.Fatal("two sessions must get distinct worktree paths")
	}

	preA, err := sg.CreateSnapshot("ses_a", a.Path, "pre")
	if err != nil {
		t.Fatal(err)
	}
	preB, err := sg.CreateSnapshot("ses_b", b.Path, "pre")
	if err != nil {
		t.Fatal(err)
	}

	// Both sessions edit the same relative path; edits must not leak across worktrees.
	if err := os.WriteFile(filepath.Join(a.Path, "a.txt"), []byte("from-a\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(b.Path, "a.txt"), []byte("from-b\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if raw, _ := os.ReadFile(filepath.Join(a.Path, "a.txt")); string(raw) != "from-a\n" {
		t.Fatalf("session a file overwritten: %q", raw)
	}
	if raw, _ := os.ReadFile(filepath.Join(b.Path, "a.txt")); string(raw) != "from-b\n" {
		t.Fatalf("session b file overwritten: %q", raw)
	}

	postA, err := sg.CreateSnapshot("ses_a", a.Path, "post")
	if err != nil {
		t.Fatal(err)
	}
	postB, err := sg.CreateSnapshot("ses_b", b.Path, "post")
	if err != nil {
		t.Fatal(err)
	}
	pathsA, err := sg.DiffPaths("ses_a", a.Path, preA, postA)
	if err != nil || len(pathsA) != 1 || pathsA[0] != "a.txt" {
		t.Fatalf("session a diff wrong: %v err=%v", pathsA, err)
	}
	pathsB, err := sg.DiffPaths("ses_b", b.Path, preB, postB)
	if err != nil || len(pathsB) != 1 || pathsB[0] != "a.txt" {
		t.Fatalf("session b diff wrong: %v err=%v", pathsB, err)
	}
	diffA, _, err := sg.DiffUnified("ses_a", a.Path, preA, postA, 1<<20)
	if err != nil || !strings.Contains(diffA, "+from-a") || strings.Contains(diffA, "from-b") {
		t.Fatalf("session a unified diff not isolated: %q err=%v", diffA, err)
	}
	diffB, _, err := sg.DiffUnified("ses_b", b.Path, preB, postB, 1<<20)
	if err != nil || !strings.Contains(diffB, "+from-b") || strings.Contains(diffB, "from-a") {
		t.Fatalf("session b unified diff not isolated: %q err=%v", diffB, err)
	}

	// Restoring session a must not touch session b's file.
	if _, _, err := sg.RestorePaths("ses_a", a.Path, preA, []string{"a.txt"}); err != nil {
		t.Fatal(err)
	}
	if raw, _ := os.ReadFile(filepath.Join(a.Path, "a.txt")); string(raw) != "base\n" {
		t.Fatalf("restore a did not round-trip: %q", raw)
	}
	if raw, _ := os.ReadFile(filepath.Join(b.Path, "a.txt")); string(raw) != "from-b\n" {
		t.Fatalf("restore a leaked into b: %q", raw)
	}

	list, err := sg.ListWorktrees()
	if err != nil {
		t.Fatal(err)
	}
	if len(list) != 2 || list[0].SessionID != "ses_a" || list[1].SessionID != "ses_b" {
		t.Fatalf("unexpected worktree list: %+v", list)
	}
}

func TestWorktreeAheadBehind(t *testing.T) {
	repo := newWorktreeTestRepo(t)
	sg := newWorktreeTestShadowGit(t)
	st, err := sg.AddWorktree("ses_ab", repo, "")
	if err != nil {
		t.Fatal(err)
	}
	if st.Ahead != 0 || st.Behind != 0 {
		t.Fatalf("new worktree should be level with base: %+v", st)
	}

	if err := os.WriteFile(filepath.Join(st.Path, "a.txt"), []byte("commit-in-worktree\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	runWorktreeGitTest(t, st.Path, "add", "a.txt")
	runWorktreeGitTest(t, st.Path, "commit", "-q", "-m", "wt commit")
	if err := os.WriteFile(filepath.Join(repo, "b.txt"), []byte("main-only\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	runWorktreeGitTest(t, repo, "add", "b.txt")
	runWorktreeGitTest(t, repo, "commit", "-q", "-m", "main commit")

	got, err := sg.WorktreeStatus("ses_ab")
	if err != nil {
		t.Fatal(err)
	}
	if got.Ahead != 1 || got.Behind != 1 {
		t.Fatalf("expected ahead=1 behind=1, got %+v", got)
	}
}
