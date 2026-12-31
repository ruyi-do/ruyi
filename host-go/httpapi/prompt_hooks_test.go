package httpapi

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func writePromptHooksConfig(t *testing.T, ruyiHome string, hooks string) {
	t.Helper()
	if err := os.MkdirAll(ruyiHome, 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(ruyiHome, "hooks.json"), []byte(hooks), 0o600); err != nil {
		t.Fatal(err)
	}
}

func TestPromptUserPromptSubmitHookBlocksBeforeAdmission(t *testing.T) {
	ruyiHome := t.TempDir()
	t.Setenv("RUYI_HOME", ruyiHome)
	writePromptHooksConfig(t, ruyiHome, `{"hooks":[{"event":"userPromptSubmit","command":"printf 'blocked-by-prompt-hook' >&2; exit 1"}]}`)
	srv, store, _ := newPromptTestServer(t, "ses_upp_block")

	w := httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions/ses_upp_block/prompt", strings.NewReader(`{"text":"hello"}`)))
	if w.Code != http.StatusUnprocessableEntity {
		t.Fatalf("blocked prompt status = %d body=%s, want 422", w.Code, w.Body.String())
	}
	var body map[string]any
	if err := json.Unmarshal(w.Body.Bytes(), &body); err != nil {
		t.Fatal(err)
	}
	if extensionErrorCode(body) != "HOOK_BLOCKED" || !strings.Contains(w.Body.String(), "blocked-by-prompt-hook") {
		t.Fatalf("blocked prompt body = %s", w.Body.String())
	}
	inputs, err := store.ListInputs("ses_upp_block", "")
	if err != nil || len(inputs) != 0 {
		t.Fatalf("blocked prompt must not admit input: inputs=%+v err=%v", inputs, err)
	}
}

func TestPromptUserPromptSubmitHookInjectsContextAndPreservesDisplayText(t *testing.T) {
	ruyiHome := t.TempDir()
	t.Setenv("RUYI_HOME", ruyiHome)
	writePromptHooksConfig(t, ruyiHome, `{"hooks":[{"event":"userPromptSubmit","command":"printf 'repo convention: use tabs'"}]}`)
	srv, store, _ := newPromptTestServer(t, "ses_upp_ctx")

	w := httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions/ses_upp_ctx/prompt", strings.NewReader(`{"text":"hello"}`)))
	if w.Code != http.StatusAccepted {
		t.Fatalf("prompt with context status = %d body=%s", w.Code, w.Body.String())
	}
	inputs, err := store.ListInputs("ses_upp_ctx", "admitted")
	if err != nil || len(inputs) != 1 {
		t.Fatalf("expected 1 admitted input: %+v err=%v", inputs, err)
	}
	var content map[string]any
	if err := json.Unmarshal(inputs[0].Content, &content); err != nil {
		t.Fatal(err)
	}
	text, _ := content["text"].(string)
	if !strings.Contains(text, "<hook-context>\nrepo convention: use tabs\n</hook-context>") {
		t.Fatalf("model text missing hook context: %q", text)
	}
	if content["displayText"] != "hello" {
		t.Fatalf("displayText = %v, want original prompt", content["displayText"])
	}
	if content["hookContext"] != "repo convention: use tabs" {
		t.Fatalf("hookContext = %v", content["hookContext"])
	}
}

func TestHooksConfigAPIAcceptsPromptAndStopEvents(t *testing.T) {
	ruyiHome := t.TempDir()
	t.Setenv("RUYI_HOME", ruyiHome)
	ts := httptest.NewServer(New(Options{}))
	defer ts.Close()
	putBody := `{"hooks":[
		{"event":"userPromptSubmit","command":"printf context"},
		{"event":"stop","command":"exit 1","priority":10}
	]}`
	resp, body := doExtensionRequest(t, http.MethodPut, ts.URL+"/hooks", putBody)
	if resp.StatusCode != http.StatusOK || body["ok"] != true {
		t.Fatalf("PUT new hook events = %d %+v", resp.StatusCode, body)
	}
	resp, body = doExtensionRequest(t, http.MethodGet, ts.URL+"/hooks", "")
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("GET new hook events = %d %+v", resp.StatusCode, body)
	}
	hooks, _ := body["hooks"].([]any)
	if len(hooks) != 2 {
		t.Fatalf("hooks = %+v, want 2 entries", hooks)
	}
}
