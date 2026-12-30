package snapshot

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"time"
	"unicode/utf8"
)

const (
	DefaultMaxFileBytes int64 = 5 * 1024 * 1024
	defaultGitTimeout         = 30 * time.Second
)

var ErrPathDenied = errors.New("PATH_DENIED")

type ShadowGit struct {
	RootDir      string
	MaxFileBytes int64
	GitBinary    string
	WorktreeRoot string
	// GitTimeout overrides defaultGitTimeout per git invocation when > 0.
	// Zero keeps the 30s safety bound; the opt-in 100k-file benchmark raises
	// it to time a cold snapshot whose git add exceeds that bound.
	GitTimeout time.Duration
	initCache  sync.Map
}

func New(rootDir string) *ShadowGit {
	sg := &ShadowGit{
		RootDir:      rootDir,
		MaxFileBytes: DefaultMaxFileBytes,
		GitBinary:    "git",
	}
	if rootDir != "" {
		sg.WorktreeRoot = filepath.Join(filepath.Dir(rootDir), "worktrees")
	}
	return sg
}

func safeRelPath(raw string) (string, bool) {
	if raw == "" || strings.ContainsRune(raw, 0) || raw[0] == '/' || raw[0] == '\\' {
		return "", false
	}
	// Fast path: clean forward-slash relative path without backslashes, double slashes, or dot-dot.
	needsNorm := false
	segStart := 0
	for i := 0; i <= len(raw); i++ {
		if i < len(raw) && raw[i] == '\\' {
			needsNorm = true
			break
		}
		if i == len(raw) || raw[i] == '/' {
			seg := raw[segStart:i]
			if seg == "" || seg == ".." || strings.EqualFold(seg, ".git") {
				if seg == ".." || strings.EqualFold(seg, ".git") {
					return "", false
				}
				needsNorm = true
				break
			}
			segStart = i + 1
		}
	}
	if !needsNorm {
		return raw, true
	}
	parts := strings.FieldsFunc(raw, func(r rune) bool { return r == '/' || r == '\\' })
	if len(parts) == 0 {
		return "", false
	}
	for _, p := range parts {
		if p == ".." || p == "" || strings.EqualFold(p, ".git") {
			return "", false
		}
	}
	return strings.Join(parts, "/"), true
}

func (s *ShadowGit) repoDir(sessionID, worktree string) string {
	sum := sha256.Sum256([]byte(sessionID + "\x00" + worktree))
	return filepath.Join(s.RootDir, hex.EncodeToString(sum[:])[:32])
}

func (s *ShadowGit) gitCmd(repoDir, worktree string, args []string, stdin []byte, withIndex bool) ([]byte, error) {
	timeout := defaultGitTimeout
	if s.GitTimeout > 0 {
		timeout = s.GitTimeout
	}
	ctx, cancel := context.WithTimeout(context.Background(), timeout)
	defer cancel()
	cmd := exec.CommandContext(ctx, s.GitBinary, append([]string{"--git-dir", repoDir}, args...)...)
	cmd.Dir = worktree
	env := []string{
		"PATH=" + os.Getenv("PATH"),
		"GIT_CONFIG_NOSYSTEM=1",
		"GIT_CONFIG_GLOBAL=/dev/null",
		"GIT_TERMINAL_PROMPT=0",
		"GIT_OPTIONAL_LOCKS=0",
		"GIT_DIR=" + repoDir,
		"GIT_AUTHOR_NAME=ruyi",
		"GIT_AUTHOR_EMAIL=ruyi@localhost",
		"GIT_COMMITTER_NAME=ruyi",
		"GIT_COMMITTER_EMAIL=ruyi@localhost",
	}
	if withIndex {
		env = append(env, "GIT_WORK_TREE="+worktree, "GIT_INDEX_FILE="+filepath.Join(repoDir, "index"))
	}
	cmd.Env = env
	if stdin != nil {
		cmd.Stdin = bytes.NewReader(stdin)
	}
	var stdout, stderr bytes.Buffer
	cmd.Stdout = &stdout
	cmd.Stderr = &stderr
	if err := cmd.Run(); err != nil {
		return stdout.Bytes(), fmt.Errorf("git %s failed: %s", args[0], strings.TrimSpace(stderr.String()))
	}
	return stdout.Bytes(), nil
}

// CreateSnapshot updates the persistent shadow index and commits refs/ruyi/shadow.
func (s *ShadowGit) CreateSnapshot(sessionID, worktree string, label string) (string, error) {
	realRoot, err := filepath.EvalSymlinks(worktree)
	if err != nil {
		return "", err
	}
	repoDir := s.repoDir(sessionID, realRoot)
	if _, ok := s.initCache.Load(repoDir); !ok {
		if _, err := os.Stat(filepath.Join(repoDir, "HEAD")); os.IsNotExist(err) {
			if err := os.MkdirAll(repoDir, 0o700); err != nil {
				return "", err
			}
			if _, err := s.gitCmd(repoDir, realRoot, []string{"init", "--bare", repoDir}, nil, false); err != nil {
				return "", err
			}
		}
		s.initCache.Store(repoDir, struct{}{})
	}
	indexFile := filepath.Join(repoDir, "index")
	_, idxErr := os.Stat(indexFile)
	isNew := os.IsNotExist(idxErr)
	if isNew {
		if _, err := s.gitCmd(repoDir, realRoot, []string{"read-tree", "--empty"}, nil, true); err != nil {
			return "", err
		}
	}
	listed, err := s.gitCmd(repoDir, realRoot, []string{"ls-files", "--modified", "--deleted", "--others", "--exclude-standard", "-z"}, nil, true)
	if err != nil {
		return "", err
	}
	var toAdd, toRemove []string
	seen := map[string]bool{}
	for _, raw := range strings.Split(string(listed), "\x00") {
		if raw == "" || seen[raw] {
			continue
		}
		seen[raw] = true
		safe, ok := safeRelPath(raw)
		if !ok {
			continue
		}
		full := filepath.Join(realRoot, safe)
		info, lErr := os.Lstat(full)
		if lErr != nil || info.IsDir() || (info.Mode()&os.ModeSymlink == 0 && info.Size() > s.MaxFileBytes) {
			if !isNew {
				toRemove = append(toRemove, safe)
			}
			continue
		}
		toAdd = append(toAdd, safe)
	}
	if len(toRemove) > 0 {
		if _, err := s.gitCmd(repoDir, realRoot, []string{"update-index", "--force-remove", "-z", "--stdin"}, []byte(strings.Join(toRemove, "\x00")+"\x00"), true); err != nil {
			return "", err
		}
	}
	if len(toAdd) > 0 {
		if _, err := s.gitCmd(repoDir, realRoot, []string{"add", "-f", "--pathspec-from-file=-", "--pathspec-file-nul"}, []byte(strings.Join(toAdd, "\x00")+"\x00"), true); err != nil {
			return "", err
		}
	}
	parentBytes, parentErr := s.gitCmd(repoDir, realRoot, []string{"rev-parse", "--verify", "-q", "refs/ruyi/shadow"}, nil, false)
	parent := ""
	if parentErr == nil {
		parent = strings.TrimSpace(string(parentBytes))
	}
	if !isNew && len(toAdd) == 0 && len(toRemove) == 0 && parent != "" {
		return parent, nil
	}
	treeBytes, err := s.gitCmd(repoDir, realRoot, []string{"write-tree"}, nil, true)
	if err != nil {
		return "", err
	}
	tree := strings.TrimSpace(string(treeBytes))
	args := []string{"commit-tree", tree}
	if parent != "" {
		args = append(args, "-p", parent)
	}
	args = append(args, "-m", label)
	oidBytes, err := s.gitCmd(repoDir, realRoot, args, nil, false)
	if err != nil {
		return "", err
	}
	oid := strings.TrimSpace(string(oidBytes))
	updArgs := []string{"update-ref", "refs/ruyi/shadow", oid}
	if parent != "" {
		updArgs = append(updArgs, parent)
	}
	if _, err := s.gitCmd(repoDir, realRoot, updArgs, nil, false); err != nil {
		return "", err
	}
	return oid, nil
}

// DiffPaths returns paths that differ between two shadow commits.
func (s *ShadowGit) DiffPaths(sessionID, worktree, fromOid, toOid string) ([]string, error) {
	if !isValidOid(fromOid) || !isValidOid(toOid) {
		return nil, fmt.Errorf("invalid snapshot oid")
	}
	realRoot, err := filepath.EvalSymlinks(worktree)
	if err != nil {
		return nil, err
	}
	repoDir := s.repoDir(sessionID, realRoot)
	out, err := s.gitCmd(repoDir, realRoot, []string{"diff", "--name-only", "-z", fromOid, toOid}, nil, false)
	if err != nil {
		return nil, err
	}
	paths := []string{}
	seen := map[string]bool{}
	for _, raw := range strings.Split(string(out), "\x00") {
		if raw == "" || seen[raw] {
			continue
		}
		safe, ok := safeRelPath(raw)
		if !ok {
			continue
		}
		seen[safe] = true
		paths = append(paths, safe)
	}
	return paths, nil
}

func isValidOid(oid string) bool {
	if len(oid) < 7 || len(oid) > 64 {
		return false
	}
	for i := 0; i < len(oid); i++ {
		c := oid[i]
		if !((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F')) {
			return false
		}
	}
	return true
}

// DiffUnified returns a bounded unified diff between two shadow commits.
func (s *ShadowGit) DiffUnified(sessionID, worktree, fromOid, toOid string, maxBytes int) (string, bool, error) {
	if !isValidOid(fromOid) || !isValidOid(toOid) {
		return "", false, fmt.Errorf("invalid snapshot oid")
	}
	if maxBytes <= 0 {
		maxBytes = 1 << 20
	}
	realRoot, err := filepath.EvalSymlinks(worktree)
	if err != nil {
		return "", false, err
	}
	repoDir := s.repoDir(sessionID, realRoot)
	out, err := s.gitCmd(repoDir, realRoot, []string{"diff", "--no-color", "--no-ext-diff", fromOid, toOid}, nil, false)
	if err != nil {
		return "", false, err
	}
	if len(out) > maxBytes {
		cut := maxBytes
		for cut > 0 && !utf8.RuneStart(out[cut]) {
			cut--
		}
		return string(out[:cut]), true, nil
	}
	return string(out), false, nil
}

// confinedAncestor verifies the nearest existing ancestor of target resolves inside realRoot.
func confinedAncestor(realRoot, target string) error {
	prefix := realRoot + string(filepath.Separator)
	ancestor := filepath.Dir(target)
	for ancestor != realRoot {
		if _, statErr := os.Stat(ancestor); statErr == nil {
			break
		}
		parent := filepath.Dir(ancestor)
		if parent == ancestor {
			break
		}
		ancestor = parent
	}
	ancReal, aErr := filepath.EvalSymlinks(ancestor)
	if aErr != nil || (ancReal != realRoot && !strings.HasPrefix(ancReal, prefix)) {
		return fmt.Errorf("%w: restore escapes workspace", ErrPathDenied)
	}
	return nil
}

type treeEntry struct {
	mode    string
	blobOid string
}

// batchReadBlobs fetches unique git blob OIDs via a single `git cat-file --batch` invocation.
func (s *ShadowGit) batchReadBlobs(repoDir, worktree string, oids []string) (map[string][]byte, error) {
	out := make(map[string][]byte, len(oids))
	if len(oids) == 0 {
		return out, nil
	}
	stdin := strings.Join(oids, "\n") + "\n"
	raw, err := s.gitCmd(repoDir, worktree, []string{"cat-file", "--batch"}, []byte(stdin), false)
	if err != nil {
		return nil, err
	}
	pos := 0
	for _, wantOid := range oids {
		nl := bytes.IndexByte(raw[pos:], '\n')
		if nl < 0 {
			return nil, fmt.Errorf("cat-file batch truncated for %s", wantOid)
		}
		header := string(raw[pos : pos+nl])
		pos += nl + 1
		fields := strings.Split(header, " ")
		if len(fields) < 3 || fields[1] != "blob" {
			return nil, fmt.Errorf("cat-file batch missing blob %s: %s", wantOid, header)
		}
		size, err := strconv.Atoi(fields[2])
		if err != nil || size < 0 || pos+size > len(raw) {
			return nil, fmt.Errorf("cat-file batch invalid size for %s: %s", wantOid, header)
		}
		data := make([]byte, size)
		copy(data, raw[pos:pos+size])
		out[wantOid] = data
		pos += size
		if pos < len(raw) && raw[pos] == '\n' {
			pos++
		}
	}
	return out, nil
}

// RestorePaths restores only requested paths safely (dangling symlink delete,
// ancestor realpath check before MkdirAll/delete, dir replacement) using batched
// ls-tree and cat-file calls (2 git subprocesses regardless of path count).
func (s *ShadowGit) RestorePaths(sessionID, worktree, repoOid string, paths []string) (restored, deleted []string, err error) {
	if !isValidOid(repoOid) {
		return nil, nil, fmt.Errorf("invalid snapshot oid")
	}
	if len(paths) == 0 {
		return nil, nil, nil
	}
	realRoot, err := filepath.EvalSymlinks(worktree)
	if err != nil {
		return nil, nil, err
	}
	safePaths := make([]string, 0, len(paths))
	for _, raw := range paths {
		rel, ok := safeRelPath(raw)
		if !ok {
			return nil, nil, fmt.Errorf("%w: %s", ErrPathDenied, raw)
		}
		safePaths = append(safePaths, rel)
	}
	repoDir := s.repoDir(sessionID, realRoot)
	lsArgs := append([]string{"ls-tree", "-z", repoOid, "--"}, safePaths...)
	lsOut, err := s.gitCmd(repoDir, realRoot, lsArgs, nil, false)
	if err != nil {
		return nil, nil, err
	}
	entries := make(map[string]treeEntry, len(safePaths))
	var uniqueOids []string
	seenOid := make(map[string]bool, len(safePaths))
	for _, entry := range strings.Split(string(lsOut), "\x00") {
		if entry == "" {
			continue
		}
		tab := strings.IndexByte(entry, '\t')
		if tab < 0 {
			continue
		}
		rel := entry[tab+1:]
		fields := strings.Split(entry[:tab], " ")
		if len(fields) == 3 && fields[1] == "blob" {
			entries[rel] = treeEntry{mode: fields[0], blobOid: fields[2]}
			if !seenOid[fields[2]] {
				seenOid[fields[2]] = true
				uniqueOids = append(uniqueOids, fields[2])
			}
		}
	}
	blobs, err := s.batchReadBlobs(repoDir, realRoot, uniqueOids)
	if err != nil {
		return nil, nil, err
	}
	for _, rel := range safePaths {
		target := filepath.Join(realRoot, rel)
		ent, exists := entries[rel]
		if !exists {
			if info, lErr := os.Lstat(target); lErr == nil {
				if cErr := confinedAncestor(realRoot, target); cErr != nil {
					return restored, deleted, fmt.Errorf("%w: %s", cErr, rel)
				}
				var rmErr error
				if info.IsDir() {
					rmErr = os.RemoveAll(target)
				} else {
					rmErr = os.Remove(target)
				}
				if rmErr != nil {
					return restored, deleted, rmErr
				}
				deleted = append(deleted, rel)
			}
			continue
		}
		// Check nearest existing ancestor BEFORE MkdirAll so symlink escape cannot mkdir outside root.
		if cErr := confinedAncestor(realRoot, target); cErr != nil {
			return restored, deleted, fmt.Errorf("%w: %s", cErr, rel)
		}
		if err := os.MkdirAll(filepath.Dir(target), 0o755); err != nil {
			return restored, deleted, err
		}
		blobData := blobs[ent.blobOid]
		if info, lErr := os.Lstat(target); lErr == nil {
			if info.IsDir() {
				_ = os.RemoveAll(target)
			} else {
				_ = os.Remove(target)
			}
		}
		if ent.mode == "120000" {
			if err := os.Symlink(string(blobData), target); err != nil {
				return restored, deleted, err
			}
		} else {
			perm := os.FileMode(0o644)
			if ent.mode == "100755" {
				perm = 0o755
			}
			tmpFile, err := os.CreateTemp(filepath.Dir(target), ".ruyi-restore-*")
			if err != nil {
				return restored, deleted, err
			}
			tmpName := tmpFile.Name()
			if err := tmpFile.Chmod(perm); err != nil {
				_ = tmpFile.Close()
				_ = os.Remove(tmpName)
				return restored, deleted, err
			}
			if _, err := tmpFile.Write(blobData); err != nil {
				_ = tmpFile.Close()
				_ = os.Remove(tmpName)
				return restored, deleted, err
			}
			if err := tmpFile.Close(); err != nil {
				_ = os.Remove(tmpName)
				return restored, deleted, err
			}
			if err := os.Rename(tmpName, target); err != nil {
				_ = os.Remove(tmpName)
				return restored, deleted, err
			}
		}
		restored = append(restored, rel)
	}
	return restored, deleted, nil
}
