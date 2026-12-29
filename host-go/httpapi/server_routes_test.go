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
