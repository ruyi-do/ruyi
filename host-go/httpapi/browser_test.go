package httpapi

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"ruyi.local/host/browser"
	"ruyi.local/host/eventstore"
)

type stubBrowserBackend struct{ url string }

func (b *stubBrowserBackend) Execute(_ context.Context, a browser.Action) (browser.ActionResult, error) {
	if a.Op == "navigate" {
		b.url = a.URL
	}
	return browser.ActionResult{OK: true, URL: b.url, Title: "Stub Page", Content: "ok"}, nil
}
func (b *stubBrowserBackend) CurrentURL() string { return b.url }
func (b *stubBrowserBackend) Close() error       { return nil }

func TestBrowserHTTPAPIAndPlanGuard(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	_, _ = store.OpenSession("ses_br", []string{t.TempDir()}, "real")

	ctrl := browser.NewController(&stubBrowserBackend{}, false)
	srv := httptest.NewServer(New(Options{Store: store, Browser: ctrl}))
	defer srv.Close()

	// Status reports available.
	stResp, err := http.Get(srv.URL + "/sessions/ses_br/browser/status")
	if err != nil {
		t.Fatal(err)
	}
	var st browser.Status
	_ = json.NewDecoder(stResp.Body).Decode(&st)
	stResp.Body.Close()
	if stResp.StatusCode != http.StatusOK || !st.Available {
		t.Fatalf("status = %d %+v", stResp.StatusCode, st)
	}

	// Blocked URL returns 403.
	bResp, err := http.Post(srv.URL+"/sessions/ses_br/browser/action", "application/json", bytes.NewReader([]byte(`{"op":"navigate","url":"file:///etc/passwd"}`)))
	if err != nil {
		t.Fatal(err)
	}
	bResp.Body.Close()
	if bResp.StatusCode != http.StatusForbidden {
		t.Fatalf("blocked URL status = %d, want 403", bResp.StatusCode)
	}

	// Public URL succeeds and appends audit event.
	okResp, err := http.Post(srv.URL+"/sessions/ses_br/browser/action", "application/json", bytes.NewReader([]byte(`{"op":"navigate","url":"https://example.com"}`)))
	if err != nil {
		t.Fatal(err)
	}
	okResp.Body.Close()
	if okResp.StatusCode != http.StatusOK {
		t.Fatalf("navigate status = %d, want 200", okResp.StatusCode)
	}

	// In plan preset, mutating click is denied with 403.
	_, _ = store.Append("ses_br", []eventstore.EventInput{{Type: "policy/set", Data: map[string]any{"key": "preset", "value": "plan"}}})
	planResp, err := http.Post(srv.URL+"/sessions/ses_br/browser/action", "application/json", bytes.NewReader([]byte(`{"op":"click","selector":"#submit"}`)))
	if err != nil {
		t.Fatal(err)
	}
	planResp.Body.Close()
	if planResp.StatusCode != http.StatusForbidden {
		t.Fatalf("plan preset click status = %d, want 403", planResp.StatusCode)
	}

	// Audit log contains browser/action events.
	evs, _ := store.ReadAfter("ses_br", -1)
	count := 0
	for _, ev := range evs {
		if ev.Type == "browser/action" {
			count++
		}
	}
	if count < 2 {
		t.Fatalf("expected >= 2 browser/action audit events, got %d", count)
	}
}
