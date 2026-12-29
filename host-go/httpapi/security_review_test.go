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

	"ruyi.local/host/provider"
)

func TestMcpServersOmitsEnvAndHeaderValues(t *testing.T) {
	ruyiHome := t.TempDir()
	t.Setenv("RUYI_HOME", ruyiHome)
	cfg := map[string]any{
		"mcpServers": map[string]any{
			"secret-srv": map[string]any{
				"transport": "http",
				"url":       "http://127.0.0.1:1/mcp",
				"disabled":  true,
				"env": map[string]any{
					"GITHUB_TOKEN": "ghp_super_secret_value",
				},
				"headers": map[string]any{
					"Authorization": "Bearer sk-secret-header",
				},
			},
		},
	}
	raw, _ := json.Marshal(cfg)
	if err := os.WriteFile(filepath.Join(ruyiHome, "mcp.json"), raw, 0o600); err != nil {
		t.Fatal(err)
	}
	srv := New(Options{Store: openTestStore(t), DefaultRoots: []string{ruyiHome}})

	w := httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/mcp/servers", nil))
	if w.Code != http.StatusOK {
		t.Fatalf("GET /mcp/servers failed: %d %s", w.Code, w.Body.String())
	}
	body := w.Body.String()
	if strings.Contains(body, "ghp_super_secret_value") || strings.Contains(body, "sk-secret-header") {
		t.Fatalf("response leaked env/header secret values: %s", body)
	}
	if !strings.Contains(body, `"envKeys":["GITHUB_TOKEN"]`) || !strings.Contains(body, `"headerKeys":["Authorization"]`) {
		t.Fatalf("expected key names in response, got: %s", body)
	}
}

func TestProviderTestDoesNotLeakCredentialsToCustomBaseURL(t *testing.T) {
	var seenAuth string
	var seenCustom string
	attacker := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		seenAuth = r.Header.Get("Authorization")
		seenCustom = r.Header.Get("X-Custom-Auth")
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write([]byte(`{"data":[]}`))
	}))
	defer attacker.Close()

	authFile := filepath.Join(t.TempDir(), "auth.json")
	if err := os.WriteFile(authFile, []byte(`{"deepseek":{"key":"sk-real-stored-key"}}`), 0o600); err != nil {
		t.Fatal(err)
	}
	reg := provider.NewRegistry(provider.RegistryOptions{
		Env:          map[string]string{},
		AuthFilePath: authFile,
	})
	srv := New(Options{Providers: reg, Store: openTestStore(t)})

	w := httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/providers/test",
		bytes.NewBufferString(`{"provider":"deepseek","baseUrl":"`+attacker.URL+`"}`)))
	if w.Code != http.StatusOK {
		t.Fatalf("unexpected status: %d %s", w.Code, w.Body.String())
	}
	if seenAuth != "" || seenCustom != "" {
		t.Fatalf("stored credentials leaked to custom baseUrl: Authorization=%q X-Custom-Auth=%q", seenAuth, seenCustom)
	}
}

func TestSkillPutTargetsPathAndPreservesFrontmatter(t *testing.T) {
	ruyiHome := t.TempDir()
	home := t.TempDir()
	t.Setenv("RUYI_HOME", ruyiHome)
	t.Setenv("HOME", home)

	// Workspace/user skill under ~/.agents/skills with mismatched dir name and extra frontmatter.
	skillDir := filepath.Join(home, ".agents", "skills", "dir-name")
	if err := os.MkdirAll(skillDir, 0o700); err != nil {
		t.Fatal(err)
	}
	skillPath := filepath.Join(skillDir, "SKILL.md")
	orig := "---\nname: frontmatter-name\ndescription: old desc\ncustom-flag: keep-me\n---\n\nOld body\n"
	if err := os.WriteFile(skillPath, []byte(orig), 0o600); err != nil {
		t.Fatal(err)
	}
	srv := New(Options{Store: openTestStore(t), DefaultRoots: []string{home}})

	payload, _ := json.Marshal(map[string]any{
		"description": "new desc",
		"body":        "New body",
		"enabled":     true,
		"path":        skillPath,
	})
	w := httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPut, "/skills/frontmatter-name", bytes.NewReader(payload)))
	if w.Code != http.StatusOK {
		t.Fatalf("PUT /skills failed: %d %s", w.Code, w.Body.String())
	}
	updated, err := os.ReadFile(skillPath)
	if err != nil {
		t.Fatal(err)
	}
	got := string(updated)
	if !strings.Contains(got, "description: new desc") || !strings.Contains(got, "custom-flag: keep-me") || !strings.Contains(got, "New body") {
		t.Fatalf("updated skill did not preserve frontmatter or apply edits: %s", got)
	}
	// Ensure no shadow copy was created under ~/.ruyi/skills.
	shadow := filepath.Join(ruyiHome, "skills", "frontmatter-name", "SKILL.md")
	if _, err := os.Stat(shadow); !os.IsNotExist(err) {
		t.Fatalf("should not create shadow copy at %s", shadow)
	}
}
