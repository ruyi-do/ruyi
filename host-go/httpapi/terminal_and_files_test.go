package httpapi

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
	"time"

	"ruyi.local/host/eventstore"
)

func TestWorkspaceFileCRUDAndSafety(t *testing.T) {
	ws := t.TempDir()
	srv := New(Options{DefaultRoots: []string{ws}})

	post := func(method, path string, body map[string]any) *httptest.ResponseRecorder {
		b, _ := json.Marshal(body)
		req := httptest.NewRequest(method, path, bytes.NewReader(b))
		req.Header.Set("Content-Type", "application/json")
		w := httptest.NewRecorder()
		srv.ServeHTTP(w, req)
		return w
	}

	// Reject traversal, case-varied sensitive dirs, .ruyi, and arbitrary roots.
	if w := post(http.MethodPost, "/workspace/files/create", map[string]any{"root": ws, "path": "../escape.txt"}); w.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 for traversal, got %d %s", w.Code, w.Body.String())
	}
	if w := post(http.MethodPost, "/workspace/files/create", map[string]any{"root": ws, "path": ".git/config", "content": "bad"}); w.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 for .git path, got %d %s", w.Code, w.Body.String())
	}
	if w := post(http.MethodPost, "/workspace/files/create", map[string]any{"root": ws, "path": ".GIT/config", "content": "bad"}); w.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 for .GIT path, got %d %s", w.Code, w.Body.String())
	}
	if w := post(http.MethodPost, "/workspace/files/create", map[string]any{"root": ws, "path": ".ruyi/auth.json", "content": "bad"}); w.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 for .ruyi path, got %d %s", w.Code, w.Body.String())
	}
	otherRoot := t.TempDir()
	if w := post(http.MethodPost, "/workspace/files/create", map[string]any{"root": otherRoot, "path": "x.txt", "content": "bad"}); w.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 for unconfigured root, got %d %s", w.Code, w.Body.String())
	}

	// Create -> Write -> Read -> Rename -> Delete round-trip.
	if w := post(http.MethodPost, "/workspace/files/create", map[string]any{"root": ws, "path": "notes/hello.txt", "content": "hi"}); w.Code != http.StatusOK {
		t.Fatalf("create failed: %d %s", w.Code, w.Body.String())
	}
	if w := post(http.MethodPut, "/workspace/files/write", map[string]any{"root": ws, "path": "notes/hello.txt", "content": "updated"}); w.Code != http.StatusOK {
		t.Fatalf("write failed: %d %s", w.Code, w.Body.String())
	}
	getRead := func(query string) *httptest.ResponseRecorder {
		req := httptest.NewRequest(http.MethodGet, "/workspace/files/read?"+query, nil)
		w := httptest.NewRecorder()
		srv.ServeHTTP(w, req)
		return w
	}
	if w := getRead("root=" + ws + "&path=../escape.txt"); w.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 for read traversal, got %d %s", w.Code, w.Body.String())
	}
	if w := getRead("root=" + ws + "&path=.git/config"); w.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 for read .git, got %d %s", w.Code, w.Body.String())
	}
	if w := getRead("root=" + otherRoot + "&path=x.txt"); w.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 for read unconfigured root, got %d %s", w.Code, w.Body.String())
	}
	if w := getRead("root=" + ws + "&path=notes/missing.txt"); w.Code != http.StatusNotFound {
		t.Fatalf("expected 404 for missing file, got %d %s", w.Code, w.Body.String())
	}
	if w := getRead("root=" + ws + "&path=notes"); w.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 for reading directory, got %d %s", w.Code, w.Body.String())
	}
	if w := getRead("root=" + ws + "&path=notes/hello.txt&maxBytes=4"); w.Code != http.StatusOK {
		t.Fatalf("read failed: %d %s", w.Code, w.Body.String())
	} else {
		var resp struct {
			OK        bool   `json:"ok"`
			Path      string `json:"path"`
			Content   string `json:"content"`
			Truncated bool   `json:"truncated"`
			Size      int64  `json:"size"`
		}
		if err := json.Unmarshal(w.Body.Bytes(), &resp); err != nil {
			t.Fatal(err)
		}
		if !resp.OK || resp.Path != "notes/hello.txt" || resp.Content != "upda" || !resp.Truncated || resp.Size != 7 {
			t.Fatalf("unexpected truncated read response: %+v", resp)
		}
	}
	if raw, err := os.ReadFile(filepath.Join(ws, "notes", "hello.txt")); err != nil || string(raw) != "updated" {
		t.Fatalf("unexpected content: %q err=%v", string(raw), err)
	}
	if w := post(http.MethodPost, "/workspace/files/rename", map[string]any{"root": ws, "from": "notes/hello.txt", "to": "notes/world.txt"}); w.Code != http.StatusOK {
		t.Fatalf("rename failed: %d %s", w.Code, w.Body.String())
	}
	if w := post(http.MethodPost, "/workspace/files/delete", map[string]any{"root": ws, "path": "notes/world.txt"}); w.Code != http.StatusOK {
		t.Fatalf("delete failed: %d %s", w.Code, w.Body.String())
	}
	if _, err := os.Stat(filepath.Join(ws, "notes", "world.txt")); !os.IsNotExist(err) {
		t.Fatalf("expected file to be deleted, err=%v", err)
	}
}

func TestWorkspaceGitStatusIncludesFiles(t *testing.T) {
	ws := t.TempDir()
	run := func(args ...string) {
		t.Helper()
		cmd := exec.Command("git", append([]string{"-C", ws}, args...)...)
		if out, err := cmd.CombinedOutput(); err != nil {
			t.Fatalf("git %v: %v %s", args, err, string(out))
		}
	}
	run("init", "-b", "main")
	if err := os.WriteFile(filepath.Join(ws, "a.txt"), []byte("one\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	srv := New(Options{DefaultRoots: []string{ws}})
	w := httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/workspace/git/status?root="+ws, nil))
	if w.Code != http.StatusOK {
		t.Fatalf("status=%d body=%s", w.Code, w.Body.String())
	}
	var resp struct {
		IsRepo       bool            `json:"isRepo"`
		Dirty        bool            `json:"dirty"`
		ChangedCount int             `json:"changedCount"`
		Files        []gitStatusFile `json:"files"`
	}
	if err := json.Unmarshal(w.Body.Bytes(), &resp); err != nil {
		t.Fatal(err)
	}
	if !resp.IsRepo || !resp.Dirty || resp.ChangedCount != 1 || len(resp.Files) != 1 || resp.Files[0].Path != "a.txt" {
		t.Fatalf("unexpected git status response: %+v", resp)
	}
}

func TestInteractivePTYTerminalRoundTrip(t *testing.T) {
	if runtime.GOOS != "darwin" {
		t.Skip("darwin-only PTY test")
	}
	ws := t.TempDir()
	store, err := eventstore.Open(filepath.Join(t.TempDir(), "events.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	ses, err := store.OpenSession("ses_pty_test", []string{ws}, "dry-run")
	if err != nil {
		t.Fatal(err)
	}
	srv := New(Options{Store: store, DefaultRoots: []string{ws}})
	httpSrv := httptest.NewServer(srv)
	defer httpSrv.Close()

	// Create PTY terminal.
	resp, err := http.Post(httpSrv.URL+"/sessions/"+ses.SessionID+"/terminal", "application/json", strings.NewReader(`{"cols":100,"rows":30}`))
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("create terminal status=%d", resp.StatusCode)
	}
	var created struct {
		TerminalID string `json:"terminalId"`
		Running    bool   `json:"running"`
	}
	if err := json.NewDecoder(resp.Body).Decode(&created); err != nil {
		t.Fatal(err)
	}
	if created.TerminalID == "" || !created.Running {
		t.Fatalf("unexpected terminal create response: %+v", created)
	}
	defer func() {
		_, _ = http.Post(httpSrv.URL+"/sessions/"+ses.SessionID+"/terminal/"+created.TerminalID+"/kill", "application/json", strings.NewReader(`{}`))
	}()

	// Resize PTY.
	resizeResp, err := http.Post(httpSrv.URL+"/sessions/"+ses.SessionID+"/terminal/"+created.TerminalID+"/resize", "application/json", strings.NewReader(`{"cols":120,"rows":40}`))
	if err != nil {
		t.Fatal(err)
	}
	resizeResp.Body.Close()
	if resizeResp.StatusCode != http.StatusOK {
		t.Fatalf("resize status=%d", resizeResp.StatusCode)
	}

	// Send input and read echoed marker from SSE stream.
	marker := "RUYI_PTY_OK_12345"
	inResp, err := http.Post(httpSrv.URL+"/sessions/"+ses.SessionID+"/terminal/"+created.TerminalID+"/input", "application/json", strings.NewReader(`{"data":"echo `+marker+`\n"}`))
	if err != nil {
		t.Fatal(err)
	}
	inResp.Body.Close()
	if inResp.StatusCode != http.StatusOK {
		t.Fatalf("input status=%d", inResp.StatusCode)
	}

	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	req, _ := http.NewRequestWithContext(ctx, http.MethodGet, httpSrv.URL+"/sessions/"+ses.SessionID+"/terminal/"+created.TerminalID+"/stream", nil)
	streamResp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer streamResp.Body.Close()

	var collected strings.Builder
	buf := make([]byte, 8192)
	for !strings.Contains(collected.String(), marker) {
		n, readErr := streamResp.Body.Read(buf)
		if n > 0 {
			for _, line := range strings.Split(string(buf[:n]), "\n") {
				if strings.HasPrefix(line, "data: ") {
					var ev struct {
						DataBase64 string `json:"dataBase64"`
					}
					if json.Unmarshal([]byte(strings.TrimPrefix(line, "data: ")), &ev) == nil && ev.DataBase64 != "" {
						if decoded, decErr := base64.StdEncoding.DecodeString(ev.DataBase64); decErr == nil {
							collected.Write(decoded)
						}
					}
				}
			}
		}
		if readErr != nil {
			t.Fatalf("stream ended before seeing %q; collected=%q err=%v", marker, collected.String(), readErr)
		}
	}
}
