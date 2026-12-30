package httpapi

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	"testing"
)

// desktopOpenAPIGoldenPath is the snapshot of GET /openapi.json read by
// clients/desktop/test/openapi_contract_test.dart. One committed golden file
// ties the Go route table and the Dart desktop client to the same contract.
const desktopOpenAPIGoldenPath = "../../clients/desktop/test/fixtures/openapi.json"

var registeredRouteRE = regexp.MustCompile(`s\.mux\.HandleFunc\("(GET|POST|PUT|DELETE|PATCH) ([^"]+)"`)

func fetchOpenAPISpec(t *testing.T) map[string]any {
	t.Helper()
	srv := httptest.NewServer(New(Options{}))
	defer srv.Close()
	resp, err := http.Get(srv.URL + "/openapi.json")
	if err != nil {
		t.Fatalf("GET /openapi.json: %v", err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("GET /openapi.json status = %d", resp.StatusCode)
	}
	var spec map[string]any
	if err := json.NewDecoder(resp.Body).Decode(&spec); err != nil {
		t.Fatalf("decode /openapi.json: %v", err)
	}
	return spec
}

// openAPIRouteSet returns "METHOD /path" for every documented operation.
func openAPIRouteSet(t *testing.T, spec map[string]any) map[string]bool {
	t.Helper()
	paths, ok := spec["paths"].(map[string]any)
	if !ok || len(paths) == 0 {
		t.Fatalf("/openapi.json paths missing or empty")
	}
	out := map[string]bool{}
	for p, rawMethods := range paths {
		methods, ok := rawMethods.(map[string]any)
		if !ok {
			t.Fatalf("/openapi.json paths[%q] is not an object", p)
		}
		for m := range methods {
			out[strings.ToUpper(m)+" "+p] = true
		}
	}
	return out
}

// TestOpenAPIDocumentsEveryRegisteredRoute keeps GET /openapi.json in sync with
// the route table registered in New(): add a route on the mux and this fails
// until the public spec documents it (and vice versa).
func TestOpenAPIDocumentsEveryRegisteredRoute(t *testing.T) {
	src, err := os.ReadFile("server.go")
	if err != nil {
		t.Fatalf("read server.go: %v", err)
	}
	registered := map[string]bool{}
	for _, m := range registeredRouteRE.FindAllStringSubmatch(string(src), -1) {
		registered[m[1]+" "+m[2]] = true
	}
	if len(registered) < 50 {
		t.Fatalf("parsed only %d registered routes; expected the full route table", len(registered))
	}
	documented := openAPIRouteSet(t, fetchOpenAPISpec(t))
	var missing, extra []string
	for r := range registered {
		if !documented[r] {
			missing = append(missing, r)
		}
	}
	for r := range documented {
		if !registered[r] {
			extra = append(extra, r)
		}
	}
	sort.Strings(missing)
	sort.Strings(extra)
	if len(missing) > 0 {
		t.Errorf("/openapi.json is missing %d registered route(s): %s", len(missing), strings.Join(missing, ", "))
	}
	if len(extra) > 0 {
		t.Errorf("/openapi.json documents %d unknown route(s): %s", len(extra), strings.Join(extra, ", "))
	}
}

// TestOpenAPIGoldenMatchesDesktopFixture pins the /openapi.json document to the
// golden file the Dart desktop contract test reads. Regenerate with:
//   UPDATE_OPENAPI_GOLDEN=1 go test ./httpapi -run TestOpenAPIGoldenMatchesDesktopFixture
func TestOpenAPIGoldenMatchesDesktopFixture(t *testing.T) {
	spec := fetchOpenAPISpec(t)
	got, err := json.Marshal(spec)
	if err != nil {
		t.Fatalf("marshal spec: %v", err)
	}
	got = append(got, '\n')
	if os.Getenv("UPDATE_OPENAPI_GOLDEN") == "1" {
		if err := os.MkdirAll(filepath.Dir(desktopOpenAPIGoldenPath), 0o755); err != nil {
			t.Fatalf("mkdir golden dir: %v", err)
		}
		if err := os.WriteFile(desktopOpenAPIGoldenPath, got, 0o644); err != nil {
			t.Fatalf("write golden: %v", err)
		}
		t.Logf("wrote %s", desktopOpenAPIGoldenPath)
		return
	}
	raw, err := os.ReadFile(desktopOpenAPIGoldenPath)
	if err != nil {
		t.Fatalf("read desktop openapi golden (run UPDATE_OPENAPI_GOLDEN=1 to create it): %v", err)
	}
	var want any
	if err := json.Unmarshal(raw, &want); err != nil {
		t.Fatalf("decode desktop openapi golden: %v", err)
	}
	wantBytes, err := json.Marshal(want)
	if err != nil {
		t.Fatalf("marshal desktop golden: %v", err)
	}
	wantBytes = append(wantBytes, '\n')
	if string(got) != string(wantBytes) {
		t.Fatalf("clients/desktop/test/fixtures/openapi.json is stale; rerun with UPDATE_OPENAPI_GOLDEN=1 -- got %d bytes want %d", len(got), len(wantBytes))
	}
}