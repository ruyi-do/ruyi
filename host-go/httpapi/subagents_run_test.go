package httpapi

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"

	"ruyi.local/host/eventstore"
	"ruyi.local/host/provider"
	"ruyi.local/host/snapshot"
)

func TestHandleSubagentsRunEndpoint(t *testing.T) {
	dir := t.TempDir()
	realDir, err := filepath.EvalSymlinks(dir)
	if err != nil {
		t.Fatal(err)
	}
	runGit := func(args ...string) {
		t.Helper()
		cmd := exec.Command("git", append([]string{"-C", realDir}, args...)...)
		cmd.Env = append(os.Environ(),
			"GIT_AUTHOR_NAME=test",
			"GIT_AUTHOR_EMAIL=test@example.com",
			"GIT_COMMITTER_NAME=test",
			"GIT_COMMITTER_EMAIL=test@example.com",
		)
		if out, err := cmd.CombinedOutput(); err != nil {
			t.Fatalf("git %v: %v\n%s", args, err, string(out))
		}
	}
	runGit("init", "-b", "main")
	if err := os.WriteFile(filepath.Join(realDir, "hello.txt"), []byte("hi\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	runGit("add", "hello.txt")
	runGit("commit", "-m", "init")

	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var buf bytes.Buffer
		_, _ = buf.ReadFrom(r.Body)
		body := buf.String()
		w.Header().Set("Content-Type", "text/event-stream")
		if strings.Contains(body, "read-only check") {
			fmt.Fprint(w, "data: {\"choices\":[{\"delta\":{\"content\":\"read ok\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n")
			return
		}
		fmt.Fprint(w, "data: {\"choices\":[{\"delta\":{\"content\":\"write ok\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n")
	}))
	defer ts.Close()

	cfgPath := filepath.Join(t.TempDir(), "ruyi.json")
	cfgJSON, _ := json.Marshal(map[string]any{
		"providers": map[string]any{
			"mock": map[string]any{
				"name":         "Mock",
				"baseUrl":      ts.URL,
				"authOptional": true,
				"models":       map[string]any{"m1": map[string]any{"name": "M1"}},
			},
		},
	})
	if err := os.WriteFile(cfgPath, cfgJSON, 0o600); err != nil {
		t.Fatal(err)
	}
	reg := provider.NewRegistry(provider.RegistryOptions{
		Env:          map[string]string{},
		AuthFilePath: "/nonexistent/auth.json",
		ConfigPaths:  []string{cfgPath},
	})
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	sess := "ses_sub_api"
	if _, err := store.OpenSession(sess, []string{realDir}, "real"); err != nil {
		t.Fatal(err)
	}
	sg := &snapshot.ShadowGit{
		RootDir:      filepath.Join(t.TempDir(), "snapshots"),
		WorktreeRoot: filepath.Join(t.TempDir(), "worktrees"),
	}
	srv := httptest.NewServer(New(Options{Store: store, Providers: reg, Snapshots: sg}))
	defer srv.Close()

	// Empty tasks rejected.
	badResp, err := http.Post(srv.URL+"/sessions/"+sess+"/subagents/run", "application/json", bytes.NewReader([]byte(`{"tasks":[]}`)))
	if err != nil {
		t.Fatal(err)
	}
	badResp.Body.Close()
	if badResp.StatusCode != http.StatusBadRequest {
		t.Fatalf("empty tasks status = %d, want 400", badResp.StatusCode)
	}

	// Parallel batch succeeds.
	payload, _ := json.Marshal(map[string]any{
		"model": "mock/m1",
		"merge": true,
		"tasks": []map[string]any{
			{"id": "r1", "task": "read-only check", "mode": "read"},
			{"id": "w1", "task": "no-op write", "mode": "write"},
		},
	})
	resp, err := http.Post(srv.URL+"/sessions/"+sess+"/subagents/run", "application/json", bytes.NewReader(payload))
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("POST /subagents/run status = %d", resp.StatusCode)
	}
	var out struct {
		Results []struct {
			ID   string `json:"id"`
			OK   bool   `json:"ok"`
			Text string `json:"text"`
		} `json:"results"`
	}
	if err := json.NewDecoder(resp.Body).Decode(&out); err != nil {
		t.Fatal(err)
	}
	if len(out.Results) != 2 || !out.Results[0].OK || !out.Results[1].OK {
		t.Fatalf("unexpected results: %+v", out.Results)
	}

	// Projection endpoint exposes completed runs from the event log.
	listResp, err := http.Get(srv.URL + "/sessions/" + sess + "/subagents")
	if err != nil {
		t.Fatal(err)
	}
	defer listResp.Body.Close()
	if listResp.StatusCode != http.StatusOK {
		t.Fatalf("GET /sessions/%s/subagents status = %d", sess, listResp.StatusCode)
	}
	var listed struct {
		Subagents []sessionSubagentProjection `json:"subagents"`
	}
	if err := json.NewDecoder(listResp.Body).Decode(&listed); err != nil {
		t.Fatal(err)
	}
	if len(listed.Subagents) != 2 {
		t.Fatalf("projected subagents count = %d, want 2: %+v", len(listed.Subagents), listed.Subagents)
	}
	for _, item := range listed.Subagents {
		if item.Status != "completed" {
			t.Fatalf("expected completed status, got %+v", item)
		}
	}
}
