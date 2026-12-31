package ehabi

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"

	"ruyi.local/host/capability"
	"ruyi.local/host/provider"
)

// MemoryMaxBytes caps the per-project memory file (8KiB).
const MemoryMaxBytes = 8 * 1024

const (
	memoryCapOp       = "memory"
	memoryCapResource = "memory:project"
)

// MemoryHash returns the deterministic 16-hex sha256 prefix of the cleaned
// absolute primary workspace root that names the project memory file.
func MemoryHash(workspaceRoot string) string {
	root := strings.TrimSpace(workspaceRoot)
	if root == "" {
		return ""
	}
	if abs, err := filepath.Abs(root); err == nil {
		root = abs
	}
	root = filepath.Clean(root)
	sum := sha256.Sum256([]byte(root))
	return hex.EncodeToString(sum[:])[:16]
}

// MemoryDir is the per-user project memory directory under RuyiHome.
func MemoryDir() string {
	return filepath.Join(provider.RuyiHome(os.Getenv), "memory")
}

// MemoryPath returns $RUYI_HOME/memory/<hash>.md for the workspace root.
func MemoryPath(workspaceRoot string) string {
	hash := MemoryHash(workspaceRoot)
	if hash == "" {
		return ""
	}
	return filepath.Join(MemoryDir(), hash+".md")
}

// memoryDisplayPath is the stable logical path shown in the system context.
func memoryDisplayPath(workspaceRoot string) string {
	hash := MemoryHash(workspaceRoot)
	if hash == "" {
		return ""
	}
	return "~/.ruyi/memory/" + hash + ".md"
}

// readProjectMemory returns the bounded project memory excerpt for injection
// into the static system context. Symlinks and non-regular files are skipped.
func readProjectMemory(workspaceRoot string) string {
	path := MemoryPath(workspaceRoot)
	if path == "" {
		return ""
	}
	excerpt, truncated, ok := readRuleFile(path, MemoryMaxBytes)
	if !ok {
		return ""
	}
	return withTruncatedMarker(excerpt, truncated)
}

// readMemoryFile reads the existing memory file. A missing file is empty;
// anything other than a regular file (symlink, directory) is an error so
// memory operations can never be redirected at an arbitrary file.
func readMemoryFile(path string) (string, error) {
	info, err := os.Lstat(path)
	if err != nil {
		if os.IsNotExist(err) {
			return "", nil
		}
		return "", err
	}
	if !info.Mode().IsRegular() {
		return "", fmt.Errorf("memory path is not a regular file")
	}
	data, err := os.ReadFile(path)
	if err != nil {
		return "", err
	}
	return string(data), nil
}

// writeMemoryFile atomically writes the memory file with a 0600 file inside a
// 0700 memory directory (temp file + rename in the same directory).
func writeMemoryFile(path, content string) error {
	dir := filepath.Dir(path)
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return err
	}
	if err := os.Chmod(dir, 0o700); err != nil {
		return err
	}
	tmp, err := os.CreateTemp(dir, ".memory-*.tmp")
	if err != nil {
		return err
	}
	tmpName := tmp.Name()
	cleanup := func() { _ = os.Remove(tmpName) }
	if err := tmp.Chmod(0o600); err != nil {
		_ = tmp.Close()
		cleanup()
		return err
	}
	if _, err := tmp.WriteString(content); err != nil {
		_ = tmp.Close()
		cleanup()
		return err
	}
	if err := tmp.Sync(); err != nil {
		_ = tmp.Close()
		cleanup()
		return err
	}
	if err := tmp.Close(); err != nil {
		cleanup()
		return err
	}
	if err := os.Rename(tmpName, path); err != nil {
		cleanup()
		return err
	}
	return nil
}

// memoryNextContent computes the next memory text for an action. add appends a
// bullet line with newline separation, replace rewrites, clear erases.
func memoryNextContent(action, existing, content string) string {
	switch action {
	case "add":
		var b strings.Builder
		b.WriteString(existing)
		if existing != "" && !strings.HasSuffix(existing, "\n") {
			b.WriteString("\n")
		}
		b.WriteString("- ")
		b.WriteString(content)
		b.WriteString("\n")
		return b.String()
	case "replace":
		return content
	default:
		return ""
	}
}

func (s *Server) handleMemory(id, rawParams json.RawMessage, sessionID, key string) *rpcResponse {
	deny := func(code, message string) *rpcResponse {
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": code, "message": message}})
	}
	var p struct {
		Action  string            `json:"action"`
		Content string            `json:"content"`
		Token   *capability.Token `json:"token"`
	}
	if err := json.Unmarshal(rawParams, &p); err != nil {
		return deny("INVALID_ARGS", "memory requires action and token")
	}
	action := p.Action
	if action != "add" && action != "replace" && action != "clear" {
		return deny("INVALID_ARGS", "memory action must be add, replace, or clear")
	}
	content := strings.TrimSpace(p.Content)
	if action != "clear" && content == "" {
		return deny("INVALID_ARGS", "memory add/replace requires non-empty content")
	}
	digest, _, _, _ := s.foldedPolicy(sessionID)
	if err := s.verifier.VerifyAndConsume(capability.Expectation{
		SessionID: sessionID, EffectKind: "FsWrite", Op: memoryCapOp, Resource: memoryCapResource, Write: true, PolicyDigest: digest,
	}, p.Token); err != nil {
		return deny("CAPABILITY_DENIED", capabilityErrorMessage(err))
	}
	root := firstRoot(s.roots)
	path := MemoryPath(root)
	if path == "" {
		return deny("IO_ERROR", "no workspace root configured for project memory")
	}
	existing, err := readMemoryFile(path)
	if err != nil {
		return deny("IO_ERROR", err.Error())
	}
	next := memoryNextContent(action, existing, content)
	if len(next) > MemoryMaxBytes {
		return deny("MEMORY_FULL", fmt.Sprintf("memory would be %d bytes; limit is %d", len(next), MemoryMaxBytes))
	}
	if s.mode == ModeDryRun {
		res := map[string]any{"ok": true, "simulated": true, "action": action, "content": next, "size": len(next)}
		s.fixtures.RecordEffect(key, res)
		return okResp(id, res)
	}
	if err := writeMemoryFile(path, next); err != nil {
		return deny("IO_ERROR", err.Error())
	}
	res := map[string]any{"ok": true, "action": action, "content": next, "size": len(next)}
	s.fixtures.RecordEffect(key, res)
	return okResp(id, res)
}
