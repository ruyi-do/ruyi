package httpapi

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"ruyi.local/host/blob"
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
