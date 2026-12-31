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

	rr := s.streamWithRouting(callCtx, routedStreamRequest{
		PrimaryRef:     primaryRef,
		PromptCacheKey: "ruyi-" + sessionID,
		ThinkingMode:   p.Request.Config.ThinkingMode,
		Tools:          tools,
		OnDelta:        emitDelta,
		ResolveMessages: func(candDef provider.ProviderDefinition, modelID string) []adapter.Message {
			return s.resolveAttachmentBlocks(p.Request.Messages, modelVision(candDef, modelID))
		},
	})
	if rr.OK {
		blocks := []map[string]any{}
		if rr.Reasoning != "" {
			blocks = append(blocks, map[string]any{"type": "reasoning", "thinking": rr.Reasoning})
		}
		if rr.Text != "" {
			blocks = append(blocks, map[string]any{"type": "text", "text": rr.Text})
		}
		toolCalls := make([]adapter.AssembledToolCall, 0, len(rr.ToolCalls))
		for _, tc := range rr.ToolCalls {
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
			"finishReason": rr.FinishReason,
			"blocksJson":   string(blocksBytes),
			"toolCalls":    toolCalls,
			"usage": map[string]any{
				"inputTokens":      rr.PromptTokens,
				"cacheReadTokens":  rr.CacheRead,
				"cacheWriteTokens": rr.CacheWrite,
				"outputTokens":     rr.OutputTokens,
			},
		}
		if rr.FallbackFrom != "" {
			res["usedModel"] = rr.UsedModel
			res["fallbackFrom"] = rr.FallbackFrom
		}
		s.fixtures.RecordEffect(key, res)
		return okResp(id, res)
	}
	finish := rr.FinishReason
	if finish == "" {
		finish = "error"
	}
	return okResp(id, map[string]any{
		"finishReason": finish,
		"failure":      map[string]string{"code": rr.FailureCode, "message": rr.FailureMsg},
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
