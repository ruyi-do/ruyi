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

func (s *ShadowGit) gitEnv(repoDir, worktree string, withIndex, optionalLocks bool) []string {
	optLock := "0"
	if optionalLocks {
		optLock = "1"
	}
	env := []string{
		"PATH=" + os.Getenv("PATH"),
		"GIT_CONFIG_NOSYSTEM=1",
		"GIT_CONFIG_GLOBAL=/dev/null",
		"GIT_TERMINAL_PROMPT=0",
		"GIT_OPTIONAL_LOCKS=" + optLock,
		"GIT_DIR=" + repoDir,
		"GIT_AUTHOR_NAME=ruyi",
		"GIT_AUTHOR_EMAIL=ruyi@localhost",
		"GIT_COMMITTER_NAME=ruyi",
		"GIT_COMMITTER_EMAIL=ruyi@localhost",
	}
	if withIndex {
		env = append(env, "GIT_WORK_TREE="+worktree, "GIT_INDEX_FILE="+filepath.Join(repoDir, "index"))
	}
	return env
}

func (s *ShadowGit) gitCmd(repoDir, worktree string, args []string, stdin []byte, withIndex bool) ([]byte, error) {
	return s.gitCmdOpt(repoDir, worktree, args, stdin, withIndex, false)
}

func (s *ShadowGit) gitCmdOpt(repoDir, worktree string, args []string, stdin []byte, withIndex, optionalLocks bool) ([]byte, error) {
	timeout := defaultGitTimeout
	if s.GitTimeout > 0 {
		timeout = s.GitTimeout
	}
	ctx, cancel := context.WithTimeout(context.Background(), timeout)
	defer cancel()
	cmd := exec.CommandContext(ctx, s.GitBinary, append([]string{"--git-dir", repoDir}, args...)...)
	cmd.Dir = worktree
	cmd.Env = s.gitEnv(repoDir, worktree, withIndex, optionalLocks)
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

const shadowRepoPerfConfig = `
[core]
	preloadIndex = true
	untrackedCache = true
	splitIndex = true
	fsync = none
[splitIndex]
	maxPercentChange = 20
	sharedIndexExpire = 1.hour
[feature]
	manyFiles = true
[index]
	version = 4
	skipHash = false
`

func (s *ShadowGit) ensureRepo(repoDir, realRoot string) error {
	if _, ok := s.initCache.Load(repoDir); ok {
		return nil
	}
	headPath := filepath.Join(repoDir, "HEAD")
	if _, err := os.Stat(headPath); os.IsNotExist(err) {
		if err := os.MkdirAll(repoDir, 0o700); err != nil {
			return err
		}
		if _, err := s.gitCmd(repoDir, realRoot, []string{"init", "--bare", repoDir}, nil, false); err != nil {
			return err
		}
	}
	// Point HEAD at refs/ruyi/shadow so `git status` compares index against the
	// latest shadow commit without needing a separate symbolic-ref subprocess.
	if headRaw, err := os.ReadFile(headPath); err != nil || strings.TrimSpace(string(headRaw)) != "ref: refs/ruyi/shadow" {
		_ = os.WriteFile(headPath, []byte("ref: refs/ruyi/shadow\n"), 0o600)
	}
	// Enable parallel preloadIndex, untrackedCache, splitIndex, and index v4
	// (with skipHash explicitly disabled to avoid the Git 2.54 splitIndex bug)
	// once per shadow repo to cut warm snapshot scans and delta writes on large
	// repositories.
	cfgPath := filepath.Join(repoDir, "config")
	if cfgRaw, err := os.ReadFile(cfgPath); err == nil && !strings.Contains(string(cfgRaw), "splitIndex") {
		f, fErr := os.OpenFile(cfgPath, os.O_APPEND|os.O_WRONLY, 0o600)
		if fErr == nil {
			_, _ = f.WriteString(shadowRepoPerfConfig)
			_ = f.Close()
		}
	}
	s.initCache.Store(repoDir, struct{}{})
	return nil
}

func (s *ShadowGit) readShadowRef(repoDir, realRoot string) string {
	if raw, err := os.ReadFile(filepath.Join(repoDir, "refs", "ruyi", "shadow")); err == nil {
		if oid := strings.TrimSpace(string(raw)); isValidOid(oid) {
			return oid
		}
	}
	parentBytes, parentErr := s.gitCmd(repoDir, realRoot, []string{"rev-parse", "--verify", "-q", "refs/ruyi/shadow"}, nil, false)
	if parentErr == nil {
		return strings.TrimSpace(string(parentBytes))
	}
	return ""
}

func writeShadowRefAtomic(repoDir, oid string) error {
	refPath := filepath.Join(repoDir, "refs", "ruyi", "shadow")
	refDir := filepath.Dir(refPath)
	if err := os.MkdirAll(refDir, 0o700); err != nil {
		return err
	}
	tmp, err := os.CreateTemp(refDir, ".shadow-ref-*")
	if err != nil {
		return err
	}
	tmpName := tmp.Name()
	if _, err := tmp.WriteString(oid + "\n"); err != nil {
		_ = tmp.Close()
		_ = os.Remove(tmpName)
		return err
	}
	if err := tmp.Close(); err != nil {
		_ = os.Remove(tmpName)
		return err
	}
	if err := os.Rename(tmpName, refPath); err != nil {
		_ = os.Remove(tmpName)
		return err
	}
	return nil
}

func (s *ShadowGit) commitIndex(repoDir, realRoot, parent, label string) (string, error) {
	treeBytes, err := s.gitCmd(repoDir, realRoot, []string{"write-tree"}, nil, true)
	if err != nil {
		return "", err
	}
	tree := strings.TrimSpace(string(treeBytes))
	oid, err := writeLooseCommit(repoDir, tree, parent, label)
	if err != nil {
		args := []string{"commit-tree", tree}
		if parent != "" {
			args = append(args, "-p", parent)
		}
		args = append(args, "-m", label)
		oidBytes, cErr := s.gitCmd(repoDir, realRoot, args, nil, false)
		if cErr != nil {
			return "", cErr
		}
		oid = strings.TrimSpace(string(oidBytes))
	}
	if err := writeShadowRefAtomic(repoDir, oid); err != nil {
		updArgs := []string{"update-ref", "refs/ruyi/shadow", oid}
		if parent != "" {
			updArgs = append(updArgs, parent)
		}
		if _, uErr := s.gitCmd(repoDir, realRoot, updArgs, nil, false); uErr != nil {
			return "", uErr
		}
	}
	return oid, nil
}

// CreateSnapshot updates the persistent shadow index and commits refs/ruyi/shadow.
func (s *ShadowGit) CreateSnapshot(sessionID, worktree string, label string) (string, error) {
	realRoot, err := filepath.EvalSymlinks(worktree)
	if err != nil {
		return "", err
	}
	repoDir := s.repoDir(sessionID, realRoot)
	if err := s.ensureRepo(repoDir, realRoot); err != nil {
		return "", err
	}
	indexFile := filepath.Join(repoDir, "index")
	_, idxErr := os.Stat(indexFile)
	isNew := os.IsNotExist(idxErr)

	var toAdd, toRemove []string
	indexDirty := false

	if isNew {
		listed, err := s.gitCmd(repoDir, realRoot, []string{"ls-files", "--others", "--exclude-standard", "-z"}, nil, true)
		if err != nil {
			return "", err
		}
		rawList := strings.Split(string(listed), "\x00")
		seen := make(map[string]bool, len(rawList))
		candidates := make([]string, 0, len(rawList))
		for _, raw := range rawList {
			if raw == "" || seen[raw] {
				continue
			}
			seen[raw] = true
			safe, ok := safeRelPath(raw)
			if !ok {
				continue
			}
			candidates = append(candidates, safe)
		}
		// Large cold snapshots stream into one packfile via `git fast-import`
		// with parallel Go readers and a direct stat-populated DIRC index,
		// avoiding tens of thousands of loose object files and APFS metadata thrash.
		const fastImportThreshold = 64
		if len(candidates) > fastImportThreshold {
			return s.createColdSnapshotFastImport(repoDir, realRoot, label, candidates)
		}
		if _, err := s.gitCmd(repoDir, realRoot, []string{"read-tree", "--empty"}, nil, true); err != nil {
			return "", err
		}
		_, _ = s.gitCmd(repoDir, realRoot, []string{"update-index", "--index-version", "4", "--untracked-cache"}, nil, true)
		for _, safe := range candidates {
			full := filepath.Join(realRoot, safe)
			info, lErr := os.Lstat(full)
			if lErr != nil || info.IsDir() || (info.Mode()&os.ModeSymlink == 0 && info.Size() > s.MaxFileBytes) {
				continue
			}
			toAdd = append(toAdd, safe)
		}
	} else {
		// Warm path: `git status --porcelain=v1 -z -uall --no-renames` leverages
		// multi-threaded preloadIndex and untrackedCache, avoiding single-threaded
		// full-tree stat scans in `git ls-files`. Enable GIT_OPTIONAL_LOCKS on our
		// private shadow repo so refreshed untrackedCache state is persisted.
		statusOut, err := s.gitCmdOpt(repoDir, realRoot, []string{"status", "--porcelain=v1", "-z", "-uall", "--no-renames"}, nil, true, true)
		if err != nil {
			return "", err
		}
		seen := map[string]bool{}
		for _, entry := range strings.Split(string(statusOut), "\x00") {
			if len(entry) < 4 || entry[2] != ' ' {
				continue
			}
			x, y := entry[0], entry[1]
			raw := entry[3:]
			safe, ok := safeRelPath(raw)
			if !ok || seen[safe] {
				continue
			}
			seen[safe] = true
			full := filepath.Join(realRoot, safe)
			info, lErr := os.Lstat(full)
			skipOrOversize := lErr != nil || info.IsDir() || (info.Mode()&os.ModeSymlink == 0 && info.Size() > s.MaxFileBytes)
			if x == '?' && y == '?' {
				if !skipOrOversize {
					toAdd = append(toAdd, safe)
				}
				continue
			}
			if skipOrOversize {
				toRemove = append(toRemove, safe)
				continue
			}
			if y != ' ' {
				toAdd = append(toAdd, safe)
			} else if x != ' ' {
				indexDirty = true
			}
		}
	}

	if len(toRemove) > 0 {
		if _, err := s.gitCmd(repoDir, realRoot, []string{"update-index", "--force-remove", "-z", "--stdin"}, []byte(strings.Join(toRemove, "\x00")+"\x00"), true); err != nil {
			return "", err
		}
	}
	if len(toAdd) > 0 {
		if _, err := s.gitCmd(repoDir, realRoot, []string{"update-index", "--add", "--replace", "-z", "--stdin"}, []byte(strings.Join(toAdd, "\x00")+"\x00"), true); err != nil {
			return "", err
		}
	}
	parent := s.readShadowRef(repoDir, realRoot)
	if !isNew && len(toAdd) == 0 && len(toRemove) == 0 && !indexDirty && parent != "" {
		return parent, nil
	}
	return s.commitIndex(repoDir, realRoot, parent, label)
}

// CreateSnapshotPaths updates only the specified paths in the persistent shadow
// index and commits refs/ruyi/shadow, avoiding a full-worktree scan when the
// caller knows the exact set of controlled mutations (e.g. fs.write/edit/patch).
// Falls back to CreateSnapshot if the shadow repo or index is not initialized.
func (s *ShadowGit) CreateSnapshotPaths(sessionID, worktree, label string, paths []string) (string, error) {
	realRoot, err := filepath.EvalSymlinks(worktree)
	if err != nil {
		return "", err
	}
	repoDir := s.repoDir(sessionID, realRoot)
	if err := s.ensureRepo(repoDir, realRoot); err != nil {
		return "", err
	}
	if _, err := os.Stat(filepath.Join(repoDir, "index")); os.IsNotExist(err) {
		return s.CreateSnapshot(sessionID, worktree, label)
	}
	parent := s.readShadowRef(repoDir, realRoot)
	if parent == "" {
		return s.CreateSnapshot(sessionID, worktree, label)
	}
	if len(paths) == 0 {
		return parent, nil
	}
	var toAdd, toRemove []string
	seen := make(map[string]bool, len(paths))
	for _, raw := range paths {
		rel := raw
		if filepath.IsAbs(rel) {
			r, rErr := filepath.Rel(realRoot, rel)
			if rErr != nil {
				return "", fmt.Errorf("%w: %s", ErrPathDenied, raw)
			}
			rel = filepath.ToSlash(r)
		}
		safe, ok := safeRelPath(rel)
		if !ok {
			return "", fmt.Errorf("%w: %s", ErrPathDenied, raw)
		}
		if seen[safe] {
			continue
		}
		seen[safe] = true
		full := filepath.Join(realRoot, safe)
		info, lErr := os.Lstat(full)
		if lErr != nil || info.IsDir() || (info.Mode()&os.ModeSymlink == 0 && info.Size() > s.MaxFileBytes) {
			toRemove = append(toRemove, safe)
			continue
		}
		toAdd = append(toAdd, safe)
	}
	if len(toRemove) == 0 && len(toAdd) == 0 {
		return parent, nil
	}
	if len(toRemove) > 0 {
		if _, err := s.gitCmd(repoDir, realRoot, []string{"update-index", "--force-remove", "-z", "--stdin"}, []byte(strings.Join(toRemove, "\x00")+"\x00"), true); err != nil {
			return "", err
		}
	}
	if len(toAdd) > 0 {
		if _, err := s.gitCmd(repoDir, realRoot, []string{"update-index", "--add", "--replace", "-z", "--stdin"}, []byte(strings.Join(toAdd, "\x00")+"\x00"), true); err != nil {
			return "", err
		}
	}
	return s.commitIndex(repoDir, realRoot, parent, label)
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
	verifiedDirs := make(map[string]bool, 8)
	ensureDir := func(target string) error {
		dir := filepath.Dir(target)
		if verifiedDirs[dir] {
			return nil
		}
		// Check nearest existing ancestor BEFORE MkdirAll so symlink escape cannot mkdir outside root.
		if cErr := confinedAncestor(realRoot, target); cErr != nil {
			return cErr
		}
		if err := os.MkdirAll(dir, 0o755); err != nil {
			return err
		}
		verifiedDirs[dir] = true
		return nil
	}
	for _, rel := range safePaths {
		target := filepath.Join(realRoot, rel)
		ent, exists := entries[rel]
		if !exists {
			if info, lErr := os.Lstat(target); lErr == nil {
				if !verifiedDirs[filepath.Dir(target)] {
					if cErr := confinedAncestor(realRoot, target); cErr != nil {
						return restored, deleted, fmt.Errorf("%w: %s", cErr, rel)
					}
					verifiedDirs[filepath.Dir(target)] = true
				}
				var rmErr error
				if info.IsDir() {
					rmErr = os.RemoveAll(target)
					if rmErr == nil {
						clear(verifiedDirs)
					}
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
		if err := ensureDir(target); err != nil {
			if errors.Is(err, ErrPathDenied) {
				return restored, deleted, fmt.Errorf("%w: %s", err, rel)
			}
			return restored, deleted, err
		}
		blobData := blobs[ent.blobOid]
		if ent.mode == "120000" {
			if info, lErr := os.Lstat(target); lErr == nil {
				if info.IsDir() {
					_ = os.RemoveAll(target)
				} else {
					_ = os.Remove(target)
				}
			}
			if err := os.Symlink(string(blobData), target); err != nil {
				return restored, deleted, err
			}
			// Replacing a path with a symlink can redirect previously verified
			// descendant directory paths outside the workspace.
			clear(verifiedDirs)
		} else {
			if info, lErr := os.Lstat(target); lErr == nil && info.IsDir() {
				_ = os.RemoveAll(target)
			}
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
