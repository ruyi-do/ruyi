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
}

var allowedKinds = map[string]bool{
	"skill": true, "tool": true, "agent": true, "hook": true,
}

var allowedCapabilities = map[string]bool{
	"fs.read": true, "fs.write": true, "shell.exec": true,
	"lsp.query": true, "mcp.call": true, "question.ask": true,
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
	return nil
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
		if regErr := r.Register(m); regErr != nil {
			errs = append(errs, fmt.Errorf("%s: %w", e.Name(), regErr))
			continue
		}
		loaded++
	}
	return loaded, errs
}
