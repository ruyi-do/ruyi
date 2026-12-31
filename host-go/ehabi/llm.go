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

type llmToolSpec struct {
	Name        string `json:"name"`
	Description string `json:"description"`
	Parameters  any    `json:"parameters"`
}

type llmCallParams struct {
	EffectID string            `json:"effectId"`
	Token    *capability.Token `json:"token"`
	Request  struct {
		Config struct {
			Model        string `json:"model"`
			ThinkingMode string `json:"thinkingMode"`
		} `json:"config"`
		Messages []adapter.Message `json:"messages"`
		Tools    []llmToolSpec     `json:"tools"`
	} `json:"request"`
}

func llmFailure(code, message string) map[string]any {
	return map[string]any{
		"finishReason": "error",
		"failure":      map[string]string{"code": code, "message": message},
		"blocksJson":   "[]",
		"toolCalls":    []any{},
	}
}

func (s *Server) handleLlmCall(ctx context.Context, id, rawParams json.RawMessage, sessionID string) *rpcResponse {
	key := effectFixtureKey("llm.call", rawParams)
	if s.mode == ModeReplay {
		if rec, ok := s.fixtures.GetEffect(key); ok {
			return okResp(id, rec)
		}
		return okResp(id, llmFailure("REPLAY_MISMATCH", "no recorded llm.call outcome"))
	}
	var p llmCallParams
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
	parsed := provider.ParseModelRef(p.Request.Config.Model, "deepseek")
	if s.mode == ModeDryRun {
		res, failure := s.simulateLlmCall(sessionID, parsed.ProviderID+"/"+parsed.ModelID, p.Request.Config.Model, p.Token)
		if failure != nil {
			return okResp(id, llmFailure(failure.code, failure.message))
		}
		s.fixtures.RecordEffect(key, res)
		return okResp(id, res)
	}
	if s.providers == nil {
		return okResp(id, llmFailure("PROVIDER_UNAVAILABLE", "provider registry not configured"))
	}
	primaryRef := parsed.ProviderID + "/" + parsed.ModelID
	def, ok := s.providers.GetProvider(parsed.ProviderID)
	if !ok {
		return okResp(id, llmFailure("INVALID_REQUEST", fmt.Sprintf("unknown provider: %s", parsed.ProviderID)))
	}
	if err := s.verifyLlmCapability(sessionID, def.ID+"/"+parsed.ModelID, p.Token); err != nil {
		return okResp(id, llmFailure("CAPABILITY_DENIED", capabilityErrorMessage(err)))
	}
	if code, msg := s.runPreLLMHooks(sessionID, p.EffectID, primaryRef, len(p.Request.Messages), len(p.Request.Tools)); code != "" {
		return okResp(id, llmFailure(code, msg))
	}
	callCtx, cleanup := s.trackActive(ctx, id, p.EffectID)
	defer cleanup()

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
		Tools:          llmToolSchemas(p.Request.Tools),
		OnDelta:        emitDelta,
		ResolveMessages: func(candDef provider.ProviderDefinition, modelID string) []adapter.Message {
			return s.resolveAttachmentBlocks(p.Request.Messages, modelVision(candDef, modelID))
		},
	})
	s.runPostLLMHooks(sessionID, rr, primaryRef, p.EffectID)
	if rr.OK {
		res := llmSuccessResult(rr)
		s.fixtures.RecordEffect(key, res)
		return okResp(id, res)
	}
	finish := rr.FinishReason
	if finish == "" {
		finish = "error"
	}
	res := llmFailure(rr.FailureCode, rr.FailureMsg)
	res["finishReason"] = finish
	return okResp(id, res)
}

func (s *Server) verifyLlmCapability(sessionID, resource string, token *capability.Token) error {
	if token == nil {
		return nil
	}
	digest, _, _, _ := s.foldedPolicy(sessionID)
	return s.verifier.VerifyAndConsume(capability.Expectation{
		SessionID: sessionID, EffectKind: "LLMCall", Op: "call", Resource: resource, Write: false, PolicyDigest: digest,
	}, token)
}

func (s *Server) simulateLlmCall(sessionID, resource, model string, token *capability.Token) (map[string]any, *toolFailure) {
	if err := s.verifyLlmCapability(sessionID, resource, token); err != nil {
		return nil, &toolFailure{"CAPABILITY_DENIED", capabilityErrorMessage(err)}
	}
	simText := "[dry-run] simulated llm response for " + model
	blocksBytes, _ := marshalNoEscapeHTML([]map[string]any{{"type": "text", "text": simText}})
	return map[string]any{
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
	}, nil
}

func llmToolSchemas(specs []llmToolSpec) []adapter.ToolSchema {
	tools := make([]adapter.ToolSchema, 0, len(specs))
	for _, t := range specs {
		var schema adapter.ToolSchema
		schema.Type = "function"
		schema.Function.Name = t.Name
		schema.Function.Description = t.Description
		schema.Function.Parameters = t.Parameters
		tools = append(tools, schema)
	}
	return tools
}

func llmSuccessResult(rr routedStreamResult) map[string]any {
	blocks := []map[string]any{}
	if rr.Reasoning != "" {
		reasoning := map[string]any{"type": "reasoning", "thinking": rr.Reasoning}
		if rr.Signature != "" {
			reasoning["signature"] = rr.Signature
		}
		blocks = append(blocks, reasoning)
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
	return res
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
