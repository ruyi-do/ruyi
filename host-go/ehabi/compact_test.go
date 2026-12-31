package ehabi

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"unicode/utf8"

	"ruyi.local/host/provider"
)

func TestBuildMechanicalSummaryPreservesUTF8AndCapsLength(t *testing.T) {
	cjk := strings.Repeat("你好世界", 100) // 400 runes, 1200 bytes
	got := buildMechanicalSummary([]string{"   ", "line1\nline2", cjk})
	if !utf8.ValidString(got) {
		t.Fatalf("summary must remain valid UTF-8, got %q", got)
	}
	if !strings.Contains(got, "- line1 line2") {
		t.Fatalf("expected newline collapsed, got %q", got)
	}
	if !strings.Contains(got, "...") {
		t.Fatalf("expected long CJK line truncated with ellipsis, got %q", got)
	}

	many := make([]string, 30)
	for i := range many {
		many[i] = strings.Repeat("x", 250)
	}
	capped := buildMechanicalSummary(many)
	if len(capped) > 4500 {
		t.Fatalf("expected summary bounded near 4000 bytes, got %d", len(capped))
	}
}

func TestTruncateRunesAndUTF8Bytes(t *testing.T) {
	if got := truncateRunes("你好世界", 2); got != "你好..." {
		t.Fatalf("unexpected truncateRunes: %q", got)
	}
	if got := truncateRunes("abc", 5); got != "abc" {
		t.Fatalf("expected unmodified string, got %q", got)
	}
	if got := truncateRunes("abc", 0); got != "" {
		t.Fatalf("expected empty for maxRunes=0, got %q", got)
	}
	cjk := "你好世界"
	cut := truncateUTF8Bytes(cjk, 5)
	if !utf8.ValidString(cut) || cut != "你" {
		t.Fatalf("expected clean UTF-8 boundary cut, got %q", cut)
	}
}

func TestHandleCompactSummarizePreservesLongInputAndStructuredPrompt(t *testing.T) {
	var captured struct {
		Messages []struct {
			Role    string `json:"role"`
			Content string `json:"content"`
		} `json:"messages"`
	}
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if err := json.NewDecoder(r.Body).Decode(&captured); err != nil {
			t.Errorf("decode request: %v", err)
			return
		}
		w.Header().Set("Content-Type", "text/event-stream")
		fmt.Fprint(w, "data: {\"choices\":[{\"delta\":{\"content\":\"model summary\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n")
	}))
	defer ts.Close()

	cfgPath := filepath.Join(t.TempDir(), "ruyi.json")
	cfgJSON, _ := json.Marshal(map[string]any{
		"providers": map[string]any{
			"local": map[string]any{
				"name":         "Local Mock",
				"baseUrl":      ts.URL,
				"authOptional": true,
				"models":       map[string]any{"mock-1": map[string]any{"name": "Mock 1"}},
			},
		},
	})
	if err := os.WriteFile(cfgPath, cfgJSON, 0o600); err != nil {
		t.Fatal(err)
	}
	reg := provider.NewRegistry(provider.RegistryOptions{
		AuthFilePath: "/nonexistent/auth.json",
		ConfigPaths:  []string{cfgPath},
	})
	srv := NewServer(Options{Providers: reg, WorkspaceRoots: []string{t.TempDir()}})
	ctx := context.Background()
	initResp := srv.Handle(ctx, []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_compact"}}`))
	if initResp == nil || initResp.Error != nil {
		t.Fatalf("initialize failed: %+v", initResp)
	}

	tailMarker := "LATE_CONTEXT_MARKER retained decision tail"
	long := "BEGIN_CONTEXT\n" + strings.Repeat("earlier context line host-go/ehabi/compact.go\n", 1600) + "\n" + tailMarker
	if len(long) <= 64*1024 || len(long) >= 128*1024 {
		t.Fatalf("fixture must fit between legacy 64KiB and raised 128KiB prompt caps: got %d bytes", len(long))
	}

	reqJSON, _ := json.Marshal(map[string]any{
		"jsonrpc": "2.0",
		"id":      2,
		"method":  "compact.summarize",
		"params":  map[string]any{"texts": []string{long}, "model": "local/mock-1"},
	})
	resp := srv.Handle(ctx, reqJSON)
	if resp == nil || resp.Error != nil {
		t.Fatalf("compact.summarize failed: %+v err=%+v", resp, resp.Error)
	}
	res := resp.Result.(map[string]any)
	if res["strategy"] != "model" {
		t.Fatalf("expected model strategy, got %+v", res)
	}
	if res["summary"] != "model summary" {
		t.Fatalf("unexpected summary: %+v", res)
	}
	if len(captured.Messages) != 1 || captured.Messages[0].Role != "user" {
		t.Fatalf("expected single user prompt message, got %+v", captured.Messages)
	}
	prompt := captured.Messages[0].Content
	if !strings.Contains(prompt, tailMarker) {
		t.Fatalf("compaction prompt dropped context beyond the legacy 64KiB cap")
	}
	for _, want := range []string{
		"structured summary",
		"Original user goal",
		"Files changed and intent",
		"Decisions and constraints",
		"Commands and tests run",
		"Unresolved errors",
		"Open tasks and next steps",
		"Key file paths and identifiers",
	} {
		if !strings.Contains(prompt, want) {
			t.Fatalf("compaction prompt missing required preservation item %q", want)
		}
	}
}

func newCompactTestServer(t *testing.T, baseURL string) *Server {
	t.Helper()
	var reg *provider.Registry
	if baseURL != "" {
		cfgPath := filepath.Join(t.TempDir(), "ruyi.json")
		cfgJSON, _ := json.Marshal(map[string]any{
			"providers": map[string]any{
				"local": map[string]any{
					"name":         "Local Mock",
					"baseUrl":      baseURL,
					"authOptional": true,
					"models":       map[string]any{"mock-1": map[string]any{"name": "Mock 1"}},
				},
			},
		})
		if err := os.WriteFile(cfgPath, cfgJSON, 0o600); err != nil {
			t.Fatal(err)
		}
		reg = provider.NewRegistry(provider.RegistryOptions{
			AuthFilePath: "/nonexistent/auth.json",
			ConfigPaths:  []string{cfgPath},
		})
	}
	srv := NewServer(Options{Providers: reg, WorkspaceRoots: []string{t.TempDir()}})
	initResp := srv.Handle(context.Background(), []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_compact_tel"}}`))
	if initResp == nil || initResp.Error != nil {
		t.Fatalf("initialize failed: %+v", initResp)
	}
	return srv
}

func TestHandleCompactSummarizeReportsTelemetry(t *testing.T) {
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/event-stream")
		fmt.Fprint(w, "data: {\"choices\":[{\"delta\":{\"content\":\"model summary\"},\"finish_reason\":\"stop\"}],\"usage\":{\"prompt_tokens\":120,\"completion_tokens\":30,\"prompt_tokens_details\":{\"cached_tokens\":40}}}\n\ndata: [DONE]\n\n")
	}))
	defer ts.Close()

	srv := newCompactTestServer(t, ts.URL)
	reqJSON, _ := json.Marshal(map[string]any{
		"jsonrpc": "2.0",
		"id":      2,
		"method":  "compact.summarize",
		"params":  map[string]any{"texts": []string{"context line"}, "model": "local/mock-1"},
	})
	resp := srv.Handle(context.Background(), reqJSON)
	if resp == nil || resp.Error != nil {
		t.Fatalf("compact.summarize failed: %+v", resp)
	}
	res := resp.Result.(map[string]any)
	if res["strategy"] != "model" || res["summary"] != "model summary" {
		t.Fatalf("unexpected result: %+v", res)
	}
	dur, ok := res["durationMs"].(int64)
	if !ok || dur < 0 {
		t.Fatalf("expected non-negative int64 durationMs, got %#v", res["durationMs"])
	}
	if res["usedModel"] != "local/mock-1" {
		t.Fatalf("expected usedModel=local/mock-1, got %#v", res["usedModel"])
	}
	usage, ok := res["usage"].(map[string]any)
	if !ok {
		t.Fatalf("expected usage map, got %#v", res["usage"])
	}
	if _, dup := usage["durationMs"]; dup {
		t.Fatalf("usage must not duplicate top-level durationMs: %+v", usage)
	}
	if usage["inputTokens"] != 120 || usage["cacheReadTokens"] != 40 || usage["cacheWriteTokens"] != 0 || usage["outputTokens"] != 30 {
		t.Fatalf("unexpected usage: %+v", usage)
	}
}

func TestHandleCompactSummarizeMechanicalAndFallbackTelemetry(t *testing.T) {
	t.Run("no provider", func(t *testing.T) {
		srv := newCompactTestServer(t, "")
		resp := srv.Handle(context.Background(), []byte(`{"jsonrpc":"2.0","id":2,"method":"compact.summarize","params":{"texts":["alpha"]}}`))
		res := resp.Result.(map[string]any)
		if res["strategy"] != "mechanical" {
			t.Fatalf("expected mechanical strategy, got %+v", res)
		}
		if dur, ok := res["durationMs"].(int64); !ok || dur != 0 {
			t.Fatalf("expected durationMs=0 without provider, got %#v", res["durationMs"])
		}
		if _, has := res["usage"]; has {
			t.Fatalf("unexpected usage without provider: %+v", res)
		}
		if _, has := res["usedModel"]; has {
			t.Fatalf("unexpected usedModel without provider: %+v", res)
		}
	})

	t.Run("provider http error omits usage and usedModel", func(t *testing.T) {
		ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			http.Error(w, "boom", http.StatusInternalServerError)
		}))
		defer ts.Close()
		srv := newCompactTestServer(t, ts.URL)
		resp := srv.Handle(context.Background(), []byte(`{"jsonrpc":"2.0","id":2,"method":"compact.summarize","params":{"texts":["alpha"],"model":"local/mock-1"}}`))
		res := resp.Result.(map[string]any)
		if res["strategy"] != "mechanical" {
			t.Fatalf("expected mechanical fallback, got %+v", res)
		}
		if dur, ok := res["durationMs"].(int64); !ok || dur < 0 {
			t.Fatalf("expected non-negative durationMs on fallback, got %#v", res["durationMs"])
		}
		if _, has := res["usage"]; has {
			t.Fatalf("unexpected usage on HTTP 500: %+v", res)
		}
		if _, has := res["usedModel"]; has {
			t.Fatalf("unexpected usedModel on HTTP 500 with zero usage: %+v", res)
		}
	})

	t.Run("non-stop finish with usage preserves billing telemetry", func(t *testing.T) {
		ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			w.Header().Set("Content-Type", "text/event-stream")
			fmt.Fprint(w, "data: {\"choices\":[{\"delta\":{\"content\":\"partial\"},\"finish_reason\":\"length\"}],\"usage\":{\"prompt_tokens\":80,\"completion_tokens\":12}}\n\ndata: [DONE]\n\n")
		}))
		defer ts.Close()
		srv := newCompactTestServer(t, ts.URL)
		resp := srv.Handle(context.Background(), []byte(`{"jsonrpc":"2.0","id":2,"method":"compact.summarize","params":{"texts":["alpha"],"model":"local/mock-1"}}`))
		res := resp.Result.(map[string]any)
		if res["strategy"] != "mechanical" {
			t.Fatalf("expected mechanical fallback on length finish, got %+v", res)
		}
		if dur, ok := res["durationMs"].(int64); !ok || dur < 0 {
			t.Fatalf("expected non-negative durationMs, got %#v", res["durationMs"])
		}
		if res["usedModel"] != "local/mock-1" {
			t.Fatalf("expected usedModel preserved for billed usage, got %#v", res["usedModel"])
		}
		usage, ok := res["usage"].(map[string]any)
		if !ok || usage["inputTokens"] != 80 || usage["outputTokens"] != 12 {
			t.Fatalf("expected preserved usage, got %#v", res["usage"])
		}
	})
}

func TestHandleCompactSummarizeReplayLegacyFixture(t *testing.T) {
	rawParams := json.RawMessage(`{"texts":["legacy"]}`)
	key := effectFixtureKey("compact.summarize", rawParams)
	store := NewFixtureStore()
	legacy := map[string]any{"summary": "old summary", "strategy": "mechanical"}
	store.RecordEffect(key, legacy)

	rep := NewServer(Options{Mode: ModeReplay, Fixtures: store, WorkspaceRoots: []string{t.TempDir()}})
	rep.Handle(context.Background(), []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_compact_rep"}}`))
	resp := rep.Handle(context.Background(), []byte(`{"jsonrpc":"2.0","id":2,"method":"compact.summarize","params":{"texts":["legacy"]}}`))
	if resp == nil || resp.Error != nil {
		t.Fatalf("replay failed: %+v", resp)
	}
	res := resp.Result.(map[string]any)
	if res["summary"] != "old summary" || res["strategy"] != "mechanical" {
		t.Fatalf("unexpected legacy replay result: %+v", res)
	}
	if _, has := res["durationMs"]; has {
		t.Fatalf("legacy replay must remain unmodified: %+v", res)
	}
}

func TestHandleCompactSummarizeRoutingFallbackAndCircuitBreaker(t *testing.T) {
	var primaryHits, backupHits int
	primary := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		primaryHits++
		http.Error(w, "upstream down", http.StatusServiceUnavailable)
	}))
	defer primary.Close()

	backup := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		backupHits++
		w.Header().Set("Content-Type", "text/event-stream")
		fmt.Fprint(w, "data: {\"choices\":[{\"delta\":{\"content\":\"backup summary\"},\"finish_reason\":\"stop\"}],\"usage\":{\"prompt_tokens\":60,\"completion_tokens\":15}}\n\ndata: [DONE]\n\n")
	}))
	defer backup.Close()

	cfgPath := filepath.Join(t.TempDir(), "ruyi.json")
	cfgJSON, _ := json.Marshal(map[string]any{
		"providers": map[string]any{
			"p1": map[string]any{
				"name":         "Primary",
				"baseUrl":      primary.URL,
				"authOptional": true,
				"models":       map[string]any{"m1": map[string]any{"name": "M1"}},
			},
			"p2": map[string]any{
				"name":         "Backup",
				"baseUrl":      backup.URL,
				"authOptional": true,
				"models":       map[string]any{"m2": map[string]any{"name": "M2"}},
			},
		},
		"routing": map[string]any{
			"fallbacks":          map[string][]string{"p1/m1": {"p2/m2"}},
			"maxRetries":         0,
			"circuitThreshold":   1,
			"circuitCooldownSec": 60,
		},
	})
	if err := os.WriteFile(cfgPath, cfgJSON, 0o600); err != nil {
		t.Fatal(err)
	}
	reg := provider.NewRegistry(provider.RegistryOptions{
		AuthFilePath: "/nonexistent/auth.json",
		ConfigPaths:  []string{cfgPath},
	})
	srv := NewServer(Options{Providers: reg, WorkspaceRoots: []string{t.TempDir()}})
	srv.Handle(context.Background(), []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_compact_fb"}}`))

	req := []byte(`{"jsonrpc":"2.0","id":2,"method":"compact.summarize","params":{"texts":["alpha"],"model":"p1/m1"}}`)
	resp := srv.Handle(context.Background(), req)
	res := resp.Result.(map[string]any)
	if res["strategy"] != "model" || res["summary"] != "backup summary" {
		t.Fatalf("expected backup model summary, got %+v", res)
	}
	if res["usedModel"] != "p2/m2" || res["fallbackFrom"] != "p1/m1" {
		t.Fatalf("expected usedModel=p2/m2 fallbackFrom=p1/m1, got %+v", res)
	}
	if primaryHits != 1 || backupHits != 1 {
		t.Fatalf("expected primary=1 backup=1, got primary=%d backup=%d", primaryHits, backupHits)
	}

	// Second call skips primary because its circuit breaker is open.
	resp2 := srv.Handle(context.Background(), req)
	res2 := resp2.Result.(map[string]any)
	if res2["strategy"] != "model" || res2["usedModel"] != "p2/m2" {
		t.Fatalf("expected circuit-broken call to route to backup, got %+v", res2)
	}
	if primaryHits != 1 || backupHits != 2 {
		t.Fatalf("expected primary still 1 and backup 2, got primary=%d backup=%d", primaryHits, backupHits)
	}
}
