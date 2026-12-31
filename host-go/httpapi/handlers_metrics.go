package httpapi

import (
	"encoding/json"
	"net/http"
	"strings"

	"ruyi.local/host/provider"
)

func (s *Server) handleSessionMetrics(w http.ResponseWriter, r *http.Request) {
	ses, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return
	}
	events, err := s.store.ReadAfter(ses.SessionID, -1)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	var turns, steps, toolResults, approvalsAsked, approvalsDecided, errorsCount int
	var compactions, seriesStartsTotal int
	var inputTokens, outputTokens, cacheReadTokens, cacheWriteTokens, contextTokens, llmDurationMs int64
	var totalCost float64
	cacheReported := false
	seriesStartsByReason := map[string]int{}
	llmStartByEffect := map[string]int64{}
	// recordUsage aggregates tokens for the session while pricing this record
	// with the model that produced it. An empty modelRef uses the default model.
	recordUsage := func(u map[string]any, modelRef string) {
		var recInput, recOutput, recCache int64
		if v, ok := u["inputTokens"].(float64); ok {
			iv := int64(v)
			inputTokens += iv
			recInput = iv
			if iv > 0 {
				contextTokens = iv
			}
		}
		if v, ok := u["outputTokens"].(float64); ok {
			ov := int64(v)
			outputTokens += ov
			recOutput = ov
		}
		if v, ok := u["cacheReadTokens"].(float64); ok {
			cacheReported = true
			cv := int64(v)
			cacheReadTokens += cv
			recCache = cv
		}
		if v, ok := u["cacheWriteTokens"].(float64); ok {
			cacheReported = true
			cacheWriteTokens += int64(v)
		}
		if v, ok := u["durationMs"].(float64); ok && v > 0 {
			llmDurationMs += int64(v)
		}
		totalCost += s.estimateCostUSD(modelRef, recInput, recOutput, recCache)
	}
	for _, ev := range events {
		var data map[string]any
		_ = json.Unmarshal(ev.Data, &data)
		switch ev.Type {
		case "turn/start":
			turns++
		case "step/start":
			steps++
		case "tool/result":
			toolResults++
		case "approval/asked":
			approvalsAsked++
		case "approval/decided":
			approvalsDecided++
		case "effect/intent":
			if kind, _ := data["kind"].(string); kind == "LLMCall" {
				if effID, _ := data["effectId"].(string); effID != "" {
					llmStartByEffect[effID] = ev.Time
				}
			}
		case "effect/outcome":
			st, _ := data["status"].(string)
			if st == "error" {
				errorsCount++
			}
			if u, ok := data["usage"].(map[string]any); ok {
				recordUsage(u, "")
			}
			if effID, _ := data["effectId"].(string); effID != "" {
				if startMs, ok := llmStartByEffect[effID]; ok {
					delete(llmStartByEffect, effID)
					if d, ok := data["durationMs"].(float64); ok && d > 0 {
						llmDurationMs += int64(d)
					} else if st == "ok" && ev.Time > startMs {
						llmDurationMs += ev.Time - startMs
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
				seriesStartsByReason[reason]++
				seriesStartsTotal++
			}
		case "compaction/summary":
			compactions++
			usedModel, _ := data["usedModel"].(string)
			usage, _ := data["usage"].(map[string]any)
			if usage != nil {
				recordUsage(usage, usedModel)
			}
			llmDurationMs += compactionExtraDurationMs(data, usage)
		case "subagent/completed":
			usedModel, _ := data["usedModel"].(string)
			if u, ok := data["usage"].(map[string]any); ok {
				recordUsage(u, usedModel)
			}
			if d, ok := data["durationMs"].(float64); ok && d > 0 {
				llmDurationMs += int64(d)
			}
		}
	}
	hitRate := 0.0
	if inputTokens > 0 {
		hitRate = float64(cacheReadTokens) / float64(inputTokens)
		if hitRate > 1 {
			hitRate = 1
		}
	}
	tps := 0.0
	if llmDurationMs > 0 && outputTokens > 0 {
		tps = float64(outputTokens) / (float64(llmDurationMs) / 1000.0)
	}
	uncachedInputTokens := inputTokens - cacheReadTokens - cacheWriteTokens
	if uncachedInputTokens < 0 {
		uncachedInputTokens = 0
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"sessionId":        ses.SessionID,
		"eventCount":       len(events),
		"turns":            turns,
		"steps":            steps,
		"toolResults":      toolResults,
		"approvalsAsked":   approvalsAsked,
		"approvalsDecided": approvalsDecided,
		"errors":           errorsCount,
		"compactions":      compactions,
		"contextTokens":    contextTokens,
		"llmDurationMs":    llmDurationMs,
		"tps":              tps,
		"tokens": map[string]int64{
			"input":      inputTokens,
			"output":     outputTokens,
			"cacheRead":  cacheReadTokens,
			"cacheWrite": cacheWriteTokens,
			"context":    contextTokens,
			"total":      inputTokens + outputTokens,
		},
		"cache": map[string]any{
			"inputTokens":         inputTokens,
			"cacheReadTokens":     cacheReadTokens,
			"cacheWriteTokens":    cacheWriteTokens,
			"uncachedInputTokens": uncachedInputTokens,
			"hitRate":             hitRate,
			"cacheReported":       cacheReported,
		},
		"seriesStartsByReason": seriesStartsByReason,
		"seriesStartsTotal":    seriesStartsTotal,
		"throughput": map[string]any{
			"llmDurationMs": llmDurationMs,
			"tps":           tps,
		},
		"cost": map[string]any{
			"totalUsd": totalCost,
		},
		"quality": map[string]any{
			"turns": turns,
			"steps": steps,
		},
	})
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
