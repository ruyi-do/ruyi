package httpapi

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"testing"

	"ruyi.local/host/eventstore"
)

func TestDesktopSupportEndpoints(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	defer store.Close()

	ws := t.TempDir()
	if err := os.MkdirAll(filepath.Join(ws, "src"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(ws, "src", "main.dart"), []byte("void main() {}\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(ws, "README.md"), []byte("# demo\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	skillDir := filepath.Join(ws, ".ruyi", "skills", "demo-skill")
	if err := os.MkdirAll(skillDir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(skillDir, "SKILL.md"), []byte("---\nname: demo-skill\ndescription: Demo desc\n---\n# body\n"), 0o644); err != nil {
		t.Fatal(err)
	}

	ruyiHome := t.TempDir()
	t.Setenv("RUYI_HOME", ruyiHome)
	if err := os.WriteFile(filepath.Join(ruyiHome, "mcp.json"), []byte(`{"mcpServers":{"fs":{"command":"npx","args":["-y","server"]}}}`), 0o600); err != nil {
		t.Fatal(err)
	}

	if _, err := store.OpenSession("s1", []string{ws}, "real"); err != nil {
		t.Fatal(err)
	}
	if _, err := store.Append("s1", []eventstore.EventInput{
		{Type: "turn/start", Data: json.RawMessage(`{"turn":1}`)},
		{Type: "approval/asked", Data: json.RawMessage(`{"approvalId":"a1","toolName":"shell.exec","resource":"ls"}`)},
	}); err != nil {
		t.Fatal(err)
	}

	srv := New(Options{Store: store, DefaultRoots: []string{ws}})

	// 1. GET /sessions/summary
	rec := httptest.NewRecorder()
	srv.ServeHTTP(rec, httptest.NewRequest("GET", "/sessions/summary", nil))
	if rec.Code != http.StatusOK {
		t.Fatalf("summary status=%d body=%s", rec.Code, rec.Body.String())
	}
	var sumResp struct {
		Summaries []SessionSummary `json:"summaries"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &sumResp); err != nil {
		t.Fatal(err)
	}
	if len(sumResp.Summaries) != 1 || !sumResp.Summaries[0].TurnRunning || sumResp.Summaries[0].PendingApprovals != 1 {
		t.Fatalf("unexpected summary: %+v", sumResp.Summaries)
	}

	// 2. GET /workspace/files
	rec = httptest.NewRecorder()
	srv.ServeHTTP(rec, httptest.NewRequest("GET", "/workspace/files?q=main", nil))
	if rec.Code != http.StatusOK {
		t.Fatalf("workspace files status=%d body=%s", rec.Code, rec.Body.String())
	}
	var filesResp struct {
		Files []workspaceFileItem `json:"files"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &filesResp); err != nil {
		t.Fatal(err)
	}
	if len(filesResp.Files) != 1 || filesResp.Files[0].Path != "src/main.dart" {
		t.Fatalf("unexpected files: %+v", filesResp.Files)
	}

	// 3. GET /workspace/git/status (non-repo then repo)
	rec = httptest.NewRecorder()
	srv.ServeHTTP(rec, httptest.NewRequest("GET", "/workspace/git/status", nil))
	if rec.Code != http.StatusOK {
		t.Fatalf("git status=%d", rec.Code)
	}
	if err := exec.Command("git", "-C", ws, "init", "-b", "main").Run(); err == nil {
		rec = httptest.NewRecorder()
		srv.ServeHTTP(rec, httptest.NewRequest("GET", "/workspace/git/status", nil))
		var gitResp struct {
			IsRepo       bool   `json:"isRepo"`
			Branch       string `json:"branch"`
			Dirty        bool   `json:"dirty"`
			ChangedCount int    `json:"changedCount"`
		}
		if err := json.Unmarshal(rec.Body.Bytes(), &gitResp); err != nil {
			t.Fatal(err)
		}
		if !gitResp.IsRepo || !gitResp.Dirty || gitResp.ChangedCount < 1 {
			t.Fatalf("unexpected git status: %+v", gitResp)
		}
	}

	// 4. GET /mcp/servers
	rec = httptest.NewRecorder()
	srv.ServeHTTP(rec, httptest.NewRequest("GET", "/mcp/servers", nil))
	if rec.Code != http.StatusOK {
		t.Fatalf("mcp status=%d body=%s", rec.Code, rec.Body.String())
	}
	var mcpResp struct {
		RuntimeAttached bool              `json:"runtimeAttached"`
		Servers         []mcpServerStatus `json:"servers"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &mcpResp); err != nil {
		t.Fatal(err)
	}
	if mcpResp.RuntimeAttached || len(mcpResp.Servers) != 1 || mcpResp.Servers[0].Status != "configured_unattached" {
		t.Fatalf("unexpected mcp resp: %+v", mcpResp)
	}

	// 5. GET /skills
	rec = httptest.NewRecorder()
	srv.ServeHTTP(rec, httptest.NewRequest("GET", "/skills", nil))
	if rec.Code != http.StatusOK {
		t.Fatalf("skills status=%d body=%s", rec.Code, rec.Body.String())
	}
	var skillsResp struct {
		Skills []skillSummary `json:"skills"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &skillsResp); err != nil {
		t.Fatal(err)
	}
	found := false
	for _, sk := range skillsResp.Skills {
		if sk.Name == "demo-skill" && sk.Description == "Demo desc" {
			found = true
		}
	}
	if !found {
		t.Fatalf("expected demo-skill in %+v", skillsResp.Skills)
	}
}
