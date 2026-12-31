package ehabi

import (
	"context"
	"encoding/json"

	"ruyi.local/host/capability"
)

type McpTool struct {
	Name           string `json:"name"`
	Description    string `json:"description"`
	ParametersJSON string `json:"parametersJson"`
}

type McpClient interface {
	ListTools() []McpTool
	CallTool(ctx context.Context, name string, arguments json.RawMessage) (content string, isError bool, err error)
}

func (s *Server) listMcpTools() []McpTool {
	if s.mcp == nil {
		return []McpTool{}
	}
	tools := s.mcp.ListTools()
	if tools == nil {
		return []McpTool{}
	}
	return tools
}

func (s *Server) handleMcpList(id json.RawMessage) *rpcResponse {
	return okResp(id, map[string]any{"tools": s.listMcpTools()})
}

func (s *Server) handleMcpCall(ctx context.Context, id, rawParams json.RawMessage, sessionID string) *rpcResponse {
	key := effectFixtureKey("mcp.call", rawParams)
	if s.mode == ModeReplay {
		if rec, ok := s.fixtures.GetEffect(key); ok {
			return okResp(id, rec)
		}
		return okResp(id, map[string]any{
			"ok":    false,
			"error": map[string]string{"code": "REPLAY_MISMATCH", "message": "no recorded mcp.call outcome"},
		})
	}
	var p struct {
		Name      string            `json:"name"`
		Arguments json.RawMessage   `json:"arguments"`
		EffectID  string            `json:"effectId"`
		Token     *capability.Token `json:"token"`
	}
	if err := json.Unmarshal(rawParams, &p); err != nil || p.Name == "" {
		return okResp(id, map[string]any{
			"ok":    false,
			"error": map[string]string{"code": "INVALID_ARGS", "message": "mcp.call requires a non-empty tool name"},
		})
	}
	digest, _, _, _ := s.foldedPolicy(sessionID)
	if err := s.verifier.VerifyAndConsume(capability.Expectation{
		SessionID: sessionID, EffectKind: "NetFetch", Op: "mcp", Resource: p.Name, Write: true, PolicyDigest: digest,
	}, p.Token); err != nil {
		return okResp(id, map[string]any{
			"ok":    false,
			"error": map[string]string{"code": "CAPABILITY_DENIED", "message": capabilityErrorMessage(err)},
		})
	}
	if s.mcp == nil {
		return okResp(id, map[string]any{
			"ok":    false,
			"error": map[string]string{"code": "MCP_UNAVAILABLE", "message": "MCP client is not configured"},
		})
	}
	args := p.Arguments
	if len(args) == 0 {
		args = json.RawMessage("{}")
	}
	callCtx, cleanup := s.trackActive(ctx, id, p.EffectID)
	defer cleanup()

	if s.mode == ModeDryRun {
		res := map[string]any{
			"ok":        true,
			"simulated": true,
			"content":   "[dry-run] would call mcp tool " + p.Name,
			"isError":   false,
		}
		s.fixtures.RecordEffect(key, res)
		return okResp(id, res)
	}
	s.markStepUncontrolled()
	content, isError, err := s.mcp.CallTool(callCtx, p.Name, args)
	if err != nil {
		return okResp(id, map[string]any{
			"ok":      false,
			"content": content,
			"error":   map[string]string{"code": "MCP_ERROR", "message": err.Error()},
		})
	}
	res := map[string]any{
		"ok":      true,
		"content": content,
		"isError": isError,
	}
	s.fixtures.RecordEffect(key, res)
	return okResp(id, res)
}
