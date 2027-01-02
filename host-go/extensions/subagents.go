package extensions

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"
)

type SubagentSpec struct {
	ID           string   `json:"id"`
	Name         string   `json:"name"`
	Description  string   `json:"description,omitempty"`
	Model        string   `json:"model,omitempty"`
	MaxSteps     int      `json:"maxSteps,omitempty"`
	ReadOnly     bool     `json:"readonly,omitempty"`
	SystemPrompt string   `json:"systemPrompt"`
	AllowedTools []string `json:"allowedTools,omitempty"`
}

var knownSubagentTools = map[string]bool{
	"read": true, "write": true, "edit": true, "patch": true,
	"shell": true, "lsp": true, "question": true,
}

var readonlySubagentTools = map[string]bool{
	"read": true, "lsp": true, "question": true,
}

// ValidateSubagent ensures subagents cannot exceed hard step caps or escalate past readonly mode.
func ValidateSubagent(s SubagentSpec) error {
	if !idPattern.MatchString(s.ID) {
		return fmt.Errorf("%w: invalid subagent id %q", ErrInvalidSpec, s.ID)
	}
	if strings.TrimSpace(s.Name) == "" {
		return fmt.Errorf("%w: subagent %q requires a name", ErrInvalidSpec, s.ID)
	}
	if strings.TrimSpace(s.SystemPrompt) == "" {
		return fmt.Errorf("%w: subagent %q requires systemPrompt", ErrInvalidSpec, s.ID)
	}
	if s.MaxSteps < 0 || s.MaxSteps > HardMaxSteps {
		return fmt.Errorf("%w: subagent maxSteps %d must be in 0..%d", ErrLimitExceeds, s.MaxSteps, HardMaxSteps)
	}
	for _, t := range s.AllowedTools {
		if t == "*" || !knownSubagentTools[t] {
			return fmt.Errorf("%w: unknown or wildcard tool %q", ErrInvalidSpec, t)
		}
		if s.ReadOnly && !readonlySubagentTools[t] {
			return fmt.Errorf("%w: readonly subagent %q cannot allow mutating tool %q", ErrInvalidSpec, s.ID, t)
		}
	}
	return nil
}

// LoadSubagentsFromDirs loads valid *.json subagent definitions from dirs, deduplicating by ID.
func LoadSubagentsFromDirs(dirs []string) []SubagentSpec {
	seen := map[string]SubagentSpec{}
	for _, dir := range dirs {
		if strings.TrimSpace(dir) == "" {
			continue
		}
		entries, err := os.ReadDir(dir)
		if err != nil {
			continue
		}
		for _, e := range entries {
			if e.IsDir() || !strings.HasSuffix(e.Name(), ".json") {
				continue
			}
			fullPath := filepath.Join(dir, e.Name())
			info, err := os.Lstat(fullPath)
			if err != nil || !info.Mode().IsRegular() {
				continue
			}
			raw, err := os.ReadFile(fullPath)
			if err != nil {
				continue
			}
			var spec SubagentSpec
			if json.Unmarshal(raw, &spec) != nil {
				continue
			}
			if ValidateSubagent(spec) != nil {
				continue
			}
			if _, exists := seen[spec.ID]; !exists {
				seen[spec.ID] = spec
			}
		}
	}
	out := make([]SubagentSpec, 0, len(seen))
	for _, spec := range seen {
		out = append(out, spec)
	}
	sort.Slice(out, func(i, j int) bool { return out[i].ID < out[j].ID })
	return out
}
