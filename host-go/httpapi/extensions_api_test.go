package httpapi

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"ruyi.local/host/extensions"
)

func doExtensionRequest(t *testing.T, method, url, body string) (*http.Response, map[string]any) {
	t.Helper()
	var reader *strings.Reader
	if body == "" {
		reader = strings.NewReader("")
	} else {
		reader = strings.NewReader(body)
	}
	req, err := http.NewRequest(method, url, reader)
	if err != nil {
		t.Fatalf("new request %s %s: %v", method, url, err)
	}
	if body != "" {
		req.Header.Set("Content-Type", "application/json")
	}
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatalf("%s %s: %v", method, url, err)
	}
	defer resp.Body.Close()
	var decoded map[string]any
	if resp.StatusCode != http.StatusNoContent {
		_ = json.NewDecoder(resp.Body).Decode(&decoded)
	}
	return resp, decoded
}

func extensionErrorCode(body map[string]any) string {
	if errObj, ok := body["error"].(map[string]any); ok {
		code, _ := errObj["code"].(string)
		return code
	}
	return ""
}

func TestExtensionManagementInstallListToggleDelete(t *testing.T) {
	ruyiHome := t.TempDir()
	t.Setenv("RUYI_HOME", ruyiHome)
	ws := t.TempDir()
	ts := httptest.NewServer(New(Options{DefaultRoots: []string{ws}}))
	defer ts.Close()

	manifest := `{"name":"Lint Hook","version":"1.0.0","kind":"hook","enabled":true,"event":"preTool","tools":["write"],"command":"exit 1"}`
	resp, body := doExtensionRequest(t, http.MethodPut, ts.URL+"/extensions/ext-hook", manifest)
	if resp.StatusCode != http.StatusOK || body["ok"] != true {
		t.Fatalf("PUT /extensions/ext-hook = %d %+v", resp.StatusCode, body)
	}
	ext, _ := body["extension"].(map[string]any)
	if ext["id"] != "ext-hook" || ext["kind"] != "hook" || ext["command"] != "exit 1" {
		t.Fatalf("installed extension = %+v", ext)
	}
	if _, has := ext["SourceDir"]; has {
		t.Fatalf("SourceDir must not be serialized: %+v", ext)
	}
	if _, has := ext["sourceDir"]; has {
		t.Fatalf("sourceDir must not be serialized: %+v", ext)
	}
	extDir := filepath.Join(ruyiHome, "extensions")
	if info, err := os.Stat(extDir); err != nil || info.Mode().Perm() != 0o700 {
		t.Fatalf("extensions dir mode = %v err=%v, want 0700", info, err)
	}
	manifestPath := filepath.Join(extDir, "ext-hook.json")
	if info, err := os.Stat(manifestPath); err != nil || info.Mode().Perm() != 0o600 {
		t.Fatalf("extension manifest mode = %v err=%v, want 0600", info, err)
	}

	// GET /extensions reads fresh from disk after install.
	resp, list := doExtensionRequest(t, http.MethodGet, ts.URL+"/extensions", "")
	if resp.StatusCode != http.StatusOK || list["runtimeEnabled"] != true {
		t.Fatalf("GET /extensions = %d %+v", resp.StatusCode, list)
	}
	exts, _ := list["extensions"].([]any)
	if len(exts) != 1 {
		t.Fatalf("GET /extensions list = %+v", exts)
	}
	listed, _ := exts[0].(map[string]any)
	if listed["id"] != "ext-hook" || listed["event"] != "preTool" || listed["command"] != "exit 1" {
		t.Fatalf("listed extension = %+v", listed)
	}
	if listed["editable"] != true {
		t.Fatalf("user extension must be editable: %+v", listed)
	}

	// Toggle enabled off and on.
	resp, body = doExtensionRequest(t, http.MethodPost, ts.URL+"/extensions/ext-hook/enabled", `{"enabled":false}`)
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("POST enabled false = %d %+v", resp.StatusCode, body)
	}
	if ext, _ := body["extension"].(map[string]any); ext["enabled"] != false {
		t.Fatalf("toggle off extension = %+v", body)
	}
	resp, list = doExtensionRequest(t, http.MethodGet, ts.URL+"/extensions", "")
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("GET after toggle = %d", resp.StatusCode)
	}
	if exts, _ := list["extensions"].([]any); len(exts) != 1 || exts[0].(map[string]any)["enabled"] != false {
		t.Fatalf("GET after toggle off = %+v", list["extensions"])
	}
	resp, body = doExtensionRequest(t, http.MethodPost, ts.URL+"/extensions/ext-hook/enabled", `{"enabled":true}`)
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("POST enabled true = %d %+v", resp.StatusCode, body)
	}
	if ext, _ := body["extension"].(map[string]any); ext["enabled"] != true {
		t.Fatalf("toggle on extension = %+v", body)
	}

	// Explicit matching id is accepted; mismatched id is rejected.
	matching := `{"id":"ext-hook","name":"Lint Hook","version":"1.0.0","kind":"hook","enabled":true,"event":"postTool","tools":["shell"],"command":"printf ok"}`
	resp, body = doExtensionRequest(t, http.MethodPut, ts.URL+"/extensions/ext-hook", matching)
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("PUT matching id = %d %+v", resp.StatusCode, body)
	}
	mismatch := `{"id":"other-id","name":"Lint Hook","kind":"hook","enabled":true,"event":"preTool","command":"exit 1"}`
	resp, body = doExtensionRequest(t, http.MethodPut, ts.URL+"/extensions/ext-hook", mismatch)
	if resp.StatusCode != http.StatusBadRequest || extensionErrorCode(body) != "ID_MISMATCH" {
		t.Fatalf("PUT mismatch = %d %+v", resp.StatusCode, body)
	}

	// Delete removes the file and a second delete is 404.
	resp, body = doExtensionRequest(t, http.MethodDelete, ts.URL+"/extensions/ext-hook", "")
	if resp.StatusCode != http.StatusOK || body["ok"] != true {
		t.Fatalf("DELETE = %d %+v", resp.StatusCode, body)
	}
	if _, err := os.Stat(manifestPath); !os.IsNotExist(err) {
		t.Fatalf("deleted manifest still exists: %v", err)
	}
	resp, body = doExtensionRequest(t, http.MethodDelete, ts.URL+"/extensions/ext-hook", "")
	if resp.StatusCode != http.StatusNotFound || extensionErrorCode(body) != "NOT_FOUND" {
		t.Fatalf("second DELETE = %d %+v", resp.StatusCode, body)
	}
	resp, list = doExtensionRequest(t, http.MethodGet, ts.URL+"/extensions", "")
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("GET after delete = %d", resp.StatusCode)
	}
	if exts, _ := list["extensions"].([]any); len(exts) != 0 {
		t.Fatalf("GET after delete = %+v", list["extensions"])
	}
}

func TestListExtensionsMarksWorkspaceManifestsReadOnly(t *testing.T) {
	ruyiHome := t.TempDir()
	t.Setenv("RUYI_HOME", ruyiHome)
	ws := t.TempDir()
	wsExtDir := filepath.Join(ws, ".ruyi", "extensions")
	if err := os.MkdirAll(wsExtDir, 0o700); err != nil {
		t.Fatal(err)
	}
	manifest := `{"id":"ws-hook","name":"Workspace Hook","version":"1.0.0","kind":"hook","enabled":true,"event":"postTool","command":"exit 0"}`
	if err := os.WriteFile(filepath.Join(wsExtDir, "ws-hook.json"), []byte(manifest), 0o600); err != nil {
		t.Fatal(err)
	}
	ts := httptest.NewServer(New(Options{DefaultRoots: []string{ws}}))
	defer ts.Close()

	resp, list := doExtensionRequest(t, http.MethodGet, ts.URL+"/extensions", "")
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("GET /extensions = %d %+v", resp.StatusCode, list)
	}
	exts, _ := list["extensions"].([]any)
	if len(exts) != 1 {
		t.Fatalf("GET /extensions list = %+v", exts)
	}
	listed, _ := exts[0].(map[string]any)
	if listed["id"] != "ws-hook" || listed["editable"] != false {
		t.Fatalf("workspace extension should be read-only: %+v", listed)
	}
}

func TestExtensionManagementValidationAndPathSafety(t *testing.T) {
	ruyiHome := t.TempDir()
	t.Setenv("RUYI_HOME", ruyiHome)
	ts := httptest.NewServer(New(Options{}))
	defer ts.Close()

	// Invalid hook manifests are rejected with a clear code and write nothing.
	for name, body := range map[string]string{
		"missing_event": `{"name":"H","kind":"hook","enabled":true,"command":"exit 1"}`,
		"bad_tool":      `{"name":"H","kind":"hook","enabled":true,"event":"preTool","tools":["teleport"],"command":"exit 1"}`,
		"empty_command": `{"name":"H","kind":"hook","enabled":true,"event":"preTool","command":" "}`,
		"skill_no_path": `{"name":"S","kind":"skill","enabled":true}`,
		"unknown_kind":  `{"name":"X","kind":"plugin","enabled":true}`,
	} {
		t.Run(name, func(t *testing.T) {
			resp, decoded := doExtensionRequest(t, http.MethodPut, ts.URL+"/extensions/bad-ext", body)
			if resp.StatusCode != http.StatusBadRequest || extensionErrorCode(decoded) != "INVALID_EXTENSION_SPEC" {
				t.Fatalf("PUT invalid %s = %d %+v", name, resp.StatusCode, decoded)
			}
		})
	}
	if _, err := os.Stat(filepath.Join(ruyiHome, "extensions", "bad-ext.json")); !os.IsNotExist(err) {
		t.Fatalf("invalid manifest must not be written: %v", err)
	}
	resp, body := doExtensionRequest(t, http.MethodPut, ts.URL+"/extensions/read-hook", `{"name":"Read Hook","kind":"hook","enabled":true,"event":"postTool","tools":["read","list_dir","glob","grep","skill"],"command":"exit 0"}`)
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("PUT read-only hook tools = %d %+v", resp.StatusCode, body)
	}
	if _, err := os.Stat(filepath.Join(ruyiHome, "extensions", "read-hook.json")); err != nil {
		t.Fatalf("valid read-only hook manifest not written: %v", err)
	}
	resp, body = doExtensionRequest(t, http.MethodPut, ts.URL+"/extensions/bad-ext", `{"name":"H","kind":"hook","enabled":true,"event":"preTool","command":"exit 1","limits":{"maxSteps":999}}`)
	if resp.StatusCode != http.StatusBadRequest || extensionErrorCode(body) != "HARD_LIMIT_OVERRIDE" {
		t.Fatalf("PUT hard limit override = %d %+v", resp.StatusCode, body)
	}
	resp, body = doExtensionRequest(t, http.MethodPut, ts.URL+"/extensions/bad-ext", `not-json`)
	if resp.StatusCode != http.StatusBadRequest || extensionErrorCode(body) != "INVALID_BODY" {
		t.Fatalf("PUT invalid JSON = %d %+v", resp.StatusCode, body)
	}
	resp, body = doExtensionRequest(t, http.MethodPost, ts.URL+"/extensions/ghost/enabled", `{"enabled":true}`)
	if resp.StatusCode != http.StatusNotFound || extensionErrorCode(body) != "NOT_FOUND" {
		t.Fatalf("POST enabled missing = %d %+v", resp.StatusCode, body)
	}
	resp, body = doExtensionRequest(t, http.MethodPost, ts.URL+"/extensions/ghost/enabled", `{}`)
	if resp.StatusCode != http.StatusBadRequest || extensionErrorCode(body) != "INVALID_BODY" {
		t.Fatalf("POST enabled missing field = %d %+v", resp.StatusCode, body)
	}

	// Invalid ids (leading dot, encoded traversal) are rejected and cannot
	// create or delete files outside $RUYI_HOME/extensions.
	sentinel := filepath.Join(ruyiHome, "escape.json")
	if err := os.WriteFile(sentinel, []byte(`{"id":"escape"}`), 0o600); err != nil {
		t.Fatal(err)
	}
	for _, id := range []string{".hidden", "..%2Fescape", "a%2Fb"} {
		resp, _ := doExtensionRequest(t, http.MethodPut, ts.URL+"/extensions/"+id, `{"name":"H","kind":"tool","enabled":true}`)
		if resp.StatusCode == http.StatusOK {
			t.Fatalf("PUT id %q must be rejected", id)
		}
		resp, _ = doExtensionRequest(t, http.MethodDelete, ts.URL+"/extensions/"+id, "")
		if resp.StatusCode == http.StatusOK {
			t.Fatalf("DELETE id %q must be rejected", id)
		}
	}
	if _, err := os.Stat(sentinel); err != nil {
		t.Fatalf("path traversal removed outside file: %v", err)
	}
	entries, _ := os.ReadDir(filepath.Join(ruyiHome, "extensions"))
	for _, entry := range entries {
		if entry.Name() != "read-hook.json" {
			t.Fatalf("rejected ids wrote unexpected file under extensions: %s", entry.Name())
		}
	}
}

func TestListExtensionsIncludesInjectedRegistryAndRefreshesDisk(t *testing.T) {
	ruyiHome := t.TempDir()
	t.Setenv("RUYI_HOME", ruyiHome)
	diskDir := filepath.Join(ruyiHome, "extensions")
	if err := os.MkdirAll(diskDir, 0o700); err != nil {
		t.Fatal(err)
	}
	diskManifest := extensions.Manifest{
		ID: "disk-ext", Name: "Disk Ext", Version: "1.0.0", Kind: "hook",
		Enabled: true, Event: "preTool", Command: "exit 1",
	}
	raw, err := json.Marshal(diskManifest)
	if err != nil {
		t.Fatal(err)
	}
	diskPath := filepath.Join(diskDir, "disk-ext.json")
	if err := os.WriteFile(diskPath, raw, 0o600); err != nil {
		t.Fatal(err)
	}

	reg := extensions.NewRegistry()
	if _, errs := reg.LoadFromDir(diskDir); len(errs) != 0 {
		t.Fatalf("LoadFromDir errors: %v", errs)
	}
	injected := extensions.Manifest{
		ID: "injected-ext", Name: "Injected Ext", Version: "1.0.0", Kind: "hook",
		Enabled: true, Event: "postTool", Command: "exit 0",
	}
	if err := reg.Register(injected); err != nil {
		t.Fatal(err)
	}

	ts := httptest.NewServer(New(Options{Extensions: reg}))
	defer ts.Close()

	listedIDs := func() []string {
		t.Helper()
		resp, body := doExtensionRequest(t, http.MethodGet, ts.URL+"/extensions", "")
		if resp.StatusCode != http.StatusOK {
			t.Fatalf("GET /extensions = %d %+v", resp.StatusCode, body)
		}
		exts, _ := body["extensions"].([]any)
		ids := make([]string, 0, len(exts))
		for _, rawExt := range exts {
			ext, _ := rawExt.(map[string]any)
			id, _ := ext["id"].(string)
			ids = append(ids, id)
		}
		return ids
	}

	if got := strings.Join(listedIDs(), ","); got != "disk-ext,injected-ext" {
		t.Fatalf("GET /extensions ids = %q, want disk-ext,injected-ext", got)
	}

	// A disk-backed manifest removed from disk must not be resurrected from the
	// injected registry snapshot.
	if err := os.Remove(diskPath); err != nil {
		t.Fatal(err)
	}
	if got := strings.Join(listedIDs(), ","); got != "injected-ext" {
		t.Fatalf("GET /extensions after delete ids = %q, want injected-ext", got)
	}
}

func TestInstalledSkillExtensionAppearsInSkillsList(t *testing.T) {
	ruyiHome := t.TempDir()
	t.Setenv("RUYI_HOME", ruyiHome)
	ws := t.TempDir()
	extDir := filepath.Join(ruyiHome, "extensions")
	skillDir := filepath.Join(extDir, "ext-skill-dir")
	if err := os.MkdirAll(skillDir, 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(skillDir, "SKILL.md"), []byte("---\nname: ext-skill\ndescription: Installed skill extension\n---\n\nbody"), 0o600); err != nil {
		t.Fatal(err)
	}
	ts := httptest.NewServer(New(Options{DefaultRoots: []string{ws}}))
	defer ts.Close()

	resp, body := doExtensionRequest(t, http.MethodPut, ts.URL+"/extensions/ext-skill", `{"name":"Ext Skill","kind":"skill","enabled":true,"skillPath":"ext-skill-dir"}`)
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("PUT skill extension = %d %+v", resp.StatusCode, body)
	}
	resp, body = doExtensionRequest(t, http.MethodGet, ts.URL+"/skills", "")
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("GET /skills = %d %+v", resp.StatusCode, body)
	}
	skillsList, _ := body["skills"].([]any)
	found := false
	for _, raw := range skillsList {
		entry, _ := raw.(map[string]any)
		if entry["name"] == "ext-skill" && entry["source"] == "extension:ext-skill" {
			found = true
		}
	}
	if !found {
		t.Fatalf("extension skill missing from GET /skills: %+v", skillsList)
	}
}
