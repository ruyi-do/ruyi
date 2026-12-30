// Package skills discovers Agent Skill directories (SKILL.md with YAML frontmatter)
// shared by the HTTP layer (skill management) and the EHABI system-context builder.
// It is a leaf package: no internal dependencies.
package skills

import (
	"errors"
	"os"
	"path/filepath"
	"sort"
	"strings"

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
}

// Summary is the index entry injected into the system prompt.
type Summary struct {
	Name        string
	Description string
	Source      string
	Path        string
	Enabled     bool
}

// Roots lists the skill directories for a workspace (workspace-local first,
// then user-level). Mirrors the roots exposed by the HTTP skill management API.
func Roots(workspaceRoot string) []Root {
	root := strings.TrimSpace(workspaceRoot)
	home, _ := os.UserHomeDir()
	ruyiHome := provider.RuyiHome(os.Getenv)
	var roots []Root
	if root != "" {
		roots = append(roots,
			Root{"workspace", filepath.Join(root, ".ruyi", "skills")},
			Root{"workspace", filepath.Join(root, ".agents", "skills")},
			Root{"workspace", filepath.Join(root, ".claude", "skills")},
		)
	}
	if ruyiHome != "" {
		roots = append(roots, Root{"~/.ruyi", filepath.Join(ruyiHome, "skills")})
	}
	if home != "" {
		roots = append(roots,
			Root{"~/.agents", filepath.Join(home, ".agents", "skills")},
			Root{"~/.claude", filepath.Join(home, ".claude", "skills")},
			Root{"~/.gemini", filepath.Join(home, ".gemini", "config", "skills")},
		)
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

// ReadBody resolves the first skill whose exact name matches in Roots order
// (workspace-local before user-level), reads its SKILL.md, and returns the
// summary with the body without frontmatter. A matching disabled skill is
// rejected with ErrDisabled and never returns a body.
func ReadBody(workspaceRoot, name string) (Summary, string, error) {
	if name == "" {
		return Summary{}, "", ErrNotFound
	}
	for _, sr := range Roots(workspaceRoot) {
		entries, err := os.ReadDir(sr.Dir)
		if err != nil {
			continue
		}
		for _, entry := range entries {
			if !entry.IsDir() {
				continue
			}
			skillPath := filepath.Join(sr.Dir, entry.Name(), "SKILL.md")
			raw, err := os.ReadFile(skillPath)
			if err != nil {
				continue
			}
			skillName, desc := ParseFrontmatter(string(raw))
			if skillName == "" {
				skillName = entry.Name()
			}
			if skillName != name {
				continue
			}
			summary := Summary{
				Name:        skillName,
				Description: desc,
				Source:      sr.Label,
				Path:        skillPath,
				Enabled:     !Disabled(string(raw)),
			}
			if !summary.Enabled {
				return summary, "", ErrDisabled
			}
			return summary, Body(string(raw)), nil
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
		entries, err := os.ReadDir(sr.Dir)
		if err != nil {
			continue
		}
		for _, entry := range entries {
			if !entry.IsDir() {
				continue
			}
			skillPath := filepath.Join(sr.Dir, entry.Name(), "SKILL.md")
			if seen[skillPath] {
				continue
			}
			raw, err := os.ReadFile(skillPath)
			if err != nil {
				continue
			}
			seen[skillPath] = true
			name, desc := ParseFrontmatter(string(raw))
			if name == "" {
				name = entry.Name()
			}
			out = append(out, Summary{
				Name:        name,
				Description: desc,
				Source:      sr.Label,
				Path:        skillPath,
				Enabled:     !Disabled(string(raw)),
			})
		}
	}
	sort.Slice(out, func(i, j int) bool {
		return strings.ToLower(out[i].Name) < strings.ToLower(out[j].Name)
	})
	return out
}
