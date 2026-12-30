package snapshot

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
)

// ErrPatchInvalid marks a hunk patch that is malformed or targets the wrong file.
var ErrPatchInvalid = errors.New("PATCH_INVALID")

// sensitiveRevertSegments mirrors the workspace path policy for hunk revert paths.
var sensitiveRevertSegments = map[string]bool{
	".git":   true,
	".ssh":   true,
	".aws":   true,
	".gnupg": true,
	".kube":  true,
}

func containsSensitiveRevertSegment(rel string) bool {
	for _, seg := range strings.FieldsFunc(rel, func(r rune) bool { return r == '/' || r == '\\' }) {
		if seg != "" && seg[0] == '.' && sensitiveRevertSegments[strings.ToLower(seg)] {
			return true
		}
	}
	return false
}

// validateRevertPath enforces a workspace-relative, traversal-free, non-sensitive path.
func validateRevertPath(realRoot, relPath string) error {
	clean, ok := safeRelPath(relPath)
	if !ok {
		return fmt.Errorf("%w: invalid path %q", ErrPathDenied, relPath)
	}
	if clean != relPath {
		return fmt.Errorf("%w: path must be normalized %q", ErrPathDenied, relPath)
	}
	if containsSensitiveRevertSegment(clean) {
		return fmt.Errorf("%w: sensitive directory denied: %s", ErrPathDenied, relPath)
	}
	target := filepath.Join(realRoot, clean)
	if err := confinedAncestor(realRoot, target); err != nil {
		return err
	}
	// If the target already exists, ensure symlink resolution stays inside the root.
	if info, err := os.Lstat(target); err == nil {
		if info.Mode()&os.ModeSymlink != 0 {
			return fmt.Errorf("%w: symlink target denied: %s", ErrPathDenied, relPath)
		}
		real, rErr := filepath.EvalSymlinks(target)
		if rErr != nil || (real != realRoot && !strings.HasPrefix(real, realRoot+string(filepath.Separator))) {
			return fmt.Errorf("%w: symlink escape denied: %s", ErrPathDenied, relPath)
		}
	}
	return nil
}

// patchTargets returns the file paths referenced by a unified diff's headers.
func patchTargets(patch string) []string {
	var out []string
	seen := map[string]bool{}
	for _, line := range strings.Split(strings.ReplaceAll(patch, "\r\n", "\n"), "\n") {
		var raw string
		switch {
		case strings.HasPrefix(line, "+++ "):
			raw = strings.TrimSpace(strings.TrimPrefix(line, "+++ "))
		case strings.HasPrefix(line, "--- "):
			raw = strings.TrimSpace(strings.TrimPrefix(line, "--- "))
		default:
			continue
		}
		if i := strings.IndexByte(raw, '\t'); i >= 0 {
			raw = raw[:i]
		}
		if strings.HasPrefix(raw, "a/") || strings.HasPrefix(raw, "b/") {
			raw = raw[2:]
		}
		if raw == "" || raw == "/dev/null" {
			continue
		}
		if !seen[raw] {
			seen[raw] = true
			out = append(out, raw)
		}
	}
	return out
}

// validateHunkPatch checks that the patch is a well-formed unified diff that only
// touches wantPath (the request's declared relative path).
func validateHunkPatch(wantPath, patch string) error {
	if strings.TrimSpace(patch) == "" {
		return fmt.Errorf("%w: empty patch", ErrPatchInvalid)
	}
	if !strings.Contains(patch, "@@ ") {
		return fmt.Errorf("%w: patch has no hunk", ErrPatchInvalid)
	}
	targets := patchTargets(patch)
	if len(targets) != 1 || targets[0] != wantPath {
		return fmt.Errorf("%w: patch must target exactly %q (got %v)", ErrPatchInvalid, wantPath, targets)
	}
	return nil
}

// RevertHunk applies a single-hunk reverse patch to relPath inside worktree.
// When simulate is true the patch is only checked (git apply --check) and the
// working tree is left untouched (DryRun/Replay modes).
func (s *ShadowGit) RevertHunk(sessionID, worktree, relPath, patch string, simulate bool) (applied, simulated bool, beforeHash, afterHash string, err error) {
	_ = sessionID
	realRoot, err := filepath.EvalSymlinks(worktree)
	if err != nil {
		return false, false, "", "", err
	}
	if err := validateRevertPath(realRoot, relPath); err != nil {
		return false, false, "", "", err
	}
	if err := validateHunkPatch(relPath, patch); err != nil {
		return false, false, "", "", err
	}
	before, readErr := os.ReadFile(filepath.Join(realRoot, relPath))
	if readErr != nil {
		return false, false, "", "", readErr
	}
	beforeHash = sha256Hex(before)
	args := []string{"apply", "--reverse", "--whitespace=nowarn"}
	if simulate {
		args = append(args, "--check")
	}
	args = append(args, "-")
	ctx, cancel := context.WithTimeout(context.Background(), defaultGitTimeout)
	defer cancel()
	cmd := exec.CommandContext(ctx, s.GitBinary, args...)
	cmd.Dir = realRoot
	cmd.Env = []string{
		"PATH=" + os.Getenv("PATH"),
		"GIT_CONFIG_NOSYSTEM=1",
		"GIT_CONFIG_GLOBAL=/dev/null",
		"GIT_TERMINAL_PROMPT=0",
		"GIT_OPTIONAL_LOCKS=0",
	}
	cmd.Stdin = bytes.NewReader([]byte(patch))
	var stderr bytes.Buffer
	cmd.Stdout = io.Discard
	cmd.Stderr = &stderr
	if runErr := cmd.Run(); runErr != nil {
		msg := strings.TrimSpace(stderr.String())
		if msg == "" {
			msg = runErr.Error()
		}
		return false, false, beforeHash, "", fmt.Errorf("%w: %s", ErrPatchInvalid, msg)
	}
	if simulate {
		return false, true, beforeHash, beforeHash, nil
	}
	after, aErr := os.ReadFile(filepath.Join(realRoot, relPath))
	if aErr == nil {
		afterHash = sha256Hex(after)
	}
	return true, false, beforeHash, afterHash, nil
}

func sha256Hex(data []byte) string {
	sum := sha256.Sum256(data)
	return hex.EncodeToString(sum[:])
}
