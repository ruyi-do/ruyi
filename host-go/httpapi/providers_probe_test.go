package httpapi

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
	"unicode/utf8"

	"ruyi.local/host/provider"
)

func TestProviderProbeGeminiModelsCount(t *testing.T) {
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/v1beta/models" {
			http.NotFound(w, r)
			return
		}
		if r.URL.Query().Get("key") != "gem-secret+key/1" {
			t.Errorf("unexpected gemini key query: %q", r.URL.Query().Get("key"))
		}
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(`{"models":[{"name":"models/gemini-a"},{"name":"models/gemini-b"}]}`))
	}))
	defer ts.Close()

	reg := provider.NewRegistry(provider.RegistryOptions{Env: map[string]string{}})
	srv := New(Options{Providers: reg, Store: openTestStore(t)})

	body, _ := json.Marshal(map[string]string{
		"provider": "gemini",
		"protocol": "gemini",
		"baseUrl":  ts.URL,
		"apiKey":   "gem-secret+key/1",
	})
	w := httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/providers/test", bytes.NewReader(body)))
	var resp struct {
		OK         bool   `json:"ok"`
		ModelCount int    `json:"modelCount"`
		Message    string `json:"message"`
	}
	if err := json.Unmarshal(w.Body.Bytes(), &resp); err != nil {
		t.Fatalf("decode response: %v (%s)", err, w.Body.String())
	}
	if !resp.OK || resp.ModelCount != 2 {
		t.Fatalf("expected ok=true modelCount=2, got %+v", resp)
	}
}

func TestProviderProbeRedactsEncodedKeyAndPreservesUTF8(t *testing.T) {
	const rawKey = "gem-secret+key/1"
	escapedKey := url.QueryEscape(rawKey)
	// Multi-byte UTF-8 body exceeding 200 bytes.
	utf8Err := strings.Repeat("错误", 40) + " " + escapedKey + " " + rawKey

	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusUnauthorized)
		_, _ = w.Write([]byte(utf8Err))
	}))
	defer ts.Close()

	reg := provider.NewRegistry(provider.RegistryOptions{Env: map[string]string{}})
	srv := New(Options{Providers: reg, Store: openTestStore(t)})

	body, _ := json.Marshal(map[string]string{
		"provider": "gemini",
		"protocol": "gemini",
		"baseUrl":  ts.URL,
		"apiKey":   rawKey,
	})
	w := httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/providers/test", bytes.NewReader(body)))
	var resp struct {
		OK      bool   `json:"ok"`
		Message string `json:"message"`
	}
	if err := json.Unmarshal(w.Body.Bytes(), &resp); err != nil {
		t.Fatalf("decode response: %v (%s)", err, w.Body.String())
	}
	if resp.OK {
		t.Fatalf("expected ok=false on 401")
	}
	if strings.Contains(resp.Message, rawKey) || strings.Contains(resp.Message, escapedKey) {
		t.Fatalf("api key leaked in probe error: %q", resp.Message)
	}
	if !utf8.ValidString(resp.Message) {
		t.Fatalf("probe error message truncated mid-rune: %q", resp.Message)
	}
}

func TestRedactProbeKeyCoversEscapedAndRaw(t *testing.T) {
	const rawKey = "AIza+foo/bar=baz"
	escaped := url.QueryEscape(rawKey)
	got := redactProbeKey("Get \"https://x?key="+escaped+"\" failed ("+rawKey+")", rawKey)
	if strings.Contains(got, rawKey) || strings.Contains(got, escaped) {
		t.Fatalf("expected both raw and escaped keys redacted, got %q", got)
	}
}
