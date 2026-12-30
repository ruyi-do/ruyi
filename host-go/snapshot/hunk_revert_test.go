package snapshot

import (
	"errors"
	"os"
	"path/filepath"
	"testing"
)

func TestRevertHunkRejectsUnsafePaths(t *testing.T) {
	ws := t.TempDir()
	realRoot, _ := filepath.EvalSymlinks(ws)
	if err := os.WriteFile(filepath.Join(realRoot, "a.txt"), []byte("one\ntwo\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	outside := t.TempDir()
	if err := os.WriteFile(filepath.Join(outside, "secret.txt"), []byte("s\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	_ = os.Symlink(filepath.Join(outside, "secret.txt"), filepath.Join(realRoot, "link.txt"))

	sg := New(t.TempDir())
	patch := "diff --git a/x b/x\n--- a/x\n+++ b/x\n@@ -1 +1 @@\n-a\n+b\n"
	cases := []string{"../escape.txt", ".git/config", ".ssh/id_rsa", "link.txt"}
	for _, rel := range cases {
		_, _, _, _, err := sg.RevertHunk("ses_x", realRoot, rel, patch, true)
		if err == nil {
			t.Fatalf("expected path %q to be denied", rel)
		}
		if !errors.Is(err, ErrPathDenied) {
			t.Fatalf("path %q: expected ErrPathDenied, got %v", rel, err)
		}
	}
}

func TestRevertHunkSimulateDoesNotWriteDisk(t *testing.T) {
	ws := t.TempDir()
	realRoot, _ := filepath.EvalSymlinks(ws)
	if err := os.WriteFile(filepath.Join(realRoot, "a.txt"), []byte("one\nTWO\nthree\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	sg := New(t.TempDir())
	patch := "diff --git a/a.txt b/a.txt\n--- a/a.txt\n+++ b/a.txt\n@@ -1,3 +1,3 @@\n one\n-two\n+TWO\n three\n"
	applied, simulated, before, after, err := sg.RevertHunk("ses_x", realRoot, "a.txt", patch, true)
	if err != nil {
		t.Fatalf("simulate revert hunk failed: %v", err)
	}
	if applied || !simulated || before == "" || after == "" {
		t.Fatalf("unexpected simulate result: applied=%v simulated=%v before=%q after=%q", applied, simulated, before, after)
	}
	got, _ := os.ReadFile(filepath.Join(realRoot, "a.txt"))
	if string(got) != "one\nTWO\nthree\n" {
		t.Fatalf("simulate must not modify disk, got %q", string(got))
	}

	applied, simulated, _, after2, err := sg.RevertHunk("ses_x", realRoot, "a.txt", patch, false)
	if err != nil || !applied || simulated || after2 == "" {
		t.Fatalf("real revert hunk failed: applied=%v simulated=%v err=%v", applied, simulated, err)
	}
	got, _ = os.ReadFile(filepath.Join(realRoot, "a.txt"))
	if string(got) != "one\ntwo\nthree\n" {
		t.Fatalf("revert should restore original content, got %q", string(got))
	}
}
