package workspace

import (
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
)

var (
	ErrPathDenied = errors.New("PATH_DENIED")
	ErrNotFound   = errors.New("NOT_FOUND")
)

var sensitiveSegments = map[string]bool{
	".git":   true,
	".ssh":   true,
	".aws":   true,
	".gnupg": true,
	".kube":  true,
	".ruyi":  true,
}

func SHA256Bytes(data []byte) string {
	sum := sha256.Sum256(data)
	return hex.EncodeToString(sum[:])
}

func SHA256Text(text string) string {
	return SHA256Bytes([]byte(text))
}

func hasPrefixDir(target, root string) bool {
	if target == root {
		return true
	}
	prefix := root
	if !strings.HasSuffix(prefix, string(filepath.Separator)) {
		prefix += string(filepath.Separator)
	}
	return strings.HasPrefix(target, prefix)
}

func containsSensitiveDir(rel string) bool {
	start := 0
	for i := 0; i <= len(rel); i++ {
		if i == len(rel) || rel[i] == '/' || rel[i] == '\\' {
			if i > start {
				seg := rel[start:i]
				if seg[0] == '.' && sensitiveSegments[strings.ToLower(seg)] {
					return true
				}
			}
			start = i + 1
		}
	}
	return false
}

// ResolvePath verifies requested stays inside one of workspaceRoots after symlink
// resolution and never touches sensitive directories (.git, .ssh, .aws, .gnupg, .kube).
func ResolvePath(workspaceRoots []string, requested string, allowMissing bool) (string, error) {
	if requested == "" || strings.ContainsRune(requested, 0) {
		return "", fmt.Errorf("%w: empty or null path", ErrPathDenied)
	}
	if len(workspaceRoots) == 0 {
		return "", fmt.Errorf("%w: no workspace roots configured", ErrPathDenied)
	}
	var canonicalRoots []string
	for _, r := range workspaceRoots {
		if real, err := filepath.EvalSymlinks(r); err == nil {
			canonicalRoots = append(canonicalRoots, real)
		} else {
			abs, _ := filepath.Abs(r)
			canonicalRoots = append(canonicalRoots, abs)
		}
	}

	candidate := requested
	if !filepath.IsAbs(candidate) {
		candidate = filepath.Join(canonicalRoots[0], candidate)
	}
	candidate = filepath.Clean(candidate)

	realCandidate, err := filepath.EvalSymlinks(candidate)
	if err != nil {
		if !os.IsNotExist(err) || !allowMissing {
			if os.IsNotExist(err) {
				return "", fmt.Errorf("%w: %s", ErrNotFound, requested)
			}
			return "", fmt.Errorf("%w: %v", ErrPathDenied, err)
		}
		// Walk up to nearest existing ancestor and verify it stays confined.
		ancestor := filepath.Dir(candidate)
		var suffix []string
		suffix = append(suffix, filepath.Base(candidate))
		for {
			resolved, aErr := filepath.EvalSymlinks(ancestor)
			if aErr == nil {
				realCandidate = resolved
				for i := len(suffix) - 1; i >= 0; i-- {
					realCandidate = filepath.Join(realCandidate, suffix[i])
				}
				break
			}
			parent := filepath.Dir(ancestor)
			if parent == ancestor {
				return "", fmt.Errorf("%w: cannot resolve ancestor for %s", ErrPathDenied, requested)
			}
			suffix = append(suffix, filepath.Base(ancestor))
			ancestor = parent
		}
	}

	for _, root := range canonicalRoots {
		if hasPrefixDir(realCandidate, root) {
			rel, _ := filepath.Rel(root, realCandidate)
			if containsSensitiveDir(rel) {
				return "", fmt.Errorf("%w: sensitive directory denied: %s", ErrPathDenied, requested)
			}
			return realCandidate, nil
		}
	}
	return "", fmt.Errorf("%w: path escapes workspace: %s", ErrPathDenied, requested)
}

// AtomicWrite writes data to path via temp file + rename in the same directory.
// Existing files keep their permission bits; new files use mode.
func AtomicWrite(path string, data []byte, mode os.FileMode) error {
	dir := filepath.Dir(path)
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return err
	}
	if info, err := os.Stat(path); err == nil {
		mode = info.Mode().Perm()
	}
	tmpFile, err := os.CreateTemp(dir, ".ruyi-tmp-*")
	if err != nil {
		return err
	}
	tmp := tmpFile.Name()
	if err := tmpFile.Chmod(mode); err != nil {
		_ = tmpFile.Close()
		_ = os.Remove(tmp)
		return err
	}
	if _, err := tmpFile.Write(data); err != nil {
		_ = tmpFile.Close()
		_ = os.Remove(tmp)
		return err
	}
	if err := tmpFile.Close(); err != nil {
		_ = os.Remove(tmp)
		return err
	}
	if err := os.Rename(tmp, path); err != nil {
		_ = os.Remove(tmp)
		return err
	}
	return nil
}
