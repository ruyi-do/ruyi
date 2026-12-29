package snapshot

import (
	"bytes"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"unicode/utf8"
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

func TestShadowGitDiffUnifiedAndValidation(t *testing.T) {
	ws := t.TempDir()
	store := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)

	_ = os.WriteFile(filepath.Join(root, "hello.txt"), []byte("line1\n"), 0o644)
	sg := New(store)
	oid1, err := sg.CreateSnapshot("ses_diff", root, "pre")
	if err != nil {
		t.Fatalf("CreateSnapshot 1 failed: %v", err)
	}

	_ = os.WriteFile(filepath.Join(root, "hello.txt"), []byte("line1\nline2\n"), 0o644)
	oid2, err := sg.CreateSnapshot("ses_diff", root, "post")
	if err != nil {
		t.Fatalf("CreateSnapshot 2 failed: %v", err)
	}

	diffText, truncated, err := sg.DiffUnified("ses_diff", root, oid1, oid2, 65536)
	if err != nil {
		t.Fatalf("DiffUnified failed: %v", err)
	}
	if truncated {
		t.Fatal("expected non-truncated diff")
	}
	if !containsAll(diffText, "hello.txt", "+line2") {
		t.Fatalf("unexpected diff output: %q", diffText)
	}

	_, truncatedSmall, err := sg.DiffUnified("ses_diff", root, oid1, oid2, 16)
	if err != nil || !truncatedSmall {
		t.Fatalf("expected truncated=true for maxBytes=16, got truncated=%v err=%v", truncatedSmall, err)
	}

	if _, _, err := sg.DiffUnified("ses_diff", root, "--help", oid2, 1024); err == nil {
		t.Fatal("expected invalid oid error")
	}
	if _, err := sg.DiffPaths("ses_diff", root, "--help", oid2); err == nil {
		t.Fatal("expected invalid oid error in DiffPaths")
	}
	if _, _, err := sg.RestorePaths("ses_diff", root, "--help", []string{"hello.txt"}); err == nil {
		t.Fatal("expected invalid oid error in RestorePaths")
	}

	// Verify UTF-8 multi-byte diff truncation never splits a rune.
	_ = os.WriteFile(filepath.Join(root, "cjk.txt"), []byte(strings.Repeat("你好世界", 20)+"\n"), 0o644)
	oid3, err := sg.CreateSnapshot("ses_diff", root, "cjk")
	if err != nil {
		t.Fatalf("CreateSnapshot 3 failed: %v", err)
	}
	cjkDiff, cjkTrunc, err := sg.DiffUnified("ses_diff", root, oid2, oid3, 180)
	if err != nil || !cjkTrunc {
		t.Fatalf("expected truncated CJK diff, trunc=%v err=%v", cjkTrunc, err)
	}
	if !utf8.ValidString(cjkDiff) {
		t.Fatalf("truncated CJK diff must remain valid UTF-8")
	}
}

func containsAll(haystack string, needles ...string) bool {
	for _, n := range needles {
		if !bytes.Contains([]byte(haystack), []byte(n)) {
			return false
		}
	}
	return true
}

func TestShadowGitBatchedRestoreManyFiles(t *testing.T) {
	ws := t.TempDir()
	store := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	const count = 40
	paths := make([]string, 0, count+1)
	for i := 0; i < count; i++ {
		rel := fmt.Sprintf("dir/file_%02d.txt", i)
		full := filepath.Join(root, rel)
		if err := os.MkdirAll(filepath.Dir(full), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(full, []byte(fmt.Sprintf("orig-%02d", i)), 0o644); err != nil {
			t.Fatal(err)
		}
		paths = append(paths, rel)
	}
	sg := New(store)
	oid, err := sg.CreateSnapshot("ses_batch", root, "batch")
	if err != nil {
		t.Fatal(err)
	}
	for i := 0; i < count; i++ {
		_ = os.WriteFile(filepath.Join(root, paths[i]), []byte("dirty"), 0o644)
	}
	extra := filepath.Join(root, "extra.txt")
	_ = os.WriteFile(extra, []byte("remove-me"), 0o644)
	paths = append(paths, "extra.txt")

	restored, deleted, err := sg.RestorePaths("ses_batch", root, oid, paths)
	if err != nil || len(restored) != count || len(deleted) != 1 {
		t.Fatalf("RestorePaths got restored=%d deleted=%d err=%v", len(restored), len(deleted), err)
	}
	for i := 0; i < count; i++ {
		raw, err := os.ReadFile(filepath.Join(root, paths[i]))
		if err != nil || string(raw) != fmt.Sprintf("orig-%02d", i) {
			t.Fatalf("file %d mismatch: %q err=%v", i, string(raw), err)
		}
	}
	if _, err := os.Lstat(extra); !os.IsNotExist(err) {
		t.Fatal("expected extra.txt deleted")
	}

	// Verify executable mode preservation and immunity to pre-placed predictable temp symlink.
	script := filepath.Join(root, "run.sh")
	_ = os.WriteFile(script, []byte("#!/bin/sh\necho ok\n"), 0o755)
	oidExec, err := sg.CreateSnapshot("ses_batch", root, "exec")
	if err != nil {
		t.Fatal(err)
	}
	_ = os.WriteFile(script, []byte("broken"), 0o644)
	poison := script + ".ruyi-restore-tmp"
	_ = os.Symlink(filepath.Join(t.TempDir(), "victim"), poison)
	if _, _, err := sg.RestorePaths("ses_batch", root, oidExec, []string{"run.sh"}); err != nil {
		t.Fatalf("RestorePaths run.sh failed: %v", err)
	}
	info, err := os.Stat(script)
	if err != nil || info.Mode().Perm() != 0o755 {
		t.Fatalf("expected 0755 preserved, got mode=%v err=%v", info.Mode().Perm(), err)
	}
}

func TestSafeRelPathCaseInsensitiveGitAndFastPath(t *testing.T) {
	denied := []string{"", "/etc/passwd", `\win`, "../a", "a/../b", ".git/config", "sub/.GIT/HEAD", "a/.Git/hooks", "a\x00b"}
	for _, raw := range denied {
		if got, ok := safeRelPath(raw); ok {
			t.Fatalf("expected safeRelPath(%q) denied, got %q", raw, got)
		}
	}
	allowed := map[string]string{
		"a/b/c.go":  "a/b/c.go",
		`a\b\c.go`:  "a/b/c.go",
		"a//b/c.go": "a/b/c.go",
	}
	for raw, want := range allowed {
		got, ok := safeRelPath(raw)
		if !ok || got != want {
			t.Fatalf("safeRelPath(%q) = (%q, %v), want (%q, true)", raw, got, ok, want)
		}
	}
}

func BenchmarkShadowGitRestore40Files(b *testing.B) {
	ws := b.TempDir()
	store := b.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	paths := make([]string, 0, 40)
	for i := 0; i < 40; i++ {
		rel := fmt.Sprintf("f_%02d.txt", i)
		_ = os.WriteFile(filepath.Join(root, rel), []byte(fmt.Sprintf("content-%02d", i)), 0o644)
		paths = append(paths, rel)
	}
	sg := New(store)
	oid, err := sg.CreateSnapshot("ses_bench", root, "base")
	if err != nil {
		b.Fatal(err)
	}
	b.ResetTimer()
	for i := 0; i < b.N; i++ {
		if _, _, err := sg.RestorePaths("ses_bench", root, oid, paths); err != nil {
			b.Fatal(err)
		}
	}
}
