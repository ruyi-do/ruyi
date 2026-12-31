package httpapi

import (
	"encoding/json"
	"net/http"
	"strings"

	"ruyi.local/host/eventstore"
	"ruyi.local/host/provider"
)

type metricsAccumulator struct {
	turns, steps, toolResults, approvalsAsked, approvalsDecided, errorsCount int
	compactions, seriesStartsTotal                                           int
	inputTokens, outputTokens, cacheReadTokens, cacheWriteTokens             int64
	contextTokens, llmDurationMs                                             int64
	totalCost                                                                float64
	cacheReported                                                            bool
	seriesStartsByReason                                                     map[string]int
}

func newMetricsAccumulator() *metricsAccumulator {
	return &metricsAccumulator{seriesStartsByReason: map[string]int{}}
}

func (a *metricsAccumulator) merge(b *metricsAccumulator) {
	a.turns += b.turns
	a.steps += b.steps
	a.toolResults += b.toolResults
	a.approvalsAsked += b.approvalsAsked
	a.approvalsDecided += b.approvalsDecided
	a.errorsCount += b.errorsCount
	a.compactions += b.compactions
	a.seriesStartsTotal += b.seriesStartsTotal
	a.inputTokens += b.inputTokens
	a.outputTokens += b.outputTokens
	a.cacheReadTokens += b.cacheReadTokens
	a.cacheWriteTokens += b.cacheWriteTokens
	a.contextTokens += b.contextTokens
	a.llmDurationMs += b.llmDurationMs
	a.totalCost += b.totalCost
	a.cacheReported = a.cacheReported || b.cacheReported
	for reason, count := range b.seriesStartsByReason {
		a.seriesStartsByReason[reason] += count
	}
}

func (a *metricsAccumulator) clone() *metricsAccumulator {
	if a == nil {
		return nil
	}
	b := *a
	b.seriesStartsByReason = make(map[string]int, len(a.seriesStartsByReason))
	for reason, count := range a.seriesStartsByReason {
		b.seriesStartsByReason[reason] = count
	}
	return &b
}

type sessionMetricsState struct {
	acc              *metricsAccumulator
	llmStartByEffect map[string]int64
	lastSeq          int
	eventCount       int
}

func (s *Server) invalidateMetricsCache(sessionID string) {
	s.metricsMu.Lock()
	delete(s.metricsCache, sessionID)
	s.metricsMu.Unlock()
	s.summaryCacheMu.Lock()
	delete(s.summaryCache, sessionID)
	s.summaryCacheMu.Unlock()
}

func (s *Server) collectSessionMetrics(sessionID string) (*metricsAccumulator, int, error) {
	s.metricsMu.Lock()
	defer s.metricsMu.Unlock()
	if s.metricsCache == nil || len(s.metricsCache) > 512 {
		s.metricsCache = map[string]*sessionMetricsState{}
	}
	st := s.metricsCache[sessionID]
	if st == nil {
		st = &sessionMetricsState{
			acc:              newMetricsAccumulator(),
			llmStartByEffect: map[string]int64{},
			lastSeq:          -1,
		}
		s.metricsCache[sessionID] = st
	}
	events, err := s.store.ReadAfter(sessionID, st.lastSeq)
	if err != nil {
		return nil, 0, err
	}
	if len(events) == 0 {
		return st.acc.clone(), st.eventCount, nil
	}
	if last := events[len(events)-1].Seq; last > st.lastSeq {
		st.lastSeq = last
	}
	st.eventCount += len(events)
	s.applyMetricsEvents(st, events)
	return st.acc.clone(), st.eventCount, nil
}

func (s *Server) applyMetricsEvents(st *sessionMetricsState, events []eventstore.Event) {
	acc := st.acc
	llmStartByEffect := st.llmStartByEffect
	// recordUsage aggregates tokens for the session while pricing this record
	// with the model that produced it. An empty modelRef uses the default model.
	recordUsage := func(u map[string]any, modelRef string) {
		var recInput, recOutput, recCache int64
		if v, ok := u["inputTokens"].(float64); ok {
			iv := int64(v)
			acc.inputTokens += iv
			recInput = iv
			if iv > 0 {
				acc.contextTokens = iv
			}
		}
		if v, ok := u["outputTokens"].(float64); ok {
			ov := int64(v)
			acc.outputTokens += ov
			recOutput = ov
		}
		if v, ok := u["cacheReadTokens"].(float64); ok {
			acc.cacheReported = true
			cv := int64(v)
			acc.cacheReadTokens += cv
			recCache = cv
		}
		if v, ok := u["cacheWriteTokens"].(float64); ok {
			acc.cacheReported = true
			acc.cacheWriteTokens += int64(v)
		}
		if v, ok := u["durationMs"].(float64); ok && v > 0 {
			acc.llmDurationMs += int64(v)
		}
		acc.totalCost += s.estimateCostUSD(modelRef, recInput, recOutput, recCache)
	}
	for _, ev := range events {
		var data map[string]any
		_ = json.Unmarshal(ev.Data, &data)
		switch ev.Type {
		case "turn/start":
			acc.turns++
		case "step/start":
			acc.steps++
		case "tool/result":
			acc.toolResults++
		case "approval/asked":
			acc.approvalsAsked++
		case "approval/decided":
			acc.approvalsDecided++
		case "effect/intent":
			if kind, _ := data["kind"].(string); kind == "LLMCall" {
				if effID, _ := data["effectId"].(string); effID != "" {
					llmStartByEffect[effID] = ev.Time
				}
			}
		case "effect/outcome":
			st, _ := data["status"].(string)
			if st == "error" {
				acc.errorsCount++
			}
			if u, ok := data["usage"].(map[string]any); ok {
				recordUsage(u, "")
			}
			if effID, _ := data["effectId"].(string); effID != "" {
				if startMs, ok := llmStartByEffect[effID]; ok {
					delete(llmStartByEffect, effID)
					if d, ok := data["durationMs"].(float64); ok && d > 0 {
						acc.llmDurationMs += int64(d)
					} else if st == "ok" && ev.Time > startMs {
						acc.llmDurationMs += ev.Time - startMs
					}
				}
			}
		case "assistant/message":
			if u, ok := data["usage"].(map[string]any); ok {
				recordUsage(u, assistantMessageModelRef(data))
			}
		case "request/header":
			if starts, _ := data["startsSeries"].(bool); starts {
				reason, _ := data["changeReason"].(string)
				if strings.TrimSpace(reason) == "" {
					reason, _ = data["reason"].(string)
				}
				reason = strings.TrimSpace(reason)
				if reason == "" {
					reason = "unknown"
				}
				acc.seriesStartsByReason[reason]++
				acc.seriesStartsTotal++
			}
		case "compaction/summary":
			acc.compactions++
			usedModel, _ := data["usedModel"].(string)
			usage, _ := data["usage"].(map[string]any)
			if usage != nil {
				recordUsage(usage, usedModel)
			}
			acc.llmDurationMs += compactionExtraDurationMs(data, usage)
		case "subagent/completed":
			usedModel, _ := data["usedModel"].(string)
			if u, ok := data["usage"].(map[string]any); ok {
				recordUsage(u, usedModel)
			}
			if d, ok := data["durationMs"].(float64); ok && d > 0 {
				acc.llmDurationMs += int64(d)
			}
		}
	}
}

func (a *metricsAccumulator) toJSON(sessionID string, eventCount, sessionCount int) map[string]any {
	hitRate := 0.0
	if a.inputTokens > 0 {
		hitRate = float64(a.cacheReadTokens) / float64(a.inputTokens)
		if hitRate > 1 {
			hitRate = 1
		}
	}
	tps := 0.0
	if a.llmDurationMs > 0 && a.outputTokens > 0 {
		tps = float64(a.outputTokens) / (float64(a.llmDurationMs) / 1000.0)
	}
	uncachedInputTokens := a.inputTokens - a.cacheReadTokens - a.cacheWriteTokens
	if uncachedInputTokens < 0 {
		uncachedInputTokens = 0
	}
	out := map[string]any{
		"eventCount":       eventCount,
		"sessionCount":     sessionCount,
		"turns":            a.turns,
		"steps":            a.steps,
		"toolResults":      a.toolResults,
		"approvalsAsked":   a.approvalsAsked,
		"approvalsDecided": a.approvalsDecided,
		"errors":           a.errorsCount,
		"compactions":      a.compactions,
		"contextTokens":    a.contextTokens,
		"llmDurationMs":    a.llmDurationMs,
		"tps":              tps,
		"tokens": map[string]int64{
			"input":      a.inputTokens,
			"output":     a.outputTokens,
			"cacheRead":  a.cacheReadTokens,
			"cacheWrite": a.cacheWriteTokens,
			"context":    a.contextTokens,
			"total":      a.inputTokens + a.outputTokens,
		},
		"cache": map[string]any{
			"inputTokens":         a.inputTokens,
			"cacheReadTokens":     a.cacheReadTokens,
			"cacheWriteTokens":    a.cacheWriteTokens,
			"uncachedInputTokens": uncachedInputTokens,
			"hitRate":             hitRate,
			"cacheReported":       a.cacheReported,
		},
		"seriesStartsByReason": a.seriesStartsByReason,
		"seriesStartsTotal":    a.seriesStartsTotal,
		"throughput": map[string]any{
			"llmDurationMs": a.llmDurationMs,
			"tps":           tps,
		},
		"cost": map[string]any{
			"totalUsd": a.totalCost,
		},
		"quality": map[string]any{
			"turns": a.turns,
			"steps": a.steps,
		},
	}
	if sessionID != "" {
		out["sessionId"] = sessionID
	}
	return out
}

func (s *Server) handleSessionMetrics(w http.ResponseWriter, r *http.Request) {
	ses, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return
	}
	acc, eventCount, err := s.collectSessionMetrics(ses.SessionID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, acc.toJSON(ses.SessionID, eventCount, 1))
}

func (s *Server) handleGlobalMetrics(w http.ResponseWriter, _ *http.Request) {
	if !s.requireStore(w) {
		return
	}
	sessions, err := s.store.ListSessions(true)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	agg := newMetricsAccumulator()
	eventCount := 0
	for _, ses := range sessions {
		acc, count, err := s.collectSessionMetrics(ses.SessionID)
		if err != nil {
			writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
			return
		}
		agg.merge(acc)
		eventCount += count
	}
	writeJSON(w, http.StatusOK, agg.toJSON("", eventCount, len(sessions)))
}

// compactionExtraDurationMs returns top-level durationMs only when usage.durationMs
// is absent or non-positive, avoiding double counting across compaction/summary events.
func compactionExtraDurationMs(data, usage map[string]any) int64 {
	if usage != nil {
		if d, ok := usage["durationMs"].(float64); ok && d > 0 {
			return 0
		}
	}
	if d, ok := data["durationMs"].(float64); ok && d > 0 {
		return int64(d)
	}
	return 0
}

// assistantMessageModelRef resolves the model ref carried by an assistant/message
// event. It returns an empty string when the message records no model, so the
// caller falls back to the default model.
func assistantMessageModelRef(data map[string]any) string {
	message, _ := data["message"].(map[string]any)
	if message == nil {
		return ""
	}
	providerID, _ := message["provider"].(string)
	model, _ := message["model"].(string)
	providerID = strings.TrimSpace(providerID)
	model = strings.TrimSpace(model)
	if model == "" {
		return ""
	}
	// A model already qualified as provider/model is used as-is; otherwise the
	// message provider qualifies a bare model id.
	if strings.Contains(model, "/") {
		return model
	}
	if providerID != "" {
		return providerID + "/" + model
	}
	return model
}

// estimateCostUSD prices token usage with the pinned price table of the given
// model ref. An empty ref or unqualified model id resolves against the default
// model/provider; unknown models or missing pricing contribute zero.
func (s *Server) estimateCostUSD(modelRef string, inputTokens, outputTokens, cacheReadTokens int64) float64 {
	if s.providers == nil {
		return 0
	}
	raw := strings.TrimSpace(modelRef)
	if raw == "" {
		raw = s.providers.DefaultModel()
	}
	defaultProvider := "deepseek"
	if defModel := strings.TrimSpace(s.providers.DefaultModel()); defModel != "" {
		defaultProvider = provider.ParseModelRef(defModel, defaultProvider).ProviderID
	}
	parsed := provider.ParseModelRef(raw, defaultProvider)
	def, ok := s.providers.GetProvider(parsed.ProviderID)
	if !ok {
		return 0
	}
	model, ok := def.Models[parsed.ModelID]
	if !ok || model.Pricing == nil {
		return 0
	}
	uncached := inputTokens - cacheReadTokens
	if uncached < 0 {
		uncached = 0
	}
	cacheRate := model.Pricing.CacheReadPerMillion
	if cacheRate <= 0 {
		cacheRate = model.Pricing.InputPerMillion
	}
	return (float64(uncached)*model.Pricing.InputPerMillion +
		float64(cacheReadTokens)*cacheRate +
		float64(outputTokens)*model.Pricing.OutputPerMillion) / 1_000_000
}
