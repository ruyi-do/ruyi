package ehabi

import (
	"io/fs"
	"os"
	"path/filepath"
	"runtime"
	"sort"
	"strings"
	"unicode/utf8"

	"ruyi.local/host/provider"
	"ruyi.local/host/skills"
)

// Static system-context budget. These limits keep the injected context
// deterministic and bounded so it stays prefix-cache friendly. Budgets are
// sized so a typical repository AGENTS.md (~4KiB) is injected in full instead
// of silently losing workspace rules to truncation.
const (
	// SystemContextMaxBytes is the hard cap for the whole injected block (32KiB).
	SystemContextMaxBytes = 32 * 1024
	// AgentsFileMaxBytes caps the workspace AGENTS.md / CLAUDE.md excerpt (16KiB).
	AgentsFileMaxBytes = 16 * 1024
	// UserRulesMaxBytes caps the user-level ~/.ruyi/AGENTS.md excerpt (8KiB).
	UserRulesMaxBytes = 8 * 1024
	// NestedRuleFileMaxBytes caps each directory-scoped AGENTS.md (4KiB).
	NestedRuleFileMaxBytes = 4 * 1024
	// NestedRulesContentMaxBytes caps the combined nested-rule content (8KiB).
	NestedRulesContentMaxBytes = 8 * 1024
	// NestedRuleMaxFiles caps how many nested AGENTS.md files are injected.
	NestedRuleMaxFiles = 8
	// NestedRuleMaxDepth caps how deep below the workspace root nested rules
	// are discovered (depth 3).
	NestedRuleMaxDepth = 3
	// SkillIndexMaxBytes caps the generated skill name+description index (8KiB).
	SkillIndexMaxBytes = 8 * 1024
	// SkillDescriptionMaxRunes caps each individual skill description.
	SkillDescriptionMaxRunes = 200
)

// truncatedMarker is appended to a rule excerpt that was cut to fit its budget.
const truncatedMarker = "\n[truncated]"

// agentsRuleFiles lists the workspace rule files injected (first existing wins).
func agentsRuleFiles() []string {
	return []string{"AGENTS.md", "CLAUDE.md"}
}

func truncateUTF8(s string, maxBytes int) (string, bool) {
	if maxBytes <= 0 {
		return "", s != ""
	}
	if len(s) <= maxBytes {
		return s, false
	}
	cut := maxBytes
	for cut > 0 && !utf8.ValidString(s[:cut]) {
		cut--
	}
	return s[:cut], true
}

// readRuleFile reads one rule file, refusing symlinks (and other non-regular
// files) so the injected context can never be redirected at an arbitrary,
// possibly sensitive file. The excerpt is capped to maxBytes and trimmed of
// trailing newlines; truncated reports whether content was cut. Missing or
// empty files return ok=false.
func readRuleFile(path string, maxBytes int) (excerpt string, truncated, ok bool) {
	info, err := os.Lstat(path)
	if err != nil || !info.Mode().IsRegular() {
		return "", false, false
	}
	raw, err := os.ReadFile(path)
	if err != nil {
		return "", false, false
	}
	sizeTruncated := info.Size() > int64(maxBytes)
	if sizeTruncated && len(raw) > maxBytes {
		raw = raw[:maxBytes]
	}
	excerpt, cut := truncateUTF8(string(raw), maxBytes)
	truncated = cut || sizeTruncated
	excerpt = strings.TrimRight(excerpt, "\n")
	if excerpt == "" {
		return "", false, false
	}
	return excerpt, truncated, true
}

// withTruncatedMarker appends the fixed truncation marker when excerpt was cut.
func withTruncatedMarker(excerpt string, truncated bool) string {
	if truncated {
		return excerpt + truncatedMarker
	}
	return excerpt
}

// readUserRules returns the user-level ~/.ruyi/AGENTS.md excerpt, bounded to
// UserRulesMaxBytes. A missing file is a normal degraded case (empty string).
func readUserRules() string {
	home := provider.RuyiHome(os.Getenv)
	if strings.TrimSpace(home) == "" {
		return ""
	}
	excerpt, truncated, ok := readRuleFile(filepath.Join(home, "AGENTS.md"), UserRulesMaxBytes)
	if !ok {
		return ""
	}
	return withTruncatedMarker(excerpt, truncated)
}

// readWorkspaceRules returns the content of the first workspace rule file
// (AGENTS.md or CLAUDE.md) at the root, bounded to AgentsFileMaxBytes.
// Missing files are a normal degraded case: empty string, no error.
func readWorkspaceRules(workspaceRoot string) (name, text string) {
	if strings.TrimSpace(workspaceRoot) == "" {
		return "", ""
	}
	rootClean := filepath.Clean(workspaceRoot)
	for _, candidate := range agentsRuleFiles() {
		excerpt, truncated, ok := readRuleFile(filepath.Join(rootClean, candidate), AgentsFileMaxBytes)
		if !ok {
			continue
		}
		return candidate, withTruncatedMarker(excerpt, truncated)
	}
	return "", ""
}

// nestedRule is one directory-scoped AGENTS.md with its forward-slash
// workspace-relative path.
type nestedRule struct {
	path string
	text string
}

// skipNestedRuleDir reports whether a directory below the workspace root must
// not be walked for nested rules.
func skipNestedRuleDir(name string) bool {
	if strings.HasPrefix(name, ".") {
		return true
	}
	switch name {
	case "node_modules", "vendor", "build", "dist":
		return true
	}
	return false
}

// nestedRulePaths walks workspaceRoot without following symlinked directories
// and returns lexical, forward-slash workspace-relative paths of nested
// AGENTS.md files within the depth and file-count limits. The root AGENTS.md
// is excluded because it is loaded as the workspace rule file.
func nestedRulePaths(workspaceRoot string) []string {
	root := filepath.Clean(workspaceRoot)
	// The workspace root itself may be reached through a symlink; resolve only
	// the root so the walk can start there. Nested symlinked directories are
	// never followed by filepath.WalkDir and are skipped explicitly below.
	if resolved, err := filepath.EvalSymlinks(root); err == nil {
		root = resolved
	}
	var paths []string
	_ = filepath.WalkDir(root, func(path string, d fs.DirEntry, err error) error {
		if err != nil {
			if d != nil && d.IsDir() {
				return filepath.SkipDir
			}
			return nil
		}
		if path == root {
			return nil
		}
		rel, relErr := filepath.Rel(root, path)
		if relErr != nil {
			if d.IsDir() {
				return filepath.SkipDir
			}
			return nil
		}
		relSlash := filepath.ToSlash(rel)
		if d.Type()&os.ModeSymlink != 0 {
			return nil
		}
		if d.IsDir() {
			if skipNestedRuleDir(d.Name()) {
				return filepath.SkipDir
			}
			if strings.Count(relSlash, "/")+1 > NestedRuleMaxDepth {
				return filepath.SkipDir
			}
			return nil
		}
		if d.Name() != "AGENTS.md" || !d.Type().IsRegular() {
			return nil
		}
		depth := strings.Count(relSlash, "/")
		if depth < 1 || depth > NestedRuleMaxDepth {
			return nil
		}
		paths = append(paths, relSlash)
		return nil
	})
	sort.Strings(paths)
	if len(paths) > NestedRuleMaxFiles {
		paths = paths[:NestedRuleMaxFiles]
	}
	return paths
}

// markLastNestedTruncated records, on the last rendered nested section, that
// further nested rules were dropped by the combined content budget.
func markLastNestedTruncated(rules []nestedRule) {
	if len(rules) == 0 {
		return
	}
	last := &rules[len(rules)-1]
	if !strings.HasSuffix(last.text, truncatedMarker) {
		last.text += truncatedMarker
	}
}

// readNestedWorkspaceRules reads nested AGENTS.md files in deterministic
// lexical relative-path order. Each file is capped to NestedRuleFileMaxBytes
// and the combined content to NestedRulesContentMaxBytes; any truncation is
// marked with [truncated]. Symlinked files are skipped by readRuleFile.
func readNestedWorkspaceRules(workspaceRoot string) []nestedRule {
	if strings.TrimSpace(workspaceRoot) == "" {
		return nil
	}
	root := filepath.Clean(workspaceRoot)
	paths := nestedRulePaths(root)
	if len(paths) == 0 {
		return nil
	}
	var rules []nestedRule
	usedCore := 0
	for _, rel := range paths {
		if usedCore >= NestedRulesContentMaxBytes {
			markLastNestedTruncated(rules)
			break
		}
		remaining := NestedRulesContentMaxBytes - usedCore
		excerpt, fileTruncated, ok := readRuleFile(filepath.Join(root, filepath.FromSlash(rel)), NestedRuleFileMaxBytes)
		if !ok {
			continue
		}
		combinedTruncated := false
		if len(excerpt) > remaining {
			excerpt, _ = truncateUTF8(excerpt, remaining)
			excerpt = strings.TrimRight(excerpt, "\n")
			combinedTruncated = true
		}
		if excerpt == "" {
			markLastNestedTruncated(rules)
			break
		}
		usedCore += len(excerpt)
		rules = append(rules, nestedRule{
			path: rel,
			text: withTruncatedMarker(excerpt, fileTruncated || combinedTruncated),
		})
		if combinedTruncated {
			break
		}
		if len(rules) >= NestedRuleMaxFiles {
			break
		}
	}
	return rules
}

// skillIndexLine renders one skill entry: name + trimmed description.
func skillIndexLine(name, desc string) string {
	desc = strings.Join(strings.Fields(desc), " ")
	if desc != "" {
		r, _ := truncateUTF8(desc, SkillDescriptionMaxRunes)
		desc = r
	}
	if desc == "" {
		return "- " + name
	}
	return "- " + name + ": " + desc
}

// buildSkillIndex renders the enabled-skill index (name + description) for a
// workspace. Disabled skills are skipped. Output is bounded to SkillIndexMaxBytes.
func buildSkillIndex(workspaceRoot string) string {
	all := skills.List(workspaceRoot)
	var b strings.Builder
	for _, sk := range all {
		if !sk.Enabled {
			continue
		}
		line := skillIndexLine(sk.Name, sk.Description)
		if b.Len() > 0 && b.Len()+1+len(line) > SkillIndexMaxBytes {
			break
		}
		if b.Len() > 0 {
			b.WriteByte('\n')
		}
		b.WriteString(line)
	}
	return b.String()
}

// BuildSystemContext renders the bounded, deterministic static context block
// returned by ehabi.initialize for the kernel to write as a system/message.
// Static layers (OS, enabled skill index, user-level rules, root workspace
// rules, directory-scoped workspace rules) are placed BEFORE the volatile
// workspaceRoot path to maximize cross-session prefix cache reuse. It never
// reads credentials (auth.json etc.).
//
// The output contains no timestamps or other volatile values so that repeated
// calls on the same workspace are byte-identical (prefix-cache friendly).
func BuildSystemContext(workspaceRoot string) string {
	var b strings.Builder
	b.WriteString("<platform>\n")
	b.WriteString("os: " + runtime.GOOS + "/" + runtime.GOARCH + "\n")
	b.WriteString("</platform>")

	if index := buildSkillIndex(workspaceRoot); index != "" {
		b.WriteString("\n\n<skills>\n")
		b.WriteString("Enabled skills (load with the skill tool by exact name; users can also type /<name> in a prompt):\n")
		b.WriteString(index)
		b.WriteString("\n</skills>")
	}

	if rules := readUserRules(); rules != "" {
		b.WriteString("\n\n<user_rules source=\"~/.ruyi/AGENTS.md\">\n")
		b.WriteString(rules)
		b.WriteString("\n</user_rules>")
	}

	if name, rules := readWorkspaceRules(workspaceRoot); rules != "" {
		b.WriteString("\n\n<agents_rules file=\"" + name + "\">\n")
		b.WriteString(rules)
		b.WriteString("\n</agents_rules>")
	}

	for _, nested := range readNestedWorkspaceRules(workspaceRoot) {
		b.WriteString("\n\n<workspace_rules path=\"" + nested.path + "\">\n")
		b.WriteString(nested.text)
		b.WriteString("\n</workspace_rules>")
	}

	if mem := readProjectMemory(workspaceRoot); mem != "" {
		b.WriteString("\n\n<project_memory source=\"" + memoryDisplayPath(workspaceRoot) + "\">\n")
		b.WriteString(mem)
		b.WriteString("\n</project_memory>")
	}

	b.WriteString("\n\n<environment>\n")
	b.WriteString("workspaceRoot: " + strings.TrimSpace(workspaceRoot) + "\n")
	b.WriteString("</environment>")

	out, truncated := truncateUTF8(b.String(), SystemContextMaxBytes)
	if truncated {
		out += "\n[truncated]"
	}
	return out
}
