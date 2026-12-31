package ehabi

import (
	"encoding/json"
	"errors"
	"strings"

	"ruyi.local/host/capability"
	"ruyi.local/host/skills"
)

// MaxSkillBodyBytes caps the body returned by the fs.read skill op to 64KiB
// of valid UTF-8.
const MaxSkillBodyBytes = 64 * 1024

type fsSkillParams struct {
	Op     string            `json:"op"`
	Name   string            `json:"name"`
	CallID string            `json:"callId"`
	Token  *capability.Token `json:"token"`
}

func (s *Server) handleFsSkill(id json.RawMessage, rawParams json.RawMessage, sessionID, key string) *rpcResponse {
	fail := func(code, message string) *rpcResponse {
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": code, "message": message}})
	}
	if s.mode == ModeReplay {
		if rec, ok := s.fixtures.GetEffect(key); ok {
			return okResp(id, rec)
		}
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": "REPLAY_MISMATCH", "message": "no recorded fs.read skill outcome"}})
	}
	var p fsSkillParams
	if err := json.Unmarshal(rawParams, &p); err != nil || strings.TrimSpace(p.Name) == "" {
		return fail("INVALID_ARGS", "fs.read skill requires a non-empty name")
	}
	digest, _, _, _ := s.foldedPolicy(sessionID)
	if err := s.verifier.VerifyAndConsume(capability.Expectation{
		SessionID: sessionID, EffectKind: "FsRead", Op: "skill", Resource: "skill:" + p.Name, Write: false, PolicyDigest: digest,
	}, p.Token); err != nil {
		return fail("CAPABILITY_DENIED", capabilityErrorMessage(err))
	}
	hookPath := "skill:" + p.Name
	if p.CallID != "" {
		if code, msg := s.runPreToolHooks(sessionID, "skill", hookPath, ""); code != "" {
			return fail(code, msg)
		}
	}
	summary, body, err := skills.ReadBody(firstRoot(s.roots), p.Name)
	if err != nil {
		if errors.Is(err, skills.ErrDisabled) {
			return fail("SKILL_DISABLED", "skill is disabled: "+p.Name)
		}
		return fail("SKILL_NOT_FOUND", "skill not found: "+p.Name)
	}
	content, truncated := truncateUTF8(body, MaxSkillBodyBytes)
	res := map[string]any{
		"ok":        true,
		"name":      summary.Name,
		"content":   content,
		"truncated": truncated,
	}
	if p.CallID != "" {
		if out := s.runPostToolHooks(sessionID, "skill", hookPath, ""); out != "" {
			res["hookOutput"] = out
		}
	}
	s.fixtures.RecordEffect(key, res)
	return okResp(id, res)
}
