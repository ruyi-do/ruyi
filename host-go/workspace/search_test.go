package workspace

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func writeTestFile(t *testing.T, path, content string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte(content), 0o644); err != nil {
		t.Fatal(err)
	}
}

func TestListDirRespectsGitignoreAndBounds(t *testing.T) {
	root, _ := filepath.EvalSymlinks(t.TempDir())
	writeTestFile(t, filepath.Join(root, "main.go"), "package main\n")
	writeTestFile(t, filepath.Join(root, "src", "a.go"), "package src\n")
	writeTestFile(t, filepath.Join(root, "ignored.log"), "noise\n")
	writeTestFile(t, filepath.Join(root, "build", "out.txt"), "x\n")
	writeTestFile(t, filepath.Join(root, ".gitignore"), "*.log\nbuild/\n")
	writeTestFile(t, filepath.Join(root, ".git", "config"), "[core]\n")
	writeTestFile(t, filepath.Join(root, ".ssh", "id_rsa"), "secret\n")

	content, truncated, err := ListDir(root, root, 1)
	if err != nil || truncated {
		t.Fatalf("ListDir failed: %v truncated=%v", err, truncated)
	}
	if !strings.Contains(content, "main.go") || !strings.Contains(content, "src/") {
		t.Fatalf("expected main.go and src in listing, got %q", content)
	}
	if strings.Contains(content, "ignored.log") || strings.Contains(content, "build") {
		t.Fatalf("gitignored entries leaked: %q", content)
	}
	if strings.Contains(content, ".git/") || strings.Contains(content, ".ssh/") || strings.Contains(content, "id_rsa") {
		t.Fatalf("sensitive entries leaked: %q", content)
	}

	deep, _, err := ListDir(root, root, 2)
	if err != nil || !strings.Contains(deep, "a.go") {
		t.Fatalf("depth 2 should include src/a.go: %q err=%v", deep, err)
	}
}

func TestGlobMatchesDoublestarAndSkipsIgnored(t *testing.T) {
	root, _ := filepath.EvalSymlinks(t.TempDir())
	writeTestFile(t, filepath.Join(root, "a.go"), "package a\n")
	writeTestFile(t, filepath.Join(root, "pkg", "b.go"), "package b\n")
	writeTestFile(t, filepath.Join(root, "pkg", "c.txt"), "c\n")
	writeTestFile(t, filepath.Join(root, "vendor", "v.go"), "package v\n")
	writeTestFile(t, filepath.Join(root, ".gitignore"), "vendor/\n")

	content, _, err := Glob(root, root, "**/*.go")
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(content, "a.go") || !strings.Contains(content, "pkg/b.go") {
		t.Fatalf("expected go files, got %q", content)
	}
	if strings.Contains(content, "c.txt") || strings.Contains(content, "vendor") {
		t.Fatalf("glob should skip non-matches and gitignored entries: %q", content)
	}

	sub, _, err := Glob(root, filepath.Join(root, "pkg"), "*.go")
	if err != nil || !strings.Contains(sub, "pkg/b.go") {
		t.Fatalf("base-scoped glob expected pkg/b.go, got %q err=%v", sub, err)
	}
}

func TestGrepFindsMatchesAndSkipsBinary(t *testing.T) {
	root, _ := filepath.EvalSymlinks(t.TempDir())
	writeTestFile(t, filepath.Join(root, "a.go"), "alpha\nneedle here\nomega\n")
	writeTestFile(t, filepath.Join(root, "sub", "b.txt"), "NEEDLE upper\n")
	writeTestFile(t, filepath.Join(root, "bin.dat"), "needle\x00binary")
	writeTestFile(t, filepath.Join(root, ".gitignore"), "skip/**\n")
	writeTestFile(t, filepath.Join(root, "skip", "c.txt"), "needle skipped\n")

	content, _, err := Grep(root, root, "needle", "", false, 0)
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(content, "a.go:2: needle here") {
		t.Fatalf("expected line-numbered match, got %q", content)
	}
	if !strings.Contains(content, "b.txt") {
		t.Fatalf("case-insensitive grep should match b.txt: %q", content)
	}
	if strings.Contains(content, "c.txt") || strings.Contains(content, "bin.dat") {
		t.Fatalf("grep leaked ignored/binary file: %q", content)
	}

	filtered, _, err := Grep(root, root, "needle", "*.go", true, 0)
	if err != nil || strings.Contains(filtered, "b.txt") || !strings.Contains(filtered, "a.go") {
		t.Fatalf("glob filter failed: %q err=%v", filtered, err)
	}
	if _, _, err := Grep(root, root, "[", "", false, 0); err == nil {
		t.Fatal("expected invalid regexp to fail")
	}
}

func TestSearchSkipsSymlinkEscapesAndAppliesLimits(t *testing.T) {
	root, _ := filepath.EvalSymlinks(t.TempDir())
	outside := t.TempDir()
	writeTestFile(t, filepath.Join(outside, "secret.txt"), "needle outside\n")
	if err := os.Symlink(outside, filepath.Join(root, "escape")); err != nil {
		t.Fatal(err)
	}
	writeTestFile(t, filepath.Join(root, "ok.txt"), "needle inside\n")

	content, _, err := Grep(root, root, "needle", "", false, 0)
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(content, "outside") || !strings.Contains(content, "ok.txt") {
		t.Fatalf("symlink escape leaked: %q", content)
	}

	for i := 0; i < MaxGrepMatches+10; i++ {
		writeTestFile(t, filepath.Join(root, "many", "f"+string(rune('a'+i%26))+string(rune('a'+i/26))+".txt"), "needle\n")
	}
	bounded, truncated, err := Grep(root, root, "needle", "many/*", false, 0)
	if err != nil {
		t.Fatal(err)
	}
	if !truncated || strings.Count(bounded, "many/") > MaxGrepMatches {
		t.Fatalf("expected bounded grep results, truncated=%v count=%d", truncated, strings.Count(bounded, "many/"))
	}
}
