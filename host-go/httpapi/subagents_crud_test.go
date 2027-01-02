package httpapi

import (
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func listSubagentsByID(t *testing.T, ts *httptest.Server) map[string]map[string]any {
	t.Helper()
	resp, body := doExtensionRequest(t, http.MethodGet, ts.URL+"/subagents", "")
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("GET /subagents = %d %+v", resp.StatusCode, body)
	}
	for _, key := range []string{"runtimeEnabled", "runtimeStatus", "runtimeNotice"} {
		if _, ok := body[key]; !ok {
			t.Fatalf("GET /subagents missing %s: %+v", key, body)
		}
	}
	out := map[string]map[string]any{}
	rawList, _ := body["subagents"].([]any)
	for _, raw := range rawList {
		item, _ := raw.(map[string]any)
		id, _ := item["id"].(string)
		out[id] = item
	}
	return out
}

func TestSubagentCRUDLifecycleAndPermissions(t *testing.T) {
	ruyiHome := t.TempDir()
	t.Setenv("RUYI_HOME", ruyiHome)
	ws := t.TempDir()
	ts := httptest.NewServer(New(Options{DefaultRoots: []string{ws}}))
	defer ts.Close()

	// Create without body id; path id fills it in.
	resp, body := doExtensionRequest(t, http.MethodPut, ts.URL+"/subagents/code-reviewer",
		`{"name":"Code Reviewer","description":"Reviews diffs","model":"mock/m1","maxSteps":8,"readonly":true,"systemPrompt":"Review carefully.","allowedTools":["read","lsp"]}`)
	if resp.StatusCode != http.StatusOK || body["ok"] != true {
		t.Fatalf("PUT create = %d %+v", resp.StatusCode, body)
	}
	created, _ := body["subagent"].(map[string]any)
	if created["id"] != "code-reviewer" || created["editable"] != true || created["name"] != "Code Reviewer" {
		t.Fatalf("created subagent = %+v", created)
	}

	subDir := filepath.Join(ruyiHome, "subagents")
	if info, err := os.Stat(subDir); err != nil || info.Mode().Perm() != 0o700 {
		t.Fatalf("subagents dir mode = %v err=%v, want 0700", info, err)
	}
	manifestPath := filepath.Join(subDir, "code-reviewer.json")
	if info, err := os.Stat(manifestPath); err != nil || info.Mode().Perm() != 0o600 {
		t.Fatalf("subagent manifest mode = %v err=%v, want 0600", info, err)
	}
	// Ensure no leftover temp files.
	entries, err := os.ReadDir(subDir)
	if err != nil || len(entries) != 1 {
		t.Fatalf("unexpected files in user subagent dir: %v %v", entries, err)
	}

	listed := listSubagentsByID(t, ts)
	if listed["code-reviewer"] == nil || listed["code-reviewer"]["editable"] != true {
		t.Fatalf("listed user subagent = %+v", listed)
	}

	// Update with matching explicit id.
	resp, body = doExtensionRequest(t, http.MethodPut, ts.URL+"/subagents/code-reviewer",
		`{"id":"code-reviewer","name":"Code Reviewer v2","systemPrompt":"Review twice.","maxSteps":12,"allowedTools":["read","write"]}`)
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("PUT update = %d %+v", resp.StatusCode, body)
	}
	updated, _ := body["subagent"].(map[string]any)
	if updated["name"] != "Code Reviewer v2" || updated["maxSteps"] != float64(12) || updated["readonly"] == true {
		t.Fatalf("updated subagent = %+v", updated)
	}
	listed = listSubagentsByID(t, ts)
	if listed["code-reviewer"]["name"] != "Code Reviewer v2" || listed["code-reviewer"]["editable"] != true {
		t.Fatalf("listed after update = %+v", listed["code-reviewer"])
	}

	// Delete removes the file and a second delete is 404.
	resp, body = doExtensionRequest(t, http.MethodDelete, ts.URL+"/subagents/code-reviewer", "")
	if resp.StatusCode != http.StatusOK || body["ok"] != true {
		t.Fatalf("DELETE = %d %+v", resp.StatusCode, body)
	}
	if _, err := os.Stat(manifestPath); !os.IsNotExist(err) {
		t.Fatalf("deleted subagent manifest still exists: %v", err)
	}
	resp, body = doExtensionRequest(t, http.MethodDelete, ts.URL+"/subagents/code-reviewer", "")
	if resp.StatusCode != http.StatusNotFound || extensionErrorCode(body) != "NOT_FOUND" {
		t.Fatalf("second DELETE = %d %+v", resp.StatusCode, body)
	}
}

func TestSubagentValidationRejectsInvalidSpecs(t *testing.T) {
	ruyiHome := t.TempDir()
	t.Setenv("RUYI_HOME", ruyiHome)
	ts := httptest.NewServer(New(Options{}))
	defer ts.Close()

	cases := map[string]struct {
		id   string
		body string
		code string
	}{
		"invalid_id_dot":     {id: ".hidden", body: `{"name":"N","systemPrompt":"p"}`, code: "INVALID_SUBAGENT_ID"},
		"traversal_id":       {id: "..%2Fescape", body: `{"name":"N","systemPrompt":"p"}`, code: ""},
		"unknown_tool":       {id: "bad-ext-tool", body: `{"name":"N","systemPrompt":"p","allowedTools":["teleport"]}`, code: "INVALID_SUBAGENT_SPEC"},
		"wildcard_tool":      {id: "bad-wild", body: `{"name":"N","systemPrompt":"p","allowedTools":["*"]}`, code: "INVALID_SUBAGENT_SPEC"},
		"max_steps_too_high": {id: "too-high", body: `{"name":"N","systemPrompt":"p","maxSteps":65}`, code: "HARD_LIMIT_OVERRIDE"},
		"max_steps_negative": {id: "too-low", body: `{"name":"N","systemPrompt":"p","maxSteps":-1}`, code: "HARD_LIMIT_OVERRIDE"},
		"readonly_write":     {id: "ro-write", body: `{"name":"N","systemPrompt":"p","readonly":true,"allowedTools":["write"]}`, code: "INVALID_SUBAGENT_SPEC"},
		"readonly_shell":     {id: "ro-shell", body: `{"name":"N","systemPrompt":"p","readonly":true,"allowedTools":["read","shell"]}`, code: "INVALID_SUBAGENT_SPEC"},
		"missing_name":       {id: "no-name", body: `{"systemPrompt":"p"}`, code: "INVALID_SUBAGENT_SPEC"},
		"empty_prompt":       {id: "no-prompt", body: `{"name":"N","systemPrompt":"  "}`, code: "INVALID_SUBAGENT_SPEC"},
		"id_mismatch":        {id: "expected-id", body: `{"id":"other-id","name":"N","systemPrompt":"p"}`, code: "ID_MISMATCH"},
		"bad_json":           {id: "bad-json", body: `{not-json`, code: "INVALID_BODY"},
	}
	for name, tc := range cases {
		t.Run(name, func(t *testing.T) {
			resp, body := doExtensionRequest(t, http.MethodPut, ts.URL+"/subagents/"+tc.id, tc.body)
			if resp.StatusCode != http.StatusBadRequest {
				t.Fatalf("PUT %s status = %d body = %+v, want 400", name, resp.StatusCode, body)
			}
			if tc.code != "" && extensionErrorCode(body) != tc.code {
				t.Fatalf("PUT %s code = %q, want %q (body %+v)", name, extensionErrorCode(body), tc.code, body)
			}
		})
	}
	for _, id := range []string{".hidden", "..%2Fescape", "a%2Fb"} {
		resp, _ := doExtensionRequest(t, http.MethodDelete, ts.URL+"/subagents/"+id, "")
		if resp.StatusCode != http.StatusBadRequest {
			t.Fatalf("DELETE invalid id %q = %d, want 400", id, resp.StatusCode)
		}
	}
	// Oversized body (> 256 KiB) rejected.
	big := `{"name":"N","systemPrompt":"` + strings.Repeat("a", 300*1024) + `"}`
	resp, body := doExtensionRequest(t, http.MethodPut, ts.URL+"/subagents/big-body", big)
	if resp.StatusCode != http.StatusBadRequest || extensionErrorCode(body) != "INVALID_BODY" {
		t.Fatalf("PUT oversized = %d %+v", resp.StatusCode, body)
	}

	subDir := filepath.Join(ruyiHome, "subagents")
	if entries, _ := os.ReadDir(subDir); len(entries) != 0 {
		t.Fatalf("rejected manifests must not write files: %v", entries)
	}
	sentinel := filepath.Join(ruyiHome, "escape.json")
	if err := os.WriteFile(sentinel, []byte(`{"id":"escape"}`), 0o600); err != nil {
		t.Fatal(err)
	}
	doExtensionRequest(t, http.MethodDelete, ts.URL+"/subagents/..%2Fescape", "")
	if _, err := os.Stat(sentinel); err != nil {
		t.Fatalf("path traversal removed outside file: %v", err)
	}
}

func TestSubagentWorkspaceIsolationAndSymlinkSafety(t *testing.T) {
	ruyiHome := t.TempDir()
	t.Setenv("RUYI_HOME", ruyiHome)
	ws := t.TempDir()
	wsDir := filepath.Join(ws, ".ruyi", "subagents")
	if err := os.MkdirAll(wsDir, 0o700); err != nil {
		t.Fatal(err)
	}
	wsShared := filepath.Join(wsDir, "shared.json")
	wsSharedRaw := `{"id":"shared","name":"Workspace Shared","systemPrompt":"workspace prompt","maxSteps":4}`
	if err := os.WriteFile(wsShared, []byte(wsSharedRaw), 0o600); err != nil {
		t.Fatal(err)
	}
	wsOnly := filepath.Join(wsDir, "ws-only.json")
	wsOnlyRaw := `{"id":"ws-only","name":"Workspace Only","systemPrompt":"ws only","readonly":true,"allowedTools":["read"]}`
	if err := os.WriteFile(wsOnly, []byte(wsOnlyRaw), 0o600); err != nil {
		t.Fatal(err)
	}

	ts := httptest.NewServer(New(Options{DefaultRoots: []string{ws}}))
	defer ts.Close()

	listed := listSubagentsByID(t, ts)
	if listed["shared"]["editable"] != false || listed["ws-only"]["editable"] != false {
		t.Fatalf("workspace manifests must be read-only: %+v", listed)
	}

	// User override shadows workspace manifest (userDir priority) and becomes editable.
	resp, body := doExtensionRequest(t, http.MethodPut, ts.URL+"/subagents/shared",
		`{"name":"User Shared","systemPrompt":"user prompt"}`)
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("PUT shared override = %d %+v", resp.StatusCode, body)
	}
	listed = listSubagentsByID(t, ts)
	if listed["shared"]["editable"] != true || listed["shared"]["name"] != "User Shared" {
		t.Fatalf("user override not preferred: %+v", listed["shared"])
	}
	if got, _ := os.ReadFile(wsShared); string(got) != wsSharedRaw {
		t.Fatalf("workspace manifest was modified: %s", got)
	}

	// DELETE removes only the user override; the workspace manifest reappears read-only.
	resp, body = doExtensionRequest(t, http.MethodDelete, ts.URL+"/subagents/shared", "")
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("DELETE shared override = %d %+v", resp.StatusCode, body)
	}
	listed = listSubagentsByID(t, ts)
	if listed["shared"]["editable"] != false || listed["shared"]["name"] != "Workspace Shared" {
		t.Fatalf("workspace manifest should reappear read-only after user delete: %+v", listed["shared"])
	}
	if got, _ := os.ReadFile(wsShared); string(got) != wsSharedRaw {
		t.Fatalf("workspace manifest changed after user delete: %s", got)
	}

	// Workspace-only manifest cannot be deleted via the user CRUD endpoint.
	resp, body = doExtensionRequest(t, http.MethodDelete, ts.URL+"/subagents/ws-only", "")
	if resp.StatusCode != http.StatusNotFound || extensionErrorCode(body) != "NOT_FOUND" {
		t.Fatalf("DELETE workspace-only = %d %+v, want 404 NOT_FOUND", resp.StatusCode, body)
	}
	if got, _ := os.ReadFile(wsOnly); string(got) != wsOnlyRaw {
		t.Fatalf("workspace-only manifest was touched: %s", got)
	}

	// Symlink inside userDir pointing outside must not be followed on delete.
	userDir := filepath.Join(ruyiHome, "subagents")
	if err := os.MkdirAll(userDir, 0o700); err != nil {
		t.Fatal(err)
	}
	linkPath := filepath.Join(userDir, "linked.json")
	if err := os.Symlink(wsOnly, linkPath); err != nil {
		t.Fatal(err)
	}
	resp, _ = doExtensionRequest(t, http.MethodDelete, ts.URL+"/subagents/ws-only", "")
	if resp.StatusCode == http.StatusOK {
		t.Fatalf("DELETE via symlink must not succeed")
	}
	if _, err := os.Lstat(linkPath); err != nil {
		t.Fatalf("symlink itself unexpectedly removed: %v", err)
	}
	if got, _ := os.ReadFile(wsOnly); string(got) != wsOnlyRaw {
		t.Fatalf("symlink target was modified: %s", got)
	}

	// Non-canonical filename inside userDir is still editable and deletable by spec.ID.
	if err := os.WriteFile(filepath.Join(userDir, "custom-name.json"), []byte(`{"id":"custom-id","name":"Custom","systemPrompt":"p"}`), 0o600); err != nil {
		t.Fatal(err)
	}
	listed = listSubagentsByID(t, ts)
	if listed["custom-id"]["editable"] != true {
		t.Fatalf("user file with custom filename should be editable: %+v", listed["custom-id"])
	}
	resp, _ = doExtensionRequest(t, http.MethodDelete, ts.URL+"/subagents/custom-id", "")
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("DELETE custom-id = %d", resp.StatusCode)
	}
	if _, err := os.Stat(filepath.Join(userDir, "custom-name.json")); !os.IsNotExist(err) {
		t.Fatalf("custom-named user file should be removed: %v", err)
	}

	// Duplicate ID with earlier non-canonical filename: PUT updates the active file
	// in place so GET immediately reflects the update and DELETE removes it cleanly.
	shadowPath := filepath.Join(userDir, "alpha-shadow.json")
	if err := os.WriteFile(shadowPath, []byte(`{"id":"shadow-id","name":"Old Shadow","systemPrompt":"old"}`), 0o600); err != nil {
		t.Fatal(err)
	}
	resp, body = doExtensionRequest(t, http.MethodPut, ts.URL+"/subagents/shadow-id",
		`{"name":"New Shadow","systemPrompt":"new"}`)
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("PUT shadow-id = %d %+v", resp.StatusCode, body)
	}
	listed = listSubagentsByID(t, ts)
	if listed["shadow-id"]["name"] != "New Shadow" || listed["shadow-id"]["editable"] != true {
		t.Fatalf("GET after PUT shadow-id returned stale entry: %+v", listed["shadow-id"])
	}
	if _, err := os.Stat(filepath.Join(userDir, "shadow-id.json")); !os.IsNotExist(err) {
		t.Fatalf("PUT shadow-id should update alpha-shadow.json in place, not create duplicate shadow-id.json")
	}
	resp, _ = doExtensionRequest(t, http.MethodDelete, ts.URL+"/subagents/shadow-id", "")
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("DELETE shadow-id = %d", resp.StatusCode)
	}
	if _, err := os.Stat(shadowPath); !os.IsNotExist(err) {
		t.Fatalf("alpha-shadow.json should be removed on DELETE: %v", err)
	}

	// Symlink in userDir must not appear in GET /subagents either.
	listed = listSubagentsByID(t, ts)
	if listed["ws-only"]["editable"] != false {
		t.Fatalf("symlinked userDir entry should not mark ws-only editable: %+v", listed["ws-only"])
	}
}
