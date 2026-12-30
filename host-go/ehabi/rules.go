package ehabi

import (
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"

	"ruyi.local/host/provider"
)

// MaxPathRulesBytes caps the total size of the path-rules footer appended to
// a file read, including the wrapper tags and truncation marker.
const MaxPathRulesBytes = 8 * 1024

// pathRulesTruncatedMarker is inserted when the rules payload is capped.
const pathRulesTruncatedMarker = "[path_rules truncated]"

// maxPathRuleFileBytes bounds how much of a single rule file is parsed.
const maxPathRuleFileBytes = 64 * 1024

// pathRule is one discovered rule file: its deterministic label, trimmed body
// and the workspace-relative glob patterns from its frontmatter.
type pathRule struct {
	label string
	body  string
	paths []string
}

// pathRuleSensitiveSegments mirrors the workspace sensitive directory list so
// rule footers are never attached to files under them.
var pathRuleSensitiveSegments = map[string]bool{
	".git":   true,
	".ssh":   true,
	".aws":   true,
	".gnupg": true,
	".kube":  true,
	".ruyi":  true,
}

// parseRuleFile parses a rule file with YAML frontmatter carrying a paths list
// (block style or inline array). The body is everything after the closing
// delimiter, trimmed. Files without valid frontmatter, a non-empty paths list
// or a non-empty body are rejected.
func parseRuleFile(raw string) ([]string, string, bool) {
	raw = strings.TrimPrefix(raw, "\uFEFF")
	raw = strings.ReplaceAll(raw, "\r\n", "\n")
	lines := strings.Split(raw, "\n")
	if len(lines) == 0 || strings.TrimSpace(lines[0]) != "---" {
		return nil, "", false
	}
	end := -1
	for i := 1; i < len(lines); i++ {
		if strings.TrimSpace(lines[i]) == "---" {
			end = i
			break
		}
	}
	if end < 0 {
		return nil, "", false
	}
	paths := parseFrontmatterPaths(lines[1:end])
	body := strings.TrimSpace(strings.Join(lines[end+1:], "\n"))
	if len(paths) == 0 || body == "" {
		return nil, "", false
	}
	return paths, body, true
}

func parseFrontmatterPaths(lines []string) []string {
	var paths []string
	for i := 0; i < len(lines); i++ {
		trimmed := strings.TrimSpace(lines[i])
		if trimmed == "" || strings.HasPrefix(trimmed, "#") {
			continue
		}
		key, val, found := strings.Cut(trimmed, ":")
		if !found || strings.TrimSpace(key) != "paths" {
			continue
		}
		val = strings.TrimSpace(val)
		switch {
		case val == "":
			for j := i + 1; j < len(lines); j++ {
				t := strings.TrimSpace(lines[j])
				if t == "" || strings.HasPrefix(t, "#") {
					continue
				}
				if !strings.HasPrefix(t, "-") {
					break
				}
				if p := unquoteYAMLScalar(strings.TrimSpace(strings.TrimPrefix(t, "-"))); p != "" {
					paths = append(paths, p)
				}
				i = j
			}
		case strings.HasPrefix(val, "["):
			paths = append(paths, parseInlinePathList(val)...)
		}
	}
	return paths
}

func parseInlinePathList(val string) []string {
	inner := strings.TrimSpace(val)
	if !strings.HasPrefix(inner, "[") {
		return nil
	}
	closeIdx := strings.LastIndex(inner, "]")
	if closeIdx < 0 {
		return nil
	}
	inner = inner[1:closeIdx]
	var out []string
	var cur strings.Builder
	var quote byte
	for i := 0; i < len(inner); i++ {
		c := inner[i]
		if quote != 0 {
			cur.WriteByte(c)
			if c == '\\' && quote == '"' && i+1 < len(inner) {
				i++
				cur.WriteByte(inner[i])
			} else if c == quote {
				quote = 0
			}
			continue
		}
		if c == '"' || c == '\'' {
			quote = c
			cur.WriteByte(c)
			continue
		}
		if c == ',' {
			if p := unquoteYAMLScalar(cur.String()); p != "" {
				out = append(out, p)
			}
			cur.Reset()
			continue
		}
		cur.WriteByte(c)
	}
	if p := unquoteYAMLScalar(cur.String()); p != "" {
		out = append(out, p)
	}
	return out
}

func unquoteYAMLScalar(s string) string {
	s = strings.TrimSpace(s)
	if len(s) >= 2 && s[0] == '"' && s[len(s)-1] == '"' {
		if v, err := strconv.Unquote(s); err == nil {
			return v
		}
		return s[1 : len(s)-1]
	}
	if len(s) >= 2 && s[0] == '\'' && s[len(s)-1] == '\'' {
		return strings.ReplaceAll(s[1:len(s)-1], "''", "'")
	}
	return s
}

// globToken is one compiled piece of a path glob.
type globToken struct {
	kind byte // 'L' literal, '?' single non-slash rune, '*' non-slash run, 'G' globstar, 'D' globstar directory
	ch   rune
}

func compilePathGlob(pattern string) []globToken {
	p := strings.TrimSpace(pattern)
	for strings.HasPrefix(p, "./") {
		p = p[2:]
	}
	runes := []rune(p)
	tokens := make([]globToken, 0, len(runes))
	for i := 0; i < len(runes); i++ {
		switch runes[i] {
		case '*':
			if i+1 < len(runes) && runes[i+1] == '*' {
				for i+1 < len(runes) && runes[i+1] == '*' {
					i++
				}
				if i+1 < len(runes) && runes[i+1] == '/' {
					i++
					tokens = append(tokens, globToken{kind: 'D'})
				} else {
					tokens = append(tokens, globToken{kind: 'G'})
				}
			} else {
				tokens = append(tokens, globToken{kind: '*'})
			}
		case '?':
			tokens = append(tokens, globToken{kind: '?'})
		default:
			tokens = append(tokens, globToken{kind: 'L', ch: runes[i]})
		}
	}
	return tokens
}

// matchPathGlob matches a workspace-root-relative forward-slash path against a
// glob. * and ? never cross "/"; ** crosses "/" and a "**/" segment matches
// zero or more directories, so "src/**/*.ts" matches src/x.ts and src/a/b.ts,
// and "**/*.go" matches root-level main.go as well as nested files.
func matchPathGlob(pattern, rel string) bool {
	tokens := compilePathGlob(pattern)
	if len(tokens) == 0 || rel == "" {
		return false
	}
	path := []rune(rel)
	stride := len(path) + 1
	memo := make([]int8, (len(tokens)+1)*stride)
	var match func(ti, pi int) bool
	match = func(ti, pi int) bool {
		idx := ti*stride + pi
		if memo[idx] != 0 {
			return memo[idx] == 1
		}
		var ok bool
		switch {
		case ti == len(tokens):
			ok = pi == len(path)
		case tokens[ti].kind == 'L':
			ok = pi < len(path) && path[pi] == tokens[ti].ch && match(ti+1, pi+1)
		case tokens[ti].kind == '?':
			ok = pi < len(path) && path[pi] != '/' && match(ti+1, pi+1)
		case tokens[ti].kind == '*':
			ok = match(ti+1, pi)
			for k := pi; !ok && k < len(path) && path[k] != '/'; k++ {
				ok = match(ti+1, k+1)
			}
		case tokens[ti].kind == 'G':
			for k := pi; !ok && k <= len(path); k++ {
				ok = match(ti+1, k)
			}
		case tokens[ti].kind == 'D':
			ok = match(ti+1, pi)
			for k := pi + 1; !ok && k <= len(path); k++ {
				if path[k-1] == '/' {
					ok = match(ti+1, k)
				}
			}
		}
		if ok {
			memo[idx] = 1
		} else {
			memo[idx] = 2
		}
		return ok
	}
	return match(0, 0)
}

// loadDirRules reads *.md rule files from dir in lexicographic filename order.
// Symlinked directories/files and non-regular files are rejected, as are files
// without valid frontmatter, paths or a non-empty body.
func loadDirRules(dir, labelPrefix string) []pathRule {
	info, err := os.Lstat(dir)
	if err != nil || !info.IsDir() || info.Mode()&os.ModeSymlink != 0 {
		return nil
	}
	entries, err := os.ReadDir(dir)
	if err != nil {
		return nil
	}
	names := make([]string, 0, len(entries))
	for _, entry := range entries {
		if strings.HasSuffix(entry.Name(), ".md") {
			names = append(names, entry.Name())
		}
	}
	sort.Strings(names)
	out := make([]pathRule, 0, len(names))
	for _, name := range names {
		raw, _, ok := readRuleFile(filepath.Join(dir, name), maxPathRuleFileBytes)
		if !ok {
			continue
		}
		paths, body, ok := parseRuleFile(raw)
		if !ok {
			continue
		}
		out = append(out, pathRule{label: labelPrefix + name, body: body, paths: paths})
	}
	return out
}

// matchingPathRules returns rules matching rel for the given workspace root,
// ordered user rules first, then workspace rules, each lexicographically by
// filename. A rule matching through multiple patterns is included once.
func matchingPathRules(rel, workspaceRoot string) []pathRule {
	var out []pathRule
	add := func(rules []pathRule) {
		for _, rule := range rules {
			for _, pattern := range rule.paths {
				if matchPathGlob(pattern, rel) {
					out = append(out, rule)
					break
				}
			}
		}
	}
	if home := strings.TrimSpace(provider.RuyiHome(os.Getenv)); home != "" {
		add(loadDirRules(filepath.Join(home, "rules"), "user:"))
	}
	if strings.TrimSpace(workspaceRoot) != "" {
		wsBase := filepath.Join(workspaceRoot, ".ruyi")
		if info, err := os.Lstat(wsBase); err == nil && info.IsDir() {
			add(loadDirRules(filepath.Join(wsBase, "rules"), "workspace:.ruyi/rules/"))
		}
	}
	return out
}

func pathRuleSensitive(rel string) bool {
	for _, seg := range strings.Split(filepath.ToSlash(rel), "/") {
		if strings.HasPrefix(seg, ".") && pathRuleSensitiveSegments[strings.ToLower(seg)] {
			return true
		}
	}
	return false
}

var pathRuleAttrEscaper = strings.NewReplacer("&", "&amp;", "\"", "&quot;", "<", "&lt;", ">", "&gt;")

// formatPathRulesFooter renders the deterministic footer appended to a read.
// The total footer size, including the leading blank lines and wrapper tags,
// is capped at MaxPathRulesBytes; overflow is cut at a UTF-8 boundary and
// marked with [path_rules truncated].
func formatPathRulesFooter(rel string, rules []pathRule) string {
	if len(rules) == 0 {
		return ""
	}
	head := "\n\n<path_rules path=\"" + pathRuleAttrEscaper.Replace(rel) + "\">\n"
	tail := "\n</path_rules>"
	parts := make([]string, 0, len(rules))
	for _, rule := range rules {
		parts = append(parts, rule.label+"\n"+rule.body)
	}
	payload := strings.Join(parts, "\n")
	if len(head)+len(payload)+len(tail) > MaxPathRulesBytes {
		marker := "\n" + pathRulesTruncatedMarker
		budget := MaxPathRulesBytes - len(head) - len(tail) - len(marker)
		if budget < 0 {
			budget = 0
		}
		cut, _ := truncateUTF8(payload, budget)
		payload = strings.TrimRight(cut, "\n") + marker
	}
	return head + payload + tail
}

func pathWithinRoot(resolved, root string) (string, bool) {
	cleanRoot := filepath.Clean(root)
	if resolved == cleanRoot {
		return "", false
	}
	prefix := cleanRoot
	if !strings.HasSuffix(prefix, string(filepath.Separator)) {
		prefix += string(filepath.Separator)
	}
	if !strings.HasPrefix(resolved, prefix) {
		return "", false
	}
	return filepath.ToSlash(strings.TrimPrefix(resolved, prefix)), true
}

// pathRulesFooterForFile finds the first workspace root containing resolved and
// returns the footer for matching rules, or "" for files outside the workspace,
// files under sensitive directories, or files with no matching rules.
func pathRulesFooterForFile(resolved string, roots []string) string {
	if resolved == "" {
		return ""
	}
	for _, root := range roots {
		canonical := filepath.Clean(root)
		if real, err := filepath.EvalSymlinks(root); err == nil {
			canonical = real
		}
		rel, ok := pathWithinRoot(resolved, canonical)
		if !ok || rel == "" || pathRuleSensitive(rel) {
			continue
		}
		rules := matchingPathRules(rel, canonical)
		if len(rules) == 0 {
			return ""
		}
		return formatPathRulesFooter(rel, rules)
	}
	return ""
}
