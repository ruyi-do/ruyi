package httpapi

import (
	"encoding/json"
	"net/http"
	"io"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"

	"ruyi.local/host/eventstore"
)

func seedSearchStore(t *testing.T) *eventstore.Store {
	t.Helper()
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	t.Cleanup(func() { _ = store.Close() })
	if _, err := store.OpenSession("ses_http_a", []string{t.TempDir()}, "real"); err != nil {
		t.Fatal(err)
	}
	if _, err := store.OpenSession("ses_http_b", []string{t.TempDir()}, "real"); err != nil {
		t.Fatal(err)
	}
	if err := store.SetSessionTitle("ses_http_a", "Alpha notes"); err != nil {
		t.Fatal(err)
	}
	if err := store.SetSessionTitle("ses_http_b", "Needle deployment notes"); err != nil {
		t.Fatal(err)
	}
	if _, err := store.Append("ses_http_a", []eventstore.EventInput{
		{Type: "user/message", Time: 100, Data: map[string]any{"content": []any{map[string]any{"type": "text", "text": "first needle question"}}}},
		{Type: "assistant/message", Time: 200, Data: map[string]any{"message": map[string]any{"content": []any{map[string]any{"type": "text", "text": "assistant needle answer"}}}}},
		{Type: "tool/result", Time: 300, Data: map[string]any{"message": map[string]any{"content": []any{map[string]any{"type": "text", "text": "tool needle output"}}}}},
		{Type: "user/message", Time: 400, Data: map[string]any{"content": []any{map[string]any{"type": "text", "text": "unrelated follow up"}}}},
	}); err != nil {
		t.Fatal(err)
	}
	if _, err := store.Append("ses_http_b", []eventstore.EventInput{
		{Type: "user/message", Time: 500, Data: map[string]any{"content": []any{map[string]any{"type": "text", "text": "body of needle session"}}}},
	}); err != nil {
		t.Fatal(err)
	}
	return store
}

func TestSearchSessionsEndpointReturnsHitsShapeAndOrder(t *testing.T) {
	store := seedSearchStore(t)
	srv := httptest.NewServer(New(Options{Store: store}))
	defer srv.Close()

	resp, err := http.Get(srv.URL + "/sessions/search?q=" + url.QueryEscape("NEEDLE") + "&limit=2")
	if err != nil {
		t.Fatalf("GET /sessions/search: %v", err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		body, _ := io.ReadAll(resp.Body)
		t.Fatalf("status = %d body=%s", resp.StatusCode, body)
	}
	if ct := resp.Header.Get("Content-Type"); !strings.Contains(ct, "application/json") {
		t.Errorf("Content-Type = %q, want JSON", ct)
	}
	var body struct {
		Results []eventstore.SessionSearchHit `json:"results"`
		Query   string                        `json:"query"`
		Count   int                           `json:"count"`
	}
	if err := json.NewDecoder(resp.Body).Decode(&body); err != nil {
		t.Fatalf("decode response: %v", err)
	}
	if body.Query != "NEEDLE" {
		t.Errorf("query = %q, want NEEDLE", body.Query)
	}
	if body.Count != 2 || len(body.Results) != 2 {
		t.Fatalf("count=%d len(results)=%d, want 2: %+v", body.Count, len(body.Results), body.Results)
	}
	// Newest first: ses_http_b event time 500 (title + body match merges to one hit), then ses_http_a tool/result time 300.
	first := body.Results[0]
	if first.SessionID != "ses_http_b" || first.SessionTitle != "Needle deployment notes" || first.Seq != 0 || first.Type != "user/message" || first.Role != "user" {
		t.Errorf("first hit = %+v", first)
	}
	if !strings.Contains(strings.ToLower(first.Snippet), "needle") || strings.Contains(first.Snippet, "payload") {
		t.Errorf("first snippet = %q", first.Snippet)
	}
	second := body.Results[1]
	if second.SessionID != "ses_http_a" || second.Seq != 2 || second.Type != "tool/result" || second.Role != "tool" {
		t.Errorf("second hit = %+v", second)
	}
	if !strings.Contains(second.Snippet, "tool needle output") {
		t.Errorf("second snippet = %q", second.Snippet)
	}
}

func TestSearchSessionsEndpointEmptyResultsEncodeArray(t *testing.T) {
	store := seedSearchStore(t)
	srv := New(Options{Store: store})
	rec := httptest.NewRecorder()
	srv.ServeHTTP(rec, httptest.NewRequest("GET", "/sessions/search?q="+url.QueryEscape("zzz-not-found"), nil))
	if rec.Code != http.StatusOK {
		t.Fatalf("status = %d body=%s", rec.Code, rec.Body.String())
	}
	var raw struct {
		Results json.RawMessage `json:"results"`
		Query   string          `json:"query"`
		Count   int             `json:"count"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &raw); err != nil {
		t.Fatal(err)
	}
	if string(raw.Results) != "[]" || raw.Count != 0 || raw.Query != "zzz-not-found" {
		t.Errorf("empty response = %s, want results:[] count:0", rec.Body.String())
	}
}

func TestSearchSessionsEndpointValidationAndLimitClamp(t *testing.T) {
	store := seedSearchStore(t)
	// Add enough matches to observe the upper clamp (50).
	inputs := make([]eventstore.EventInput, 0, 60)
	for i := 0; i < 60; i++ {
		inputs = append(inputs, eventstore.EventInput{
			Type: "user/message",
			Time: int64(1000 + i),
			Data: map[string]any{"text": "clampword message"},
		})
	}
	if _, err := store.Append("ses_http_a", inputs); err != nil {
		t.Fatal(err)
	}
	srv := New(Options{Store: store})

	for _, tc := range []struct {
		name   string
		target string
		code   int
		err    string
	}{
		{"missing q", "/sessions/search", http.StatusBadRequest, "INVALID_QUERY"},
		{"empty q", "/sessions/search?q=", http.StatusBadRequest, "INVALID_QUERY"},
		{"blank q", "/sessions/search?q=" + url.QueryEscape("  \t "), http.StatusBadRequest, "INVALID_QUERY"},
		{"too long q", "/sessions/search?q=" + strings.Repeat("a", 201), http.StatusBadRequest, "INVALID_QUERY"},
		{"bad limit", "/sessions/search?q=needle&limit=abc", http.StatusBadRequest, "INVALID_LIMIT"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			rec := httptest.NewRecorder()
			srv.ServeHTTP(rec, httptest.NewRequest("GET", tc.target, nil))
			if rec.Code != tc.code {
				t.Fatalf("status = %d, want %d body=%s", rec.Code, tc.code, rec.Body.String())
			}
			var e struct {
				Error struct {
					Code string `json:"code"`
				} `json:"error"`
			}
			if err := json.Unmarshal(rec.Body.Bytes(), &e); err != nil || e.Error.Code != tc.err {
				t.Errorf("error code = %q want %q (err=%v body=%s)", e.Error.Code, tc.err, err, rec.Body.String())
			}
		})
	}

	// Limit clamps into 1..50; invalid values below 1 clamp to 1.
	for _, tc := range []struct {
		query string
		want  int
	}{
		{"limit=1", 1},
		{"limit=0", 1},
		{"limit=-7", 1},
		{"limit=7", 7},
		{"limit=500", 50},
		{"", 20},
	} {
		path := "/sessions/search?q=clampword"
		if tc.query != "" {
			path += "&" + tc.query
		}
		rec := httptest.NewRecorder()
		srv.ServeHTTP(rec, httptest.NewRequest("GET", path, nil))
		if rec.Code != http.StatusOK {
			t.Fatalf("%s status = %d body=%s", path, rec.Code, rec.Body.String())
		}
		var body struct {
			Results []eventstore.SessionSearchHit `json:"results"`
			Count   int                           `json:"count"`
		}
		if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
			t.Fatal(err)
		}
		if len(body.Results) != tc.want || body.Count != tc.want {
			t.Errorf("%s: got %d results (count=%d), want %d", path, len(body.Results), body.Count, tc.want)
		}
	}

	// Store unavailable -> 503.
	noStore := New(Options{})
	rec := httptest.NewRecorder()
	noStore.ServeHTTP(rec, httptest.NewRequest("GET", "/sessions/search?q=needle", nil))
	if rec.Code != http.StatusServiceUnavailable {
		t.Fatalf("no-store status = %d body=%s", rec.Code, rec.Body.String())
	}
}

func TestSearchSessionsEndpointAuthAndOrigin(t *testing.T) {
	store := seedSearchStore(t)
	srv := New(Options{Store: store, ClientToken: "tok_search"})

	// Missing/invalid bearer token is rejected by middleware.
	for _, auth := range []string{"", "Bearer wrong"} {
		req := httptest.NewRequest("GET", "/sessions/search?q=needle", nil)
		if auth != "" {
			req.Header.Set("Authorization", auth)
		}
		rec := httptest.NewRecorder()
		srv.ServeHTTP(rec, req)
		if rec.Code != http.StatusUnauthorized {
			t.Errorf("auth %q: status = %d, want 401", auth, rec.Code)
		}
	}
	// Non-loopback Origin is rejected.
	req := httptest.NewRequest("GET", "/sessions/search?q=needle", nil)
	req.Header.Set("Authorization", "Bearer tok_search")
	req.Header.Set("Origin", "https://evil.example")
	rec := httptest.NewRecorder()
	srv.ServeHTTP(rec, req)
	if rec.Code != http.StatusForbidden {
		t.Errorf("cross-origin status = %d, want 403 body=%s", rec.Code, rec.Body.String())
	}
	// Loopback Origin + valid bearer succeeds.
	req = httptest.NewRequest("GET", "/sessions/search?q=needle", nil)
	req.Header.Set("Authorization", "Bearer tok_search")
	req.Header.Set("Origin", "http://127.0.0.1:49731")
	rec = httptest.NewRecorder()
	srv.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Errorf("authorized status = %d, want 200 body=%s", rec.Code, rec.Body.String())
	}
}
