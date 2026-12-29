package ehabi

import (
	"context"
	"encoding/json"
	"fmt"
	"strings"

	"ruyi.local/host/adapter"
	"ruyi.local/host/capability"
	"ruyi.local/host/provider"
)

func (s *Server) handleLlmCall(ctx context.Context, id, rawParams json.RawMessage, sessionID string) *rpcResponse {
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
	key, _, _ := s.providers.ResolveAuth(def.ID)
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
		APIKey:         key,
		AuthOptional:   def.AuthOptional,
		Headers:        s.providers.ResolveHeaders(def.ID),
		ThinkingFormat: def.ThinkingFormat,
	}
	var textBuf, reasonBuf strings.Builder
	var assembledCalls []adapter.AssembledToolCall
	var promptTok, outTok, cacheRead int
	finish := "stop"
	err := client.Stream(callCtx, parsed.ModelID, p.Request.Messages, p.Request.Config.ThinkingMode, func(ch adapter.StreamChunk) {
		if ch.Reasoning != "" {
			reasonBuf.WriteString(ch.Reasoning)
			s.mu.Lock()
			notify := s.notify
			s.mu.Unlock()
			if notify != nil {
				notify("$/stream", map[string]any{
					"effectId": p.EffectID,
					"chunk":    map[string]any{"type": "reasoning-delta", "text": ch.Reasoning},
				})
			}
			s.emitStreamDelta(sessionID, p.EffectID, "reasoning-delta", ch.Reasoning)
		}
		if ch.Text != "" {
			textBuf.WriteString(ch.Text)
			s.mu.Lock()
			notify := s.notify
			s.mu.Unlock()
			if notify != nil {
				notify("$/stream", map[string]any{
					"effectId": p.EffectID,
					"chunk":    map[string]any{"type": "text-delta", "text": ch.Text},
				})
			}
			s.emitStreamDelta(sessionID, p.EffectID, "text-delta", ch.Text)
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
		if ch.Done && len(ch.ToolCalls) > 0 {
			assembledCalls = ch.ToolCalls
		}
	}, tools...)
	if err != nil {
		return okResp(id, map[string]any{
			"finishReason": "error",
			"failure":      map[string]string{"code": "PROVIDER_ERROR", "message": err.Error()},
			"blocksJson":   "[]",
			"toolCalls":    []any{},
		})
	}
	if len(assembledCalls) > 0 && finish == "stop" {
		finish = "tool_calls"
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
	return okResp(id, map[string]any{
		"finishReason": finish,
		"blocksJson":   string(blocksBytes),
		"toolCalls":    toolCalls,
		"usage": map[string]any{
			"inputTokens":      promptTok,
			"cacheReadTokens":  cacheRead,
			"cacheWriteTokens": 0,
			"outputTokens":     outTok,
		},
	})
}
