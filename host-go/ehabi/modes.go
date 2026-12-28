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

func simulatedPolicyDecision(action, resource string, rules []PolicyRule, approvalPolicy string) string {
	for _, r := range rules {
		if r.Action == action && wildcardMatch(r.Resource, resource) {
			return "would_allow"
		}
	}
	if approvalPolicy == "never" {
		return "would_deny"
	}
	return "would_ask"
}
