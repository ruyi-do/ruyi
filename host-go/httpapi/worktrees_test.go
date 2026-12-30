package httpapi

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"

	"ruyi.local/host/eventstore"
	"ruyi.local/host/snapshot"
)

// testWorktreePort is the httpapi-side adapter over snapshot.ShadowGit.
type testWorktreePort struct{ snaps *snapshot.ShadowGit }

func worktreeStatusFromSnapshot(st snapshot.WorktreeStatus) WorktreeStatus {
	return WorktreeStatus{
		SessionID: st.SessionID, Path: st.Path, RepoRoot: st.RepoRoot,
		Branch: st.Branch, BaseBranch: st.BaseBranch, Dirty: st.Dirty,
		ChangedCount: st.ChangedCount, Ahead: st.Ahead, Behind: st.Behind, Exists: st.Exists,
	}
}

func (p testWorktreePort) AddWorktree(sessionID, repoRoot, baseBranch string) (WorktreeStatus, error) {
	st, err := p.snaps.AddWorktree(sessionID, repoRoot, baseBranch)
	return worktreeStatusFromSnapshot(st), err
}

func (p testWorktreePort) GetWorktreeStatus(sessionID string) (WorktreeStatus, error) {
	st, err := p.snaps.WorktreeStatus(sessionID)
	return worktreeStatusFromSnapshot(st), err
}

func (p testWorktreePort) WorktreeList() ([]WorktreeStatus, error) {
	list, err := p.snaps.ListWorktrees()
	if err != nil {
		return nil, err
	}
	out := make([]WorktreeStatus, 0, len(list))
	for _, st := range list {
		out = append(out, worktreeStatusFromSnapshot(st))
	}
	return out, nil
}

func (p testWorktreePort) RemoveWorktree(sessionID string, force bool) error {
	return p.snaps.RemoveWorktree(sessionID, force)
}

func runHTTPWorktreeGit(t *testing.T, dir string, args ...string) string {
	t.Helper()
	cmd := exec.Command("git", append([]string{"-C", dir}, args...)...)
	cmd.Env = append(os.Environ(), "GIT_CONFIG_NOSYSTEM=1", "GIT_CONFIG_GLOBAL=/dev/null", "GIT_TERMINAL_PROMPT=0")
	out, err := cmd.CombinedOutput()
	if err != nil {
		t.Fatalf("git %v failed: %v\n%s", args, err, out)
	}
	return strings.TrimSpace(string(out))
}

func initHTTPWorktreeRepo(t *testing.T) string {
	t.Helper()
	if _, err := exec.LookPath("git"); err != nil {
		t.Skip("git not available")
	}
	dir := t.TempDir()
	runHTTPWorktreeGit(t, dir, "init", "-q", "-b", "main")
	runHTTPWorktreeGit(t, dir, "config", "user.email", "test@example.com")
	runHTTPWorktreeGit(t, dir, "config", "user.name", "test")
	if err := os.WriteFile(filepath.Join(dir, "a.txt"), []byte("base\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	runHTTPWorktreeGit(t, dir, "add", "a.txt")
	runHTTPWorktreeGit(t, dir, "commit", "-q", "-m", "init")
	return dir
}

type worktreeTestEnv struct {
	srv   *Server
	store *eventstore.Store
	snaps *snapshot.ShadowGit
	repo  string
}

func newWorktreeTestEnv(t *testing.T) *worktreeTestEnv {
	t.Helper()
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	snaps := snapshot.New(t.TempDir())
	snaps.WorktreeRoot = filepath.Join(t.TempDir(), "worktrees")
	repo := initHTTPWorktreeRepo(t)
	srv := New(Options{Store: store, Snapshots: snaps, Worktrees: testWorktreePort{snaps}, DefaultRoots: []string{repo}})
	t.Cleanup(func() { _ = store.Close() })
	return &worktreeTestEnv{srv: srv, store: store, snaps: snaps, repo: repo}
}

func doWorktreeRequest(t *testing.T, srv *Server, method, path, body string) (int, []byte) {
	t.Helper()
	var req *http.Request
	if body == "" {
		req = httptest.NewRequest(method, path, nil)
	} else {
		req = httptest.NewRequest(method, path, strings.NewReader(body))
	}
	w := httptest.NewRecorder()
	srv.ServeHTTP(w, req)
	return w.Code, w.Body.Bytes()
}

func errorCodeOf(t *testing.T, raw []byte) string {
	t.Helper()
	var e struct {
		Error struct {
			Code string `json:"code"`
		} `json:"error"`
	}
	if err := json.Unmarshal(raw, &e); err != nil {
		t.Fatalf("decode error body %q: %v", raw, err)
	}
	return e.Error.Code
}

type createdWorktreeSession struct {
	SessionID      string   `json:"sessionId"`
	WorkspaceRoots []string `json:"workspaceRoots"`
	Worktree       *struct {
		Exists   bool   `json:"exists"`
		Branch   string `json:"branch"`
		Path     string `json:"path"`
		Dirty    bool   `json:"dirty"`
		Ahead    int    `json:"ahead"`
		Behind   int    `json:"behind"`
		RepoRoot string `json:"repoRoot"`
	} `json:"worktree"`
}

func createWorktreeSessionViaHTTP(t *testing.T, env *worktreeTestEnv) createdWorktreeSession {
	t.Helper()
	body, _ := json.Marshal(map[string]any{"workspaceRoots": []string{env.repo}, "worktree": true})
	code, raw := doWorktreeRequest(t, env.srv, http.MethodPost, "/sessions", string(body))
	if code != http.StatusCreated {
		t.Fatalf("POST /sessions worktree want 201 got %d body=%s", code, raw)
	}
	var out createdWorktreeSession
	if err := json.Unmarshal(raw, &out); err != nil {
		t.Fatalf("decode create response: %v", err)
	}
	return out
}

func TestCreateSessionWithWorktree(t *testing.T) {
	env := newWorktreeTestEnv(t)
	created := createWorktreeSessionViaHTTP(t, env)
	if created.SessionID == "" {
		t.Fatal("expected generated session id")
	}
	if len(created.WorkspaceRoots) != 1 || !strings.HasPrefix(created.WorkspaceRoots[0], env.snaps.WorktreeRoot) {
		t.Fatalf("workspace root should be the worktree path: %v (root %s)", created.WorkspaceRoots, env.snaps.WorktreeRoot)
	}
	if created.Worktree == nil || !created.Worktree.Exists || created.Worktree.Branch != "ruyi/wt-"+created.SessionID {
		t.Fatalf("unexpected worktree payload: %+v", created.Worktree)
	}
	if _, err := os.Stat(filepath.Join(created.Worktree.Path, "a.txt")); err != nil {
		t.Fatalf("worktree checkout missing a.txt: %v", err)
	}

	// GET /sessions/{id}/worktree reports the same branch.
	code, raw := doWorktreeRequest(t, env.srv, http.MethodGet, "/sessions/"+created.SessionID+"/worktree", "")
	if code != http.StatusOK {
		t.Fatalf("GET worktree status: %d %s", code, raw)
	}
	var st WorktreeStatus
	if err := json.Unmarshal(raw, &st); err != nil {
		t.Fatal(err)
	}
	if !st.Exists || st.Branch != created.Worktree.Branch || st.Dirty {
		t.Fatalf("unexpected worktree status: %+v", st)
	}

	// Dirty the worktree: status flips and a non-forced remove is refused with 409.
	if err := os.WriteFile(filepath.Join(created.Worktree.Path, "a.txt"), []byte("dirty\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	code, raw = doWorktreeRequest(t, env.srv, http.MethodGet, "/sessions/"+created.SessionID+"/worktree", "")
	var dirty WorktreeStatus
	_ = json.Unmarshal(raw, &dirty)
	if code != http.StatusOK || !dirty.Dirty || dirty.ChangedCount != 1 {
		t.Fatalf("expected dirty status, code=%d body=%s", code, raw)
	}
	code, raw = doWorktreeRequest(t, env.srv, http.MethodPost, "/sessions/"+created.SessionID+"/worktree/remove", `{}`)
	if code != http.StatusConflict || errorCodeOf(t, raw) != "WORKTREE_DIRTY" {
		t.Fatalf("dirty remove must be 409 WORKTREE_DIRTY, got %d %s", code, raw)
	}
	if _, err := os.Stat(created.Worktree.Path); err != nil {
		t.Fatal("refused remove must keep the worktree on disk")
	}

	// Explicit force remove succeeds and clears the worktree.
	code, raw = doWorktreeRequest(t, env.srv, http.MethodPost, "/sessions/"+created.SessionID+"/worktree/remove", `{"force":true}`)
	if code != http.StatusOK {
		t.Fatalf("force remove: %d %s", code, raw)
	}
	if _, err := os.Stat(created.Worktree.Path); !os.IsNotExist(err) {
		t.Fatal("worktree directory should be gone after remove")
	}
	code, raw = doWorktreeRequest(t, env.srv, http.MethodGet, "/sessions/"+created.SessionID+"/worktree", "")
	var after WorktreeStatus
	_ = json.Unmarshal(raw, &after)
	if code != http.StatusOK || after.Exists {
		t.Fatalf("worktree should be gone after remove: %s", raw)
	}

	// GET /worktrees lists managed worktrees (empty after removal).
	code, raw = doWorktreeRequest(t, env.srv, http.MethodGet, "/worktrees", "")
	if code != http.StatusOK || !strings.Contains(string(raw), `"worktrees"`) {
		t.Fatalf("GET /worktrees: %d %s", code, raw)
	}
}

func TestWorktreeCleanupRequiredOnDeleteAndArchive(t *testing.T) {
	env := newWorktreeTestEnv(t)
	created := createWorktreeSessionViaHTTP(t, env)
	if err := os.WriteFile(filepath.Join(created.Worktree.Path, "a.txt"), []byte("dirty\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	code, raw := doWorktreeRequest(t, env.srv, http.MethodDelete, "/sessions/"+created.SessionID+"?cleanupWorktree=true", "")
	if code != http.StatusConflict || errorCodeOf(t, raw) != "WORKTREE_DIRTY" {
		t.Fatalf("DELETE with dirty worktree must 409 WORKTREE_DIRTY: %d %s", code, raw)
	}
	if _, ok, err := env.store.GetSession(created.SessionID); err != nil || !ok {
		t.Fatalf("session must survive refused delete: ok=%v err=%v", ok, err)
	}
	_ = os.WriteFile(filepath.Join(created.Worktree.Path, "a.txt"), []byte("base\n"), 0o644)
	code, raw = doWorktreeRequest(t, env.srv, http.MethodDelete, "/sessions/"+created.SessionID+"?cleanupWorktree=true", "")
	if code != http.StatusOK {
		t.Fatalf("DELETE clean worktree session want 200 got %d %s", code, raw)
	}
	if _, err := os.Stat(created.Worktree.Path); !os.IsNotExist(err) {
		t.Fatal("cleanupWorktree delete must remove the worktree")
	}

	second := createWorktreeSessionViaHTTP(t, env)
	if err := os.WriteFile(filepath.Join(second.Worktree.Path, "a.txt"), []byte("dirty\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	code, raw = doWorktreeRequest(t, env.srv, http.MethodPost, "/sessions/"+second.SessionID+"/archive", `{"archived":true,"cleanupWorktree":true}`)
	if code != http.StatusConflict || errorCodeOf(t, raw) != "WORKTREE_DIRTY" {
		t.Fatalf("archive with dirty worktree must 409 WORKTREE_DIRTY: %d %s", code, raw)
	}
	_ = os.WriteFile(filepath.Join(second.Worktree.Path, "a.txt"), []byte("base\n"), 0o644)
	code, raw = doWorktreeRequest(t, env.srv, http.MethodPost, "/sessions/"+second.SessionID+"/archive", `{"archived":true,"cleanupWorktree":true}`)
	if code != http.StatusOK {
		t.Fatalf("archive clean worktree session: %d %s", code, raw)
	}
	if _, err := os.Stat(second.Worktree.Path); !os.IsNotExist(err) {
		t.Fatal("cleanupWorktree archive must remove the worktree")
	}
}

func TestWorktreeSessionsIsolatedViaHTTP(t *testing.T) {
	env := newWorktreeTestEnv(t)
	a := createWorktreeSessionViaHTTP(t, env)
	b := createWorktreeSessionViaHTTP(t, env)
	if a.SessionID == b.SessionID || a.Worktree.Path == b.Worktree.Path {
		t.Fatalf("worktree sessions must be distinct: %+v %+v", a, b)
	}
	preA, err := env.snaps.CreateSnapshot(a.SessionID, a.Worktree.Path, "pre")
	if err != nil {
		t.Fatal(err)
	}
	preB, err := env.snaps.CreateSnapshot(b.SessionID, b.Worktree.Path, "pre")
	if err != nil {
		t.Fatal(err)
	}
	_ = os.WriteFile(filepath.Join(a.Worktree.Path, "a.txt"), []byte("from-a\n"), 0o644)
	_ = os.WriteFile(filepath.Join(b.Worktree.Path, "a.txt"), []byte("from-b\n"), 0o644)
	rawA, _ := os.ReadFile(filepath.Join(a.Worktree.Path, "a.txt"))
	rawB, _ := os.ReadFile(filepath.Join(b.Worktree.Path, "a.txt"))
	if string(rawA) != "from-a\n" || string(rawB) != "from-b\n" {
		t.Fatalf("same-path edits leaked across worktrees: %q %q", rawA, rawB)
	}
	postA, err := env.snaps.CreateSnapshot(a.SessionID, a.Worktree.Path, "post")
	if err != nil {
		t.Fatal(err)
	}
	postB, err := env.snaps.CreateSnapshot(b.SessionID, b.Worktree.Path, "post")
	if err != nil {
		t.Fatal(err)
	}
	if paths, err := env.snaps.DiffPaths(a.SessionID, a.Worktree.Path, preA, postA); err != nil || len(paths) != 1 || paths[0] != "a.txt" {
		t.Fatalf("session a snapshot diff: %v %v", paths, err)
	}
	if paths, err := env.snaps.DiffPaths(b.SessionID, b.Worktree.Path, preB, postB); err != nil || len(paths) != 1 || paths[0] != "a.txt" {
		t.Fatalf("session b snapshot diff: %v %v", paths, err)
	}
	diffA, _, _ := env.snaps.DiffUnified(a.SessionID, a.Worktree.Path, preA, postA, 1<<20)
	if !strings.Contains(diffA, "from-a") || strings.Contains(diffA, "from-b") {
		t.Fatalf("session a diff not isolated: %q", diffA)
	}
}

func TestCreateSessionWorktreeValidation(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	snaps := snapshot.New(t.TempDir())
	snaps.WorktreeRoot = filepath.Join(t.TempDir(), "worktrees")
	repo := initHTTPWorktreeRepo(t)

	// No WorktreeService wired: worktree mode is unavailable (503), normal create still works.
	srvNoWT := New(Options{Store: store, Snapshots: snaps, DefaultRoots: []string{repo}})
	code, raw := doWorktreeRequest(t, srvNoWT, http.MethodPost, "/sessions", `{"worktree":true}`)
	if code != http.StatusServiceUnavailable || errorCodeOf(t, raw) != "WORKTREES_UNAVAILABLE" {
		t.Fatalf("missing worktree service must 503: %d %s", code, raw)
	}

	srv := New(Options{Store: store, Snapshots: snaps, Worktrees: testWorktreePort{snaps}, DefaultRoots: []string{repo}})
	code, raw = doWorktreeRequest(t, srv, http.MethodPost, "/sessions", `{"workspaceRoots":["/a","/b"],"worktree":true}`)
	if code != http.StatusBadRequest || errorCodeOf(t, raw) != "INVALID_WORKTREE_ROOT" {
		t.Fatalf("two roots must 400 INVALID_WORKTREE_ROOT: %d %s", code, raw)
	}
	notRepo := t.TempDir()
	badBody, _ := json.Marshal(map[string]any{"workspaceRoots": []string{notRepo}, "worktree": true})
	code, raw = doWorktreeRequest(t, srv, http.MethodPost, "/sessions", string(badBody))
	if code != http.StatusBadRequest || errorCodeOf(t, raw) != "NOT_A_GIT_REPO" {
		t.Fatalf("non-repo must 400 NOT_A_GIT_REPO: %d %s", code, raw)
	}

	// Explicit sessionId is honoured for worktree mode.
	namedBody, _ := json.Marshal(map[string]any{"sessionId": "ses_wt_named", "workspaceRoots": []string{repo}, "worktree": true})
	code, raw = doWorktreeRequest(t, srv, http.MethodPost, "/sessions", string(namedBody))
	if code != http.StatusCreated || !strings.Contains(string(raw), "ses_wt_named") {
		t.Fatalf("named worktree session: %d %s", code, raw)
	}

	// Non-worktree create is untouched: no worktree key, status endpoint reports exists=false.
	code, raw = doWorktreeRequest(t, srv, http.MethodPost, "/sessions", `{"sessionId":"ses_plain"}`)
	if code != http.StatusCreated || strings.Contains(string(raw), `"worktree"`) {
		t.Fatalf("plain create must not include worktree: %d %s", code, raw)
	}
	code, raw = doWorktreeRequest(t, srv, http.MethodGet, "/sessions/ses_plain/worktree", "")
	var st WorktreeStatus
	_ = json.Unmarshal(raw, &st)
	if code != http.StatusOK || st.Exists {
		t.Fatalf("plain session status must exists=false: %d %s", code, raw)
	}
}
