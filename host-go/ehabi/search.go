package ehabi

import (
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"strings"

	"ruyi.local/host/capability"
	"ruyi.local/host/workspace"
)

// fsSearchParams covers the read-only search ops multiplexed over fs.read:
// list_dir / glob / grep (op defaults to plain file read when empty).
type fsSearchParams struct {
	Op            string            `json:"op"`
	Path          string            `json:"path"`
	Pattern       string            `json:"pattern"`
	Glob          string            `json:"glob"`
	Depth         int               `json:"depth"`
	CaseSensitive bool              `json:"caseSensitive"`
	MaxResults    int               `json:"maxResults"`
	CallID        string            `json:"callId"`
	Token         *capability.Token `json:"token"`
}

func rootContainingPath(roots []string, path string) string {
	clean := filepath.Clean(path)
	for _, r := range roots {
		rc := filepath.Clean(r)
		if clean == rc {
			return r
		}
		if strings.HasPrefix(clean, rc+string(filepath.Separator)) {
			return r
		}
	}
	if len(roots) > 0 {
		return roots[0]
	}
	return ""
}

func (s *Server) handleFsSearch(id, rawParams json.RawMessage, sessionID, key string) *rpcResponse {
	fail := func(code, message string) *rpcResponse {
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": code, "message": message}})
	}
	var p fsSearchParams
	if err := json.Unmarshal(rawParams, &p); err != nil {
		return errResp(id, -32602, "fs.read invalid params", nil)
	}
	if p.Op != "list_dir" && p.Op != "glob" && p.Op != "grep" {
		return fail("INVALID_ARGS", "unsupported fs.read op: "+p.Op)
	}
	var resolved string
	switch p.Op {
	case "list_dir":
		if p.Path == "" {
			return fail("INVALID_ARGS", "list_dir requires path")
		}
		r, err := workspace.ResolvePath(s.roots, p.Path, false)
		if err != nil {
			return fail("PATH_DENIED", err.Error())
		}
		resolved = r
	case "glob", "grep":
		if p.Pattern == "" {
			return fail("INVALID_ARGS", p.Op+" requires pattern")
		}
		if p.Path == "" {
			if len(s.roots) == 0 {
				return fail("PATH_DENIED", "no workspace roots configured")
			}
			resolved = s.roots[0]
		} else {
			r, err := workspace.ResolvePath(s.roots, p.Path, false)
			if err != nil {
				return fail("PATH_DENIED", err.Error())
			}
			resolved = r
		}
	}
	digest, _, _, _ := s.foldedPolicy(sessionID)
	if err := s.verifier.VerifyAndConsume(capability.Expectation{
		SessionID: sessionID, EffectKind: "FsRead", Op: "read", Resource: resolved, Write: false, PolicyDigest: digest,
	}, p.Token); err != nil {
		return fail("CAPABILITY_DENIED", capabilityErrorMessage(err))
	}
	if p.CallID != "" {
		if code, msg := s.runPreToolHooks(sessionID, p.Op, resolved, ""); code != "" {
			return fail(code, msg)
		}
	}
	root := rootContainingPath(s.roots, resolved)
	var content string
	var truncated bool
	var err error
	switch p.Op {
	case "list_dir":
		content, truncated, err = workspace.ListDir(root, resolved, p.Depth)
	case "glob":
		content, truncated, err = workspace.Glob(root, resolved, p.Pattern)
	case "grep":
		content, truncated, err = workspace.Grep(root, resolved, p.Pattern, p.Glob, p.CaseSensitive, p.MaxResults)
	}
	if err != nil {
		code := "IO_ERROR"
		if errors.Is(err, workspace.ErrInvalidPattern) {
			code = "INVALID_PATTERN"
		} else if errors.Is(err, workspace.ErrPathDenied) {
			code = "PATH_DENIED"
		} else if os.IsNotExist(err) {
			code = "NOT_FOUND"
		}
		return fail(code, err.Error())
	}
	res := map[string]any{"ok": true, "path": resolved, "content": content, "size": len(content)}
	if truncated {
		res["truncated"] = true
	}
	if p.CallID != "" {
		if out := s.runPostToolHooks(sessionID, p.Op, resolved, ""); out != "" {
			res["hookOutput"] = out
		}
	}
	s.fixtures.RecordEffect(key, res)
	return okResp(id, res)
}
