package httpapi

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"ruyi.local/host/eventstore"
	"ruyi.local/host/provider"
)

func TestServerSessionMetricsPricesPerRecordModel(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore.Open failed: %v", err)
	}
	defer store.Close()
	reg := provider.NewRegistry(provider.RegistryOptions{
		Env:          map[string]string{"DEEPSEEK_API_KEY": "k"},
		AuthFilePath: "/nonexistent/auth.json",
		DefaultModel: "deepseek/deepseek-flash",
	})
	srv := New(Options{Store: store, Providers: reg, DefaultRoots: []string{"/tmp"}})
	w := httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions", strings.NewReader(`{"sessionId":"ses_cost"}`)))
	if w.Code != http.StatusCreated {
		t.Fatalf("seed session failed: %d %s", w.Code, w.Body.String())
	}
	_, err = store.Append("ses_cost", []eventstore.EventInput{
		{Type: "assistant/message", Data: map[string]any{
			"message": map[string]any{"id": "m_flash", "role": "assistant", "provider": "deepseek", "model": "deepseek/deepseek-flash"},
			"usage":   map[string]any{"inputTokens": 1000, "outputTokens": 200, "cacheReadTokens": 400},
		}},
		{Type: "assistant/message", Data: map[string]any{
			"message": map[string]any{"id": "m_pro", "role": "assistant", "provider": "deepseek", "model": "deepseek/deepseek-v4-pro"},
			"usage":   map[string]any{"inputTokens": 2000, "outputTokens": 300, "cacheReadTokens": 500},
		}},
		{Type: "assistant/message", Data: map[string]any{
			"message": map[string]any{"id": "m_pro_short", "role": "assistant", "model": "deepseek-v4-pro"},
			"usage":   map[string]any{"inputTokens": 100, "outputTokens": 10},
		}},
		{Type: "assistant/message", Data: map[string]any{
			"message": map[string]any{"id": "m_default", "role": "assistant"},
			"usage":   map[string]any{"inputTokens": 1000, "outputTokens": 100, "cacheReadTokens": 200},
		}},
		{Type: "effect/outcome", Data: map[string]any{"effectId": "e1", "status": "ok", "usage": map[string]any{
			"inputTokens": 500, "outputTokens": 50, "cacheReadTokens": 100,
		}}},
	})
	if err != nil {
		t.Fatalf("append cost events: %v", err)
	}
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/sessions/ses_cost/metrics", nil))
	if w.Code != http.StatusOK {
		t.Fatalf("metrics failed: %d %s", w.Code, w.Body.String())
	}
	var body struct {
		Cost struct {
			TotalUSD float64 `json:"totalUsd"`
		} `json:"cost"`
	}
	if err := json.Unmarshal(w.Body.Bytes(), &body); err != nil {
		t.Fatalf("decode metrics: %v", err)
	}
	price := func(input, output, cache, inputRate, outputRate, cacheRate float64) float64 {
		uncached := input - cache
		if uncached < 0 {
			uncached = 0
		}
		return (uncached*inputRate + cache*cacheRate + output*outputRate) / 1_000_000
	}
	// deepseek-flash: input 0.27, output 1.1, cacheRead 0.07 per million.
	// deepseek-v4-pro: input 0.55, output 2.19, cacheRead 0.14 per million.
	want := price(1000, 200, 400, 0.27, 1.1, 0.07) +
		price(2000, 300, 500, 0.55, 2.19, 0.14) +
		price(100, 10, 0, 0.55, 2.19, 0.14) +
		price(1000, 100, 200, 0.27, 1.1, 0.07) +
		price(500, 50, 100, 0.27, 1.1, 0.07)
	if body.Cost.TotalUSD < want-1e-9 || body.Cost.TotalUSD > want+1e-9 {
		t.Fatalf("expected per-model cost %.10f, got %.10f", want, body.Cost.TotalUSD)
	}
}
