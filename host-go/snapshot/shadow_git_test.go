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

func TestShadowGitCreateSnapshotPathsAndOversizedParity(t *testing.T) {
	ws := t.TempDir()
	store := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)

	_ = os.WriteFile(filepath.Join(root, "keep.txt"), []byte("keep-v1"), 0o644)
	_ = os.WriteFile(filepath.Join(root, "edit.txt"), []byte("edit-v1"), 0o644)

	sg := New(store)
	sg.MaxFileBytes = 64

	// Cold repo: CreateSnapshotPaths must fall back to full CreateSnapshot and capture all files.
	oid1, err := sg.CreateSnapshotPaths("ses_paths", root, "cold-fallback", []string{"edit.txt"})
	if err != nil || len(oid1) < 40 {
		t.Fatalf("cold CreateSnapshotPaths failed: oid=%q err=%v", oid1, err)
	}
	// Empty paths reuses parent OID.
	oidSame, err := sg.CreateSnapshotPaths("ses_paths", root, "empty", nil)
	if err != nil || oidSame != oid1 {
		t.Fatalf("empty CreateSnapshotPaths expected %s, got %s err=%v", oid1, oidSame, err)
	}
	// Modify edit.txt, create new.txt, delete keep.txt via CreateSnapshotPaths (mixing rel + abs).
	_ = os.WriteFile(filepath.Join(root, "edit.txt"), []byte("edit-v2"), 0o644)
	_ = os.WriteFile(filepath.Join(root, "new.txt"), []byte("new-v1"), 0o644)
	_ = os.Remove(filepath.Join(root, "keep.txt"))
	oid2, err := sg.CreateSnapshotPaths("ses_paths", root, "inc", []string{
		"edit.txt",
		filepath.Join(root, "new.txt"),
		"keep.txt",
	})
	if err != nil || oid2 == oid1 {
		t.Fatalf("incremental CreateSnapshotPaths failed: oid2=%q err=%v", oid2, err)
	}
	diffPaths, err := sg.DiffPaths("ses_paths", root, oid1, oid2)
	if err != nil {
		t.Fatalf("DiffPaths failed: %v", err)
	}
	want := map[string]bool{"edit.txt": true, "new.txt": true, "keep.txt": true}
	if len(diffPaths) != len(want) {
		t.Fatalf("DiffPaths = %v, want 3 paths", diffPaths)
	}
	for _, p := range diffPaths {
		if !want[p] {
			t.Fatalf("unexpected diff path %q", p)
		}
	}
	// Traversal and .git paths must be rejected with ErrPathDenied.
	if _, err := sg.CreateSnapshotPaths("ses_paths", root, "bad", []string{"../escape.txt"}); !errors.Is(err, ErrPathDenied) {
		t.Fatalf("expected ErrPathDenied for traversal, got %v", err)
	}
	if _, err := sg.CreateSnapshotPaths("ses_paths", root, "bad-git", []string{".git/config"}); !errors.Is(err, ErrPathDenied) {
		t.Fatalf("expected ErrPathDenied for .git, got %v", err)
	}

	// Untracked oversized file must not cause spurious commits on warm CreateSnapshot.
	_ = os.WriteFile(filepath.Join(root, "huge.bin"), bytes.Repeat([]byte("x"), 128), 0o644)
	oid3, err := sg.CreateSnapshot("ses_paths", root, "warm-with-huge")
	if err != nil {
		t.Fatalf("warm CreateSnapshot with huge file failed: %v", err)
	}
	if oid3 != oid2 {
		t.Fatalf("expected unchanged oid %s when only untracked oversized file added, got %s", oid2, oid3)
	}
	// Tracked file growing past MaxFileBytes must be removed from index.
	_ = os.WriteFile(filepath.Join(root, "edit.txt"), bytes.Repeat([]byte("y"), 128), 0o644)
	oid4, err := sg.CreateSnapshot("ses_paths", root, "warm-oversize-tracked")
	if err != nil || oid4 == oid3 {
		t.Fatalf("expected tracked oversize removal to produce new oid, got %s err=%v", oid4, err)
	}
	diffOver, err := sg.DiffPaths("ses_paths", root, oid3, oid4)
	if err != nil || len(diffOver) != 1 || diffOver[0] != "edit.txt" {
		t.Fatalf("expected diff [edit.txt], got %v err=%v", diffOver, err)
	}
}

func TestRestorePathsSymlinkCacheInvalidation(t *testing.T) {
	ws := t.TempDir()
	outside := t.TempDir()
	store := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	extRoot, _ := filepath.EvalSymlinks(outside)

	victimDir := filepath.Join(extRoot, "b")
	if err := os.MkdirAll(victimDir, 0o755); err != nil {
		t.Fatal(err)
	}
	victim := filepath.Join(victimDir, "victim.txt")
	if err := os.WriteFile(victim, []byte("keep-me"), 0o644); err != nil {
		t.Fatal(err)
	}

	sg := New(store)
	if err := os.Symlink(extRoot, filepath.Join(root, "a")); err != nil {
		t.Fatal(err)
	}
	snapOid, err := sg.CreateSnapshot("ses_sym", root, "with-symlink")
	if err != nil {
		t.Fatalf("CreateSnapshot failed: %v", err)
	}

	// Replace symlink `a` with real directory `a/b/c.txt`.
	if err := os.Remove(filepath.Join(root, "a")); err != nil {
		t.Fatal(err)
	}
	if err := os.MkdirAll(filepath.Join(root, "a", "b"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(root, "a", "b", "c.txt"), []byte("local"), 0o644); err != nil {
		t.Fatal(err)
	}

	// Restoring in caller order must invalidate verifiedDirs after replacing `a`
	// with a symlink, refusing to delete /outside/b/victim.txt.
	_, _, err = sg.RestorePaths("ses_sym", root, snapOid, []string{"a/b/c.txt", "a", "a/b/victim.txt"})
	if !errors.Is(err, ErrPathDenied) {
		t.Fatalf("expected ErrPathDenied for outside victim after symlink restore, got %v", err)
	}
	if got, rErr := os.ReadFile(victim); rErr != nil || string(got) != "keep-me" {
		t.Fatalf("outside victim file was modified/deleted: err=%v content=%q", rErr, string(got))
	}
}

func TestColdSnapshotGroupExecStays100644(t *testing.T) {
	ws := t.TempDir()
	store := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	for i := 0; i < 70; i++ {
		if err := os.WriteFile(filepath.Join(root, fmt.Sprintf("f_%02d.txt", i)), []byte("data"), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	groupExec := filepath.Join(root, "group_exec.txt")
	if err := os.WriteFile(groupExec, []byte("x"), 0o650); err != nil {
		t.Fatal(err)
	}
	// Ensure exact mode despite umask.
	if err := os.Chmod(groupExec, 0o650); err != nil {
		t.Fatal(err)
	}
	sg := New(store)
	oid1, err := sg.CreateSnapshot("ses_mode", root, "cold")
	if err != nil {
		t.Fatalf("cold CreateSnapshot failed: %v", err)
	}
	oid2, err := sg.CreateSnapshot("ses_mode", root, "warm")
	if err != nil {
		t.Fatalf("warm CreateSnapshot failed: %v", err)
	}
	if oid2 != oid1 {
		t.Fatalf("expected no spurious commit on warm snapshot after 0650 file, got oid1=%s oid2=%s", oid1, oid2)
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

func TestShadowGitColdFastImportParity(t *testing.T) {
	ws := t.TempDir()
	store := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)

	// Exceed fastImportThreshold (64) to exercise parallel fast-import + direct DIRC index.
	for i := 0; i < 80; i++ {
		rel := fmt.Sprintf("sub/f_%03d.txt", i)
		full := filepath.Join(root, rel)
		if err := os.MkdirAll(filepath.Dir(full), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(full, []byte(fmt.Sprintf("body-%d", i)), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	// Executable, symlink, oversized file, spaces, quotes, and CJK name.
	execPath := filepath.Join(root, "run.sh")
	if err := os.WriteFile(execPath, []byte("#!/bin/sh\necho hi\n"), 0o755); err != nil {
		t.Fatal(err)
	}
	linkPath := filepath.Join(root, "link.txt")
	if err := os.Symlink("sub/f_000.txt", linkPath); err != nil {
		t.Fatal(err)
	}
	specialRel := `dir with spaces/file "q" 中文.txt`
	specialFull := filepath.Join(root, specialRel)
	if err := os.MkdirAll(filepath.Dir(specialFull), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(specialFull, []byte("special-v1"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(root, "huge.bin"), bytes.Repeat([]byte("z"), 256), 0o644); err != nil {
		t.Fatal(err)
	}

	sg := New(store)
	sg.MaxFileBytes = 128

	oid1, err := sg.CreateSnapshot("ses_fi", root, "cold-fi")
	if err != nil || len(oid1) < 40 {
		t.Fatalf("cold CreateSnapshot failed: oid=%q err=%v", oid1, err)
	}
	// Immediate warm snapshot with no edits must reuse the exact same OID.
	oidSame, err := sg.CreateSnapshot("ses_fi", root, "warm-noop")
	if err != nil || oidSame != oid1 {
		t.Fatalf("expected reused oid %s after fast-import cold snapshot, got %s err=%v", oid1, oidSame, err)
	}
	// Modify one file, add one file, delete one file.
	_ = os.WriteFile(specialFull, []byte("special-v2"), 0o644)
	_ = os.WriteFile(filepath.Join(root, "added.txt"), []byte("new"), 0o644)
	_ = os.Remove(filepath.Join(root, "sub/f_001.txt"))

	oid2, err := sg.CreateSnapshot("ses_fi", root, "warm-change")
	if err != nil || oid2 == oid1 {
		t.Fatalf("warm CreateSnapshot after edits failed: oid2=%q err=%v", oid2, err)
	}
	diff, err := sg.DiffPaths("ses_fi", root, oid1, oid2)
	if err != nil {
		t.Fatalf("DiffPaths failed: %v", err)
	}
	want := map[string]bool{specialRel: true, "added.txt": true, "sub/f_001.txt": true}
	if len(diff) != len(want) {
		t.Fatalf("DiffPaths=%v, want %v", diff, want)
	}
	for _, p := range diff {
		if !want[p] {
			t.Fatalf("unexpected diff path %q", p)
		}
	}
	// Restore special file, executable, and symlink.
	_ = os.Remove(execPath)
	_ = os.Remove(linkPath)
	restored, deleted, err := sg.RestorePaths("ses_fi", root, oid1, []string{specialRel, "run.sh", "link.txt", "added.txt"})
	if err != nil || len(restored) != 3 || len(deleted) != 1 {
		t.Fatalf("RestorePaths restored=%v deleted=%v err=%v", restored, deleted, err)
	}
	if got, _ := os.ReadFile(specialFull); string(got) != "special-v1" {
		t.Fatalf("special content=%q", string(got))
	}
	if info, err := os.Stat(execPath); err != nil || info.Mode().Perm() != 0o755 {
		t.Fatalf("exec mode=%v err=%v", info.Mode().Perm(), err)
	}
	if target, err := os.Readlink(linkPath); err != nil || target != "sub/f_000.txt" {
		t.Fatalf("symlink target=%q err=%v", target, err)
	}
}
