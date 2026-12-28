package httpapi

import (
	"bytes"
	"context"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"ruyi.local/host/blob"
	"ruyi.local/host/eventstore"
	"ruyi.local/host/provider"
)

func TestServerSecurityAndEndpoints(t *testing.T) {
	blobs := blob.New(t.TempDir())
	rec, err := blobs.Put([]byte("artifact-bytes"), "job-output")
	if err != nil {
		t.Fatalf("blob put failed: %v", err)
	}
	reg := provider.NewRegistry(provider.RegistryOptions{
		Env:          map[string]string{"DEEPSEEK_API_KEY": "sk-http-go-secret"},
		AuthFilePath: "/nonexistent/auth.json",
	})
	srv := New(Options{ClientToken: "tok_go", Providers: reg, Blobs: blobs})

	// /health is always accessible without token.
	w := httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/health", nil))
	if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), `"ruyi-host-go"`) {
		t.Fatalf("health failed: code=%d body=%s", w.Code, w.Body.String())
	}

	// Cross-origin rejected.
	req := httptest.NewRequest(http.MethodGet, "/providers", nil)
	req.Header.Set("Origin", "https://evil.example")
	req.Header.Set("Authorization", "Bearer tok_go")
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, req)
	if w.Code != http.StatusForbidden {
		t.Fatalf("expected 403 cross-origin, got %d", w.Code)
	}

	// Missing Bearer rejected.
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/providers", nil))
	if w.Code != http.StatusUnauthorized {
		t.Fatalf("expected 401 unauthorized, got %d", w.Code)
	}

	// Authorized /providers omits secrets.
	req = httptest.NewRequest(http.MethodGet, "/providers", nil)
	req.Header.Set("Authorization", "Bearer tok_go")
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, req)
	if w.Code != http.StatusOK || strings.Contains(w.Body.String(), "sk-http-go-secret") {
		t.Fatalf("providers failed or leaked secret: code=%d body=%s", w.Code, w.Body.String())
	}

	// Authorized /blobs/{hash} returns exact bytes.
	req = httptest.NewRequest(http.MethodGet, "/blobs/"+rec.Hash, nil)
	req.Header.Set("Authorization", "Bearer tok_go")
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, req)
	if w.Code != http.StatusOK || w.Body.String() != "artifact-bytes" {
		t.Fatalf("blob fetch failed: code=%d body=%q", w.Code, w.Body.String())
	}
}

func TestServerSessionsPromptAndSSEWithSQLite(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore.Open failed: %v", err)
	}
	defer store.Close()

	srv := New(Options{Store: store, DefaultRoots: []string{"/tmp"}})

	// Create session.
	req := httptest.NewRequest(http.MethodPost, "/sessions", bytes.NewBufferString(`{"sessionId":"ses_sse"}`))
	w := httptest.NewRecorder()
	srv.ServeHTTP(w, req)
	if w.Code != http.StatusCreated {
		t.Fatalf("create session failed: code=%d body=%s", w.Code, w.Body.String())
	}

	// Admit prompt (idempotent).
	req = httptest.NewRequest(http.MethodPost, "/sessions/ses_sse/prompt", bytes.NewBufferString(`{"text":"hello go host","idempotencyKey":"k1"}`))
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, req)
	if w.Code != http.StatusAccepted || !strings.Contains(w.Body.String(), `"duplicate":false`) {
		t.Fatalf("prompt failed: code=%d body=%s", w.Code, w.Body.String())
	}

	// Stream replays admitted event over SSE and closes on context cancel.
	ctx, cancel := context.WithTimeout(context.Background(), 50*time.Millisecond)
	defer cancel()
	req = httptest.NewRequest(http.MethodGet, "/sessions/ses_sse/stream?after=-1", nil).WithContext(ctx)
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, req)
	if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), "input/admitted") {
		t.Fatalf("SSE stream missing event: code=%d body=%s", w.Code, w.Body.String())
	}

	// Archive session hides it from default list.
	req = httptest.NewRequest(http.MethodPost, "/sessions/ses_sse/archive", bytes.NewBufferString(`{"archived":true}`))
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, req)
	if w.Code != http.StatusOK {
		t.Fatalf("archive failed: code=%d body=%s", w.Code, w.Body.String())
	}
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/sessions", nil))
	if w.Code != http.StatusOK || strings.Contains(w.Body.String(), "ses_sse") {
		t.Fatalf("archived session should be hidden: body=%s", w.Body.String())
	}
}
