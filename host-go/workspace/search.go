package workspace

import (
	"bytes"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
)

// Search result budgets keep model-visible output bounded (§12.4).
const (
	MaxListDirEntries = 200
	MaxGlobResults    = 200
	MaxGrepMatches    = 100
	MaxSearchBytes    = 64 * 1024
	MaxGrepFileBytes  = 2 * 1024 * 1024
)

var ErrInvalidPattern = errors.New("INVALID_PATTERN")

// ignoreRule is one parsed line of a .gitignore file (best-effort git subset:
// comments, negation, trailing-slash directories, leading-slash anchors, * ? **).
type ignoreRule struct {
	base    string // slash path of the directory holding .gitignore ("" = root)
	re      *regexp.Regexp
	negate  bool
	dirOnly bool
}

func (r ignoreRule) match(rel string, isDir bool) bool {
	if r.dirOnly && !isDir {
		return false
	}
	sub := rel
	if r.base != "" {
		prefix := r.base + "/"
		if !strings.HasPrefix(rel, prefix) {
			return false
		}
		sub = rel[len(prefix):]
	}
	return r.re.MatchString(sub)
}

// globPatternToRegexp translates a path glob (supporting **, * and ?) to a regexp.
func globPatternToRegexp(pat string) string {
	var b strings.Builder
	for i := 0; i < len(pat); {
		switch pat[i] {
		case '*':
			if i+1 < len(pat) && pat[i+1] == '*' {
				if i+2 < len(pat) && pat[i+2] == '/' {
					b.WriteString("(?:.*/)?")
					i += 3
				} else {
					b.WriteString(".*")
					i += 2
				}
			} else {
				b.WriteString("[^/]*")
				i++
			}
		case '?':
			b.WriteString("[^/]")
			i++
		default:
			b.WriteString(regexp.QuoteMeta(string(pat[i])))
			i++
		}
	}
	return b.String()
}

func compileIgnorePattern(raw, base string) (ignoreRule, bool) {
	line := strings.TrimSpace(raw)
	if line == "" || strings.HasPrefix(line, "#") {
		return ignoreRule{}, false
	}
	negate := false
	if strings.HasPrefix(line, "!") {
		negate = true
		line = line[1:]
	}
	dirOnly := false
	if strings.HasSuffix(line, "/") {
		dirOnly = true
		line = strings.TrimSuffix(line, "/")
	}
	anchored := strings.HasPrefix(line, "/")
	if anchored {
		line = strings.TrimPrefix(line, "/")
	}
	if strings.Contains(line, "/") {
		anchored = true
	}
	if line == "" {
		return ignoreRule{}, false
	}
	body := globPatternToRegexp(line)
	if anchored {
		body = "^" + body + "$"
	} else {
		body = "(?:^|/)" + body + "$"
	}
	re, err := regexp.Compile(body)
	if err != nil {
		return ignoreRule{}, false
	}
	return ignoreRule{base: base, re: re, negate: negate, dirOnly: dirOnly}, true
}

func loadGitignore(dir, relBase string, parent []ignoreRule) []ignoreRule {
	data, err := os.ReadFile(filepath.Join(dir, ".gitignore"))
	if err != nil {
		return parent
	}
	out := append([]ignoreRule{}, parent...)
	for _, line := range strings.Split(string(data), "\n") {
		if r, ok := compileIgnorePattern(strings.TrimRight(line, "\r"), relBase); ok {
			out = append(out, r)
		}
	}
	return out
}

func isIgnored(rules []ignoreRule, rel string, isDir bool) bool {
	ignored := false
	for _, r := range rules {
		if r.match(rel, isDir) {
			ignored = !r.negate
		}
	}
	return ignored
}

type searchEntry struct {
	rel  string // slash-separated path relative to the workspace root
	abs  string
	dir  bool
	size int64
}

// walkSearchEntries returns every non-ignored regular file and directory at or
// below base, skipping sensitive directories and symlinks. Results are sorted by
// relative path so callers stay deterministic.
func walkSearchEntries(root, base string) ([]searchEntry, bool) {
	rootClean := filepath.Clean(root)
	baseClean := filepath.Clean(base)
	var out []searchEntry
	truncated := false
	visited := 0
	const maxVisited = 20000

	relBase := ""
	if baseClean != rootClean {
		r, err := filepath.Rel(rootClean, baseClean)
		if err != nil || r == ".." || strings.HasPrefix(r, ".."+string(filepath.Separator)) {
			return nil, true
		}
		relBase = filepath.ToSlash(r)
	}

	var walk func(dirAbs, relDir string, rules []ignoreRule)
	walk = func(dirAbs, relDir string, rules []ignoreRule) {
		if truncated {
			return
		}
		rules = loadGitignore(dirAbs, relDir, rules)
		ents, err := os.ReadDir(dirAbs)
		if err != nil {
			return
		}
		for _, ent := range ents {
			if truncated {
				return
			}
			visited++
			if visited > maxVisited {
				truncated = true
				return
			}
			name := ent.Name()
			rel := name
			if relDir != "" {
				rel = relDir + "/" + name
			}
			if containsSensitiveDir(rel) {
				continue
			}
			if ent.Type()&os.ModeSymlink != 0 {
				continue
			}
			isDir := ent.IsDir()
			if isIgnored(rules, rel, isDir) {
				continue
			}
			abs := filepath.Join(dirAbs, name)
			if isDir {
				out = append(out, searchEntry{rel: rel, abs: abs, dir: true})
				walk(abs, rel, rules)
			} else if ent.Type().IsRegular() {
				info, ierr := ent.Info()
				if ierr != nil {
					continue
				}
				out = append(out, searchEntry{rel: rel, abs: abs, size: info.Size()})
			}
		}
	}
	walk(baseClean, relBase, nil)
	sort.Slice(out, func(i, j int) bool { return out[i].rel < out[j].rel })
	return out, truncated
}

func relFromBase(relBase, rel string) string {
	if relBase == "" {
		return rel
	}
	return strings.TrimPrefix(rel, relBase+"/")
}

func clipSearchLines(lines []string, truncated bool) (string, bool) {
	content := strings.Join(lines, "\n")
	if len(content) > MaxSearchBytes {
		content = content[:MaxSearchBytes]
		truncated = true
	}
	if truncated {
		content = content + "\n[truncated]"
	}
	return content, truncated
}

// ListDir lists a resolved directory up to `depth` levels (1 = direct children).
// Entries respect .gitignore and skip sensitive directories and symlinks.
func ListDir(root, target string, depth int) (string, bool, error) {
	if depth <= 0 {
		depth = 1
	}
	if depth > 5 {
		depth = 5
	}
	info, err := os.Stat(target)
	if err != nil {
		return "", false, err
	}
	if !info.IsDir() {
		return "", false, fmt.Errorf("%w: not a directory: %s", ErrPathDenied, target)
	}
	rootClean := filepath.Clean(root)
	targetClean := filepath.Clean(target)
	relTarget := ""
	if targetClean != rootClean {
		r, rerr := filepath.Rel(rootClean, targetClean)
		if rerr != nil {
			return "", false, ErrPathDenied
		}
		relTarget = filepath.ToSlash(r)
	}
	lines := []string{}
	total := 0
	truncated := false

	var walk func(dirAbs, relDir, prefix string, level int, rules []ignoreRule)
	walk = func(dirAbs, relDir, prefix string, level int, rules []ignoreRule) {
		if truncated {
			return
		}
		rules = loadGitignore(dirAbs, relDir, rules)
		ents, err := os.ReadDir(dirAbs)
		if err != nil {
			return
		}
		for _, ent := range ents {
			if truncated {
				return
			}
			name := ent.Name()
			rel := name
			if relDir != "" {
				rel = relDir + "/" + name
			}
			if containsSensitiveDir(rel) {
				continue
			}
			if ent.Type()&os.ModeSymlink != 0 {
				continue
			}
			isDir := ent.IsDir()
			if isIgnored(rules, rel, isDir) {
				continue
			}
			if total >= MaxListDirEntries {
				truncated = true
				return
			}
			shown := name
			if prefix != "" {
				shown = prefix + "/" + name
			}
			if isDir {
				lines = append(lines, "dir  "+shown+"/")
			} else {
				info, ierr := ent.Info()
				if ierr != nil {
					continue
				}
				lines = append(lines, fmt.Sprintf("file %s (%d bytes)", shown, info.Size()))
			}
			total++
			if isDir && level < depth {
				walk(filepath.Join(dirAbs, name), rel, shown, level+1, rules)
			}
		}
	}
	walk(targetClean, relTarget, "", 1, nil)
	content, clipped := clipSearchLines(lines, truncated)
	return content, clipped, nil
}

// Glob matches workspace files against a path glob (relative to base). The
// pattern supports **, * and ? and respects .gitignore.
func Glob(root, base, pattern string) (string, bool, error) {
	if strings.TrimSpace(pattern) == "" {
		return "", false, fmt.Errorf("%w: empty glob pattern", ErrInvalidPattern)
	}
	re, err := regexp.Compile("^" + globPatternToRegexp(strings.TrimPrefix(pattern, "./")) + "$")
	if err != nil {
		return "", false, fmt.Errorf("%w: %v", ErrInvalidPattern, err)
	}
	rootClean := filepath.Clean(root)
	baseClean := filepath.Clean(base)
	relBase := ""
	if baseClean != rootClean {
		r, rerr := filepath.Rel(rootClean, baseClean)
		if rerr != nil {
			return "", false, ErrPathDenied
		}
		relBase = filepath.ToSlash(r)
	}
	st, serr := os.Stat(baseClean)
	if serr != nil {
		return "", false, serr
	}
	lines := []string{}
	truncated := false
	if st.IsDir() {
		entries, walkTrunc := walkSearchEntries(rootClean, baseClean)
		truncated = walkTrunc
		for _, e := range entries {
			if e.dir {
				continue
			}
			if re.MatchString(relFromBase(relBase, e.rel)) {
				if len(lines) >= MaxGlobResults {
					truncated = true
					break
				}
				lines = append(lines, e.rel)
			}
		}
	} else {
		if re.MatchString(filepath.Base(baseClean)) {
			lines = append(lines, relBase)
		}
	}
	content, clipped := clipSearchLines(lines, truncated)
	return content, clipped, nil
}

// Grep searches workspace file contents for a regular expression. Results are
// `relpath:lineno: text` lines and respect .gitignore; optional glob filters
// file paths. Matching is per-line and binary files are skipped.
func Grep(root, base, pattern, globFilter string, caseSensitive bool, maxResults int) (string, bool, error) {
	if strings.TrimSpace(pattern) == "" {
		return "", false, fmt.Errorf("%w: empty grep pattern", ErrInvalidPattern)
	}
	expr := pattern
	if !caseSensitive {
		expr = "(?i)" + expr
	}
	re, err := regexp.Compile(expr)
	if err != nil {
		return "", false, fmt.Errorf("%w: %v", ErrInvalidPattern, err)
	}
	if maxResults <= 0 {
		maxResults = MaxGrepMatches
	}
	if maxResults > MaxGrepMatches {
		maxResults = MaxGrepMatches
	}
	var gre *regexp.Regexp
	if globFilter != "" {
		gre, err = regexp.Compile("^" + globPatternToRegexp(strings.TrimPrefix(globFilter, "./")) + "$")
		if err != nil {
			return "", false, fmt.Errorf("%w: %v", ErrInvalidPattern, err)
		}
	}
	rootClean := filepath.Clean(root)
	baseClean := filepath.Clean(base)
	relBase := ""
	if baseClean != rootClean {
		r, rerr := filepath.Rel(rootClean, baseClean)
		if rerr != nil {
			return "", false, ErrPathDenied
		}
		relBase = filepath.ToSlash(r)
	}
	st, serr := os.Stat(baseClean)
	if serr != nil {
		return "", false, serr
	}
	type candidate struct {
		rel string
		abs string
	}
	candidates := []candidate{}
	truncated := false
	if st.IsDir() {
		entries, walkTrunc := walkSearchEntries(rootClean, baseClean)
		truncated = walkTrunc
		for _, e := range entries {
			if e.dir {
				continue
			}
			if gre != nil && !gre.MatchString(relFromBase(relBase, e.rel)) {
				continue
			}
			candidates = append(candidates, candidate{rel: e.rel, abs: e.abs})
		}
	} else {
		candidates = append(candidates, candidate{rel: relBase, abs: baseClean})
	}
	lines := []string{}
	matches := 0
	for _, c := range candidates {
		if matches >= maxResults {
			truncated = true
			break
		}
		info, ierr := os.Stat(c.abs)
		if ierr != nil || info.Size() > MaxGrepFileBytes {
			continue
		}
		data, rerr := os.ReadFile(c.abs)
		if rerr != nil {
			continue
		}
		if bytes.IndexByte(data, 0) >= 0 {
			continue
		}
		text := string(data)
		for li, line := range strings.Split(text, "\n") {
			line = strings.TrimRight(line, "\r")
			if !re.MatchString(line) {
				continue
			}
			if matches >= maxResults {
				truncated = true
				break
			}
			if len(line) > 400 {
				line = line[:400]
			}
			lines = append(lines, fmt.Sprintf("%s:%d: %s", c.rel, li+1, line))
			matches++
		}
		if truncated {
			break
		}
	}
	content, clipped := clipSearchLines(lines, truncated)
	return content, clipped, nil
}
