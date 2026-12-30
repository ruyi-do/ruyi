package httpapi

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"ruyi.local/host/extensions"
)

// GAP-11 方案 B: /extensions and /subagents are configuration-validation
// previews only. The response must say so without implying any runtime.
func TestExtensionListsAreConfigValidationPreviewOnly(t *testing.T) {
	t.Setenv("RUYI_HOME", t.TempDir())
	ts := httptest.NewServer(New(Options{}))
	defer ts.Close()

	for _, tc := range []struct{ path, key string }{
		{"/extensions", "extensions"},
		{"/subagents", "subagents"},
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
			if enabled, ok := body["runtimeEnabled"].(bool); !ok || enabled {
				t.Fatalf("GET %s runtimeEnabled = %v, want false", tc.path, body["runtimeEnabled"])
			}
			if body["runtimeStatus"] != extensions.RuntimeStatus {
				t.Fatalf("GET %s runtimeStatus = %v, want %q", tc.path, body["runtimeStatus"], extensions.RuntimeStatus)
			}
			if body["runtimeNotice"] != extensions.RuntimeNotice {
				t.Fatalf("GET %s runtimeNotice = %v, want %q", tc.path, body["runtimeNotice"], extensions.RuntimeNotice)
			}
			if extensions.RuntimeNotice != "配置校验预览，运行时暂未启用" {
				t.Fatalf("runtime notice wording drifted: %q", extensions.RuntimeNotice)
			}
		})
	}
}
