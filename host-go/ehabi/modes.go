package ehabi

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"path/filepath"
	"strings"
	"sync"
)

const (
	ModeReal   = "real"
	ModeDryRun = "dry-run"
	ModeReplay = "replay"
)

func NormalizeMode(raw string) string {
	switch raw {
	case ModeDryRun, ModeReplay:
		return raw
	default:
		return ModeReal
	}
}

// FixtureStore records and replays EHABI effect outcomes for DryRun/Replay modes.
type FixtureStore struct {
	mu      sync.RWMutex
	effects map[string]json.RawMessage
}

func NewFixtureStore() *FixtureStore {
	return &FixtureStore{effects: map[string]json.RawMessage{}}
}

func (f *FixtureStore) RecordEffect(key string, result any) {
	if f == nil || key == "" {
		return
	}
	b, err := marshalNoEscapeHTML(result)
	if err != nil {
		return
	}
	f.mu.Lock()
	f.effects[key] = json.RawMessage(b)
	f.mu.Unlock()
}

func (f *FixtureStore) GetEffect(key string) (any, bool) {
	if f == nil || key == "" {
		return nil, false
	}
	f.mu.RLock()
	raw, ok := f.effects[key]
	f.mu.RUnlock()
	if !ok {
		return nil, false
	}
	var out any
	if err := json.Unmarshal(raw, &out); err != nil {
		return nil, false
	}
	return out, true
}

// Export returns a copy of all recorded effect fixtures keyed by effectFixtureKey.
func (f *FixtureStore) Export() map[string]json.RawMessage {
	out := map[string]json.RawMessage{}
	if f == nil {
		return out
	}
	f.mu.RLock()
	for k, v := range f.effects {
		cp := make(json.RawMessage, len(v))
		copy(cp, v)
		out[k] = cp
	}
	f.mu.RUnlock()
	return out
}

// Import merges recorded effect fixtures into the store and returns how many entries were imported.
func (f *FixtureStore) Import(entries map[string]json.RawMessage) int {
	if f == nil || len(entries) == 0 {
		return 0
	}
	n := 0
	f.mu.Lock()
	for k, v := range entries {
		if k == "" || len(v) == 0 || !json.Valid(v) {
			continue
		}
		cp := make(json.RawMessage, len(v))
		copy(cp, v)
		f.effects[k] = cp
		n++
	}
	f.mu.Unlock()
	return n
}

func effectFixtureKey(method string, rawParams json.RawMessage) string {
	sum := sha256.Sum256(append([]byte(method+"\x00"), rawParams...))
	return method + ":" + hex.EncodeToString(sum[:])[:24]
}

func wildcardMatch(pattern, value string) bool {
	matched, err := filepath.Match(pattern, value)
	if err == nil && matched {
		return true
	}
	if strings.HasSuffix(pattern, " *") {
		prefix := strings.TrimSuffix(pattern, " *")
		return value == prefix || strings.HasPrefix(value, prefix+" ")
	}
	if strings.HasSuffix(pattern, "*") {
		return strings.HasPrefix(value, strings.TrimSuffix(pattern, "*"))
	}
	return pattern == value
}

// simulatedPolicyDecision applies full deny > ask > allow precedence for DryRun previews.
func simulatedPolicyDecision(action, resource string, rules []PolicyRule, approvalPolicy string) string {
	matchedAllow := false
	matchedAsk := false
	for _, r := range rules {
		if r.Action != action || !wildcardMatch(r.Resource, resource) {
			continue
		}
		switch r.Decision {
		case "deny":
			return "would_deny"
		case "ask":
			matchedAsk = true
		default:
			matchedAllow = true
		}
	}
	if matchedAsk {
		if approvalPolicy == "never" {
			return "would_deny"
		}
		return "would_ask"
	}
	if matchedAllow {
		return "would_allow"
	}
	if approvalPolicy == "never" {
		return "would_deny"
	}
	return "would_ask"
}
