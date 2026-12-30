package httpapi

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"

	"ruyi.local/host/snapshot"
)

func toHTTPGitCommitResult(res snapshot.GitCommitResult) GitCommitResult {
	return GitCommitResult{Commit: res.Commit, Branch: res.Branch, Message: res.Message, Files: res.Files}
}

func (p testWorktreePort) CommitWorkspace(sessionID, workspaceRoot, message string, paths []string) (GitCommitResult, error) {
	res, err := p.snaps.CommitWorkspace(sessionID, workspaceRoot, message, paths)
	return toHTTPGitCommitResult(res), err
}

func (p testWorktreePort) MergeWorktree(sessionID, message string) (GitMergeResult, error) {
	res, err := p.snaps.MergeWorktree(sessionID, message)
	if err != nil {
		return GitMergeResult{}, err
	}
	return GitMergeResult{Merged: res.Merged, Commit: res.Commit, Branch: res.Branch, BaseBranch: res.BaseBranch, Message: res.Message}, nil
}

func postJSON(t *testing.T, srv *Server, path string, body any) *httptest.ResponseRecorder {
	t.Helper()
	raw, _ := json.Marshal(body)
	w := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodPost, path, bytes.NewReader(raw))
	srv.ServeHTTP(w, req)
	return w
}

func TestGitCommitEndpointStagesRecordsAuditAndRejectsReadOnly(t *testing.T) {
	root := initHTTPWorktreeRepo(t)
	store := openTestStore(t)
	if _, err := store.OpenSession("ses_git", []string{root}, "real"); err != nil {
		t.Fatal(err)
	}
	if _, err := store.OpenSession("ses_git_dry", []string{root}, "dry-run"); err != nil {
		t.Fatal(err)
	}
	snaps := snapshot.New(t.TempDir())
	port := testWorktreePort{snaps: snaps}
	srv := New(Options{Store: store, Snapshots: snaps, Worktrees: port, Git: port, DefaultRoots: []string{root}})

	if err := os.WriteFile(filepath.Join(root, "a.txt"), []byte("changed\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(root, "extra.txt"), []byte("new\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	w := postJSON(t, srv, "/sessions/ses_git/git/commit", map[string]any{"message": "  review fix  ", "paths": []string{"a.txt"}})
	if w.Code != http.StatusOK {
		t.Fatalf("commit failed: code=%d body=%s", w.Code, w.Body.String())
	}
	var resp struct {
		OK      bool     `json:"ok"`
		Commit  string   `json:"commit"`
		Branch  string   `json:"branch"`
		Message string   `json:"message"`
		Files   []string `json:"files"`
	}
	if err := json.Unmarshal(w.Body.Bytes(), &resp); err != nil {
		t.Fatal(err)
	}
	if !resp.OK || resp.Commit == "" || resp.Branch != "main" || resp.Message != "review fix" || len(resp.Files) != 1 || resp.Files[0] != "a.txt" {
		t.Fatalf("unexpected commit response: %s", w.Body.String())
	}
	if status := runHTTPWorktreeGit(t, root, "status", "--porcelain=v1"); status != "?? extra.txt" {
		t.Fatalf("only a.txt must be committed, status=%q", status)
	}
	events, err := store.ReadAfter("ses_git", -1)
	if err != nil {
		t.Fatal(err)
	}
	found := false
	for _, ev := range events {
		if ev.Type == "git/committed" {
			found = true
		}
	}
	if !found {
		t.Fatalf("expected git/committed audit event, got %v", events)
	}

	// Nothing left to commit returns 409.
	w = postJSON(t, srv, "/sessions/ses_git/git/commit", map[string]any{"message": "again", "paths": []string{"a.txt"}})
	if w.Code != http.StatusConflict || !bytes.Contains(w.Body.Bytes(), []byte("NOTHING_TO_COMMIT")) {
		t.Fatalf("expected 409 NOTHING_TO_COMMIT, got code=%d body=%s", w.Code, w.Body.String())
	}
	// Dry-run sessions never touch the working tree.
	w = postJSON(t, srv, "/sessions/ses_git_dry/git/commit", map[string]any{"message": "nope"})
	if w.Code != http.StatusConflict || !bytes.Contains(w.Body.Bytes(), []byte("SESSION_READ_ONLY")) {
		t.Fatalf("expected 409 SESSION_READ_ONLY, got code=%d body=%s", w.Code, w.Body.String())
	}
	// Traversal is rejected before git runs.
	w = postJSON(t, srv, "/sessions/ses_git/git/commit", map[string]any{"message": "bad", "paths": []string{"../x"}})
	if w.Code != http.StatusBadRequest || !bytes.Contains(w.Body.Bytes(), []byte("PATH_DENIED")) {
		t.Fatalf("expected 400 PATH_DENIED, got code=%d body=%s", w.Code, w.Body.String())
	}
}

func TestWorktreeMergeEndpointHandoff(t *testing.T) {
	root := initHTTPWorktreeRepo(t)
	store := openTestStore(t)
	snaps := snapshot.New(t.TempDir())
	port := testWorktreePort{snaps: snaps}
	srv := New(Options{Store: store, Snapshots: snaps, Worktrees: port, Git: port, DefaultRoots: []string{root}})
	w := postJSON(t, srv, "/sessions", map[string]any{"sessionId": "ses_wt", "workspaceRoots": []string{root}, "worktree": true})
	if w.Code != http.StatusCreated {
		t.Fatalf("create worktree session failed: code=%d body=%s", w.Code, w.Body.String())
	}
	st, err := snaps.WorktreeStatus("ses_wt")
	if err != nil || !st.Exists {
		t.Fatalf("worktree missing: %+v err=%v", st, err)
	}
	if err := os.WriteFile(filepath.Join(st.Path, "a.txt"), []byte("from-worktree\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	// Dirty worktree cannot be merged.
	w = postJSON(t, srv, "/sessions/ses_wt/worktree/merge", map[string]any{})
	if w.Code != http.StatusConflict || !bytes.Contains(w.Body.Bytes(), []byte("WORKTREE_DIRTY")) {
		t.Fatalf("expected 409 WORKTREE_DIRTY, got code=%d body=%s", w.Code, w.Body.String())
	}
	w = postJSON(t, srv, "/sessions/ses_wt/git/commit", map[string]any{"message": "worktree edit"})
	if w.Code != http.StatusOK {
		t.Fatalf("worktree commit failed: code=%d body=%s", w.Code, w.Body.String())
	}
	w = postJSON(t, srv, "/sessions/ses_wt/worktree/merge", map[string]any{"message": "handoff"})
	if w.Code != http.StatusOK {
		t.Fatalf("merge failed: code=%d body=%s", w.Code, w.Body.String())
	}
	var resp struct {
		OK         bool   `json:"ok"`
		Merged     bool   `json:"merged"`
		BaseBranch string `json:"baseBranch"`
		Commit     string `json:"commit"`
	}
	if err := json.Unmarshal(w.Body.Bytes(), &resp); err != nil {
		t.Fatal(err)
	}
	if !resp.OK || !resp.Merged || resp.BaseBranch != "main" || resp.Commit == "" {
		t.Fatalf("unexpected merge response: %s", w.Body.String())
	}
	got, _ := os.ReadFile(filepath.Join(root, "a.txt"))
	if string(got) != "from-worktree\n" {
		t.Fatalf("main branch not updated: %q", got)
	}
	events, err := store.ReadAfter("ses_wt", -1)
	if err != nil {
		t.Fatal(err)
	}
	found := false
	for _, ev := range events {
		if ev.Type == "git/merged" {
			found = true
		}
	}
	if !found {
		t.Fatalf("expected git/merged audit event, got %v", events)
	}
}
