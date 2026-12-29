package httpapi

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"ruyi.local/host/blob"
	"ruyi.local/host/eventstore"
	"ruyi.local/host/jobs"
)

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
