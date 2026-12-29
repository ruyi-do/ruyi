package httpapi

import (
	"bufio"
	"context"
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

func (s *Server) handleWorkspaceGitStatus(w http.ResponseWriter, r *http.Request) {
	root := s.resolveQueryRoot(r.URL.Query().Get("root"))
	if root == "" {
		writeJSON(w, http.StatusOK, map[string]any{"isRepo": false, "branch": "", "dirty": false, "changedCount": 0})
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 2*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, "git", "-C", root, "status", "--porcelain=v1", "-b")
	out, err := cmd.Output()
	if err != nil {
		writeJSON(w, http.StatusOK, map[string]any{"isRepo": false, "branch": "", "dirty": false, "changedCount": 0})
		return
	}
	lines := strings.Split(strings.TrimSpace(string(out)), "\n")
	branch := ""
	changed := 0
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
		if strings.TrimSpace(line) != "" {
			changed++
		}
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"isRepo":       true,
		"branch":       branch,
		"dirty":        changed > 0,
		"changedCount": changed,
	})
}
