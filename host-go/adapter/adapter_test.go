package adapter

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"ruyi.local/host/provider"
)

func TestOpenAICompatibleAdapterThinkingAndStream(t *testing.T) {
	var gotBody map[string]any
	var gotAuth string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		gotAuth = r.Header.Get("Authorization")
		gotBody = map[string]any{}
		_ = json.NewDecoder(r.Body).Decode(&gotBody)
		w.Header().Set("Content-Type", "text/event-stream")
		_, _ = w.Write([]byte("data: {\"choices\":[{\"delta\":{\"reasoning_content\":\"think\",\"content\":\"hi\"}}]}\n\n"))
		_, _ = w.Write([]byte("data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}],\"usage\":{\"prompt_tokens\":10,\"completion_tokens\":2,\"prompt_cache_hit_tokens\":8}}\n\n"))
		_, _ = w.Write([]byte("data: [DONE]\n\n"))
	}))
	defer srv.Close()

	ds := &Client{ProviderName: "DeepSeek", BaseURL: srv.URL, APIKey: "sk-ds", ThinkingFormat: provider.ThinkingDeepSeekObject}
	var text, reasoning strings.Builder
	var cacheRead int
	var done bool
	err := ds.Stream(context.Background(), "deepseek-flash", []Message{{Role: "user", Content: "hi"}}, "on", func(ch StreamChunk) {
		text.WriteString(ch.Text)
		reasoning.WriteString(ch.Reasoning)
		if ch.CacheRead > 0 {
			cacheRead = ch.CacheRead
		}
		if ch.Done {
			done = true
		}
	})
	if err != nil {
		t.Fatalf("Stream failed: %v", err)
	}
	if gotAuth != "Bearer sk-ds" || text.String() != "hi" || reasoning.String() != "think" || cacheRead != 8 || !done {
		t.Fatalf("unexpected stream outcome: auth=%q text=%q reasoning=%q cache=%d done=%v", gotAuth, text.String(), reasoning.String(), cacheRead, done)
	}
	thinkObj, ok := gotBody["thinking"].(map[string]any)
	if !ok || thinkObj["type"] != "enabled" {
		t.Fatalf("expected thinking object enabled, got %#v", gotBody["thinking"])
	}

	// Non-DeepSeek provider must omit thinking object.
	oa := &Client{ProviderName: "Ollama", BaseURL: srv.URL, AuthOptional: true, ThinkingFormat: provider.ThinkingNone}
	_ = oa.Stream(context.Background(), "qwen3-coder", []Message{{Role: "user", Content: "hi"}}, "on", func(StreamChunk) {})
	if _, present := gotBody["thinking"]; present {
		t.Fatalf("non-deepseek provider must omit thinking, got %#v", gotBody)
	}
	if gotAuth != "" {
		t.Fatalf("authOptional provider must omit empty Authorization header, got %q", gotAuth)
	}
}
