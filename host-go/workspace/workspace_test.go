package workspace

import (
	"errors"
	"os"
	"path/filepath"
	"testing"
)

func TestResolvePathConfinementAndAtomicWrite(t *testing.T) {
	dir := t.TempDir()
	outside := t.TempDir()
	root, _ := filepath.EvalSymlinks(dir)

	okFile := filepath.Join(root, "src", "main.go")
	if err := AtomicWrite(okFile, []byte("package main\n"), 0o644); err != nil {
		t.Fatalf("AtomicWrite failed: %v", err)
	}
	resolved, err := ResolvePath([]string{root}, "src/main.go", false)
	if err != nil || resolved != okFile {
		t.Fatalf("expected %s, got %s err=%v", okFile, resolved, err)
	}
	if _, err := ResolvePath([]string{root}, "src/new.go", true); err != nil {
		t.Fatalf("expected allowMissing to succeed: %v", err)
	}
	if _, err := ResolvePath([]string{root}, "../outside.txt", true); !errors.Is(err, ErrPathDenied) {
		t.Fatalf("expected ErrPathDenied on traversal, got %v", err)
	}
	if _, err := ResolvePath([]string{root}, ".git/config", true); !errors.Is(err, ErrPathDenied) {
		t.Fatalf("expected ErrPathDenied on .git, got %v", err)
	}
	if _, err := ResolvePath([]string{root}, ".ssh/id_rsa", true); !errors.Is(err, ErrPathDenied) {
		t.Fatalf("expected ErrPathDenied on .ssh, got %v", err)
	}
	escapeLink := filepath.Join(root, "escape")
	if err := os.Symlink(outside, escapeLink); err != nil {
		t.Fatalf("symlink failed: %v", err)
	}
	if _, err := ResolvePath([]string{root}, "escape/nested/secret.txt", true); !errors.Is(err, ErrPathDenied) {
		t.Fatalf("expected ErrPathDenied on symlink escape, got %v", err)
	}
}
