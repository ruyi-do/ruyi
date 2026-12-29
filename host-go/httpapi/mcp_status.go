package httpapi

import (
	"encoding/json"
	"net/http"
	"os"
	"path/filepath"
	"sort"
	"strings"

	"ruyi.local/host/provider"
)

type mcpServerStatus struct {
	Name      string   `json:"name"`
	Transport string   `json:"transport"`
	Target    string   `json:"target"`
	Enabled   bool     `json:"enabled"`
	Status    string   `json:"status"` // disabled | connected | configured_unattached
	ToolCount int      `json:"toolCount"`
	Args      []string `json:"args,omitempty"`
}

type skillSummary struct {
	Name        string `json:"name"`
	Description string `json:"description"`
	Source      string `json:"source"`
	Path        string `json:"path"`
}

func (s *Server) handleMcpServers(w http.ResponseWriter, r *http.Request) {
	ruyiHome := provider.RuyiHome(os.Getenv)
	runtimeAttached := s.sessions != nil && s.sessions.MCP != nil
	runtimeToolCount := 0
	if runtimeAttached {
		runtimeToolCount = len(s.sessions.MCP.ListTools())
	}

	out := []mcpServerStatus{}
	if ruyiHome != "" {
		cfgPath := filepath.Join(ruyiHome, "mcp.json")
		if raw, err := os.ReadFile(cfgPath); err == nil {
			var doc struct {
				Servers map[string]map[string]any `json:"mcpServers"`
			}
			if json.Unmarshal(raw, &doc) == nil {
				for name, entry := range doc.Servers {
					urlStr, _ := entry["url"].(string)
					cmdStr, _ := entry["command"].(string)
					transport, _ := entry["transport"].(string)
					if transport == "" {
						if urlStr != "" && cmdStr == "" {
							transport = "http"
						} else {
							transport = "stdio"
						}
					}
					disabled, _ := entry["disabled"].(bool)
					if enabledVal, ok := entry["enabled"].(bool); ok && !enabledVal {
						disabled = true
					}
					var args []string
					if rawArgs, ok := entry["args"].([]any); ok {
						for _, a := range rawArgs {
							if str, ok := a.(string); ok {
								args = append(args, str)
							}
						}
					}
					target := urlStr
					if transport != "http" {
						if len(args) > 0 {
							target = cmdStr + " " + strings.Join(args, " ")
						} else {
							target = cmdStr
						}
					}
					status := "configured_unattached"
					if disabled {
						status = "disabled"
					} else if runtimeAttached {
						status = "connected"
					}
					out = append(out, mcpServerStatus{
						Name:      name,
						Transport: transport,
						Target:    strings.TrimSpace(target),
						Enabled:   !disabled,
						Status:    status,
						ToolCount: func() int {
							if status == "connected" {
								return runtimeToolCount
							}
							return 0
						}(),
						Args: args,
					})
				}
			}
		}
	}
	sort.Slice(out, func(i, j int) bool {
		return strings.ToLower(out[i].Name) < strings.ToLower(out[j].Name)
	})
	writeJSON(w, http.StatusOK, map[string]any{
		"runtimeAttached": runtimeAttached,
		"servers":         out,
	})
}

func parseSkillFrontmatter(raw string) (name, description string) {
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
			name = strings.Trim(strings.TrimSpace(strings.TrimPrefix(trimmed, "name:")), `"'`)
		} else if strings.HasPrefix(trimmed, "description:") {
			description = strings.Trim(strings.TrimSpace(strings.TrimPrefix(trimmed, "description:")), `"'`)
		}
	}
	return name, description
}

func (s *Server) handleListSkills(w http.ResponseWriter, r *http.Request) {
	root := s.resolveQueryRoot(r.URL.Query().Get("root"))
	home, _ := os.UserHomeDir()
	ruyiHome := provider.RuyiHome(os.Getenv)

	type skillRoot struct {
		label string
		dir   string
	}
	var roots []skillRoot
	if root != "" {
		roots = append(roots,
			skillRoot{"workspace", filepath.Join(root, ".ruyi", "skills")},
			skillRoot{"workspace", filepath.Join(root, ".agents", "skills")},
			skillRoot{"workspace", filepath.Join(root, ".claude", "skills")},
		)
	}
	if ruyiHome != "" {
		roots = append(roots, skillRoot{"~/.ruyi", filepath.Join(ruyiHome, "skills")})
	}
	if home != "" {
		roots = append(roots,
			skillRoot{"~/.agents", filepath.Join(home, ".agents", "skills")},
			skillRoot{"~/.claude", filepath.Join(home, ".claude", "skills")},
			skillRoot{"~/.gemini", filepath.Join(home, ".gemini", "config", "skills")},
		)
	}

	seen := map[string]bool{}
	out := []skillSummary{}
	for _, sr := range roots {
		entries, err := os.ReadDir(sr.dir)
		if err != nil {
			continue
		}
		for _, entry := range entries {
			if !entry.IsDir() {
				continue
			}
			skillPath := filepath.Join(sr.dir, entry.Name(), "SKILL.md")
			if seen[skillPath] {
				continue
			}
			raw, err := os.ReadFile(skillPath)
			if err != nil {
				continue
			}
			seen[skillPath] = true
			name, desc := parseSkillFrontmatter(string(raw))
			if name == "" {
				name = entry.Name()
			}
			out = append(out, skillSummary{
				Name:        name,
				Description: desc,
				Source:      sr.label,
				Path:        skillPath,
			})
		}
	}
	sort.Slice(out, func(i, j int) bool {
		return strings.ToLower(out[i].Name) < strings.ToLower(out[j].Name)
	})
	writeJSON(w, http.StatusOK, map[string]any{
		"skills": out,
	})
}
