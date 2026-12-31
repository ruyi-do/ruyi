// Package skills discovers Agent Skill directories (SKILL.md with YAML frontmatter)
// shared by the HTTP layer (skill management) and the EHABI system-context builder.
// Besides the conventional skill roots it includes skill directories declared by
// enabled skill-kind extension manifests.
package skills

import (
	"errors"
	"os"
	"path/filepath"
	"sort"
	"strings"

	"ruyi.local/host/extensions"
	"ruyi.local/host/provider"
)

// ErrNotFound is returned when no skill matching the requested exact name
// exists in any root for the workspace.
var ErrNotFound = errors.New("skill not found")

// ErrDisabled is returned when the matching skill's frontmatter disables it.
// Callers must not receive or forward the body of a disabled skill.
var ErrDisabled = errors.New("skill disabled")

// Root is a directory searched for <name>/SKILL.md entries.
type Root struct {
	Label string
	Dir   string
	// Direct marks Dir as a single skill directory containing SKILL.md
	// instead of a parent of <name>/SKILL.md skill directories.
	Direct bool
}

// Summary is the index entry injected into the system prompt.
type Summary struct {
	Name        string
	Description string
	Source      string
	Path        string
	Enabled     bool
}

// extensionSkillRoots returns a Root per enabled skill-kind extension manifest
// in dir, sorted by extension id. Invalid manifests and paths that escape the
// manifest directory are skipped.
func extensionSkillRoots(dir string) []Root {
	if strings.TrimSpace(dir) == "" {
		return nil
	}
	reg := extensions.NewRegistry()
	_, _ = reg.LoadFromDir(dir)
	var out []Root
	for _, m := range reg.List() {
		if !m.Enabled || m.Kind != "skill" {
			continue
		}
		skillDir, err := extensions.ResolveSkillDir(m)
		if err != nil {
			continue
		}
		out = append(out, Root{Label: "extension:" + m.ID, Dir: skillDir, Direct: true})
	}
	return out
}

// Roots lists the skill directories for a workspace (workspace-local first,
// then user-level, then workspace and user extension skill roots sorted by
// extension id). Mirrors the roots exposed by the HTTP skill management API.
func Roots(workspaceRoot string) []Root {
	root := strings.TrimSpace(workspaceRoot)
	home, _ := os.UserHomeDir()
	ruyiHome := provider.RuyiHome(os.Getenv)
	var roots []Root
	if root != "" {
		roots = append(roots,
			Root{Label: "workspace", Dir: filepath.Join(root, ".ruyi", "skills")},
			Root{Label: "workspace", Dir: filepath.Join(root, ".agents", "skills")},
			Root{Label: "workspace", Dir: filepath.Join(root, ".claude", "skills")},
		)
	}
	if ruyiHome != "" {
		roots = append(roots, Root{Label: "~/.ruyi", Dir: filepath.Join(ruyiHome, "skills")})
	}
	if home != "" {
		roots = append(roots,
			Root{Label: "~/.agents", Dir: filepath.Join(home, ".agents", "skills")},
			Root{Label: "~/.claude", Dir: filepath.Join(home, ".claude", "skills")},
			Root{Label: "~/.gemini", Dir: filepath.Join(home, ".gemini", "config", "skills")},
		)
	}
	if root != "" {
		roots = append(roots, extensionSkillRoots(filepath.Join(root, ".ruyi", "extensions"))...)
	}
	if ruyiHome != "" {
		roots = append(roots, extensionSkillRoots(filepath.Join(ruyiHome, "extensions"))...)
	}
	return roots
}

// ParseFrontmatter reads name/description from a SKILL.md YAML frontmatter block.
func ParseFrontmatter(raw string) (name, description string) {
	norm := strings.ReplaceAll(raw, "\r\n", "\n")
	if !strings.HasPrefix(norm, "---\n") {
		return "", ""
	}
	end := strings.Index(norm[4:], "\n---")
	if end < 0 {
		return "", ""
	}
	header := norm[4 : 4+end]
	for _, line := range strings.Split(header, "\n") {
		trimmed := strings.TrimSpace(line)
		if strings.HasPrefix(trimmed, "name:") {
			name = strings.Trim(strings.TrimSpace(strings.TrimPrefix(trimmed, "name:")), "\"'")
		} else if strings.HasPrefix(trimmed, "description:") {
			description = strings.Trim(strings.TrimSpace(strings.TrimPrefix(trimmed, "description:")), "\"'")
		}
	}
	return name, description
}

// Disabled reports whether a SKILL.md frontmatter disables the skill.
func Disabled(raw string) bool {
	norm := strings.ReplaceAll(raw, "\r\n", "\n")
	if !strings.HasPrefix(norm, "---\n") {
		return false
	}
	end := strings.Index(norm[4:], "\n---")
	if end < 0 {
		return false
	}
	header := norm[4 : 4+end]
	for _, line := range strings.Split(header, "\n") {
		trimmed := strings.TrimSpace(line)
		if strings.HasPrefix(trimmed, "disabled:") {
			v := strings.ToLower(strings.Trim(strings.TrimSpace(strings.TrimPrefix(trimmed, "disabled:")), "\"'"))
			return v == "true" || v == "yes" || v == "1"
		}
		if strings.HasPrefix(trimmed, "enabled:") {
			v := strings.ToLower(strings.Trim(strings.TrimSpace(strings.TrimPrefix(trimmed, "enabled:")), "\"'"))
			if v == "false" || v == "no" || v == "0" {
				return true
			}
		}
	}
	return false
}

// Body returns the SKILL.md body without its YAML frontmatter, trimmed of
// surrounding whitespace. It mirrors the skill expansion used by the HTTP
// slash-command path.
func Body(raw string) string {
	norm := strings.ReplaceAll(raw, "\r\n", "\n")
	if !strings.HasPrefix(norm, "---\n") {
		return strings.TrimSpace(norm)
	}
	rest := norm[4:]
	idx := strings.Index(rest, "\n---")
	if idx < 0 {
		return strings.TrimSpace(norm)
	}
	return strings.TrimSpace(rest[idx+4:])
}

// loadSkillSummary reads one skill directory's SKILL.md and builds its summary.
func loadSkillSummary(sr Root, dir, defaultName string) (Summary, string, bool) {
	skillPath := filepath.Join(dir, "SKILL.md")
	raw, err := os.ReadFile(skillPath)
	if err != nil {
		return Summary{}, "", false
	}
	skillName, desc := ParseFrontmatter(string(raw))
	if skillName == "" {
		skillName = defaultName
	}
	return Summary{
		Name:        skillName,
		Description: desc,
		Source:      sr.Label,
		Path:        skillPath,
		Enabled:     !Disabled(string(raw)),
	}, string(raw), true
}

// ReadBody resolves the first skill whose exact name matches in Roots order
// (workspace-local before user-level), reads its SKILL.md, and returns the
// summary with the body without frontmatter. A matching disabled skill is
// rejected with ErrDisabled and never returns a body.
func ReadBody(workspaceRoot, name string) (Summary, string, error) {
	if name == "" {
		return Summary{}, "", ErrNotFound
	}
	for _, sr := range Roots(workspaceRoot) {
		if sr.Direct {
			summary, raw, ok := loadSkillSummary(sr, sr.Dir, filepath.Base(sr.Dir))
			if !ok || summary.Name != name {
				continue
			}
			if !summary.Enabled {
				return summary, "", ErrDisabled
			}
			return summary, Body(raw), nil
		}
		entries, err := os.ReadDir(sr.Dir)
		if err != nil {
			continue
		}
		for _, entry := range entries {
			if !entry.IsDir() {
				continue
			}
			summary, raw, ok := loadSkillSummary(sr, filepath.Join(sr.Dir, entry.Name()), entry.Name())
			if !ok || summary.Name != name {
				continue
			}
			if !summary.Enabled {
				return summary, "", ErrDisabled
			}
			return summary, Body(raw), nil
		}
	}
	return Summary{}, "", ErrNotFound
}

// List scans the skill roots for a workspace and returns the skill summaries
// sorted by name (case-insensitive). Missing directories are skipped silently.
func List(workspaceRoot string) []Summary {
	seen := map[string]bool{}
	out := []Summary{}
	for _, sr := range Roots(workspaceRoot) {
		if sr.Direct {
			summary, _, ok := loadSkillSummary(sr, sr.Dir, filepath.Base(sr.Dir))
			if !ok || seen[summary.Path] {
				continue
			}
			seen[summary.Path] = true
			out = append(out, summary)
			continue
		}
		entries, err := os.ReadDir(sr.Dir)
		if err != nil {
			continue
		}
		for _, entry := range entries {
			if !entry.IsDir() {
				continue
			}
			summary, _, ok := loadSkillSummary(sr, filepath.Join(sr.Dir, entry.Name()), entry.Name())
			if !ok || seen[summary.Path] {
				continue
			}
			seen[summary.Path] = true
			out = append(out, summary)
		}
	}
	sort.Slice(out, func(i, j int) bool {
		return strings.ToLower(out[i].Name) < strings.ToLower(out[j].Name)
	})
	return out
}
