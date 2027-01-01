package httpapi

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"ruyi.local/host/extensions"
)

// GET /extensions reflects the hook/skill extension runtime; GET /subagents
// reflects the host parallel-subagent manifest runtime.
func TestExtensionListsRuntimeStatus(t *testing.T) {
	t.Setenv("RUYI_HOME", t.TempDir())
	ts := httptest.NewServer(New(Options{}))
	defer ts.Close()

	for _, tc := range []struct {
		path, key      string
		enabled        bool
		status, notice string
	}{
		{"/extensions", "extensions", true, extensions.RuntimeStatus, extensions.RuntimeNotice},
		{"/subagents", "subagents", true, extensions.SubagentRuntimeStatus, extensions.SubagentRuntimeNotice},
	} {
		t.Run(tc.path, func(t *testing.T) {
			resp, err := http.Get(ts.URL + tc.path)
			if err != nil {
				t.Fatalf("GET %s: %v", tc.path, err)
			}
			defer resp.Body.Close()
			if resp.StatusCode != http.StatusOK {
				t.Fatalf("GET %s: want 200 got %d", tc.path, resp.StatusCode)
			}
			var body map[string]any
			if err := json.NewDecoder(resp.Body).Decode(&body); err != nil {
				t.Fatalf("decode %s: %v", tc.path, err)
			}
			if _, ok := body[tc.key]; !ok {
				t.Fatalf("GET %s missing %q", tc.path, tc.key)
			}
			if enabled, ok := body["runtimeEnabled"].(bool); !ok || enabled != tc.enabled {
				t.Fatalf("GET %s runtimeEnabled = %v, want %v", tc.path, body["runtimeEnabled"], tc.enabled)
			}
			if body["runtimeStatus"] != tc.status {
				t.Fatalf("GET %s runtimeStatus = %v, want %q", tc.path, body["runtimeStatus"], tc.status)
			}
			if body["runtimeNotice"] != tc.notice {
				t.Fatalf("GET %s runtimeNotice = %v, want %q", tc.path, body["runtimeNotice"], tc.notice)
			}
		})
	}
	if extensions.RuntimeStatus != "hook-skill-runtime" {
		t.Fatalf("extension runtime status drifted: %q", extensions.RuntimeStatus)
	}
	if extensions.SubagentRuntimeNotice != "子代理清单已接入 subagent.parallel 运行时；内核内置 subagent 工具仍使用固定模板" {
		t.Fatalf("subagent runtime notice drifted: %q", extensions.SubagentRuntimeNotice)
	}
}
