package httpapi

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"

	"ruyi.local/host/snapshot"
)

func setupHunkRevertRepo(t *testing.T) (root, patch string) {
	t.Helper()
	root = t.TempDir()
	run := func(args ...string) string {
		t.Helper()
		cmd := exec.Command("git", append([]string{"-C", root}, args...)...)
		cmd.Env = append(os.Environ(),
			"GIT_AUTHOR_NAME=ruyi-test",
			"GIT_AUTHOR_EMAIL=test@example.com",
			"GIT_COMMITTER_NAME=ruyi-test",
			"GIT_COMMITTER_EMAIL=test@example.com",
		)
		out, err := cmd.CombinedOutput()
		if err != nil {
			t.Fatalf("git %v failed: %v (%s)", args, err, string(out))
		}
		return string(out)
	}
	run("init", "-q")
	if err := os.WriteFile(filepath.Join(root, "app.txt"), []byte("one\ntwo\nthree\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	run("add", "app.txt")
	run("commit", "-q", "-m", "init")
	if err := os.WriteFile(filepath.Join(root, "app.txt"), []byte("one\nTWO\nthree\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	patch = run("diff", "--no-color", "HEAD", "--", "app.txt")
	if !strings.Contains(patch, "-two") || !strings.Contains(patch, "+TWO") {
		t.Fatalf("unexpected patch: %q", patch)
	}
	return root, patch
}

func TestRevertHunkEndpointAppliesReversePatch(t *testing.T) {
	root, patch := setupHunkRevertRepo(t)
	store := openTestStore(t)
	if _, err := store.OpenSession("ses_hunk", []string{root}, "real"); err != nil {
		t.Fatal(err)
	}
	snaps := snapshot.New(t.TempDir())
	srv := New(Options{Store: store, Snapshots: snaps, DefaultRoots: []string{root}})

	body, _ := json.Marshal(map[string]any{"path": "app.txt", "patch": patch})
	w := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodPost, "/sessions/ses_hunk/diff/revert-hunk", bytes.NewReader(body))
	srv.ServeHTTP(w, req)
	if w.Code != http.StatusOK {
		t.Fatalf("revert-hunk failed: code=%d body=%s", w.Code, w.Body.String())
	}
	got, _ := os.ReadFile(filepath.Join(root, "app.txt"))
	if string(got) != "one\ntwo\nthree\n" {
		t.Fatalf("file not reverted: %q", string(got))
	}
	// Audit event recorded.
	events, err := store.ReadAfter("ses_hunk", -1)
	if err != nil {
		t.Fatal(err)
	}
	found := false
	for _, ev := range events {
		if ev.Type == "revert/hunk" {
			found = true
		}
	}
	if !found {
		t.Fatalf("expected revert/hunk audit event, got %v", events)
	}
}

func TestRevertHunkRejectsTraversalAndBadPatch(t *testing.T) {
	root, patch := setupHunkRevertRepo(t)
	store := openTestStore(t)
	if _, err := store.OpenSession("ses_hunk_bad", []string{root}, "real"); err != nil {
		t.Fatal(err)
	}
	snaps := snapshot.New(t.TempDir())
	srv := New(Options{Store: store, Snapshots: snaps, DefaultRoots: []string{root}})

	mkBody := func(path, p string) string {
		b, _ := json.Marshal(map[string]any{"path": path, "patch": p})
		return string(b)
	}
	cases := []struct {
		name string
		body string
	}{
		{"traversal", mkBody("../escape.txt", patch)},
		{"sensitive", mkBody(".ssh/id_rsa", patch)},
		{"empty-patch", mkBody("app.txt", "")},
		{"mismatch-patch", mkBody("other.txt", patch)},
		{"garbage-patch", mkBody("app.txt", "not a diff")},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			w := httptest.NewRecorder()
			req := httptest.NewRequest(http.MethodPost, "/sessions/ses_hunk_bad/diff/revert-hunk", strings.NewReader(tc.body))
			srv.ServeHTTP(w, req)
			if w.Code < 400 || w.Code >= 500 {
				t.Fatalf("expected 4xx, got %d: %s", w.Code, w.Body.String())
			}
		})
	}
	// File untouched after rejected requests.
	got, _ := os.ReadFile(filepath.Join(root, "app.txt"))
	if string(got) != "one\nTWO\nthree\n" {
		t.Fatalf("rejected requests must not modify file: %q", string(got))
	}
}

func TestRevertHunkDryRunAndReplayDoNotModifyDisk(t *testing.T) {
	for _, mode := range []string{"dry-run", "replay"} {
		t.Run(mode, func(t *testing.T) {
			root, patch := setupHunkRevertRepo(t)
			store := openTestStore(t)
			sid := "ses_hunk_" + strings.ReplaceAll(mode, "-", "_")
			if _, err := store.OpenSession(sid, []string{root}, mode); err != nil {
				t.Fatal(err)
			}
			snaps := snapshot.New(t.TempDir())
			srv := New(Options{Store: store, Snapshots: snaps, DefaultRoots: []string{root}})

			body, _ := json.Marshal(map[string]any{"path": "app.txt", "patch": patch})
			w := httptest.NewRecorder()
			req := httptest.NewRequest(http.MethodPost, "/sessions/"+sid+"/diff/revert-hunk", bytes.NewReader(body))
			srv.ServeHTTP(w, req)
			if w.Code != http.StatusOK {
				t.Fatalf("%s: revert-hunk failed: code=%d body=%s", mode, w.Code, w.Body.String())
			}
			if !strings.Contains(w.Body.String(), "\"simulated\":true") {
				t.Fatalf("%s: expected simulated=true body: %s", mode, w.Body.String())
			}
			got, _ := os.ReadFile(filepath.Join(root, "app.txt"))
			if string(got) != "one\nTWO\nthree\n" {
				t.Fatalf("%s must not modify disk, got %q", mode, string(got))
			}
		})
	}
}
