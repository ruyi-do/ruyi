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
	"time"

	"ruyi.local/host/eventstore"
	"ruyi.local/host/jobs"
	"ruyi.local/host/mcpclient"
	"ruyi.local/host/provider"
	"ruyi.local/host/snapshot"
)

func openTestStore(t *testing.T) *eventstore.Store {
	t.Helper()
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	t.Cleanup(func() { _ = store.Close() })
	return store
}

func TestPromptAdmissionRejectedWhenKernelUnavailable(t *testing.T) {
	store := openTestStore(t)
	ses, err := store.OpenSession("ses_nokernel", []string{t.TempDir()}, "real")
	if err != nil {
		t.Fatalf("open session: %v", err)
	}
	_ = ses
	srv := New(Options{Store: store, DefaultRoots: []string{t.TempDir()}})

	w := httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/health", nil))
	if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), `"kernelAvailable":false`) {
		t.Fatalf("health should report kernelAvailable=false: code=%d body=%s", w.Code, w.Body.String())
	}
	w = httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodPost, "/sessions/ses_nokernel/prompt", bytes.NewBufferString(`{"text":"hello"}`))
	srv.ServeHTTP(w, req)
	if w.Code != http.StatusServiceUnavailable || !strings.Contains(w.Body.String(), "KERNEL_UNAVAILABLE") {
		t.Fatalf("prompt must be rejected with 503 KERNEL_UNAVAILABLE: code=%d body=%s", w.Code, w.Body.String())
	}
	inputs, err := store.ListInputs("ses_nokernel", "")
	if err != nil {
		t.Fatalf("list inputs: %v", err)
	}
	if len(inputs) != 0 {
		t.Fatalf("rejected prompt must not be admitted, got %d inputs", len(inputs))
	}
}

func TestSessionRenameAndSummaryTitle(t *testing.T) {
	store := openTestStore(t)
	if _, err := store.OpenSession("ses_rename", []string{t.TempDir()}, "real"); err != nil {
		t.Fatalf("open session: %v", err)
	}
	srv := New(Options{Store: store, DefaultRoots: []string{t.TempDir()}})

	w := httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions/ses_rename/rename", bytes.NewBufferString(`{"title":"Fix login flow"}`)))
	if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), "Fix login flow") {
		t.Fatalf("rename failed: code=%d body=%s", w.Code, w.Body.String())
	}
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/sessions/summary", nil))
	if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), "Fix login flow") {
		t.Fatalf("summary missing title: code=%d body=%s", w.Code, w.Body.String())
	}
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions/ses_rename/rename", bytes.NewBufferString(`{"title":"   "}`)))
	if w.Code != http.StatusBadRequest {
		t.Fatalf("empty title should be rejected, got %d", w.Code)
	}
}

func TestSkillsCRUDAndToggle(t *testing.T) {
	ruyiHome := t.TempDir()
	t.Setenv("RUYI_HOME", ruyiHome)
	store := openTestStore(t)
	srv := New(Options{Store: store, DefaultRoots: []string{t.TempDir()}})

	// Create user skill through API.
	w := httptest.NewRecorder()
	body := `{"description":"Review checklist","body":"# Review\nCheck tests.","enabled":true}`
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPut, "/skills/review-checklist", bytes.NewBufferString(body)))
	if w.Code != http.StatusOK {
		t.Fatalf("PUT skill failed: code=%d body=%s", w.Code, w.Body.String())
	}
	skillFile := filepath.Join(ruyiHome, "skills", "review-checklist", "SKILL.md")
	if _, err := os.Stat(skillFile); err != nil {
		t.Fatalf("expected skill file: %v", err)
	}

	// List shows enabled skill.
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/skills", nil))
	if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), `"name":"review-checklist"`) || !strings.Contains(w.Body.String(), `"enabled":true`) {
		t.Fatalf("skill list mismatch: code=%d body=%s", w.Code, w.Body.String())
	}

	// Disable via /skills/enabled.
	w = httptest.NewRecorder()
	toggleBody, _ := json.Marshal(map[string]any{"path": skillFile, "enabled": false})
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/skills/enabled", bytes.NewReader(toggleBody)))
	if w.Code != http.StatusOK {
		t.Fatalf("toggle failed: code=%d body=%s", w.Code, w.Body.String())
	}
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/skills", nil))
	if !strings.Contains(w.Body.String(), `"enabled":false`) {
		t.Fatalf("skill should be disabled: %s", w.Body.String())
	}

	// Delete user skill.
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodDelete, "/skills/review-checklist", nil))
	if w.Code != http.StatusOK {
		t.Fatalf("delete failed: code=%d body=%s", w.Code, w.Body.String())
	}
	if _, err := os.Stat(skillFile); !os.IsNotExist(err) {
		t.Fatalf("skill file should be removed, err=%v", err)
	}
}

func TestSkillSlashExpansion(t *testing.T) {
	ruyiHome := t.TempDir()
	t.Setenv("RUYI_HOME", ruyiHome)
	dir := filepath.Join(ruyiHome, "skills", "hello-skill")
	if err := os.MkdirAll(dir, 0o700); err != nil {
		t.Fatal(err)
	}
	raw := "---\nname: hello-skill\ndescription: Say hello\n---\n\nGreet the user politely.\n"
	if err := os.WriteFile(filepath.Join(dir, "SKILL.md"), []byte(raw), 0o600); err != nil {
		t.Fatal(err)
	}
	root := t.TempDir()
	store := openTestStore(t)
	if _, err := store.OpenSession("ses_skill", []string{root}, "real"); err != nil {
		t.Fatal(err)
	}
	srv := New(Options{Store: store, DefaultRoots: []string{root}})
	expanded, display, name := srv.expandSkillPrompt(root, "/hello-skill to Bob")
	if name != "hello-skill" || display != "/hello-skill to Bob" {
		t.Fatalf("unexpected expansion meta: name=%q display=%q", name, display)
	}
	if !strings.Contains(expanded, "Greet the user politely.") || !strings.Contains(expanded, "to Bob") || !strings.Contains(expanded, `<skill name="hello-skill">`) {
		t.Fatalf("unexpected expanded prompt: %s", expanded)
	}
	// Unknown slash command passes through unchanged.
	same, _, n := srv.expandSkillPrompt(root, "/unknown arg")
	if n != "" || same != "/unknown arg" {
		t.Fatalf("unknown command should pass through, got %q name=%q", same, n)
	}
}

func TestMcpRuntimeStatusIsHonest(t *testing.T) {
	ruyiHome := t.TempDir()
	t.Setenv("RUYI_HOME", ruyiHome)
	cfg := map[string]any{
		"mcpServers": map[string]any{
			"off": map[string]any{"command": "/bin/echo", "disabled": true},
		},
	}
	raw, _ := json.Marshal(cfg)
	if err := os.WriteFile(filepath.Join(ruyiHome, "mcp.json"), raw, 0o600); err != nil {
		t.Fatal(err)
	}
	store := openTestStore(t)
	mgr := mcpclient.NewManager(filepath.Join(ruyiHome, "mcp.json"))
	defer mgr.Close()
	srv := New(Options{Store: store, MCP: mgr, DefaultRoots: []string{ruyiHome}})

	var resp struct {
		RuntimeAttached bool              `json:"runtimeAttached"`
		Servers         []mcpServerStatus `json:"servers"`
	}
	w := httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/mcp/servers", nil))
	if w.Code != http.StatusOK {
		t.Fatalf("GET /mcp/servers failed: %d %s", w.Code, w.Body.String())
	}
	if err := json.Unmarshal(w.Body.Bytes(), &resp); err != nil {
		t.Fatal(err)
	}
	if !resp.RuntimeAttached || len(resp.Servers) != 1 {
		t.Fatalf("unexpected response: %+v", resp)
	}
	if resp.Servers[0].Status != "disabled" || resp.Servers[0].ToolCount != 0 {
		t.Fatalf("disabled server must not be reported connected: %+v", resp.Servers[0])
	}

	// Upsert a new disabled HTTP server and delete it again through API.
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPut, "/mcp/servers/demo",
		bytes.NewBufferString(`{"transport":"http","url":"http://127.0.0.1:1/mcp","disabled":true}`)))
	if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), `"name":"demo"`) {
		t.Fatalf("PUT server failed: code=%d body=%s", w.Code, w.Body.String())
	}
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodDelete, "/mcp/servers/demo", nil))
	if w.Code != http.StatusOK || strings.Contains(w.Body.String(), `"name":"demo"`) {
		t.Fatalf("DELETE server failed: code=%d body=%s", w.Code, w.Body.String())
	}
}

func TestWorkspaceFilesRespectGitignore(t *testing.T) {
	root := t.TempDir()
	write := func(rel, content string) {
		full := filepath.Join(root, rel)
		if err := os.MkdirAll(filepath.Dir(full), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(full, []byte(content), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	write(".gitignore", "secret/\n*.log\n!important.log\n")
	write("keep.txt", "ok")
	write("secret/token.txt", "hidden")
	write("debug.log", "ignored")
	write("important.log", "kept")
	store := openTestStore(t)
	srv := New(Options{Store: store, DefaultRoots: []string{root}})

	w := httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/workspace/files?limit=200", nil))
	if w.Code != http.StatusOK {
		t.Fatalf("files failed: %d %s", w.Code, w.Body.String())
	}
	body := w.Body.String()
	if !strings.Contains(body, `"path":"keep.txt"`) {
		t.Fatalf("keep.txt should be listed: %s", body)
	}
	if strings.Contains(body, `"secret/token.txt"`) || strings.Contains(body, `"debug.log"`) {
		t.Fatalf("gitignored files must be filtered: %s", body)
	}
	if !strings.Contains(body, `"important.log"`) {
		t.Fatalf("negated gitignore rule should keep important.log: %s", body)
	}
}

func TestProviderTestEndpoint(t *testing.T) {
	probe := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/models" && r.URL.Path != "/v1/models" {
			http.NotFound(w, r)
			return
		}
		if r.Header.Get("Authorization") != "Bearer sk-test" {
			w.WriteHeader(http.StatusUnauthorized)
			_, _ = w.Write([]byte(`{"error":"bad key"}`))
			return
		}
		_, _ = w.Write([]byte(`{"data":[{"id":"m1"},{"id":"m2"}]}`))
	}))
	defer probe.Close()
	reg := provider.NewRegistry(provider.RegistryOptions{Env: map[string]string{}, AuthFilePath: "/nonexistent/auth.json"})
	srv := New(Options{Providers: reg, Store: openTestStore(t)})

	w := httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/providers/test",
		bytes.NewBufferString(`{"provider":"deepseek","baseUrl":"`+probe.URL+`","apiKey":"sk-test"}`)))
	if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), `"ok":true`) || !strings.Contains(w.Body.String(), `"modelCount":2`) {
		t.Fatalf("provider test success mismatch: code=%d body=%s", w.Code, w.Body.String())
	}
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/providers/test",
		bytes.NewBufferString(`{"provider":"deepseek","baseUrl":"`+probe.URL+`","apiKey":"wrong"}`)))
	if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), `"ok":false`) {
		t.Fatalf("provider test failure mismatch: code=%d body=%s", w.Code, w.Body.String())
	}
}

func TestWorktreeDiffScope(t *testing.T) {
	root := t.TempDir()
	runGit := func(args ...string) {
		t.Helper()
		cmd := exec.Command("git", append([]string{"-C", root}, args...)...)
		cmd.Env = append(os.Environ(),
			"GIT_AUTHOR_NAME=ruyi-test",
			"GIT_AUTHOR_EMAIL=test@example.com",
			"GIT_COMMITTER_NAME=ruyi-test",
			"GIT_COMMITTER_EMAIL=test@example.com",
		)
		if out, err := cmd.CombinedOutput(); err != nil {
			t.Fatalf("git %v failed: %v (%s)", args, err, string(out))
		}
	}
	runGit("init")
	if err := os.WriteFile(filepath.Join(root, "app.txt"), []byte("one\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	runGit("add", "app.txt")
	runGit("commit", "-m", "init")
	if err := os.WriteFile(filepath.Join(root, "app.txt"), []byte("one\ntwo\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	store := openTestStore(t)
	if _, err := store.OpenSession("ses_git", []string{root}, "real"); err != nil {
		t.Fatal(err)
	}
	srv := New(Options{Store: store, DefaultRoots: []string{root}})
	w := httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/sessions/ses_git/snapshots/diff?scope=worktree", nil))
	if w.Code != http.StatusOK {
		t.Fatalf("worktree diff failed: code=%d body=%s", w.Code, w.Body.String())
	}
	body := w.Body.String()
	if !strings.Contains(body, "+two") || !strings.Contains(body, `"app.txt"`) {
		t.Fatalf("worktree diff missing change: %s", body)
	}
}

func TestStageRevertWithPaths(t *testing.T) {
	root := t.TempDir()
	runGit := func(args ...string) {
		t.Helper()
		cmd := exec.Command("git", append([]string{"-C", root}, args...)...)
		cmd.Env = append(os.Environ(),
			"GIT_AUTHOR_NAME=ruyi-test",
			"GIT_AUTHOR_EMAIL=test@example.com",
			"GIT_COMMITTER_NAME=ruyi-test",
			"GIT_COMMITTER_EMAIL=test@example.com",
		)
		if out, err := cmd.CombinedOutput(); err != nil {
			t.Fatalf("git %v failed: %v (%s)", args, err, string(out))
		}
	}
	runGit("init")
	if err := os.WriteFile(filepath.Join(root, "a.txt"), []byte("a0\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(root, "b.txt"), []byte("b0\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	runGit("add", "a.txt", "b.txt")
	runGit("commit", "-m", "init")

	store := openTestStore(t)
	snaps := snapshot.New(t.TempDir())
	if _, err := store.OpenSession("ses_partial", []string{root}, "real"); err != nil {
		t.Fatal(err)
	}
	oid1, err := snaps.CreateSnapshot("ses_partial", root, "pre")
	if err != nil {
		t.Fatalf("snapshot pre: %v", err)
	}
	if err := store.InsertSnapshot(eventstore.SnapshotRecord{
		SnapshotID: "snap_pre", SessionID: "ses_partial", Turn: 1, Step: 1, Phase: "pre", RepoOID: oid1,
	}); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(root, "a.txt"), []byte("a1\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(root, "b.txt"), []byte("b1\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	srv := New(Options{Store: store, Snapshots: snaps, DefaultRoots: []string{root}})

	// Reject traversal paths.
	w := httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions/ses_partial/revert/stage",
		bytes.NewBufferString(`{"snapshotId":"snap_pre","paths":["../escape.txt"]}`)))
	if w.Code != http.StatusBadRequest || !strings.Contains(w.Body.String(), "INVALID_PATH") {
		t.Fatalf("traversal path must be rejected: code=%d body=%s", w.Code, w.Body.String())
	}

	// Stage revert for a.txt only.
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions/ses_partial/revert/stage",
		bytes.NewBufferString(`{"snapshotId":"snap_pre","paths":["a.txt"]}`)))
	if w.Code != http.StatusOK {
		t.Fatalf("partial stage revert failed: code=%d body=%s", w.Code, w.Body.String())
	}
	gotA, _ := os.ReadFile(filepath.Join(root, "a.txt"))
	gotB, _ := os.ReadFile(filepath.Join(root, "b.txt"))
	if string(gotA) != "a0\n" {
		t.Fatalf("a.txt should be restored to snapshot content, got %q", string(gotA))
	}
	if string(gotB) != "b1\n" {
		t.Fatalf("b.txt must stay untouched by partial revert, got %q", string(gotB))
	}

	// Cancelling the staged partial revert restores the redo snapshot.
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions/ses_partial/revert/cancel", bytes.NewBufferString(`{}`)))
	if w.Code != http.StatusOK {
		t.Fatalf("cancel revert failed: code=%d body=%s", w.Code, w.Body.String())
	}
	gotA, _ = os.ReadFile(filepath.Join(root, "a.txt"))
	gotB, _ = os.ReadFile(filepath.Join(root, "b.txt"))
	if string(gotA) != "a1\n" || string(gotB) != "b1\n" {
		t.Fatalf("cancel should restore redo snapshot, got a=%q b=%q", string(gotA), string(gotB))
	}
}

func TestJobOutputStreamSSE(t *testing.T) {
	store := openTestStore(t)
	if _, err := store.OpenSession("ses_job", []string{t.TempDir()}, "real"); err != nil {
		t.Fatal(err)
	}
	jm := jobs.NewManager()
	job, err := jm.Register("job_1", "ses_job", "shell", 12345, &nopWriteCloser{})
	if err != nil {
		t.Fatalf("register job: %v", err)
	}
	job.AppendOutput([]byte("line1\nline2\n"), 4096)
	jm.MarkDone("job_1", 0)
	srv := New(Options{Store: store, Jobs: jm, DefaultRoots: []string{t.TempDir()}})

	w := httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/sessions/ses_job/jobs/job_1/output/stream?offset=0", nil))
	if w.Code != http.StatusOK {
		t.Fatalf("job stream failed: code=%d body=%s", w.Code, w.Body.String())
	}
	body := w.Body.String()
	if !strings.Contains(body, "event: output") || !strings.Contains(body, "line1") || !strings.Contains(body, "event: done") {
		t.Fatalf("unexpected job stream output: %s", body)
	}
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/sessions/ses_job/jobs/unknown/output/stream", nil))
	if w.Code != http.StatusNotFound {
		t.Fatalf("unknown job stream should 404, got %d", w.Code)
	}
}

func TestJobOutputStreamLiveNotify(t *testing.T) {
	store := openTestStore(t)
	if _, err := store.OpenSession("ses_job_live", []string{t.TempDir()}, "real"); err != nil {
		t.Fatal(err)
	}
	jm := jobs.NewManager()
	job, err := jm.Register("job_live", "ses_job_live", "shell", 12346, &nopWriteCloser{})
	if err != nil {
		t.Fatalf("register job: %v", err)
	}
	srv := New(Options{Store: store, Jobs: jm, DefaultRoots: []string{t.TempDir()}})
	ts := httptest.NewServer(srv)
	defer ts.Close()

	resp, err := http.Get(ts.URL + "/sessions/ses_job_live/jobs/job_live/output/stream?offset=0")
	if err != nil {
		t.Fatalf("open stream: %v", err)
	}
	defer resp.Body.Close()

	start := time.Now()
	go func() {
		time.Sleep(5 * time.Millisecond)
		job.AppendOutput([]byte("live-chunk\n"), 4096)
		time.Sleep(5 * time.Millisecond)
		jm.MarkDone("job_live", 0)
	}()

	var buf strings.Builder
	tmp := make([]byte, 4096)
	for {
		n, rErr := resp.Body.Read(tmp)
		if n > 0 {
			buf.Write(tmp[:n])
		}
		if strings.Contains(buf.String(), "event: done") || rErr != nil {
			break
		}
	}
	elapsed := time.Since(start)
	body := buf.String()
	if !strings.Contains(body, "live-chunk") || !strings.Contains(body, "event: done") {
		t.Fatalf("unexpected live job stream body: %s", body)
	}
	if elapsed > 80*time.Millisecond {
		t.Fatalf("live job stream too slow (expected event-driven wakeup): %v", elapsed)
	}
}
