package ehabi

import (
	"context"
	"errors"
	"strings"
	"time"

	"ruyi.local/host/adapter"
	"ruyi.local/host/provider"
)

type routedStreamRequest struct {
	PrimaryRef        string
	PromptCacheKey    string
	ThinkingMode      string
	Messages          []adapter.Message
	Tools             []adapter.ToolSchema
	MaxTextBytes      int
	OnDelta           func(deltaType, text string)
	ResolveMessages   func(def provider.ProviderDefinition, modelID string) []adapter.Message
	RequireStopFinish bool
	SkipEmptyAuth     bool
}

type routedStreamResult struct {
	OK           bool
	Cancelled    bool
	FinishReason string
	Text         string
	Reasoning    string
	ToolCalls    []adapter.AssembledToolCall
	PromptTokens int
	OutputTokens int
	CacheRead    int
	CacheWrite   int
	UsedModel    string
	FallbackFrom string
	DurationMs   int64
	FailureCode  string
	FailureMsg   string
}

func (s *Server) streamWithRouting(ctx context.Context, req routedStreamRequest) routedStreamResult {
	start := time.Now()
	finishRes := func(r routedStreamResult) routedStreamResult {
		if d := time.Since(start).Milliseconds(); d > 0 {
			r.DurationMs = d
		}
		return r
	}

	if s.providers == nil {
		return finishRes(routedStreamResult{
			FailureCode: "PROVIDER_UNAVAILABLE",
			FailureMsg:  "provider registry not configured",
		})
	}

	primaryRef := strings.TrimSpace(req.PrimaryRef)
	if primaryRef == "" {
		primaryRef = s.providers.DefaultModel()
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
	var lastPromptTok, lastOutTok, lastCacheRead, lastCacheWrite int
	var lastUsedModel string

	for _, candRef := range candidates {
		candParsed := provider.ParseModelRef(candRef, "deepseek")
		candDef, exists := s.providers.GetProvider(candParsed.ProviderID)
		if !exists {
			continue
		}
		apiKey, _, _ := s.providers.ResolveAuth(candDef.ID)
		if req.SkipEmptyAuth && strings.TrimSpace(apiKey) == "" && !candDef.AuthOptional {
			continue
		}
		client := &adapter.Client{
			ProviderName:   candDef.Name,
			BaseURL:        candDef.BaseURL,
			APIKey:         apiKey,
			AuthOptional:   candDef.AuthOptional,
			Headers:        s.providers.ResolveHeaders(candDef.ID),
			Protocol:       candDef.Protocol,
			ThinkingFormat: candDef.ThinkingFormat,
			PromptCacheKey: req.PromptCacheKey,
			MaxTokens:      anthropicModelMaxTokens(candDef, candParsed.ModelID),
		}
		messages := req.Messages
		if req.ResolveMessages != nil {
			messages = req.ResolveMessages(candDef, candParsed.ModelID)
		}

		var candFailed bool
		for attempt := 0; attempt <= routing.MaxRetries; attempt++ {
			var textBuf, reasonBuf strings.Builder
			var assembledCalls []adapter.AssembledToolCall
			var promptTok, outTok, cacheRead, cacheWrite int
			finish := "stop"
			emittedAny := false

			err := client.Stream(ctx, candParsed.ModelID, messages, req.ThinkingMode, func(ch adapter.StreamChunk) {
				if ch.Reasoning != "" {
					emittedAny = true
					reasonBuf.WriteString(ch.Reasoning)
					if req.OnDelta != nil {
						req.OnDelta("reasoning-delta", ch.Reasoning)
					}
				}
				if ch.Text != "" {
					emittedAny = true
					if req.MaxTextBytes > 0 {
						if textBuf.Len() < req.MaxTextBytes {
							rem := req.MaxTextBytes - textBuf.Len()
							if len(ch.Text) > rem {
								textBuf.WriteString(truncateUTF8Bytes(ch.Text, rem))
							} else {
								textBuf.WriteString(ch.Text)
							}
						}
					} else {
						textBuf.WriteString(ch.Text)
					}
					if req.OnDelta != nil {
						req.OnDelta("text-delta", ch.Text)
					}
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
			}, req.Tools...)

			if promptTok > 0 || outTok > 0 || cacheRead > 0 || cacheWrite > 0 {
				lastPromptTok, lastOutTok, lastCacheRead, lastCacheWrite = promptTok, outTok, cacheRead, cacheWrite
				lastUsedModel = candDef.ID + "/" + candParsed.ModelID
			}

			if err != nil {
				if errors.Is(err, context.Canceled) || errors.Is(ctx.Err(), context.Canceled) {
					return finishRes(routedStreamResult{
						Cancelled:    true,
						FinishReason: "aborted",
						FailureCode:  "CANCELLED",
						FailureMsg:   "request canceled",
						PromptTokens: lastPromptTok,
						OutputTokens: lastOutTok,
						CacheRead:    lastCacheRead,
						CacheWrite:   lastCacheWrite,
						UsedModel:    lastUsedModel,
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
					return finishRes(routedStreamResult{
						FinishReason: "error",
						FailureCode:  code,
						FailureMsg:   lastMsg,
						PromptTokens: lastPromptTok,
						OutputTokens: lastOutTok,
						CacheRead:    lastCacheRead,
						CacheWrite:   lastCacheWrite,
						UsedModel:    lastUsedModel,
					})
				}
				if attempt < routing.MaxRetries && provider.IsRetryableFailure(code, statusCode) {
					delay := provider.BackoffDelay(attempt, initialBackoff, maxBackoff, retryAfter, time.Now())
					if delay > 0 {
						timer := time.NewTimer(delay)
						select {
						case <-ctx.Done():
							timer.Stop()
							return finishRes(routedStreamResult{
								Cancelled:    true,
								FinishReason: "aborted",
								FailureCode:  "CANCELLED",
								FailureMsg:   "request canceled",
								PromptTokens: lastPromptTok,
								OutputTokens: lastOutTok,
								CacheRead:    lastCacheRead,
								CacheWrite:   lastCacheWrite,
								UsedModel:    lastUsedModel,
							})
						case <-timer.C:
						}
					}
					continue
				}
				if !provider.IsFallbackableFailure(code, statusCode) {
					return finishRes(routedStreamResult{
						FinishReason: "error",
						FailureCode:  code,
						FailureMsg:   lastMsg,
						PromptTokens: lastPromptTok,
						OutputTokens: lastOutTok,
						CacheRead:    lastCacheRead,
						CacheWrite:   lastCacheWrite,
						UsedModel:    lastUsedModel,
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
			if req.RequireStopFinish && finish != "stop" {
				health.RecordSuccess(candRef)
				return finishRes(routedStreamResult{
					FinishReason: finish,
					PromptTokens: lastPromptTok,
					OutputTokens: lastOutTok,
					CacheRead:    lastCacheRead,
					CacheWrite:   lastCacheWrite,
					UsedModel:    candDef.ID + "/" + candParsed.ModelID,
					FallbackFrom: fallbackFromRef(candRef, primaryRef),
				})
			}
			health.RecordSuccess(candRef)
			return finishRes(routedStreamResult{
				OK:           true,
				FinishReason: finish,
				Text:         textBuf.String(),
				Reasoning:    reasonBuf.String(),
				ToolCalls:    assembledCalls,
				PromptTokens: promptTok,
				OutputTokens: outTok,
				CacheRead:    cacheRead,
				CacheWrite:   cacheWrite,
				UsedModel:    candRef,
				FallbackFrom: fallbackFromRef(candRef, primaryRef),
			})
		}
		if !candFailed {
			break
		}
	}

	return finishRes(routedStreamResult{
		FinishReason: "error",
		FailureCode:  lastCode,
		FailureMsg:   lastMsg,
		PromptTokens: lastPromptTok,
		OutputTokens: lastOutTok,
		CacheRead:    lastCacheRead,
		CacheWrite:   lastCacheWrite,
		UsedModel:    lastUsedModel,
	})
}

func fallbackFromRef(candRef, primaryRef string) string {
	if candRef != primaryRef {
		return primaryRef
	}
	return ""
}
