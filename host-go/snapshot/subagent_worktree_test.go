package snapshot

import (
	"os"
	"path/filepath"
	"testing"
)

func TestSubagentWorktreeLifecycleAndMerge(t *testing.T) {
	repo := newWorktreeTestRepo(t)
	sg := newWorktreeTestShadowGit(t)

	// Invalid IDs are rejected.
	if _, err := SubagentWorktreeID("ses__sub__x", "a"); err == nil {
		t.Fatal("expected collision session id to be rejected")
	}
	if _, err := SubagentWorktreeID("ses_1", "../bad"); err == nil {
		t.Fatal("expected traversal subagent id to be rejected")
	}

	// Create two isolated subagent worktrees for the same session.
	wtA, err := sg.AddSubagentWorktree("ses_1", "subA", repo)
	if err != nil {
		t.Fatalf("AddSubagentWorktree subA: %v", err)
	}
	wtB, err := sg.AddSubagentWorktree("ses_1", "subB", repo)
	if err != nil {
		t.Fatalf("AddSubagentWorktree subB: %v", err)
	}
	if wtA.Path == wtB.Path || wtA.Branch == wtB.Branch {
		t.Fatalf("subagent worktrees must be isolated: A=%+v B=%+v", wtA, wtB)
	}

	// Both modify different files concurrently/independently.
	if err := os.WriteFile(filepath.Join(wtA.Path, "a.txt"), []byte("from A\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(wtB.Path, "b.txt"), []byte("from B\n"), 0o644); err != nil {
		t.Fatal(err)
	}

	// Commit, merge, and remove both worktrees.
	resA, err := sg.CommitAndMergeSubagentWorktree("ses_1", "subA", "subA change", true)
	if err != nil || !resA.Merged {
		t.Fatalf("merge subA failed: res=%+v err=%v", resA, err)
	}
	resB, err := sg.CommitAndMergeSubagentWorktree("ses_1", "subB", "subB change", true)
	if err != nil || !resB.Merged {
		t.Fatalf("merge subB failed: res=%+v err=%v", resB, err)
	}

	// Both files exist in main repo.
	if got, err := os.ReadFile(filepath.Join(repo, "a.txt")); err != nil || string(got) != "from A\n" {
		t.Fatalf("a.txt = %q, err=%v", string(got), err)
	}
	if got, err := os.ReadFile(filepath.Join(repo, "b.txt")); err != nil || string(got) != "from B\n" {
		t.Fatalf("b.txt = %q, err=%v", string(got), err)
	}

	// Both worktrees were cleaned up.
	list, err := sg.ListWorktrees()
	if err != nil {
		t.Fatal(err)
	}
	if len(list) != 0 {
		t.Fatalf("expected 0 remaining worktrees, got %+v", list)
	}

	// Cleanup on failure discards uncommitted changes cleanly.
	wtC, err := sg.AddSubagentWorktree("ses_1", "subC", repo)
	if err != nil {
		t.Fatalf("AddSubagentWorktree subC: %v", err)
	}
	if err := os.WriteFile(filepath.Join(wtC.Path, "dirty.txt"), []byte("discard me\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := sg.RemoveSubagentWorktree("ses_1", "subC", true); err != nil {
		t.Fatalf("RemoveSubagentWorktree subC: %v", err)
	}
	if _, err := os.Stat(wtC.Path); !os.IsNotExist(err) {
		t.Fatalf("worktree dir %s should be removed after forced cleanup", wtC.Path)
	}
}
