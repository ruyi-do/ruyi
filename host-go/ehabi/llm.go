package ehabi

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"time"

	"ruyi.local/host/adapter"
	"ruyi.local/host/capability"
	"ruyi.local/host/provider"
)

func (s *Server) handleLlmCall(ctx context.Context, id, rawParams json.RawMessage, sessionID string) *rpcResponse {
	key := effectFixtureKey("llm.call", rawParams)
	if s.mode == ModeReplay {
		if rec, ok := s.fixtures.GetEffect(key); ok {
			return okResp(id, rec)
		}
		return okResp(id, map[string]any{
			"finishReason": "error",
			"failure":      map[string]string{"code": "REPLAY_MISMATCH", "message": "no recorded llm.call outcome"},
			"blocksJson":   "[]",
			"toolCalls":    []any{},
		})
	}
	var p struct {
		EffectID string            `json:"effectId"`
		Token    *capability.Token `json:"token"`
		Request  struct {
			Config struct {
				Model        string `json:"model"`
				ThinkingMode string `json:"thinkingMode"`
			} `json:"config"`
			Messages []adapter.Message `json:"messages"`
			Tools    []struct {
				Name        string `json:"name"`
				Description string `json:"description"`
				Parameters  any    `json:"parameters"`
			} `json:"tools"`
		} `json:"request"`
	}
	if err := json.Unmarshal(rawParams, &p); err != nil {
		return errResp(id, -32602, "invalid llm.call params", nil)
	}
	// The kernel owns request/header.config.thinkingMode (it reads the folded
	// policy at the turn boundary and writes it into the header it hashes). The
	// host must not silently overwrite it — that would make request/header and
	// requestHash disagree with the request actually sent.
	if err := verifyThinkingMode(p.Request.Config.ThinkingMode); err != nil {
		return errResp(id, -32602, err.Error(), map[string]string{"code": "INVALID_THINKING"})
	}
	if s.mode == ModeDryRun {
		if p.Token != nil {
			parsed := provider.ParseModelRef(p.Request.Config.Model, "deepseek")
			digest, _, _, _ := s.foldedPolicy(sessionID)
			if err := s.verifier.VerifyAndConsume(capability.Expectation{
				SessionID: sessionID, EffectKind: "LLMCall", Op: "call", Resource: parsed.ProviderID + "/" + parsed.ModelID, Write: false, PolicyDigest: digest,
			}, p.Token); err != nil {
				return okResp(id, map[string]any{
					"finishReason": "error",
					"failure":      map[string]string{"code": "CAPABILITY_DENIED", "message": err.Error()},
					"blocksJson":   "[]",
					"toolCalls":    []any{},
				})
			}
		}
		simText := "[dry-run] simulated llm response for " + p.Request.Config.Model
		blocksBytes, _ := marshalNoEscapeHTML([]map[string]any{{"type": "text", "text": simText}})
		res := map[string]any{
			"finishReason": "stop",
			"simulated":    true,
			"blocksJson":   string(blocksBytes),
			"toolCalls":    []any{},
			"usage": map[string]any{
				"inputTokens":      0,
				"cacheReadTokens":  0,
				"cacheWriteTokens": 0,
				"outputTokens":     0,
			},
		}
		s.fixtures.RecordEffect(key, res)
		return okResp(id, res)
	}
	if s.providers == nil {
		return okResp(id, map[string]any{
			"finishReason": "error",
			"failure":      map[string]string{"code": "PROVIDER_UNAVAILABLE", "message": "provider registry not configured"},
			"blocksJson":   "[]",
			"toolCalls":    []any{},
		})
	}
	parsed := provider.ParseModelRef(p.Request.Config.Model, "deepseek")
	primaryRef := parsed.ProviderID + "/" + parsed.ModelID
	def, ok := s.providers.GetProvider(parsed.ProviderID)
	if !ok {
		return okResp(id, map[string]any{
			"finishReason": "error",
			"failure":      map[string]string{"code": "INVALID_REQUEST", "message": fmt.Sprintf("unknown provider: %s", parsed.ProviderID)},
			"blocksJson":   "[]",
			"toolCalls":    []any{},
		})
	}
	if p.Token != nil {
		digest, _, _, _ := s.foldedPolicy(sessionID)
		if err := s.verifier.VerifyAndConsume(capability.Expectation{
			SessionID: sessionID, EffectKind: "LLMCall", Op: "call", Resource: def.ID + "/" + parsed.ModelID, Write: false, PolicyDigest: digest,
		}, p.Token); err != nil {
			return okResp(id, map[string]any{
				"finishReason": "error",
				"failure":      map[string]string{"code": "CAPABILITY_DENIED", "message": err.Error()},
				"blocksJson":   "[]",
				"toolCalls":    []any{},
			})
		}
	}
	callCtx, cleanup := s.trackActive(ctx, id, p.EffectID)
	defer cleanup()

	tools := make([]adapter.ToolSchema, 0, len(p.Request.Tools))
	for _, t := range p.Request.Tools {
		var schema adapter.ToolSchema
		schema.Type = "function"
		schema.Function.Name = t.Name
		schema.Function.Description = t.Description
		schema.Function.Parameters = t.Parameters
		tools = append(tools, schema)
	}

	emitDelta := func(deltaType, text string) {
		s.mu.Lock()
		notify := s.notify
		s.mu.Unlock()
		if notify != nil {
			notify("$/stream", map[string]any{
				"effectId": p.EffectID,
				"chunk":    map[string]any{"type": deltaType, "text": text},
			})
		}
		s.emitStreamDelta(sessionID, p.EffectID, deltaType, text)
	}

	routing := s.providers.Routing()
	health := s.providers.Health()
	fullChain := s.providers.FallbackChain(primaryRef)
	candidates := make([]string, 0, len(fullChain))
	for _, ref := range fullChain {
		if health.Allow(ref) {
			candidates = append(candidates, ref)
		}
	}
	if len(candidates) == 0 {
		// All candidates have open circuits; probe the primary so recovery can happen.
		candidates = []string{primaryRef}
	}

	initialBackoff := time.Duration(routing.InitialBackoffMs) * time.Millisecond
	maxBackoff := time.Duration(routing.MaxBackoffMs) * time.Millisecond
	lastCode := "PROVIDER_UNAVAILABLE"
	lastMsg := "no healthy provider candidate available"

	for _, candRef := range candidates {
		candParsed := provider.ParseModelRef(candRef, "deepseek")
		candDef, exists := s.providers.GetProvider(candParsed.ProviderID)
		if !exists {
			continue
		}
		apiKey, _, _ := s.providers.ResolveAuth(candDef.ID)
		client := &adapter.Client{
			ProviderName:   candDef.Name,
			BaseURL:        candDef.BaseURL,
			APIKey:         apiKey,
			AuthOptional:   candDef.AuthOptional,
			Headers:        s.providers.ResolveHeaders(candDef.ID),
			Protocol:       candDef.Protocol,
			ThinkingFormat: candDef.ThinkingFormat,
			PromptCacheKey: "ruyi-" + sessionID,
			MaxTokens:      anthropicModelMaxTokens(candDef, candParsed.ModelID),
		}
		vision := modelVision(candDef, candParsed.ModelID)
		messages := s.resolveAttachmentBlocks(p.Request.Messages, vision)

		var candFailed bool
		for attempt := 0; attempt <= routing.MaxRetries; attempt++ {
			var textBuf, reasonBuf strings.Builder
			var assembledCalls []adapter.AssembledToolCall
			var promptTok, outTok, cacheRead, cacheWrite int
			finish := "stop"
			emittedAny := false

			err := client.Stream(callCtx, candParsed.ModelID, messages, p.Request.Config.ThinkingMode, func(ch adapter.StreamChunk) {
				if ch.Reasoning != "" {
					emittedAny = true
					reasonBuf.WriteString(ch.Reasoning)
					emitDelta("reasoning-delta", ch.Reasoning)
				}
				if ch.Text != "" {
					emittedAny = true
					textBuf.WriteString(ch.Text)
					emitDelta("text-delta", ch.Text)
				}
				if ch.FinishReason != "" {
					finish = ch.FinishReason
				}
				if ch.PromptTokens > 0 {
					promptTok = ch.PromptTokens
				}
				if ch.OutputTokens > 0 {
					outTok = ch.OutputTokens
				}
				if ch.CacheRead > 0 {
					cacheRead = ch.CacheRead
				}
				if ch.CacheWrite > 0 {
					cacheWrite = ch.CacheWrite
				}
				if ch.Done && len(ch.ToolCalls) > 0 {
					emittedAny = true
					assembledCalls = ch.ToolCalls
				}
			}, tools...)
			if err != nil {
				if errors.Is(err, context.Canceled) || errors.Is(ctx.Err(), context.Canceled) {
					return okResp(id, map[string]any{
						"finishReason": "aborted",
						"failure":      map[string]string{"code": "CANCELLED", "message": "request canceled"},
						"blocksJson":   "[]",
						"toolCalls":    []any{},
					})
				}
				code := "TRANSPORT"
				statusCode := 0
				retryAfter := ""
				var streamErr *adapter.StreamError
				if errors.As(err, &streamErr) {
					if streamErr.Code != "" {
						code = streamErr.Code
					}
					statusCode = streamErr.StatusCode
					retryAfter = streamErr.RetryAfter
				} else if errors.Is(err, context.DeadlineExceeded) || isTimeoutErr(err) {
					code = "TIMEOUT"
				}
				lastCode = code
				lastMsg = err.Error()
				health.RecordFailure(candRef, code, statusCode, lastMsg)

				if emittedAny {
					return okResp(id, map[string]any{
						"finishReason": "error",
						"failure":      map[string]string{"code": code, "message": lastMsg},
						"blocksJson":   "[]",
						"toolCalls":    []any{},
					})
				}
				if attempt < routing.MaxRetries && provider.IsRetryableFailure(code, statusCode) {
					delay := provider.BackoffDelay(attempt, initialBackoff, maxBackoff, retryAfter, time.Now())
					if delay > 0 {
						timer := time.NewTimer(delay)
						select {
						case <-callCtx.Done():
							timer.Stop()
							return okResp(id, map[string]any{
								"finishReason": "aborted",
								"failure":      map[string]string{"code": "CANCELLED", "message": "request canceled"},
								"blocksJson":   "[]",
								"toolCalls":    []any{},
							})
						case <-timer.C:
						}
					}
					continue
				}
				if !provider.IsFallbackableFailure(code, statusCode) {
					return okResp(id, map[string]any{
						"finishReason": "error",
						"failure":      map[string]string{"code": code, "message": lastMsg},
						"blocksJson":   "[]",
						"toolCalls":    []any{},
					})
				}
				candFailed = true
				break
			}
			if len(assembledCalls) > 0 && finish == "stop" {
				finish = "tool_calls"
			}
			if finish == "stop" && textBuf.Len() == 0 && reasonBuf.Len() == 0 && len(assembledCalls) == 0 {
				lastCode = "EMPTY_RESPONSE"
				lastMsg = "provider returned an empty completion"
				health.RecordFailure(candRef, lastCode, 0, lastMsg)
				candFailed = true
				break
			}
			health.RecordSuccess(candRef)
			blocks := []map[string]any{}
			if reasonBuf.Len() > 0 {
				blocks = append(blocks, map[string]any{"type": "reasoning", "thinking": reasonBuf.String()})
			}
			if textBuf.Len() > 0 {
				blocks = append(blocks, map[string]any{"type": "text", "text": textBuf.String()})
			}
			toolCalls := make([]adapter.AssembledToolCall, 0, len(assembledCalls))
			for _, tc := range assembledCalls {
				toolCalls = append(toolCalls, tc)
				blocks = append(blocks, map[string]any{
					"type":         "tool-call",
					"id":           tc.ID,
					"name":         tc.Name,
					"argumentsRaw": tc.ArgumentsRaw,
				})
			}
			blocksBytes, _ := marshalNoEscapeHTML(blocks)
			res := map[string]any{
				"finishReason": finish,
				"blocksJson":   string(blocksBytes),
				"toolCalls":    toolCalls,
				"usage": map[string]any{
					"inputTokens":      promptTok,
					"cacheReadTokens":  cacheRead,
					"cacheWriteTokens": cacheWrite,
					"outputTokens":     outTok,
				},
			}
			if candRef != primaryRef {
				res["usedModel"] = candRef
				res["fallbackFrom"] = primaryRef
			}
			s.fixtures.RecordEffect(key, res)
			return okResp(id, res)
		}
		if !candFailed {
			break
		}
	}

	return okResp(id, map[string]any{
		"finishReason": "error",
		"failure":      map[string]string{"code": lastCode, "message": lastMsg},
		"blocksJson":   "[]",
		"toolCalls":    []any{},
	})
}

func isTimeoutErr(err error) bool {
	var ne interface{ Timeout() bool }
	return errors.As(err, &ne) && ne.Timeout()
}

func anthropicModelMaxTokens(def provider.ProviderDefinition, modelID string) int {
	if !strings.EqualFold(strings.TrimSpace(def.Protocol), "anthropic") {
		return 0
	}
	model, ok := def.Models[modelID]
	if !ok {
		return 0
	}
	return model.OutputLimit
}
