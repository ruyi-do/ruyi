package ehabi

import (
	"context"
	"errors"
	"strings"
	"time"

	"ruyi.local/host/adapter"
	"ruyi.local/host/provider"
)

type tokenUsage struct {
	PromptTokens int
	OutputTokens int
	CacheRead    int
	CacheWrite   int
}

func (u tokenUsage) hasAny() bool {
	return u.PromptTokens > 0 || u.OutputTokens > 0 || u.CacheRead > 0 || u.CacheWrite > 0
}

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
	HookSessionID     string
	HookEffectID      string
	HookMessageCount  int
	HookToolCount     int
	SkipLLMHooks      bool
}

type routedStreamResult struct {
	OK           bool
	Cancelled    bool
	FinishReason string
	Text         string
	Reasoning    string
	Signature    string
	ToolCalls    []adapter.AssembledToolCall
	tokenUsage
	UsedModel    string
	FallbackFrom string
	DurationMs   int64
	FailureCode  string
	FailureMsg   string
}

type attemptOutcome struct {
	text         string
	reasoning    string
	signature    string
	toolCalls    []adapter.AssembledToolCall
	usage        tokenUsage
	finishReason string
	emittedAny   bool
	err          error
}

func (s *Server) streamWithRouting(ctx context.Context, req routedStreamRequest) routedStreamResult {
	start := time.Now()

	if s.providers == nil {
		return routedStreamResult{
			FailureCode: "PROVIDER_UNAVAILABLE",
			FailureMsg:  "provider registry not configured",
		}
	}

	primaryRef := strings.TrimSpace(req.PrimaryRef)
	if primaryRef == "" {
		primaryRef = s.providers.DefaultModel()
	}

	sessionID := strings.TrimSpace(req.HookSessionID)
	if sessionID == "" {
		sessionID = s.sessionID
	}
	hooksEnabled := !req.SkipLLMHooks
	if hooksEnabled {
		messageCount := req.HookMessageCount
		if messageCount == 0 {
			messageCount = len(req.Messages)
		}
		toolCount := req.HookToolCount
		if toolCount == 0 {
			toolCount = len(req.Tools)
		}
		if code, msg := s.runPreLLMHooks(sessionID, req.HookEffectID, primaryRef, messageCount, toolCount); code != "" {
			return routedStreamResult{
				FinishReason: "error",
				FailureCode:  code,
				FailureMsg:   msg,
			}
		}
	}

	finishRes := func(r routedStreamResult) routedStreamResult {
		if d := time.Since(start).Milliseconds(); d > 0 {
			r.DurationMs = d
		}
		if hooksEnabled {
			s.runPostLLMHooks(sessionID, r, primaryRef, req.HookEffectID)
		}
		return r
	}

	routing := s.providers.Routing()
	health := s.providers.Health()
	candidates := selectHealthyCandidates(s.providers.FallbackChain(primaryRef), primaryRef, health)
	initialBackoff := time.Duration(routing.InitialBackoffMs) * time.Millisecond
	maxBackoff := time.Duration(routing.MaxBackoffMs) * time.Millisecond

	lastCode := "PROVIDER_UNAVAILABLE"
	lastMsg := "no healthy provider candidate available"
	var lastUsage tokenUsage
	var lastUsedModel string

	failWith := func(finish, code, msg string, cancelled bool) routedStreamResult {
		return finishRes(routedStreamResult{
			Cancelled:    cancelled,
			FinishReason: finish,
			FailureCode:  code,
			FailureMsg:   msg,
			tokenUsage:   lastUsage,
			UsedModel:    lastUsedModel,
		})
	}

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
		canonicalRef := candDef.ID + "/" + candParsed.ModelID
		client := s.newRoutedClient(candDef, candParsed.ModelID, apiKey, req.PromptCacheKey)
		messages := req.Messages
		if req.ResolveMessages != nil {
			messages = req.ResolveMessages(candDef, candParsed.ModelID)
		}

		for attempt := 0; attempt <= routing.MaxRetries; attempt++ {
			out := streamSingleAttempt(ctx, client, candParsed.ModelID, messages, req)
			if out.usage.hasAny() {
				lastUsage = out.usage
				lastUsedModel = canonicalRef
			}

			if out.err != nil {
				if errors.Is(out.err, context.Canceled) || errors.Is(ctx.Err(), context.Canceled) {
					return failWith("aborted", "CANCELLED", "request canceled", true)
				}
				code, statusCode, retryAfter := classifyStreamError(out.err)
				lastCode = code
				lastMsg = out.err.Error()
				health.RecordFailure(candRef, code, statusCode, lastMsg)

				if out.emittedAny {
					return failWith("error", code, lastMsg, false)
				}
				if attempt < routing.MaxRetries && provider.IsRetryableFailure(code, statusCode) {
					delay := provider.BackoffDelay(attempt, initialBackoff, maxBackoff, retryAfter, time.Now())
					if !sleepWithContext(ctx, delay) {
						return failWith("aborted", "CANCELLED", "request canceled", true)
					}
					continue
				}
				if !provider.IsFallbackableFailure(code, statusCode) {
					return failWith("error", code, lastMsg, false)
				}
				break
			}

			if len(out.toolCalls) > 0 && out.finishReason == "stop" {
				out.finishReason = "tool_calls"
			}
			if out.finishReason == "stop" && out.text == "" && out.reasoning == "" && len(out.toolCalls) == 0 {
				lastCode = "EMPTY_RESPONSE"
				lastMsg = "provider returned an empty completion"
				health.RecordFailure(candRef, lastCode, 0, lastMsg)
				break
			}
			health.RecordSuccess(candRef)
			if req.RequireStopFinish && out.finishReason != "stop" {
				return finishRes(routedStreamResult{
					FinishReason: out.finishReason,
					tokenUsage:   lastUsage,
					UsedModel:    canonicalRef,
					FallbackFrom: fallbackFromRef(candRef, primaryRef),
				})
			}
			return finishRes(routedStreamResult{
				OK:           true,
				FinishReason: out.finishReason,
				Text:         out.text,
				Reasoning:    out.reasoning,
				Signature:    out.signature,
				ToolCalls:    out.toolCalls,
				tokenUsage:   out.usage,
				UsedModel:    canonicalRef,
				FallbackFrom: fallbackFromRef(candRef, primaryRef),
			})
		}
	}

	return failWith("error", lastCode, lastMsg, false)
}

func selectHealthyCandidates(fullChain []string, primaryRef string, health *provider.HealthTracker) []string {
	candidates := make([]string, 0, len(fullChain))
	for _, ref := range fullChain {
		if health.Allow(ref) {
			candidates = append(candidates, ref)
		}
	}
	if len(candidates) == 0 {
		// All candidates have open circuits; probe the primary so recovery can happen.
		return []string{primaryRef}
	}
	return candidates
}

func (s *Server) newRoutedClient(def provider.ProviderDefinition, modelID, apiKey, promptCacheKey string) *adapter.Client {
	return &adapter.Client{
		ProviderName:   def.Name,
		BaseURL:        def.BaseURL,
		APIKey:         apiKey,
		AuthOptional:   def.AuthOptional,
		Headers:        s.providers.ResolveHeaders(def.ID),
		Protocol:       def.Protocol,
		ThinkingFormat: def.ThinkingFormat,
		PromptCacheKey: promptCacheKey,
		MaxTokens:      anthropicModelMaxTokens(def, modelID),
	}
}

func streamSingleAttempt(
	ctx context.Context,
	client *adapter.Client,
	modelID string,
	messages []adapter.Message,
	req routedStreamRequest,
) attemptOutcome {
	var textBuf, reasonBuf, signatureBuf strings.Builder
	out := attemptOutcome{finishReason: "stop"}

	out.err = client.Stream(ctx, modelID, messages, req.ThinkingMode, func(ch adapter.StreamChunk) {
		if ch.Reasoning != "" {
			out.emittedAny = true
			reasonBuf.WriteString(ch.Reasoning)
			if req.OnDelta != nil {
				req.OnDelta("reasoning-delta", ch.Reasoning)
			}
		}
		if ch.Text != "" {
			out.emittedAny = true
			appendCappedUTF8(&textBuf, ch.Text, req.MaxTextBytes)
			if req.OnDelta != nil {
				req.OnDelta("text-delta", ch.Text)
			}
		}
		if ch.Signature != "" {
			signatureBuf.WriteString(ch.Signature)
		}
		if ch.FinishReason != "" {
			out.finishReason = ch.FinishReason
		}
		if ch.PromptTokens > 0 {
			out.usage.PromptTokens = ch.PromptTokens
		}
		if ch.OutputTokens > 0 {
			out.usage.OutputTokens = ch.OutputTokens
		}
		if ch.CacheRead > 0 {
			out.usage.CacheRead = ch.CacheRead
		}
		if ch.CacheWrite > 0 {
			out.usage.CacheWrite = ch.CacheWrite
		}
		if ch.Done && len(ch.ToolCalls) > 0 {
			out.emittedAny = true
			out.toolCalls = ch.ToolCalls
		}
	}, req.Tools...)

	out.text = textBuf.String()
	out.reasoning = reasonBuf.String()
	out.signature = signatureBuf.String()
	return out
}

func appendCappedUTF8(buf *strings.Builder, chunk string, maxBytes int) {
	if maxBytes <= 0 {
		buf.WriteString(chunk)
		return
	}
	if buf.Len() >= maxBytes {
		return
	}
	rem := maxBytes - buf.Len()
	if len(chunk) > rem {
		buf.WriteString(truncateUTF8Bytes(chunk, rem))
		return
	}
	buf.WriteString(chunk)
}

func classifyStreamError(err error) (code string, statusCode int, retryAfter string) {
	code = "TRANSPORT"
	var streamErr *adapter.StreamError
	if errors.As(err, &streamErr) {
		if streamErr.Code != "" {
			code = streamErr.Code
		}
		return code, streamErr.StatusCode, streamErr.RetryAfter
	}
	if errors.Is(err, context.DeadlineExceeded) || isTimeoutErr(err) {
		return "TIMEOUT", 0, ""
	}
	return code, 0, ""
}

func sleepWithContext(ctx context.Context, delay time.Duration) bool {
	if delay <= 0 {
		return true
	}
	timer := time.NewTimer(delay)
	defer timer.Stop()
	select {
	case <-ctx.Done():
		return false
	case <-timer.C:
		return true
	}
}

func fallbackFromRef(candRef, primaryRef string) string {
	if candRef != primaryRef {
		return primaryRef
	}
	return ""
}
