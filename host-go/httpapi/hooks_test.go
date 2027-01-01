package httpapi

import (
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"ruyi.local/host/extensions"
)

func TestHooksConfigAPIRoundTripAndLimits(t *testing.T) {
	ruyiHome := t.TempDir()
	t.Setenv("RUYI_HOME", ruyiHome)
	ts := httptest.NewServer(New(Options{}))
	defer ts.Close()

	resp, body := doExtensionRequest(t, http.MethodGet, ts.URL+"/hooks", "")
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("GET /hooks empty = %d %+v", resp.StatusCode, body)
	}
	if hooks, ok := body["hooks"].([]any); !ok || len(hooks) != 0 {
		t.Fatalf("GET /hooks empty = %+v, want empty hooks array", body)
	}

	putBody := `{"hooks":[
		{"event":"preTool","tools":["shell"],"command":"echo block; exit 1","priority":100},
		{"event":"postTool","tools":["write","patch"],"command":"gofmt -l .","priority":5}
	]}`
	resp, body = doExtensionRequest(t, http.MethodPut, ts.URL+"/hooks", putBody)
	if resp.StatusCode != http.StatusOK || body["ok"] != true {
		t.Fatalf("PUT /hooks = %d %+v", resp.StatusCode, body)
	}
	path := filepath.Join(ruyiHome, "hooks.json")
	info, err := os.Stat(path)
	if err != nil || info.Mode().Perm() != 0o600 {
		t.Fatalf("hooks.json mode = %v err=%v, want 0600", info, err)
	}
	resp, body = doExtensionRequest(t, http.MethodGet, ts.URL+"/hooks", "")
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("GET /hooks after PUT = %d %+v", resp.StatusCode, body)
	}
	hooks, _ := body["hooks"].([]any)
	if len(hooks) != 2 {
		t.Fatalf("GET /hooks count = %d, want 2: %+v", len(hooks), hooks)
	}
	first, _ := hooks[0].(map[string]any)
	if first["event"] != "preTool" || first["command"] != "echo block; exit 1" || first["priority"] != float64(100) {
		t.Fatalf("first hook = %+v", first)
	}
	second, _ := hooks[1].(map[string]any)
	tools, _ := second["tools"].([]any)
	if second["event"] != "postTool" || len(tools) != 2 || tools[0] != "write" || tools[1] != "patch" {
		t.Fatalf("second hook = %+v", second)
	}

	// Invalid updates are rejected without clobbering the valid file.
	for _, tc := range []struct {
		name string
		body string
		code string
	}{
		{"bad event", `{"hooks":[{"event":"bogus","command":"true"}]}`, "INVALID_HOOKS_CONFIG"},
		{"tools on prompt event", `{"hooks":[{"event":"userPromptSubmit","tools":["shell"],"command":"true"}]}`, "INVALID_HOOKS_CONFIG"},
		{"empty command", `{"hooks":[{"event":"preTool","command":"   "}]}`, "INVALID_HOOKS_CONFIG"},
		{"bad tool", `{"hooks":[{"event":"preTool","tools":["teleport"],"command":"true"}]}`, "INVALID_HOOKS_CONFIG"},
		{"too many entries", func() string {
			parts := make([]string, hooksMaxEntries+1)
			for i := range parts {
				parts[i] = `{"event":"preTool","command":"true"}`
			}
			return `{"hooks":[` + strings.Join(parts, ",") + `]}`
		}(), "INVALID_HOOKS_CONFIG"},
		{"malformed json", `{"hooks":`, "INVALID_BODY"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			resp, body := doExtensionRequest(t, http.MethodPut, ts.URL+"/hooks", tc.body)
			if resp.StatusCode != http.StatusBadRequest || extensionErrorCode(body) != tc.code {
				t.Fatalf("PUT invalid = %d %+v, want 400 %s", resp.StatusCode, body, tc.code)
			}
		})
	}
	raw, err := os.ReadFile(path)
	if err != nil || !strings.Contains(string(raw), "echo block; exit 1") {
		t.Fatalf("invalid PUT clobbered hooks.json: %q err=%v", string(raw), err)
	}

	resp, body = doExtensionRequest(t, http.MethodPut, ts.URL+"/hooks", `{"hooks":[]}`)
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("PUT empty hooks = %d %+v", resp.StatusCode, body)
	}
	resp, body = doExtensionRequest(t, http.MethodGet, ts.URL+"/hooks", "")
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("GET cleared hooks = %d %+v", resp.StatusCode, body)
	}
	if hooks, ok := body["hooks"].([]any); !ok || len(hooks) != 0 {
		t.Fatalf("cleared hooks = %+v, want empty", body)
	}
}

func TestHooksConfigAPISurfacesMalformedFile(t *testing.T) {
	ruyiHome := t.TempDir()
	t.Setenv("RUYI_HOME", ruyiHome)
	if err := os.WriteFile(filepath.Join(ruyiHome, "hooks.json"), []byte(`{"hooks":[{"event":"nope"}]}`), 0o600); err != nil {
		t.Fatal(err)
	}
	ts := httptest.NewServer(New(Options{}))
	defer ts.Close()
	resp, body := doExtensionRequest(t, http.MethodGet, ts.URL+"/hooks", "")
	if resp.StatusCode != http.StatusUnprocessableEntity || extensionErrorCode(body) != "INVALID_HOOKS_CONFIG" {
		t.Fatalf("GET malformed hooks = %d %+v, want 422 INVALID_HOOKS_CONFIG", resp.StatusCode, body)
	}
	if !strings.Contains(fmt.Sprint(body["error"]), "hook 1") {
		t.Fatalf("malformed hooks error should identify the entry: %+v", body)
	}
}

func TestHooksConfigAPIExposesRuntimeStats(t *testing.T) {
	extensions.ResetHookRuntimeStats()
	t.Cleanup(extensions.ResetHookRuntimeStats)
	extensions.RecordHookRuntime("preTool", 9, 0, nil, false)
	extensions.RecordHookRuntime("postTool", 4, 3, nil, false)

	ruyiHome := t.TempDir()
	t.Setenv("RUYI_HOME", ruyiHome)
	ts := httptest.NewServer(New(Options{}))
	defer ts.Close()

	resp, body := doExtensionRequest(t, http.MethodGet, ts.URL+"/hooks", "")
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("GET /hooks = %d %+v", resp.StatusCode, body)
	}
	runtime, _ := body["runtime"].(map[string]any)
	if runtime["total"] != float64(2) || runtime["ok"] != float64(1) || runtime["nonZero"] != float64(1) {
		t.Fatalf("GET /hooks runtime = %+v", runtime)
	}
	byEvent, _ := runtime["byEvent"].(map[string]any)
	if pre, _ := byEvent["preTool"].(map[string]any); pre["total"] != float64(1) {
		t.Fatalf("preTool runtime = %+v", pre)
	}
	if post, _ := byEvent["postTool"].(map[string]any); post["nonZero"] != float64(1) {
		t.Fatalf("postTool runtime = %+v", post)
	}
	if runtime["lastError"] != "exit code 3" || runtime["lastFailedEvent"] != "postTool" {
		t.Fatalf("GET /hooks runtime last failure = %+v", runtime)
	}
}
