package httpapi

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"ruyi.local/host/eventstore"
)

func TestUpdateSkillFrontmatterStripsMultilineBlockScalar(t *testing.T) {
	existing := `---
name: my-skill
description: |
  first line of description
  second line of description

  third paragraph
tags:
  - alpha
  - beta
author: tester
---

Old body
`
	got := updateSkillFrontmatter(existing, "my-skill", "New single-line desc", false, "New body")
	if strings.Contains(got, "first line of description") || strings.Contains(got, "second line of description") || strings.Contains(got, "third paragraph") {
		t.Fatalf("expected old block scalar description lines to be removed, got:\n%s", got)
	}
	if !strings.Contains(got, "description: New single-line desc\n") {
		t.Fatalf("expected new description line, got:\n%s", got)
	}
	if !strings.Contains(got, "tags:\n  - alpha\n  - beta\n") {
		t.Fatalf("expected tags field to be preserved, got:\n%s", got)
	}
	if !strings.Contains(got, "author: tester\n") {
		t.Fatalf("expected author field to be preserved, got:\n%s", got)
	}
}

func TestSkillPutAndDeleteAcceptPathWithUnicodeNameAndRejectSymlinkEscape(t *testing.T) {
	tmp := t.TempDir()
	home := filepath.Join(tmp, "home")
	ruyiHome := filepath.Join(home, ".ruyi")
	skillDir := filepath.Join(ruyiHome, "skills", "custom-dir")
	if err := os.MkdirAll(skillDir, 0o700); err != nil {
		t.Fatal(err)
	}
	skillPath := filepath.Join(skillDir, "SKILL.md")
	initial := "---\nname: 中文 技能\ndescription: old\n---\n\nhello\n"
	if err := os.WriteFile(skillPath, []byte(initial), 0o600); err != nil {
		t.Fatal(err)
	}

	outsideDir := filepath.Join(tmp, "outside")
	if err := os.MkdirAll(outsideDir, 0o700); err != nil {
		t.Fatal(err)
	}
	outsideSkill := filepath.Join(outsideDir, "SKILL.md")
	if err := os.WriteFile(outsideSkill, []byte("---\nname: secret\n---\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	escapeLink := filepath.Join(ruyiHome, "skills", "escape-link")
	if err := os.Symlink(outsideDir, escapeLink); err != nil {
		t.Fatal(err)
	}

	t.Setenv("HOME", home)
	t.Setenv("RUYI_HOME", ruyiHome)

	store := openTestStore(t)
	srv := New(Options{Store: store, DefaultRoots: []string{filepath.Join(tmp, "ws")}})

	// PUT with path and non-regex URL name succeeds.
	putBody, _ := json.Marshal(map[string]any{
		"path":        skillPath,
		"description": "updated",
		"body":        "world",
	})
	rec := httptest.NewRecorder()
	srv.ServeHTTP(rec, httptest.NewRequest(http.MethodPut, "/skills/%E4%B8%AD%E6%96%87%20%E6%8A%80%E8%83%BD", bytes.NewReader(putBody)))
	if rec.Code != http.StatusOK {
		t.Fatalf("PUT with unicode name and path failed: %d %s", rec.Code, rec.Body.String())
	}

	// PUT through symlink escaping skill root is rejected.
	escapeBody, _ := json.Marshal(map[string]any{
		"path": filepath.Join(escapeLink, "SKILL.md"),
		"body": "pwned",
	})
	rec = httptest.NewRecorder()
	srv.ServeHTTP(rec, httptest.NewRequest(http.MethodPut, "/skills/escape-link", bytes.NewReader(escapeBody)))
	if rec.Code != http.StatusForbidden {
		t.Fatalf("expected 403 for symlink escape PUT, got %d %s", rec.Code, rec.Body.String())
	}

	// PUT with arbitrary root outside defaultRoots is rejected.
	badRootBody, _ := json.Marshal(map[string]any{
		"path": skillPath,
		"root": outsideDir,
		"body": "x",
	})
	rec = httptest.NewRecorder()
	srv.ServeHTTP(rec, httptest.NewRequest(http.MethodPut, "/skills/custom-dir", bytes.NewReader(badRootBody)))
	if rec.Code != http.StatusForbidden {
		t.Fatalf("expected 403 for disallowed root, got %d %s", rec.Code, rec.Body.String())
	}

	// DELETE through symlink escaping ~/.ruyi/skills is rejected.
	rec = httptest.NewRecorder()
	srv.ServeHTTP(rec, httptest.NewRequest(http.MethodDelete, "/skills/escape-link?path="+filepath.Join(escapeLink, "SKILL.md"), nil))
	if rec.Code != http.StatusForbidden {
		t.Fatalf("expected 403 for symlink escape DELETE, got %d %s", rec.Code, rec.Body.String())
	}

	// DELETE with path and unicode URL name succeeds.
	rec = httptest.NewRecorder()
	srv.ServeHTTP(rec, httptest.NewRequest(http.MethodDelete, "/skills/%E4%B8%AD%E6%96%87%20%E6%8A%80%E8%83%BD?path="+skillPath, nil))
	if rec.Code != http.StatusOK {
		t.Fatalf("DELETE with unicode name and path failed: %d %s", rec.Code, rec.Body.String())
	}
	if _, err := os.Stat(skillDir); !os.IsNotExist(err) {
		t.Fatalf("expected skill dir to be deleted, stat err=%v", err)
	}
}

func TestRenameSessionAtomic(t *testing.T) {
	store, err := eventstore.Open(filepath.Join(t.TempDir(), "events.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = store.Close() })

	ses, err := store.OpenSession("ses_rename_1", []string{t.TempDir()}, "real")
	if err != nil {
		t.Fatal(err)
	}
	ev, err := store.RenameSession(ses.SessionID, "After")
	if err != nil {
		t.Fatalf("RenameSession failed: %v", err)
	}
	if ev.Type != "session/renamed" {
		t.Fatalf("expected session/renamed event, got %s", ev.Type)
	}
	got, ok, err := store.GetSession(ses.SessionID)
	if err != nil || !ok {
		t.Fatalf("GetSession failed: ok=%v err=%v", ok, err)
	}
	if got.Title != "After" {
		t.Fatalf("expected title After, got %q", got.Title)
	}
	events, err := store.ReadAfter(ses.SessionID, -1)
	if err != nil {
		t.Fatal(err)
	}
	found := false
	for _, e := range events {
		if e.Type == "session/renamed" {
			found = true
		}
	}
	if !found {
		t.Fatalf("expected session/renamed event in log")
	}
}
