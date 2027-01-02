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
	for _, sensitive := range []string{".GIT/config", "sub/.SSH/id_rsa", ".AWS/credentials", ".GnuPG/secring", ".KUBE/config", ".ruyi/auth.json"} {
		if _, err := ResolvePath([]string{root}, sensitive, true); !errors.Is(err, ErrPathDenied) {
			t.Fatalf("expected ErrPathDenied on case-variant sensitive path %q, got %v", sensitive, err)
		}
	}
	escapeLink := filepath.Join(root, "escape")
	if err := os.Symlink(outside, escapeLink); err != nil {
		t.Fatalf("symlink failed: %v", err)
	}
	if _, err := ResolvePath([]string{root}, "escape/nested/secret.txt", true); !errors.Is(err, ErrPathDenied) {
		t.Fatalf("expected ErrPathDenied on symlink escape, got %v", err)
	}
}

func TestAtomicWritePreservesExistingMode(t *testing.T) {
	root := t.TempDir()
	script := filepath.Join(root, "run.sh")
	if err := os.WriteFile(script, []byte("#!/bin/sh\necho v1\n"), 0o755); err != nil {
		t.Fatalf("seed script: %v", err)
	}
	if err := AtomicWrite(script, []byte("#!/bin/sh\necho v2\n"), 0o644); err != nil {
		t.Fatalf("AtomicWrite overwrite: %v", err)
	}
	info, err := os.Stat(script)
	if err != nil {
		t.Fatalf("stat script: %v", err)
	}
	if info.Mode().Perm() != 0o755 {
		t.Fatalf("expected existing mode 0755 preserved, got %o", info.Mode().Perm())
	}
	got, _ := os.ReadFile(script)
	if string(got) != "#!/bin/sh\necho v2\n" {
		t.Fatalf("unexpected content: %q", string(got))
	}
	fresh := filepath.Join(root, "nested", "secret.txt")
	if err := AtomicWrite(fresh, []byte("s"), 0o600); err != nil {
		t.Fatalf("AtomicWrite new file: %v", err)
	}
	finfo, _ := os.Stat(fresh)
	if finfo.Mode().Perm() != 0o600 {
		t.Fatalf("expected new file mode 0600, got %o", finfo.Mode().Perm())
	}
}

func TestSHA256AndResolvePathEdgeCases(t *testing.T) {
	const emptySHA = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
	if got := SHA256Bytes(nil); got != emptySHA {
		t.Fatalf("unexpected SHA256Bytes(nil): %q", got)
	}
	if got := SHA256Text(""); got != emptySHA {
		t.Fatalf("unexpected SHA256Text(\"\"): %q", got)
	}
	root, _ := filepath.EvalSymlinks(t.TempDir())
	if _, err := ResolvePath(nil, "a.txt", true); !errors.Is(err, ErrPathDenied) {
		t.Fatalf("expected ErrPathDenied with empty roots, got %v", err)
	}
	if _, err := ResolvePath([]string{root}, "", true); !errors.Is(err, ErrPathDenied) {
		t.Fatalf("expected ErrPathDenied with empty path, got %v", err)
	}
	if _, err := ResolvePath([]string{root}, "a\x00b", true); !errors.Is(err, ErrPathDenied) {
		t.Fatalf("expected ErrPathDenied with NUL byte, got %v", err)
	}
	if _, err := ResolvePath([]string{root}, "missing.txt", false); !errors.Is(err, ErrNotFound) {
		t.Fatalf("expected ErrNotFound when allowMissing=false, got %v", err)
	}
	resolved, err := ResolvePath([]string{root}, root, false)
	if err != nil || resolved != root {
		t.Fatalf("expected root itself allowed, got %q err=%v", resolved, err)
	}
}

func BenchmarkResolvePath(b *testing.B) {
	root, _ := filepath.EvalSymlinks(b.TempDir())
	target := filepath.Join(root, "pkg", "sub", "file.go")
	_ = AtomicWrite(target, []byte("package sub\n"), 0o644)
	roots := []string{root}
	b.ReportAllocs()
	b.ResetTimer()
	for i := 0; i < b.N; i++ {
		if _, err := ResolvePath(roots, "pkg/sub/file.go", false); err != nil {
			b.Fatal(err)
		}
	}
}

func TestResolvePathIntermediateSymlinks(t *testing.T) {
	root, _ := filepath.EvalSymlinks(t.TempDir())
	outside, _ := filepath.EvalSymlinks(t.TempDir())
	if err := AtomicWrite(filepath.Join(root, "real", "ok.go"), []byte("ok\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := AtomicWrite(filepath.Join(root, ".git", "config"), []byte("secret\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := AtomicWrite(filepath.Join(outside, "secret.txt"), []byte("no\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(filepath.Join(root, "real"), filepath.Join(root, "link_in")); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(outside, filepath.Join(root, "link_out")); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(filepath.Join(root, ".git"), filepath.Join(root, "link_git")); err != nil {
		t.Fatal(err)
	}
	got, err := ResolvePath([]string{root}, "link_in/ok.go", false)
	if err != nil || got != filepath.Join(root, "real", "ok.go") {
		t.Fatalf("link_in got=%q err=%v", got, err)
	}
	if _, err := ResolvePath([]string{root}, "link_out/secret.txt", false); !errors.Is(err, ErrPathDenied) {
		t.Fatalf("link_out expected ErrPathDenied, got %v", err)
	}
	if _, err := ResolvePath([]string{root}, "link_git/config", false); !errors.Is(err, ErrPathDenied) {
		t.Fatalf("link_git expected ErrPathDenied, got %v", err)
	}
	if _, err := ResolvePath([]string{root}, "real/../.git/config", false); !errors.Is(err, ErrPathDenied) {
		t.Fatalf("traversal to .git expected ErrPathDenied, got %v", err)
	}
}
