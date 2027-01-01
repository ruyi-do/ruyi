package httpapi

import (
	"bufio"
	"context"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"time"
)

type ignoreRule struct {
	re      *regexp.Regexp
	negated bool
	dirOnly bool
}

type gitignoreMatcher struct {
	rules []ignoreRule
}

func globToRegexp(pattern string) string {
	var b strings.Builder
	for i := 0; i < len(pattern); i++ {
		c := pattern[i]
		switch c {
		case '*':
			if i+1 < len(pattern) && pattern[i+1] == '*' {
				i++
				if i+1 < len(pattern) && pattern[i+1] == '/' {
					i++
					b.WriteString("(?:.*/)?")
				} else {
					b.WriteString(".*")
				}
			} else {
				b.WriteString("[^/]*")
			}
		case '?':
			b.WriteString("[^/]")
		case '.', '+', '(', ')', '|', '^', '$', '{', '}', '[', ']', '\\':
			b.WriteString("\\")
			b.WriteRune(rune(c))
		default:
			b.WriteRune(rune(c))
		}
	}
	return b.String()
}

func parseGitignore(content string) *gitignoreMatcher {
	m := &gitignoreMatcher{}
	scanner := bufio.NewScanner(strings.NewReader(content))
	for scanner.Scan() {
		line := strings.TrimSpace(scanner.Text())
		if line == "" || strings.HasPrefix(line, "#") {
			continue
		}
		neg := false
		if strings.HasPrefix(line, "!") {
			neg = true
			line = strings.TrimSpace(line[1:])
		}
		if line == "" {
			continue
		}
		dirOnly := strings.HasSuffix(line, "/")
		line = strings.TrimSuffix(line, "/")
		anchored := strings.HasPrefix(line, "/")
		line = strings.TrimPrefix(line, "/")
		if line == "" {
			continue
		}
		hasSlash := strings.Contains(line, "/")
		var expr string
		if anchored || hasSlash {
			expr = "^" + globToRegexp(line)
		} else {
			expr = "(^|/)" + globToRegexp(line)
		}
		expr += "(/.*)?$"
		re, err := regexp.Compile(expr)
		if err != nil {
			continue
		}
		m.rules = append(m.rules, ignoreRule{re: re, negated: neg, dirOnly: dirOnly})
	}
	return m
}

func (m *gitignoreMatcher) ignored(relSlash string, isDir bool) bool {
	if m == nil || len(m.rules) == 0 || relSlash == "" {
		return false
	}
	ignored := false
	for _, r := range m.rules {
		if r.dirOnly && !isDir {
			// Match against ancestor directory prefixes without allocating Split/Join slices.
			matched := false
			for i := 0; i < len(relSlash); i++ {
				if relSlash[i] == '/' && r.re.MatchString(relSlash[:i]) {
					matched = true
					break
				}
			}
			if !matched {
				continue
			}
		} else if !r.re.MatchString(relSlash) {
			continue
		}
		ignored = !r.negated
	}
	return ignored
}

type workspaceFileItem struct {
	Path string `json:"path"`
	Name string `json:"name"`
}

func (s *Server) resolveQueryRoot(raw string) string {
	trimmed := strings.TrimSpace(raw)
	if trimmed != "" {
		return filepath.Clean(trimmed)
	}
	if len(s.defaultRoots) > 0 {
		return filepath.Clean(s.defaultRoots[0])
	}
	return ""
}

func isIgnoredDirName(name string) bool {
	switch name {
	case ".git", ".hg", ".svn", "node_modules", "build", "dist", "target",
		".dart_tool", ".probe-out", ".next", ".venv", "__pycache__", "Pods":
		return true
	default:
		return false
	}
}

func (s *Server) handleWorkspaceFiles(w http.ResponseWriter, r *http.Request) {
	root := s.resolveQueryRoot(r.URL.Query().Get("root"))
	if root == "" {
		writeJSON(w, http.StatusOK, map[string]any{"root": "", "files": []workspaceFileItem{}})
		return
	}
	info, err := os.Stat(root)
	if err != nil || !info.IsDir() {
		writeJSON(w, http.StatusOK, map[string]any{"root": root, "files": []workspaceFileItem{}})
		return
	}
	q := strings.ToLower(strings.TrimSpace(r.URL.Query().Get("q")))
	limit := 40
	if rawLim := strings.TrimSpace(r.URL.Query().Get("limit")); rawLim != "" {
		if n, err := strconv.Atoi(rawLim); err == nil && n > 0 && n <= 200 {
			limit = n
		}
	}
	var matcher *gitignoreMatcher
	if raw, err := os.ReadFile(filepath.Join(root, ".gitignore")); err == nil {
		matcher = parseGitignore(string(raw))
	}

	const maxScanned = 5000
	scanned := 0
	type scoredFile struct {
		item       workspaceFileItem
		namePrefix bool
	}
	var matches []scoredFile
	_ = filepath.WalkDir(root, func(path string, d fs.DirEntry, walkErr error) error {
		if walkErr != nil {
			return nil
		}
		rel, relErr := filepath.Rel(root, path)
		relSlash := ""
		if relErr == nil {
			relSlash = filepath.ToSlash(rel)
		}
		if d.IsDir() {
			if path != root && (isIgnoredDirName(d.Name()) || matcher.ignored(relSlash, true)) {
				return filepath.SkipDir
			}
			return nil
		}
		if matcher.ignored(relSlash, false) {
			return nil
		}
		scanned++
		if scanned > maxScanned {
			return filepath.SkipAll
		}
		if relErr != nil {
			return nil
		}
		if q == "" || strings.Contains(strings.ToLower(relSlash), q) {
			matches = append(matches, scoredFile{
				item: workspaceFileItem{
					Path: relSlash,
					Name: d.Name(),
				},
				namePrefix: q != "" && strings.HasPrefix(strings.ToLower(d.Name()), q),
			})
		}
		if q == "" && len(matches) >= limit*2 {
			return filepath.SkipAll
		}
		return nil
	})
	sort.Slice(matches, func(i, j int) bool {
		if matches[i].namePrefix != matches[j].namePrefix {
			return matches[i].namePrefix
		}
		if len(matches[i].item.Path) != len(matches[j].item.Path) {
			return len(matches[i].item.Path) < len(matches[j].item.Path)
		}
		return matches[i].item.Path < matches[j].item.Path
	})
	if len(matches) > limit {
		matches = matches[:limit]
	}
	files := make([]workspaceFileItem, len(matches))
	for i := range matches {
		files[i] = matches[i].item
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"root":  root,
		"files": files,
	})
}

type gitStatusFile struct {
	Path   string `json:"path"`
	Status string `json:"status"`
}

func (s *Server) handleWorkspaceGitStatus(w http.ResponseWriter, r *http.Request) {
	root := s.resolveQueryRoot(r.URL.Query().Get("root"))
	if root == "" {
		writeJSON(w, http.StatusOK, map[string]any{"isRepo": false, "branch": "", "dirty": false, "changedCount": 0, "files": []gitStatusFile{}})
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 2*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, "git", "-C", root, "status", "--porcelain=v1", "-b")
	out, err := cmd.Output()
	if err != nil {
		writeJSON(w, http.StatusOK, map[string]any{"isRepo": false, "branch": "", "dirty": false, "changedCount": 0, "files": []gitStatusFile{}})
		return
	}
	lines := strings.Split(strings.TrimRight(string(out), "\r\n"), "\n")
	branch := ""
	changed := 0
	files := make([]gitStatusFile, 0, len(lines))
	for i, line := range lines {
		if i == 0 && strings.HasPrefix(line, "## ") {
			header := strings.TrimPrefix(line, "## ")
			if idx := strings.Index(header, "..."); idx >= 0 {
				header = header[:idx]
			}
			if idx := strings.Index(header, " "); idx >= 0 {
				header = header[:idx]
			}
			branch = strings.TrimSpace(header)
			continue
		}
		if len(line) < 4 {
			continue
		}
		xy := strings.TrimSpace(line[:2])
		rawPath := strings.TrimSpace(line[3:])
		if idx := strings.Index(rawPath, " -> "); idx >= 0 {
			rawPath = strings.TrimSpace(rawPath[idx+4:])
		}
		rawPath = strings.Trim(rawPath, `"`)
		if rawPath == "" {
			continue
		}
		changed++
		files = append(files, gitStatusFile{
			Path:   filepath.ToSlash(rawPath),
			Status: xy,
		})
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"isRepo":       true,
		"branch":       branch,
		"dirty":        changed > 0,
		"changedCount": changed,
		"files":        files,
	})
}

var httpSensitiveSegments = map[string]bool{
	".git":   true,
	".ssh":   true,
	".aws":   true,
	".gnupg": true,
	".kube":  true,
	".ruyi":  true,
}

func pathHasPrefixDir(target, root string) bool {
	if target == root {
		return true
	}
	prefix := root
	if !strings.HasSuffix(prefix, string(filepath.Separator)) {
		prefix += string(filepath.Separator)
	}
	return strings.HasPrefix(target, prefix)
}

func pathContainsSensitiveDir(rel string) bool {
	start := 0
	for i := 0; i <= len(rel); i++ {
		if i == len(rel) || rel[i] == '/' || rel[i] == '\\' {
			if i > start {
				seg := rel[start:i]
				if seg[0] == '.' && httpSensitiveSegments[strings.ToLower(seg)] {
					return true
				}
			}
			start = i + 1
		}
	}
	return false
}

func resolveConfinedPath(roots []string, requested string, allowMissing bool) (string, error) {
	if requested == "" || strings.ContainsRune(requested, 0) {
		return "", errors.New("empty or null path")
	}
	if len(roots) == 0 {
		return "", errors.New("no workspace roots configured")
	}
	canonicalRoots := make([]string, 0, len(roots))
	for _, r := range roots {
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
			return "", fmt.Errorf("path denied: %w", err)
		}
		ancestor := filepath.Dir(candidate)
		suffix := []string{filepath.Base(candidate)}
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
				return "", errors.New("cannot resolve path ancestor")
			}
			suffix = append(suffix, filepath.Base(ancestor))
			ancestor = parent
		}
	}
	for _, root := range canonicalRoots {
		if pathHasPrefixDir(realCandidate, root) {
			rel, _ := filepath.Rel(root, realCandidate)
			if pathContainsSensitiveDir(rel) {
				return "", errors.New("access to sensitive directory is denied")
			}
			return realCandidate, nil
		}
	}
	return "", errors.New("path escapes workspace root")
}

func atomicWriteFile(path string, data []byte, perm os.FileMode) error {
	dir := filepath.Dir(path)
	tmp, err := os.CreateTemp(dir, ".ruyi-tmp-*")
	if err != nil {
		return err
	}
	tmpName := tmp.Name()
	cleanup := func() { _ = os.Remove(tmpName) }
	if _, err := tmp.Write(data); err != nil {
		_ = tmp.Close()
		cleanup()
		return err
	}
	if err := tmp.Chmod(perm); err != nil {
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

func (s *Server) resolveSafeWorkspacePath(rootRaw, relRaw string) (string, string, string) {
	allowed := s.defaultRoots
	if len(allowed) == 0 {
		return "", "", "no workspace root configured"
	}
	root := s.resolveQueryRoot(rootRaw)
	if root == "" {
		return "", "", "workspace root is required"
	}
	resolvedRoot, err := resolveConfinedPath(allowed, root, false)
	if err != nil {
		return "", "", "workspace root is outside allowed roots"
	}
	rel := strings.TrimSpace(relRaw)
	if rel == "" {
		return "", "", "path is required"
	}
	if filepath.IsAbs(rel) {
		return "", "", "path must be relative to workspace root"
	}
	target, err := resolveConfinedPath([]string{resolvedRoot}, rel, true)
	if err != nil {
		return "", "", err.Error()
	}
	cleanRel, relErr := filepath.Rel(resolvedRoot, target)
	if relErr != nil {
		return "", "", "path escapes workspace root"
	}
	return target, filepath.ToSlash(cleanRel), ""
}

func (s *Server) handleWorkspaceFileRead(w http.ResponseWriter, r *http.Request) {
	const defaultMaxReadBytes = 256 * 1024
	const hardMaxReadBytes = 2 * 1024 * 1024
	q := r.URL.Query()
	root := q.Get("root")
	relReq := q.Get("path")
	if strings.TrimSpace(relReq) == "" {
		writeError(w, http.StatusBadRequest, "INVALID_PATH", "path is required")
		return
	}
	maxBytes := defaultMaxReadBytes
	if rawMax := strings.TrimSpace(q.Get("maxBytes")); rawMax != "" {
		n, err := strconv.Atoi(rawMax)
		if err != nil || n <= 0 {
			writeError(w, http.StatusBadRequest, "INVALID_MAX_BYTES", "maxBytes must be a positive integer")
			return
		}
		if n > hardMaxReadBytes {
			n = hardMaxReadBytes
		}
		maxBytes = n
	}
	target, rel, msg := s.resolveSafeWorkspacePath(root, relReq)
	if msg != "" {
		writeError(w, http.StatusBadRequest, "INVALID_PATH", msg)
		return
	}
	info, err := os.Lstat(target)
	if err != nil {
		writeError(w, http.StatusNotFound, "NOT_FOUND", "file does not exist")
		return
	}
	if info.Mode()&os.ModeSymlink != 0 {
		writeError(w, http.StatusBadRequest, "SYMLINK_DENIED", "refusing to read symlink")
		return
	}
	if info.IsDir() {
		writeError(w, http.StatusBadRequest, "IS_DIRECTORY", "cannot read content of a directory")
		return
	}
	f, err := os.Open(target)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "READ_FAILED", err.Error())
		return
	}
	defer f.Close()
	buf, err := io.ReadAll(io.LimitReader(f, int64(maxBytes)+1))
	if err != nil {
		writeError(w, http.StatusInternalServerError, "READ_FAILED", err.Error())
		return
	}
	truncated := len(buf) > maxBytes
	if truncated {
		buf = buf[:maxBytes]
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"ok":        true,
		"path":      rel,
		"content":   string(buf),
		"truncated": truncated,
		"size":      info.Size(),
	})
}

func (s *Server) handleWorkspaceFileCreate(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Root    string `json:"root"`
		Path    string `json:"path"`
		IsDir   bool   `json:"isDir"`
		Content string `json:"content"`
	}
	if !decodeJSONBody(w, r, 1024*1024, &req, false) {
		return
	}
	target, rel, msg := s.resolveSafeWorkspacePath(req.Root, req.Path)
	if msg != "" {
		writeError(w, http.StatusBadRequest, "INVALID_PATH", msg)
		return
	}
	if _, err := os.Lstat(target); err == nil {
		writeError(w, http.StatusConflict, "ALREADY_EXISTS", "file or directory already exists")
		return
	}
	if req.IsDir {
		if err := os.MkdirAll(target, 0o755); err != nil {
			writeError(w, http.StatusInternalServerError, "CREATE_FAILED", err.Error())
			return
		}
	} else {
		if err := os.MkdirAll(filepath.Dir(target), 0o755); err != nil {
			writeError(w, http.StatusInternalServerError, "CREATE_FAILED", err.Error())
			return
		}
		if err := atomicWriteFile(target, []byte(req.Content), 0o644); err != nil {
			writeError(w, http.StatusInternalServerError, "CREATE_FAILED", err.Error())
			return
		}
	}
	writeJSON(w, http.StatusOK, map[string]any{"ok": true, "path": rel, "isDir": req.IsDir})
}

func (s *Server) handleWorkspaceFileWrite(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Root    string `json:"root"`
		Path    string `json:"path"`
		Content string `json:"content"`
	}
	if !decodeJSONBody(w, r, 2*1024*1024, &req, false) {
		return
	}
	target, rel, msg := s.resolveSafeWorkspacePath(req.Root, req.Path)
	if msg != "" {
		writeError(w, http.StatusBadRequest, "INVALID_PATH", msg)
		return
	}
	info, err := os.Lstat(target)
	if err != nil {
		writeError(w, http.StatusNotFound, "NOT_FOUND", "file does not exist")
		return
	}
	if info.Mode()&os.ModeSymlink != 0 {
		writeError(w, http.StatusBadRequest, "SYMLINK_DENIED", "refusing to overwrite symlink")
		return
	}
	if info.IsDir() {
		writeError(w, http.StatusBadRequest, "IS_DIRECTORY", "cannot write content to a directory")
		return
	}
	if err := atomicWriteFile(target, []byte(req.Content), info.Mode().Perm()); err != nil {
		writeError(w, http.StatusInternalServerError, "WRITE_FAILED", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"ok": true, "path": rel})
}

func (s *Server) handleWorkspaceFileRename(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Root string `json:"root"`
		From string `json:"from"`
		To   string `json:"to"`
	}
	if !decodeJSONBody(w, r, 16*1024, &req, false) {
		return
	}
	src, fromRel, msg := s.resolveSafeWorkspacePath(req.Root, req.From)
	if msg != "" {
		writeError(w, http.StatusBadRequest, "INVALID_PATH", msg)
		return
	}
	dst, toRel, msg := s.resolveSafeWorkspacePath(req.Root, req.To)
	if msg != "" {
		writeError(w, http.StatusBadRequest, "INVALID_PATH", msg)
		return
	}
	if _, err := os.Lstat(src); err != nil {
		writeError(w, http.StatusNotFound, "NOT_FOUND", "source path does not exist")
		return
	}
	if _, err := os.Lstat(dst); err == nil {
		writeError(w, http.StatusConflict, "ALREADY_EXISTS", "destination already exists")
		return
	}
	if err := os.MkdirAll(filepath.Dir(dst), 0o755); err != nil {
		writeError(w, http.StatusInternalServerError, "RENAME_FAILED", err.Error())
		return
	}
	if err := os.Rename(src, dst); err != nil {
		writeError(w, http.StatusInternalServerError, "RENAME_FAILED", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"ok": true, "from": fromRel, "to": toRel})
}

func (s *Server) handleWorkspaceFileDelete(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Root string `json:"root"`
		Path string `json:"path"`
	}
	if !decodeJSONBody(w, r, 16*1024, &req, false) {
		return
	}
	target, rel, msg := s.resolveSafeWorkspacePath(req.Root, req.Path)
	if msg != "" {
		writeError(w, http.StatusBadRequest, "INVALID_PATH", msg)
		return
	}
	if _, err := os.Lstat(target); err != nil {
		writeError(w, http.StatusNotFound, "NOT_FOUND", "path does not exist")
		return
	}
	if err := os.RemoveAll(target); err != nil {
		writeError(w, http.StatusInternalServerError, "DELETE_FAILED", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"ok": true, "path": rel})
}
