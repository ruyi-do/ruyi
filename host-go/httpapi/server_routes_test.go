package httpapi

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"ruyi.local/host/blob"
	"ruyi.local/host/eventstore"
	"ruyi.local/host/jobs"
)

type nopWriteCloser struct{ bytes.Buffer }

func (n *nopWriteCloser) Close() error { return nil }

func TestZeroCoverageReadEndpoints(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	defer store.Close()
	blobs := blob.New(t.TempDir())
	if _, err := blobs.Put([]byte("hello"), "out"); err != nil {
		t.Fatalf("put blob: %v", err)
	}
	if _, err := store.OpenSession("ses_r", []string{t.TempDir()}, "real"); err != nil {
		t.Fatalf("open session: %v", err)
	}
	if _, err := store.Append("ses_r", []eventstore.EventInput{{Type: "turn/start", Data: map[string]any{"turn": 1}}}); err != nil {
		t.Fatalf("append: %v", err)
	}
	if _, _, err := store.AdmitInput("ses_r", "queue", "prompt", "k1", map[string]string{"text": "hi"}); err != nil {
		t.Fatalf("admit input: %v", err)
	}
	srv := New(Options{Store: store, Blobs: blobs, Jobs: jobs.NewManager()})
	ts := httptest.NewServer(srv)
	defer ts.Close()

	for _, tc := range []struct {
		path string
		key  string
	}{
		{"/openapi.json", "paths"},
		{"/models", "models"},
		{"/blobs", "blobs"},
		{"/sessions/ses_r", "sessionId"},
		{"/sessions/ses_r/events?after=-1", "events"},
		{"/sessions/ses_r/inputs", "inputs"},
		{"/sessions/ses_r/reverts", "reverts"},
	} {
		t.Run(tc.path, func(t *testing.T) {
			resp, err := http.Get(ts.URL + tc.path)
			if err != nil {
				t.Fatalf("GET %s failed: %v", tc.path, err)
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
				t.Fatalf("GET %s missing key %q: %+v", tc.path, tc.key, body)
			}
		})
	}
}

func TestJobInputEndpoint(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	defer store.Close()
	if _, err := store.OpenSession("ses_ji", []string{t.TempDir()}, "real"); err != nil {
		t.Fatalf("open session: %v", err)
	}
	jm := jobs.NewManager()
	stdin := &nopWriteCloser{}
	if _, err := jm.Register("job_in", "ses_ji", "pty", 992001, stdin); err != nil {
		t.Fatalf("register job: %v", err)
	}
	srv := New(Options{Store: store, Jobs: jm})
	ts := httptest.NewServer(srv)
	defer ts.Close()

	resp, err := http.Post(ts.URL+"/sessions/ses_ji/jobs/job_in/input", "application/json", strings.NewReader(`{"data":"ls\n"}`))
	if err != nil {
		t.Fatalf("POST job input failed: %v", err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusOK || stdin.String() != "ls\n" {
		t.Fatalf("unexpected job input result: status=%d stdin=%q", resp.StatusCode, stdin.String())
	}

	missResp, err := http.Post(ts.URL+"/sessions/ses_ji/jobs/missing/input", "application/json", strings.NewReader(`{"data":"x"}`))
	if err != nil {
		t.Fatalf("POST missing job input failed: %v", err)
	}
	missResp.Body.Close()
	if missResp.StatusCode == http.StatusOK {
		t.Fatalf("expected non-200 for missing job, got %d", missResp.StatusCode)
	}

	badResp, err := http.Post(ts.URL+"/sessions/ses_ji/jobs/job_in/input", "application/json", strings.NewReader(`{bad`))
	if err != nil {
		t.Fatalf("POST bad json failed: %v", err)
	}
	badResp.Body.Close()
	if badResp.StatusCode != http.StatusBadRequest {
		t.Fatalf("expected 400 for malformed JSON, got %d", badResp.StatusCode)
	}
}

func TestFixturesAndControlsDrainEndpoints(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	defer store.Close()
	if _, err := store.OpenSession("ses_ctrl", []string{t.TempDir()}, "real"); err != nil {
		t.Fatalf("open session: %v", err)
	}
	srv := New(Options{Store: store})
	ts := httptest.NewServer(srv)
	defer ts.Close()

	// Import & export fixtures.
	impResp, err := http.Post(ts.URL+"/fixtures/import", "application/json", strings.NewReader(`{"effects":{"llm.call:abc":{"finishReason":"stop","simulated":true}}}`))
	if err != nil {
		t.Fatalf("POST /fixtures/import failed: %v", err)
	}
	var impBody map[string]any
	_ = json.NewDecoder(impResp.Body).Decode(&impBody)
	impResp.Body.Close()
	if impResp.StatusCode != http.StatusOK || impBody["imported"].(float64) != 1 {
		t.Fatalf("unexpected import response: status=%d body=%+v", impResp.StatusCode, impBody)
	}
	expResp, err := http.Get(ts.URL + "/fixtures")
	if err != nil {
		t.Fatalf("GET /fixtures failed: %v", err)
	}
	var expBody map[string]any
	_ = json.NewDecoder(expResp.Body).Decode(&expBody)
	expResp.Body.Close()
	if expResp.StatusCode != http.StatusOK || expBody["count"].(float64) != 1 {
		t.Fatalf("unexpected export response: status=%d body=%+v", expResp.StatusCode, expBody)
	}

	// Admit control input and drain it.
	if _, _, err := store.AdmitInput("ses_ctrl", "queue", "control", "", map[string]string{"control": "compact"}); err != nil {
		t.Fatalf("admit control: %v", err)
	}
	drainResp, err := http.Post(ts.URL+"/sessions/ses_ctrl/controls/drain", "application/json", nil)
	if err != nil {
		t.Fatalf("POST controls/drain failed: %v", err)
	}
	var drainBody map[string]any
	_ = json.NewDecoder(drainResp.Body).Decode(&drainBody)
	drainResp.Body.Close()
	if drainResp.StatusCode != http.StatusOK || len(drainBody["drained"].([]any)) != 1 {
		t.Fatalf("unexpected drain response: status=%d body=%+v", drainResp.StatusCode, drainBody)
	}
}

func TestBlobRangeAndExtensionsEndpoints(t *testing.T) {
	ws := t.TempDir()
	blobs := blob.New(t.TempDir())
	rec, err := blobs.Put([]byte("0123456789abcdef"), "test")
	if err != nil {
		t.Fatal(err)
	}
	srv := New(Options{Blobs: blobs, DefaultRoots: []string{ws}})
	ts := httptest.NewServer(srv)
	defer ts.Close()

	// Blob range read.
	r, err := http.Get(ts.URL + "/blobs/" + rec.Hash + "?offset=4&limit=6")
	if err != nil {
		t.Fatal(err)
	}
	var buf bytes.Buffer
	_, _ = buf.ReadFrom(r.Body)
	r.Body.Close()
	if r.StatusCode != http.StatusOK || buf.String() != "456789" || r.Header.Get("X-Blob-Truncated") != "true" {
		t.Fatalf("unexpected range response: status=%d body=%q truncated=%q", r.StatusCode, buf.String(), r.Header.Get("X-Blob-Truncated"))
	}

	// Extensions & subagents list endpoints.
	for _, ep := range []string{"/extensions", "/subagents"} {
		resp, err := http.Get(ts.URL + ep)
		if err != nil {
			t.Fatal(err)
		}
		resp.Body.Close()
		if resp.StatusCode != http.StatusOK {
			t.Fatalf("GET %s want 200 got %d", ep, resp.StatusCode)
		}
	}

	// Attachment validation endpoint.
	okAtt, err := http.Post(ts.URL+"/attachments/validate", "application/json", strings.NewReader(`{"name":"note.md","mimeType":"text/markdown","sizeBytes":42}`))
	if err != nil {
		t.Fatal(err)
	}
	okAtt.Body.Close()
	if okAtt.StatusCode != http.StatusOK {
		t.Fatalf("expected valid attachment 200, got %d", okAtt.StatusCode)
	}
	badAtt, err := http.Post(ts.URL+"/attachments/validate", "application/json", strings.NewReader(`{"name":"../evil","mimeType":"application/x-sh","sizeBytes":10}`))
	if err != nil {
		t.Fatal(err)
	}
	badAtt.Body.Close()
	if badAtt.StatusCode != http.StatusBadRequest {
		t.Fatalf("expected invalid attachment 400, got %d", badAtt.StatusCode)
	}
}
