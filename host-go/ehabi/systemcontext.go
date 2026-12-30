package ehabi

import (
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"unicode/utf8"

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
	// SkillIndexMaxBytes caps the generated skill name+description index (8KiB).
	SkillIndexMaxBytes = 8 * 1024
	// SkillDescriptionMaxRunes caps each individual skill description.
	SkillDescriptionMaxRunes = 200
)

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

// readWorkspaceRules returns the content of the first workspace rule file
// (AGENTS.md or CLAUDE.md) at the root, bounded to AgentsFileMaxBytes.
// Missing files are a normal degraded case: empty string, no error.
func readWorkspaceRules(workspaceRoot string) (name, text string) {
	if strings.TrimSpace(workspaceRoot) == "" {
		return "", ""
	}
	rootClean := filepath.Clean(workspaceRoot)
	for _, candidate := range agentsRuleFiles() {
		path := filepath.Join(rootClean, candidate)
		info, err := os.Lstat(path)
		if err != nil || info.IsDir() {
			continue
		}
		// Reject symlinked rule files so the injected context can never be
		// redirected at an arbitrary (possibly sensitive) file.
		if info.Mode()&os.ModeSymlink != 0 {
			continue
		}
		raw, err := os.ReadFile(path)
		if err != nil {
			continue
		}
		sizeTruncated := info.Size() > int64(AgentsFileMaxBytes)
		if sizeTruncated {
			raw = raw[:AgentsFileMaxBytes]
		}
		excerpt, truncated := truncateUTF8(string(raw), AgentsFileMaxBytes)
		truncated = truncated || sizeTruncated
		excerpt = strings.TrimRight(excerpt, "\n")
		if excerpt == "" {
			continue
		}
		if truncated {
			excerpt += "\n[truncated]"
		}
		return candidate, excerpt
	}
	return "", ""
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
// Static layers (OS, enabled skill index, workspace AGENTS.md rules) are placed
// BEFORE the volatile workspaceRoot path to maximize cross-session prefix
// cache reuse. It never reads credentials (auth.json etc.).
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

	if name, rules := readWorkspaceRules(workspaceRoot); rules != "" {
		b.WriteString("\n\n<agents_rules file=\"" + name + "\">\n")
		b.WriteString(rules)
		b.WriteString("\n</agents_rules>")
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
