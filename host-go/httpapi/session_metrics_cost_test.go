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

type testMetricsResponse struct {
	LLMDurationMs     int64          `json:"llmDurationMs"`
	TPS               float64        `json:"tps"`
	Turns             int            `json:"turns"`
	EventCount        int            `json:"eventCount"`
	Compactions       int            `json:"compactions"`
	SessionCount      int            `json:"sessionCount"`
	SeriesStartsTotal int            `json:"seriesStartsTotal"`
	SeriesStarts      map[string]int `json:"seriesStartsByReason"`
	Tokens            struct {
		Input      int64 `json:"input"`
		Output     int64 `json:"output"`
		CacheRead  int64 `json:"cacheRead"`
		CacheWrite int64 `json:"cacheWrite"`
	} `json:"tokens"`
	Cost struct {
		TotalUSD float64 `json:"totalUsd"`
	} `json:"cost"`
	Cache struct {
		InputTokens         int64   `json:"inputTokens"`
		CacheReadTokens     int64   `json:"cacheReadTokens"`
		CacheWriteTokens    int64   `json:"cacheWriteTokens"`
		UncachedInputTokens int64   `json:"uncachedInputTokens"`
		HitRate             float64 `json:"hitRate"`
		CacheReported       bool    `json:"cacheReported"`
	} `json:"cache"`
}

func TestServerSessionMetricsUpdatesIncrementallyAndInvalidatesOnDelete(t *testing.T) {
	const sid = "ses_metrics_inc"
	srv, store := newTestMetricsServer(t, sid)
	appendTurn := func(input, output, cache int) {
		t.Helper()
		if _, err := store.Append(sid, []eventstore.EventInput{
			{Type: "turn/start", Data: map[string]any{"turn": 1}},
			{Type: "assistant/message", Data: map[string]any{
				"message": map[string]any{"id": "a", "role": "assistant", "content": []any{}},
				"usage":   map[string]any{"inputTokens": input, "outputTokens": output, "cacheReadTokens": cache},
			}},
		}); err != nil {
			t.Fatalf("append turn: %v", err)
		}
	}
	appendTurn(100, 20, 40)
	first := fetchTestMetrics(t, srv, sid)
	if first.Turns != 1 || first.Tokens.Input != 100 || first.Tokens.Output != 20 || first.Tokens.CacheRead != 40 || first.EventCount != 2 {
		t.Fatalf("first metrics = %+v", first)
	}

	appendTurn(200, 30, 100)
	second := fetchTestMetrics(t, srv, sid)
	if second.Turns != 2 || second.Tokens.Input != 300 || second.Tokens.Output != 50 || second.Tokens.CacheRead != 140 || second.EventCount != 4 {
		t.Fatalf("incremental metrics = %+v", second)
	}

	w := httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodDelete, "/sessions/"+sid, nil))
	if w.Code != http.StatusOK {
		t.Fatalf("delete session failed: %d %s", w.Code, w.Body.String())
	}
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions", strings.NewReader(`{"sessionId":"`+sid+`"}`)))
	if w.Code != http.StatusCreated {
		t.Fatalf("recreate session failed: %d %s", w.Code, w.Body.String())
	}
	fresh := fetchTestMetrics(t, srv, sid)
	if fresh.Turns != 0 || fresh.Tokens.Input != 0 || fresh.EventCount != 0 {
		t.Fatalf("metrics cache survived session delete: %+v", fresh)
	}
}

func TestServerSessionMetricsCountsSeriesStartsByChangeReason(t *testing.T) {
	srv, store := newTestMetricsServer(t, "ses_series")
	_, err := store.Append("ses_series", []eventstore.EventInput{
		{Type: "request/header", Data: map[string]any{"startsSeries": true, "reason": "initial", "changeReason": "initial"}},
		{Type: "request/header", Data: map[string]any{"startsSeries": true, "reason": "change", "changeReason": "route"}},
		{Type: "request/header", Data: map[string]any{"startsSeries": true, "reason": "change", "changeReason": "route"}},
		{Type: "request/header", Data: map[string]any{"startsSeries": true, "reason": "series", "changeReason": "compaction"}},
		{Type: "request/header", Data: map[string]any{"startsSeries": true, "reason": "change"}},
	})
	if err != nil {
		t.Fatalf("append headers: %v", err)
	}
	body := fetchTestMetrics(t, srv, "ses_series")
	if body.SeriesStarts["initial"] != 1 || body.SeriesStarts["route"] != 2 ||
		body.SeriesStarts["compaction"] != 1 || body.SeriesStarts["change"] != 1 {
		t.Fatalf("unexpected seriesStartsByReason: %+v", body.SeriesStarts)
	}
	if body.SeriesStartsTotal != 5 {
		t.Fatalf("seriesStartsTotal = %d, want 5", body.SeriesStartsTotal)
	}
}

func TestServerSessionMetricsDistinguishesUnreportedCacheFromZero(t *testing.T) {
	srv, store := newTestMetricsServer(t, "ses_cache")
	_, err := store.Append("ses_cache", []eventstore.EventInput{
		{Type: "assistant/message", Data: map[string]any{
			"usage": map[string]any{"inputTokens": 1000, "outputTokens": 10},
		}},
	})
	if err != nil {
		t.Fatalf("append unreported usage: %v", err)
	}
	body := fetchTestMetrics(t, srv, "ses_cache")
	if body.Cache.CacheReported {
		t.Fatalf("cacheReported = true when no usage event carried cacheReadTokens")
	}
	_, err = store.Append("ses_cache", []eventstore.EventInput{
		{Type: "assistant/message", Data: map[string]any{
			"usage": map[string]any{"inputTokens": 1000, "outputTokens": 10, "cacheReadTokens": 0},
		}},
	})
	if err != nil {
		t.Fatalf("append explicit zero cache: %v", err)
	}
	body = fetchTestMetrics(t, srv, "ses_cache")
	if !body.Cache.CacheReported || body.Cache.HitRate != 0 {
		t.Fatalf("explicit zero cache should be reported as 0%%, got %+v", body.Cache)
	}
}

func TestServerSessionMetricsAttributesCacheWritesUncachedAndCompactions(t *testing.T) {
	srv, store := newTestMetricsServer(t, "ses_cache_attr")
	_, err := store.Append("ses_cache_attr", []eventstore.EventInput{
		{Type: "assistant/message", Data: map[string]any{
			"usage": map[string]any{
				"inputTokens": 1000, "outputTokens": 100,
				"cacheReadTokens": 400, "cacheWriteTokens": 150,
			},
		}},
		{Type: "compaction/summary", Data: map[string]any{
			"summary": "s1",
			"usage":   map[string]any{"inputTokens": 500, "outputTokens": 20, "cacheWriteTokens": 50},
		}},
		{Type: "request/header", Data: map[string]any{"startsSeries": true, "changeReason": "compaction"}},
		{Type: "request/header", Data: map[string]any{"startsSeries": true, "changeReason": "compaction"}},
		{Type: "request/header", Data: map[string]any{"startsSeries": false, "changeReason": "ignored"}},
	})
	if err != nil {
		t.Fatalf("append events: %v", err)
	}
	body := fetchTestMetrics(t, srv, "ses_cache_attr")
	if body.Compactions != 1 {
		t.Fatalf("compactions = %d, want 1", body.Compactions)
	}
	if body.SeriesStartsTotal != 2 || body.SeriesStarts["compaction"] != 2 {
		t.Fatalf("series starts = total %d reasons %+v", body.SeriesStartsTotal, body.SeriesStarts)
	}
	if body.Tokens.Input != 1500 || body.Tokens.CacheRead != 400 || body.Tokens.CacheWrite != 200 {
		t.Fatalf("unexpected tokens: %+v", body.Tokens)
	}
	if !body.Cache.CacheReported || body.Cache.CacheWriteTokens != 200 ||
		body.Cache.UncachedInputTokens != 900 {
		t.Fatalf("unexpected cache attribution: %+v", body.Cache)
	}
	wantHit := 400.0 / 1500.0
	if body.Cache.HitRate < wantHit-1e-9 || body.Cache.HitRate > wantHit+1e-9 {
		t.Fatalf("hitRate = %.9f, want %.9f", body.Cache.HitRate, wantHit)
	}
}

func TestServerSessionMetricsTreatsCacheWriteAsCacheReported(t *testing.T) {
	srv, store := newTestMetricsServer(t, "ses_cache_write_only")
	_, err := store.Append("ses_cache_write_only", []eventstore.EventInput{
		{Type: "assistant/message", Data: map[string]any{
			"usage": map[string]any{"inputTokens": 800, "outputTokens": 10, "cacheWriteTokens": 300},
		}},
	})
	if err != nil {
		t.Fatalf("append usage: %v", err)
	}
	body := fetchTestMetrics(t, srv, "ses_cache_write_only")
	if !body.Cache.CacheReported || body.Cache.CacheWriteTokens != 300 || body.Cache.UncachedInputTokens != 500 {
		t.Fatalf("cache write should count as reported cache data: %+v", body.Cache)
	}
}

func TestServerGlobalMetricsAggregatesAcrossSessions(t *testing.T) {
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
	for _, id := range []string{"ses_g1", "ses_g2"} {
		w := httptest.NewRecorder()
		srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions", strings.NewReader(`{"sessionId":"`+id+`"}`)))
		if w.Code != http.StatusCreated {
			t.Fatalf("seed %s failed: %d %s", id, w.Code, w.Body.String())
		}
	}
	_, err = store.Append("ses_g1", []eventstore.EventInput{
		{Type: "turn/start", Data: map[string]any{"turn": 1}},
		{Type: "request/header", Data: map[string]any{"startsSeries": true, "changeReason": "initial"}},
		{Type: "assistant/message", Data: map[string]any{
			"usage": map[string]any{"inputTokens": 1000, "outputTokens": 100, "cacheReadTokens": 400, "cacheWriteTokens": 100, "durationMs": 1000},
		}},
	})
	if err != nil {
		t.Fatalf("append ses_g1: %v", err)
	}
	_, err = store.Append("ses_g2", []eventstore.EventInput{
		{Type: "turn/start", Data: map[string]any{"turn": 1}},
		{Type: "request/header", Data: map[string]any{"startsSeries": true, "changeReason": "compaction"}},
		{Type: "compaction/summary", Data: map[string]any{
			"summary": "s",
			"usage":   map[string]any{"inputTokens": 500, "outputTokens": 50, "cacheReadTokens": 300, "durationMs": 500},
		}},
	})
	if err != nil {
		t.Fatalf("append ses_g2: %v", err)
	}
	w := httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/metrics", nil))
	if w.Code != http.StatusOK {
		t.Fatalf("global metrics failed: %d %s", w.Code, w.Body.String())
	}
	var body testMetricsResponse
	if err := json.Unmarshal(w.Body.Bytes(), &body); err != nil {
		t.Fatalf("decode global metrics: %v", err)
	}
	if body.SessionCount != 2 || body.Compactions != 1 || body.SeriesStartsTotal != 2 {
		t.Fatalf("unexpected global counters: %+v", body)
	}
	if body.Tokens.Input != 1500 || body.Tokens.Output != 150 || body.Tokens.CacheRead != 700 || body.Tokens.CacheWrite != 100 {
		t.Fatalf("unexpected global tokens: %+v", body.Tokens)
	}
	if body.Cache.UncachedInputTokens != 700 || !body.Cache.CacheReported {
		t.Fatalf("unexpected global cache: %+v", body.Cache)
	}
	wantHit := 700.0 / 1500.0
	if body.Cache.HitRate < wantHit-1e-9 || body.Cache.HitRate > wantHit+1e-9 {
		t.Fatalf("global hitRate = %.9f, want %.9f", body.Cache.HitRate, wantHit)
	}
	if body.LLMDurationMs != 1500 || body.SeriesStarts["initial"] != 1 || body.SeriesStarts["compaction"] != 1 {
		t.Fatalf("unexpected global throughput/series: %+v", body)
	}
}

func newTestMetricsServer(t *testing.T, sessionID string) (*Server, *eventstore.Store) {
	t.Helper()
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore.Open failed: %v", err)
	}
	t.Cleanup(func() { _ = store.Close() })
	reg := provider.NewRegistry(provider.RegistryOptions{
		Env:          map[string]string{"DEEPSEEK_API_KEY": "k"},
		AuthFilePath: "/nonexistent/auth.json",
		DefaultModel: "deepseek/deepseek-flash",
	})
	srv := New(Options{Store: store, Providers: reg, DefaultRoots: []string{"/tmp"}})
	w := httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions", strings.NewReader(`{"sessionId":"`+sessionID+`"}`)))
	if w.Code != http.StatusCreated {
		t.Fatalf("seed session failed: %d %s", w.Code, w.Body.String())
	}
	return srv, store
}

func fetchTestMetrics(t *testing.T, srv *Server, sessionID string) testMetricsResponse {
	t.Helper()
	w := httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/sessions/"+sessionID+"/metrics", nil))
	if w.Code != http.StatusOK {
		t.Fatalf("metrics failed: %d %s", w.Code, w.Body.String())
	}
	var body testMetricsResponse
	if err := json.Unmarshal(w.Body.Bytes(), &body); err != nil {
		t.Fatalf("decode metrics: %v", err)
	}
	return body
}

func TestServerSessionMetricsAggregatesCompactionSummary(t *testing.T) {
	srv, store := newTestMetricsServer(t, "ses_cmp")
	_, err := store.Append("ses_cmp", []eventstore.EventInput{
		// Top-level durationMs + usage without durationMs -> adds 1200ms.
		{Type: "compaction/summary", Data: map[string]any{
			"summary":    "s1",
			"durationMs": 1200,
			"usedModel":  "deepseek/deepseek-v4-pro",
			"usage":      map[string]any{"inputTokens": 1000, "outputTokens": 200, "cacheReadTokens": 100},
		}},
		// Both top-level durationMs and usage.durationMs -> must not double count (adds 800ms, not 1600ms).
		{Type: "compaction/summary", Data: map[string]any{
			"summary":    "s2",
			"durationMs": 800,
			"usedModel":  "deepseek/deepseek-flash",
			"usage":      map[string]any{"inputTokens": 500, "outputTokens": 100, "cacheReadTokens": 0, "durationMs": 800},
		}},
		// Failure/fallback event with only durationMs -> still adds 300ms.
		{Type: "compaction/summary", Data: map[string]any{
			"summary":    "s3",
			"durationMs": 300,
		}},
	})
	if err != nil {
		t.Fatalf("append compaction events: %v", err)
	}
	body := fetchTestMetrics(t, srv, "ses_cmp")
	if body.LLMDurationMs != 2300 {
		t.Fatalf("expected llmDurationMs=2300, got %d", body.LLMDurationMs)
	}
	if body.Tokens.Input != 1500 || body.Tokens.Output != 300 || body.Tokens.CacheRead != 100 {
		t.Fatalf("unexpected compaction tokens: %+v", body.Tokens)
	}
	wantTPS := 300.0 / 2.3
	if body.TPS < wantTPS-1e-6 || body.TPS > wantTPS+1e-6 {
		t.Fatalf("expected tps=%.6f, got %.6f", wantTPS, body.TPS)
	}
	wantCost := ((900*0.55 + 100*0.14 + 200*2.19) + (500*0.27 + 100*1.1)) / 1_000_000
	if body.Cost.TotalUSD < wantCost-1e-9 || body.Cost.TotalUSD > wantCost+1e-9 {
		t.Fatalf("expected compaction cost %.10f, got %.10f", wantCost, body.Cost.TotalUSD)
	}
}

func TestServerSessionMetricsAggregatesSubagentCompleted(t *testing.T) {
	srv, store := newTestMetricsServer(t, "ses_sub_m")
	_, err := store.Append("ses_sub_m", []eventstore.EventInput{
		{Type: "subagent/completed", Data: map[string]any{
			"taskId":     "t1",
			"ok":         true,
			"durationMs": 1500,
			"usedModel":  "deepseek/deepseek-v4-pro",
			"usage":      map[string]any{"inputTokens": 2000, "outputTokens": 400, "cacheReadTokens": 500},
		}},
	})
	if err != nil {
		t.Fatalf("append subagent/completed: %v", err)
	}
	body := fetchTestMetrics(t, srv, "ses_sub_m")
	if body.LLMDurationMs != 1500 || body.Tokens.Input != 2000 || body.Tokens.Output != 400 || body.Tokens.CacheRead != 500 {
		t.Fatalf("unexpected subagent metrics: %+v", body)
	}
	wantCost := (1500*0.55 + 500*0.14 + 400*2.19) / 1_000_000
	if body.Cost.TotalUSD < wantCost-1e-9 || body.Cost.TotalUSD > wantCost+1e-9 {
		t.Fatalf("expected subagent cost %.10f, got %.10f", wantCost, body.Cost.TotalUSD)
	}
}
