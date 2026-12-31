package ehabi

import (
	"context"
	"encoding/json"

	"ruyi.local/host/capability"
	"ruyi.local/host/lsp"
	"ruyi.local/host/workspace"
)

func (s *Server) handleLspQuery(ctx context.Context, id, rawParams json.RawMessage, sessionID string) *rpcResponse {
	key := effectFixtureKey("lsp.query", rawParams)
	if s.mode == ModeReplay {
		if rec, ok := s.fixtures.GetEffect(key); ok {
			return okResp(id, rec)
		}
		return okResp(id, map[string]any{
			"ok":    false,
			"error": map[string]string{"code": "REPLAY_MISMATCH", "message": "no recorded lsp.query outcome"},
		})
	}
	var p struct {
		Op                 string            `json:"op"`
		Path               string            `json:"path"`
		Line               int               `json:"line"`
		Character          int               `json:"character"`
		IncludeDeclaration bool              `json:"includeDeclaration"`
		EffectID           string            `json:"effectId"`
		Token              *capability.Token `json:"token"`
	}
	if err := json.Unmarshal(rawParams, &p); err != nil || p.Op == "" || p.Path == "" {
		return okResp(id, map[string]any{
			"ok":    false,
			"error": map[string]string{"code": "INVALID_ARGS", "message": "lsp.query requires op and path strings"},
		})
	}
	resolved, err := workspace.ResolvePath(s.roots, p.Path, false)
	if err != nil {
		return okResp(id, map[string]any{
			"ok":    false,
			"error": map[string]string{"code": "PATH_DENIED", "message": err.Error()},
		})
	}
	digest, _, _, _ := s.foldedPolicy(sessionID)
	if err := s.verifier.VerifyAndConsume(capability.Expectation{
		SessionID: sessionID, EffectKind: "LspQuery", Op: "query", Resource: resolved, Write: false, PolicyDigest: digest,
	}, p.Token); err != nil {
		return okResp(id, map[string]any{
			"ok":    false,
			"error": map[string]string{"code": "CAPABILITY_DENIED", "message": capabilityErrorMessage(err)},
		})
	}
	if !s.lsp.HasServers() {
		return okResp(id, map[string]any{
			"ok":    false,
			"error": map[string]string{"code": "LSP_UNAVAILABLE", "message": "no LSP server is configured"},
		})
	}
	if s.mode == ModeDryRun {
		res := map[string]any{
			"ok":        true,
			"simulated": true,
			"path":      resolved,
			"content":   "[dry-run] would run lsp." + p.Op,
		}
		s.fixtures.RecordEffect(key, res)
		return okResp(id, res)
	}
	callCtx, cleanup := s.trackActive(ctx, id, p.EffectID)
	defer cleanup()
	res, qErr := s.lsp.Query(callCtx, s.roots, lsp.QueryParams{
		Op:                 p.Op,
		Path:               resolved,
		Line:               p.Line,
		Character:          p.Character,
		IncludeDeclaration: p.IncludeDeclaration,
	})
	if qErr != nil {
		return okResp(id, map[string]any{
			"ok":    false,
			"error": map[string]string{"code": "LSP_ERROR", "message": qErr.Error()},
		})
	}
	out := map[string]any{
		"ok":      true,
		"path":    resolved,
		"content": string(res),
	}
	s.fixtures.RecordEffect(key, out)
	return okResp(id, out)
}
