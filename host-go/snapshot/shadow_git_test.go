package snapshot

import (
	"errors"
	"os"
	"path/filepath"
	"testing"
)

func TestShadowGitCreateRestoreAndSymlinkGuards(t *testing.T) {
	ws := t.TempDir()
	outside := t.TempDir()
	store := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)

	_ = os.MkdirAll(filepath.Join(root, "escape", "nested"), 0o755)
	_ = os.WriteFile(filepath.Join(root, "escape", "nested", "f.txt"), []byte("inside"), 0o644)
	_ = os.WriteFile(filepath.Join(root, "a.txt"), []byte("v1"), 0o644)

	sg := New(store)
	oid1, err := sg.CreateSnapshot("ses_1", root, "snap1")
	if err != nil || len(oid1) < 40 {
		t.Fatalf("CreateSnapshot 1 failed: oid=%q err=%v", oid1, err)
	}
	// Unchanged workspace reuses oid1.
	oid2, err := sg.CreateSnapshot("ses_1", root, "snap2")
	if err != nil || oid2 != oid1 {
		t.Fatalf("expected reused oid %s, got %s err=%v", oid1, oid2, err)
	}
	// Modify a.txt into a directory, add dangling symlink, and restore.
	_ = os.Remove(filepath.Join(root, "a.txt"))
	_ = os.MkdirAll(filepath.Join(root, "a.txt", "sub"), 0o755)
	dangling := filepath.Join(root, "dangling")
	_ = os.Symlink(filepath.Join(outside, "missing"), dangling)

	restored, deleted, err := sg.RestorePaths("ses_1", root, oid1, []string{"a.txt", "dangling"})
	if err != nil || len(restored) != 1 || len(deleted) != 1 {
		t.Fatalf("RestorePaths failed: restored=%v deleted=%v err=%v", restored, deleted, err)
	}
	got, _ := os.ReadFile(filepath.Join(root, "a.txt"))
	if string(got) != "v1" {
		t.Fatalf("expected v1, got %q", string(got))
	}
	if _, err := os.Lstat(dangling); !os.IsNotExist(err) {
		t.Fatal("expected dangling symlink deleted")
	}

	// Escaping parent symlink must be denied before creating dirs outside root.
	_ = os.RemoveAll(filepath.Join(root, "escape"))
	_ = os.Symlink(outside, filepath.Join(root, "escape"))
	if _, _, err := sg.RestorePaths("ses_1", root, oid1, []string{"escape/nested/f.txt"}); !errors.Is(err, ErrPathDenied) {
		t.Fatalf("expected ErrPathDenied, got %v", err)
	}
	if _, err := os.Stat(filepath.Join(outside, "nested")); !os.IsNotExist(err) {
		t.Fatal("must not create directory outside workspace")
	}

	// Delete branch must also reject escaping parent symlink before removing outside files.
	outsideFile := filepath.Join(outside, "victim.txt")
	_ = os.WriteFile(outsideFile, []byte("keep"), 0o644)
	_ = os.RemoveAll(filepath.Join(root, "escape-del"))
	_ = os.Symlink(outside, filepath.Join(root, "escape-del"))
	if _, _, err := sg.RestorePaths("ses_1", root, oid1, []string{"escape-del/victim.txt"}); !errors.Is(err, ErrPathDenied) {
		t.Fatalf("expected ErrPathDenied on delete branch, got %v", err)
	}
	if got, err := os.ReadFile(outsideFile); err != nil || string(got) != "keep" {
		t.Fatalf("outside file must be untouched, err=%v content=%q", err, string(got))
	}
}
