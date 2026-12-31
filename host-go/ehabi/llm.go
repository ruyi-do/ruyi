package ehabi

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"strings"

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
	def, ok := s.providers.GetProvider(parsed.ProviderID)
	if !ok {
		return okResp(id, map[string]any{
			"finishReason": "error",
			"failure":      map[string]string{"code": "INVALID_REQUEST", "message": fmt.Sprintf("unknown provider: %s", parsed.ProviderID)},
			"blocksJson":   "[]",
			"toolCalls":    []any{},
		})
	}
	apiKey, _, _ := s.providers.ResolveAuth(def.ID)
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

	client := &adapter.Client{
		ProviderName:   def.Name,
		BaseURL:        def.BaseURL,
		APIKey:         apiKey,
		AuthOptional:   def.AuthOptional,
		Headers:        s.providers.ResolveHeaders(def.ID),
		Protocol:       def.Protocol,
		ThinkingFormat: def.ThinkingFormat,
		PromptCacheKey: "ruyi-" + sessionID,
		MaxTokens:      anthropicModelMaxTokens(def, parsed.ModelID),
	}
	var textBuf, reasonBuf strings.Builder
	var assembledCalls []adapter.AssembledToolCall
	var promptTok, outTok, cacheRead, cacheWrite int
	finish := "stop"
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
	vision := modelVision(def, parsed.ModelID)
	messages := s.resolveAttachmentBlocks(p.Request.Messages, vision)
	err := client.Stream(callCtx, parsed.ModelID, messages, p.Request.Config.ThinkingMode, func(ch adapter.StreamChunk) {
		if ch.Reasoning != "" {
			reasonBuf.WriteString(ch.Reasoning)
			emitDelta("reasoning-delta", ch.Reasoning)
		}
		if ch.Text != "" {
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
		var streamErr *adapter.StreamError
		if errors.As(err, &streamErr) && streamErr.Code != "" {
			code = streamErr.Code
		} else if errors.Is(err, context.DeadlineExceeded) || isTimeoutErr(err) {
			code = "TIMEOUT"
		}
		return okResp(id, map[string]any{
			"finishReason": "error",
			"failure":      map[string]string{"code": code, "message": err.Error()},
			"blocksJson":   "[]",
			"toolCalls":    []any{},
		})
	}
	if len(assembledCalls) > 0 && finish == "stop" {
		finish = "tool_calls"
	}
	if finish == "stop" && textBuf.Len() == 0 && reasonBuf.Len() == 0 && len(assembledCalls) == 0 {
		return okResp(id, map[string]any{
			"finishReason": "error",
			"failure":      map[string]string{"code": "EMPTY_RESPONSE", "message": "provider returned an empty completion"},
			"blocksJson":   "[]",
			"toolCalls":    []any{},
		})
	}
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
	s.fixtures.RecordEffect(key, res)
	return okResp(id, res)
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
