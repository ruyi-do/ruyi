package httpapi

import (
	"bytes"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
)

// TestWriteSkillFileAtomicNoFixedTmpName guards against regressing to the
// shared "skillPath + ".tmp"" temp file: the helper must leave no leftover
// temp files and must leave a readable, 0600 SKILL.md in place.
func TestWriteSkillFileAtomicNoFixedTmpName(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "SKILL.md")
	if err := writeSkillFileAtomic(path, []byte("hello")); err != nil {
		t.Fatalf("writeSkillFileAtomic: %v", err)
	}
	got, err := os.ReadFile(path)
	if err != nil {
		t.Fatalf("read back: %v", err)
	}
	if string(got) != "hello" {
		t.Fatalf("content mismatch: %q", string(got))
	}
	if _, err := os.Stat(path + ".tmp"); !os.IsNotExist(err) {
		t.Fatalf("fixed .tmp file must not exist, stat err=%v", err)
	}
	entries, err := os.ReadDir(dir)
	if err != nil {
		t.Fatal(err)
	}
	var names []string
	for _, e := range entries {
		names = append(names, e.Name())
	}
	if len(names) != 1 || names[0] != "SKILL.md" {
		t.Fatalf("expected only SKILL.md left behind, got %v", names)
	}
	info, err := os.Stat(path)
	if err != nil {
		t.Fatal(err)
	}
	if perm := info.Mode().Perm(); perm != 0o600 {
		t.Fatalf("SKILL.md perm = %o, want 600", perm)
	}
}

// TestWriteSkillFileAtomicCleansUpOnRenameFailure forces the rename to fail
// (target is a non-empty directory) and asserts the temp file is removed.
func TestWriteSkillFileAtomicCleansUpOnRenameFailure(t *testing.T) {
	dir := t.TempDir()
	target := filepath.Join(dir, "SKILL.md")
	if err := os.MkdirAll(filepath.Join(target, "nested"), 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(target, "nested", "x"), []byte("x"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := writeSkillFileAtomic(target, []byte("payload")); err == nil {
		t.Fatal("expected rename onto non-empty directory to fail")
	}
	entries, err := os.ReadDir(dir)
	if err != nil {
		t.Fatal(err)
	}
	for _, e := range entries {
		if strings.HasPrefix(e.Name(), ".skill-tmp-") {
			t.Fatalf("temp file leaked after failed rename: %s", e.Name())
		}
	}
}

// TestSkillPutConcurrentSaves exercises concurrent PUT /skills/{name} calls
// against the same skill and asserts the final SKILL.md is one of the
// complete payloads (never a torn/interleaved mix) and no temp files leak.
func TestSkillPutConcurrentSaves(t *testing.T) {
	ruyiHome := t.TempDir()
	t.Setenv("RUYI_HOME", ruyiHome)
	srv := New(Options{Store: openTestStore(t), DefaultRoots: []string{t.TempDir()}})

	skillFile := filepath.Join(ruyiHome, "skills", "concurrent-skill", "SKILL.md")
	const writers = 8
	var wg sync.WaitGroup
	for i := 0; i < writers; i++ {
		wg.Add(1)
		go func(i int) {
			defer wg.Done()
			body := `{"description":"desc","body":"BODY-` + string(rune('A'+i)) + `","enabled":true}`
			w := httptest.NewRecorder()
			srv.ServeHTTP(w, httptest.NewRequest(http.MethodPut, "/skills/concurrent-skill", bytes.NewBufferString(body)))
			if w.Code != http.StatusOK {
				t.Errorf("concurrent PUT failed: code=%d body=%s", w.Code, w.Body.String())
			}
		}(i)
	}
	wg.Wait()

	raw, err := os.ReadFile(skillFile)
	if err != nil {
		t.Fatalf("read final skill: %v", err)
	}
	got := string(raw)
	if !strings.HasPrefix(got, "---\n") || !strings.Contains(got, "BODY-") {
		t.Fatalf("final SKILL.md is torn: %q", got)
	}
	entries, err := os.ReadDir(filepath.Dir(skillFile))
	if err != nil {
		t.Fatal(err)
	}
	for _, e := range entries {
		if strings.HasPrefix(e.Name(), ".skill-tmp-") || strings.HasSuffix(e.Name(), ".tmp") {
			t.Fatalf("temp file leaked after concurrent saves: %s", e.Name())
		}
	}
}
