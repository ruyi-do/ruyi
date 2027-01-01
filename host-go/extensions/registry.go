package extensions

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	"sync"
)

const (
	HardMaxSteps      = 64
	HardMaxJobs       = 4
	HardMaxFrameBytes = 16 * 1024 * 1024
)

var (
	idPattern       = regexp.MustCompile(`^[a-zA-Z0-9][a-zA-Z0-9._-]{0,63}$`)
	ErrInvalidSpec  = errors.New("INVALID_EXTENSION_SPEC")
	ErrLimitExceeds = errors.New("HARD_LIMIT_OVERRIDE")
)

type LimitsOverride struct {
	MaxSteps      int `json:"maxSteps,omitempty"`
	MaxJobs       int `json:"maxJobs,omitempty"`
	MaxFrameBytes int `json:"maxFrameBytes,omitempty"`
}

type Manifest struct {
	ID           string         `json:"id"`
	Name         string         `json:"name"`
	Version      string         `json:"version"`
	Description  string         `json:"description,omitempty"`
	Kind         string         `json:"kind"` // skill | tool | agent | hook
	Capabilities []string       `json:"capabilities,omitempty"`
	Enabled      bool           `json:"enabled"`
	Limits       LimitsOverride `json:"limits,omitempty"`

	// Hook-kind config. Event is preTool, postTool, userPromptSubmit, or stop;
	// an empty Tools list matches every supported tool (write, edit, patch,
	// shell, read, list_dir, glob, grep, skill) for tool events.
	Event   string   `json:"event,omitempty"`
	Tools   []string `json:"tools,omitempty"`
	Command string   `json:"command,omitempty"`

	// Skill-kind config: a directory containing SKILL.md, relative to the
	// manifest's directory or absolute (but confined to it).
	SkillPath string `json:"skillPath,omitempty"`

	// SourceDir is the directory holding the manifest file. It is filled by
	// LoadFromDir and never serialized.
	SourceDir string `json:"-"`
	// Editable reports whether the manifest can be toggled or deleted through
	// the user-level extension API. It is set by list handlers only.
	Editable *bool `json:"editable,omitempty"`
}

var allowedKinds = map[string]bool{
	"skill": true, "tool": true, "agent": true, "hook": true,
}

var allowedCapabilities = map[string]bool{
	"fs.read": true, "fs.write": true, "shell.exec": true,
	"lsp.query": true, "mcp.call": true, "question.ask": true,
}

var allowedHookTools = map[string]bool{
	"write": true, "edit": true, "patch": true, "shell": true,
	"read": true, "list_dir": true, "glob": true, "grep": true, "skill": true,
}

// HookToolAllowed reports whether tool is one of the lifecycle hook tool names
// shared by hooks.json and hook-kind extension manifests.
func HookToolAllowed(tool string) bool {
	return allowedHookTools[tool]
}

// HookEventAllowed reports whether event is one of the lifecycle hook events
// shared by hooks.json and hook-kind extension manifests.
func HookEventAllowed(event string) bool {
	switch event {
	case "preTool", "postTool", "userPromptSubmit", "stop", "preLLM", "postLLM":
		return true
	}
	return false
}

// HookEventUsesTools reports whether a lifecycle event is scoped to tool
// calls. Prompt and turn events must not carry a Tools filter.
func HookEventUsesTools(event string) bool {
	return event == "preTool" || event == "postTool"
}

var sensitivePathSegments = map[string]bool{
	".git": true, ".ssh": true, ".aws": true, ".gnupg": true, ".kube": true,
}

// ValidID reports whether id satisfies the extension identifier pattern.
func ValidID(id string) bool {
	return idPattern.MatchString(id)
}

func ValidateManifest(m Manifest) error {
	if !idPattern.MatchString(m.ID) {
		return fmt.Errorf("%w: invalid extension id %q", ErrInvalidSpec, m.ID)
	}
	if strings.TrimSpace(m.Name) == "" {
		return fmt.Errorf("%w: extension %q requires a name", ErrInvalidSpec, m.ID)
	}
	if !allowedKinds[m.Kind] {
		return fmt.Errorf("%w: unsupported extension kind %q", ErrInvalidSpec, m.Kind)
	}
	for _, capName := range m.Capabilities {
		if capName == "*" || strings.Contains(capName, "*") || !allowedCapabilities[capName] {
			return fmt.Errorf("%w: disallowed capability %q", ErrInvalidSpec, capName)
		}
	}
	if m.Limits.MaxSteps > HardMaxSteps {
		return fmt.Errorf("%w: maxSteps %d exceeds hard limit %d", ErrLimitExceeds, m.Limits.MaxSteps, HardMaxSteps)
	}
	if m.Limits.MaxJobs > HardMaxJobs {
		return fmt.Errorf("%w: maxJobs %d exceeds hard limit %d", ErrLimitExceeds, m.Limits.MaxJobs, HardMaxJobs)
	}
	if m.Limits.MaxFrameBytes > HardMaxFrameBytes {
		return fmt.Errorf("%w: maxFrameBytes %d exceeds hard limit %d", ErrLimitExceeds, m.Limits.MaxFrameBytes, HardMaxFrameBytes)
	}
	switch m.Kind {
	case "hook":
		if !HookEventAllowed(m.Event) {
			return fmt.Errorf("%w: hook extension %q requires event preTool, postTool, userPromptSubmit, or stop", ErrInvalidSpec, m.ID)
		}
		if !HookEventUsesTools(m.Event) && len(m.Tools) > 0 {
			return fmt.Errorf("%w: hook extension %q event %s does not accept tools", ErrInvalidSpec, m.ID, m.Event)
		}
		for _, tool := range m.Tools {
			if !allowedHookTools[tool] {
				return fmt.Errorf("%w: hook extension %q has unsupported tool %q", ErrInvalidSpec, m.ID, tool)
			}
		}
		if strings.TrimSpace(m.Command) == "" {
			return fmt.Errorf("%w: hook extension %q requires a non-empty command", ErrInvalidSpec, m.ID)
		}
	case "skill":
		if strings.TrimSpace(m.SkillPath) == "" {
			return fmt.Errorf("%w: skill extension %q requires a non-empty skillPath", ErrInvalidSpec, m.ID)
		}
		if strings.ContainsRune(m.SkillPath, '\x00') {
			return fmt.Errorf("%w: skill extension %q has invalid skillPath", ErrInvalidSpec, m.ID)
		}
	}
	return nil
}

// ResolveSkillDir resolves a skill extension's skillPath to an existing
// directory containing SKILL.md. Relative paths and absolute paths must both
// resolve inside the manifest directory after symlink evaluation.
func ResolveSkillDir(m Manifest) (string, error) {
	if strings.TrimSpace(m.SkillPath) == "" {
		return "", fmt.Errorf("%w: skill extension %q requires a non-empty skillPath", ErrInvalidSpec, m.ID)
	}
	if strings.TrimSpace(m.SourceDir) == "" {
		return "", fmt.Errorf("%w: skill extension %q has no source directory", ErrInvalidSpec, m.ID)
	}
	rawPath := strings.TrimSpace(m.SkillPath)
	if strings.ContainsRune(rawPath, '\x00') {
		return "", fmt.Errorf("%w: skill extension %q has invalid skillPath", ErrInvalidSpec, m.ID)
	}
	for _, seg := range strings.Split(filepath.ToSlash(rawPath), "/") {
		if sensitivePathSegments[seg] {
			return "", fmt.Errorf("%w: skill extension %q skillPath uses forbidden segment %q", ErrInvalidSpec, m.ID, seg)
		}
	}
	base, err := filepath.Abs(m.SourceDir)
	if err != nil {
		return "", fmt.Errorf("%w: skill extension %q source directory: %v", ErrInvalidSpec, m.ID, err)
	}
	realBase, err := filepath.EvalSymlinks(base)
	if err != nil {
		return "", fmt.Errorf("%w: skill extension %q source directory: %v", ErrInvalidSpec, m.ID, err)
	}
	candidate := filepath.Clean(rawPath)
	if !filepath.IsAbs(candidate) {
		candidate = filepath.Join(realBase, candidate)
	}
	realCandidate, err := filepath.EvalSymlinks(candidate)
	if err != nil {
		return "", fmt.Errorf("%w: skill extension %q skillPath: %v", ErrInvalidSpec, m.ID, err)
	}
	rel, err := filepath.Rel(realBase, realCandidate)
	if err != nil || filepath.IsAbs(rel) || rel == ".." || strings.HasPrefix(rel, ".."+string(filepath.Separator)) {
		return "", fmt.Errorf("%w: skill extension %q skillPath escapes its manifest directory", ErrInvalidSpec, m.ID)
	}
	info, err := os.Stat(realCandidate)
	if err != nil || !info.IsDir() {
		return "", fmt.Errorf("%w: skill extension %q skillPath is not a directory", ErrInvalidSpec, m.ID)
	}
	skillFile := filepath.Join(realCandidate, "SKILL.md")
	if fi, err := os.Stat(skillFile); err != nil || fi.IsDir() {
		return "", fmt.Errorf("%w: skill extension %q skillPath does not contain SKILL.md", ErrInvalidSpec, m.ID)
	}
	return realCandidate, nil
}

// Registry stores validated declarative extension manifests in memory.
type Registry struct {
	mu    sync.RWMutex
	items map[string]Manifest
}

func NewRegistry() *Registry {
	return &Registry{items: map[string]Manifest{}}
}

func (r *Registry) Register(m Manifest) error {
	if err := ValidateManifest(m); err != nil {
		return err
	}
	r.mu.Lock()
	r.items[m.ID] = m
	r.mu.Unlock()
	return nil
}

func (r *Registry) Unregister(id string) bool {
	r.mu.Lock()
	_, ok := r.items[id]
	if ok {
		delete(r.items, id)
	}
	r.mu.Unlock()
	return ok
}

func (r *Registry) Get(id string) (Manifest, bool) {
	r.mu.RLock()
	m, ok := r.items[id]
	r.mu.RUnlock()
	return m, ok
}

func (r *Registry) List() []Manifest {
	r.mu.RLock()
	out := make([]Manifest, 0, len(r.items))
	for _, m := range r.items {
		out = append(out, m)
	}
	r.mu.RUnlock()
	sort.Slice(out, func(i, j int) bool { return out[i].ID < out[j].ID })
	return out
}

// LoadFromDir scans JSON manifest files under dir and registers valid ones.
func (r *Registry) LoadFromDir(dir string) (loaded int, errs []error) {
	entries, err := os.ReadDir(dir)
	if err != nil {
		if os.IsNotExist(err) {
			return 0, nil
		}
		return 0, []error{err}
	}
	sourceDir, absErr := filepath.Abs(dir)
	if absErr != nil {
		sourceDir = filepath.Clean(dir)
	}
	for _, e := range entries {
		if e.IsDir() || !strings.HasSuffix(e.Name(), ".json") {
			continue
		}
		path := filepath.Join(dir, e.Name())
		raw, rErr := os.ReadFile(path)
		if rErr != nil {
			errs = append(errs, rErr)
			continue
		}
		var m Manifest
		if uErr := json.Unmarshal(raw, &m); uErr != nil {
			errs = append(errs, fmt.Errorf("%s: %w", e.Name(), uErr))
			continue
		}
		m.SourceDir = sourceDir
		if regErr := r.Register(m); regErr != nil {
			errs = append(errs, fmt.Errorf("%s: %w", e.Name(), regErr))
			continue
		}
		loaded++
	}
	return loaded, errs
}
