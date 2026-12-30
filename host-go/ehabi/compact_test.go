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
