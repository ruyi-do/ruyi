package httpapi

import (
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"reflect"
	"testing"

	"ruyi.local/host/eventstore"
	"ruyi.local/host/jobs"
)

const desktopDTOSamplePath = "../../clients/desktop/test/fixtures/dto_samples.json"

// jsonShapeOf reduces a decoded JSON value to its type/key skeleton so golden
// comparisons verify field names and nested structure without flaking on clock
// values such as createdAt/updatedAt.
func jsonShapeOf(v any) any {
	switch x := v.(type) {
	case map[string]any:
		out := make(map[string]any, len(x))
		for k, val := range x {
			out[k] = jsonShapeOf(val)
		}
		return out
	case []any:
		if len(x) == 0 {
			return []any{}
		}
		return []any{jsonShapeOf(x[0])}
	default:
		return fmt.Sprintf("%T", v)
	}
}

func fetchJSONMap(t *testing.T, baseURL, path string) map[string]any {
	t.Helper()
	resp, err := http.Get(baseURL + path)
	if err != nil {
		t.Fatalf("GET %s: %v", path, err)
	}
	defer resp.Body.Close()
	raw, err := io.ReadAll(resp.Body)
	if err != nil {
		t.Fatal(err)
	}
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("GET %s status = %d: %s", path, resp.StatusCode, string(raw))
	}
	var m map[string]any
	if err := json.Unmarshal(raw, &m); err != nil {
		t.Fatalf("decode %s: %v", path, err)
	}
	return m
}

func firstMapField(t *testing.T, m map[string]any, field string) map[string]any {
	t.Helper()
	arr, ok := m[field].([]any)
	if !ok || len(arr) == 0 {
		t.Fatalf("expected non-empty %s array in %#v", field, m)
	}
	item, ok := arr[0].(map[string]any)
	if !ok {
		t.Fatalf("%s[0] is not an object: %T", field, arr[0])
	}
	return item
}

func buildDTOSampleMaps(t *testing.T) map[string]map[string]any {
	t.Helper()
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	if _, err := store.OpenSession("ses_dto_1", []string{"/tmp/dto-workspace"}, "real"); err != nil {
		t.Fatal(err)
	}
	if _, err := store.Append("ses_dto_1", []eventstore.EventInput{
		{Type: "user/message", Data: map[string]any{"text": "Contract sample prompt", "turn": 1}},
	}); err != nil {
		t.Fatal(err)
	}

	srv := httptest.NewServer(New(Options{Store: store, Jobs: jobs.NewManager()}))
	defer srv.Close()

	jobJSON, err := json.Marshal(jobs.JobSummary{
		JobID: "job_dto_1", SessionID: "ses_dto_1", Kind: "shell", Status: "completed", StartedAt: 1700000000000,
	})
	if err != nil {
		t.Fatal(err)
	}
	var jobItem map[string]any
	if err := json.Unmarshal(jobJSON, &jobItem); err != nil {
		t.Fatal(err)
	}

	return map[string]map[string]any{
		"session":         firstMapField(t, fetchJSONMap(t, srv.URL, "/sessions"), "sessions"),
		"sessionSummary":  firstMapField(t, fetchJSONMap(t, srv.URL, "/sessions/summary"), "summaries"),
		"policy":          fetchJSONMap(t, srv.URL, "/sessions/ses_dto_1/policy"),
		"event":           firstMapField(t, fetchJSONMap(t, srv.URL, "/sessions/ses_dto_1/events?limit=10"), "events"),
		"provider":        firstMapField(t, fetchJSONMap(t, srv.URL, "/providers"), "providers"),
		"model":           firstMapField(t, fetchJSONMap(t, srv.URL, "/models"), "models"),
		"job":             jobItem,
		"metrics":         fetchJSONMap(t, srv.URL, "/sessions/ses_dto_1/metrics"),
	}
}

// TestDTOSampleGoldenMatchesLiveHost keeps the field names/types consumed by the
// desktop WorkbenchDtos parsers aligned with live host responses. Regenerate with:
//   UPDATE_DTO_GOLDEN=1 go test ./httpapi -run TestDTOSampleGoldenMatchesLiveHost
func TestDTOSampleGoldenMatchesLiveHost(t *testing.T) {
	live := buildDTOSampleMaps(t)
	if os.Getenv("UPDATE_DTO_GOLDEN") == "1" {
		raw, err := json.MarshalIndent(live, "", "  ")
		if err != nil {
			t.Fatal(err)
		}
		if err := os.MkdirAll(filepath.Dir(desktopDTOSamplePath), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(desktopDTOSamplePath, append(raw, '\n'), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	raw, err := os.ReadFile(desktopDTOSamplePath)
	if err != nil {
		t.Fatalf("read DTO fixture (run UPDATE_DTO_GOLDEN=1): %v", err)
	}
	var golden map[string]map[string]any
	if err := json.Unmarshal(raw, &golden); err != nil {
		t.Fatal(err)
	}
	for name, liveMap := range live {
		goldMap, ok := golden[name]
		if !ok {
			t.Errorf("DTO fixture missing sample %q", name)
			continue
		}
		if !reflect.DeepEqual(jsonShapeOf(liveMap), jsonShapeOf(goldMap)) {
			t.Errorf("DTO sample %q shape drifted: live=%v golden=%v (regenerate with UPDATE_DTO_GOLDEN=1)", name, jsonShapeOf(liveMap), jsonShapeOf(goldMap))
		}
	}
}