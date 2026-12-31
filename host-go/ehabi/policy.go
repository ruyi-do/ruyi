package ehabi

import (
	"bytes"
	"encoding/json"
	"errors"
	"sort"
	"strconv"
	"strings"

	"ruyi.local/host/eventstore"
	"ruyi.local/host/provider"
)

// PolicyRule field order is stable for host JSON responses; policyDigest is a
// host-owned revision token derived from the append-only policy event sequence.
type PolicyRule struct {
	Action   string `json:"action"`
	Resource string `json:"resource"`
	RuleID   string `json:"ruleId,omitempty"`
	Decision string `json:"decision,omitempty"` // allow (default) | ask | deny
}

func FoldPolicy(store *eventstore.Store, sessionID string, workspaceRoots []string) (digest, preset, approval string, rules []PolicyRule) {
	approval = "ask"
	preset = "build"
	rulesMap := map[string]PolicyRule{}
	lastPolicySeq := -1
	roots := append([]string(nil), workspaceRoots...)
	sort.Strings(roots)

	if store != nil && sessionID != "" {
		if events, err := store.ReadAfter(sessionID, -1); err == nil {
			for _, ev := range events {
				if isPolicyEvent(ev.Type) {
					lastPolicySeq = ev.Seq
				}
				applyFoldPolicyEvent(ev, &preset, &approval, &roots, rulesMap)
			}
		}
	}

	rules = sortPolicyRules(rulesMap)
	// Host-owned monotonic revision: any policy-affecting append advances it, so
	// capability tokens bound to this digest go stale on the next policy change.
	// The kernel treats the value as opaque.
	digest = "pol.v2:" + sessionID + ":" + strconv.Itoa(lastPolicySeq)
	return
}

func isPolicyEvent(evType string) bool {
	return evType == "policy/set" || evType == "permission/rule-added" || evType == "permission/rule-removed"
}

func applyFoldPolicyEvent(ev eventstore.Event, preset, approval *string, roots *[]string, rulesMap map[string]PolicyRule) {
	var data map[string]any
	if err := json.Unmarshal(ev.Data, &data); err != nil {
		return
	}
	switch ev.Type {
	case "policy/set":
		k, _ := data["key"].(string)
		applyPolicySetKey(k, data["value"], preset, approval, roots)
	case "permission/rule-added":
		applyRuleAdded(data, rulesMap)
	case "permission/rule-removed":
		if rid, ok := data["ruleId"].(string); ok {
			delete(rulesMap, rid)
		}
	}
}

func applyPolicySetKey(key string, rawVal any, preset, approval *string, roots *[]string) {
	switch key {
	case "preset":
		if v, ok := rawVal.(string); ok && v != "" {
			*preset = v
		}
	case "approval":
		if v, ok := rawVal.(string); ok && (v == "ask" || v == "never") {
			*approval = v
		}
	case "workspace-roots":
		if next, ok := parseNonEmptyStringSlice(rawVal); ok {
			sort.Strings(next)
			*roots = next
		}
	}
}

func parseNonEmptyStringSlice(raw any) ([]string, bool) {
	rawList, ok := raw.([]any)
	if !ok {
		return nil, false
	}
	out := make([]string, 0, len(rawList))
	for _, item := range rawList {
		s, ok := item.(string)
		if !ok || s == "" {
			return nil, false
		}
		out = append(out, s)
	}
	return out, true
}

func applyRuleAdded(data map[string]any, rulesMap map[string]PolicyRule) bool {
	rid, _ := data["ruleId"].(string)
	act, _ := data["action"].(string)
	res, _ := data["resource"].(string)
	dec, _ := data["decision"].(string)
	if rid == "" || act == "" || res == "" {
		return false
	}
	rulesMap[rid] = PolicyRule{Action: act, Resource: res, RuleID: rid, Decision: dec}
	return true
}

func sortPolicyRules(rulesMap map[string]PolicyRule) []PolicyRule {
	keys := make([]string, 0, len(rulesMap))
	for k := range rulesMap {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	rules := make([]PolicyRule, 0, len(keys))
	for _, k := range keys {
		rules = append(rules, rulesMap[k])
	}
	return rules
}

// marshalNoEscapeHTML matches JS JSON.stringify behavior for <, >, & characters.
func marshalNoEscapeHTML(v any) ([]byte, error) {
	var buf bytes.Buffer
	enc := json.NewEncoder(&buf)
	enc.SetEscapeHTML(false)
	if err := enc.Encode(v); err != nil {
		return nil, err
	}
	return bytes.TrimSuffix(buf.Bytes(), []byte("\n")), nil
}

// latestPolicyString returns the latest policy/set value for key, if non-empty.
func latestPolicyString(store *eventstore.Store, sessionID, key string) string {
	val := ""
	if store == nil || sessionID == "" {
		return val
	}
	events, err := store.ReadAfter(sessionID, -1)
	if err != nil {
		return val
	}
	for _, ev := range events {
		if ev.Type != "policy/set" {
			continue
		}
		var data map[string]any
		if json.Unmarshal(ev.Data, &data) != nil {
			continue
		}
		if k, _ := data["key"].(string); k == key {
			if v, ok := data["value"].(string); ok && v != "" {
				val = v
			}
		}
	}
	return val
}

// PolicyThinking returns the latest policy/set key "thinking" override, if any.
func PolicyThinking(store *eventstore.Store, sessionID string) string {
	return latestPolicyString(store, sessionID, "thinking")
}

type policyFoldCache struct {
	initialized   bool
	sessionID     string
	lastSeq       int
	lastPolicySeq int
	preset        string
	approval      string
	rulesMap      map[string]PolicyRule
	thinking      string
	route         string
	digest        string
	sortedRules   []PolicyRule
}

func (c *policyFoldCache) reset(sessionID string) {
	c.initialized = true
	c.sessionID = sessionID
	c.lastSeq = -1
	c.lastPolicySeq = -1
	c.preset = "build"
	c.approval = "ask"
	c.rulesMap = map[string]PolicyRule{}
	c.thinking = ""
	c.route = ""
	c.digest = "pol.v2:" + sessionID + ":-1"
	c.sortedRules = []PolicyRule{}
}

func (c *policyFoldCache) applyEvent(ev eventstore.Event) (rulesDirty bool) {
	if ev.Seq > c.lastSeq {
		c.lastSeq = ev.Seq
	}
	if isPolicyEvent(ev.Type) {
		c.lastPolicySeq = ev.Seq
	}
	var data map[string]any
	if json.Unmarshal(ev.Data, &data) != nil {
		return false
	}
	switch ev.Type {
	case "policy/set":
		k, _ := data["key"].(string)
		v, _ := data["value"].(string)
		c.applyPolicySet(k, v)
		return false
	case "permission/rule-added":
		return applyRuleAdded(data, c.rulesMap)
	case "permission/rule-removed":
		if rid, ok := data["ruleId"].(string); ok {
			delete(c.rulesMap, rid)
			return true
		}
	}
	return false
}

func (c *policyFoldCache) applyPolicySet(key, val string) {
	switch key {
	case "preset":
		if val != "" {
			c.preset = val
		}
	case "approval":
		if val == "ask" || val == "never" {
			c.approval = val
		}
	case "thinking":
		if val != "" {
			c.thinking = val
		}
	case "route":
		if val != "" {
			c.route = val
		}
	}
}

func (s *Server) syncPolicyCacheLocked(sessionID string) (digest, preset, approval string, rules []PolicyRule, thinking, route string) {
	c := &s.policyCache
	if !c.initialized || c.sessionID != sessionID {
		c.reset(sessionID)
	}
	if s.store != nil && sessionID != "" {
		if events, err := s.store.ReadAfter(sessionID, c.lastSeq); err == nil && len(events) > 0 {
			rulesDirty := false
			for _, ev := range events {
				if c.applyEvent(ev) {
					rulesDirty = true
				}
			}
			c.digest = "pol.v2:" + sessionID + ":" + strconv.Itoa(c.lastPolicySeq)
			if rulesDirty {
				c.sortedRules = sortPolicyRules(c.rulesMap)
			}
		}
	}
	rulesCopy := make([]PolicyRule, len(c.sortedRules))
	copy(rulesCopy, c.sortedRules)
	return c.digest, c.preset, c.approval, rulesCopy, c.thinking, c.route
}

func (s *Server) foldedPolicy(sessionID string) (digest, preset, approval string, rules []PolicyRule) {
	s.mu.Lock()
	digest, preset, approval, rules, _, _ = s.syncPolicyCacheLocked(sessionID)
	s.mu.Unlock()
	return
}

func (s *Server) policyThinking(sessionID string) string {
	s.mu.Lock()
	_, _, _, _, thinking, _ := s.syncPolicyCacheLocked(sessionID)
	s.mu.Unlock()
	return thinking
}

func (s *Server) policyRoute(sessionID string) string {
	s.mu.Lock()
	_, _, _, _, _, route := s.syncPolicyCacheLocked(sessionID)
	s.mu.Unlock()
	return route
}

// verifyThinkingMode is the host-side guard for the kernel-declared
// request/header.config.thinkingMode. The kernel owns that field (it reads the
// folded policy at the turn boundary and writes the value into the header it
// hashes); the host must not silently rewrite it. This guard only rejects a
// level the host would not accept — a mismatch with the folded policy is not
// an error because a user can switch thinking mid-turn, in which case the
// in-flight kernel keeps the mode it declared in its header.
func verifyThinkingMode(kernelMode string) error {
	mode := strings.ToLower(strings.TrimSpace(kernelMode))
	if mode != "" && !provider.ValidThinkingMode(mode) {
		return errors.New("llm.call thinkingMode " + strconv.Quote(kernelMode) + " is not a valid thinking level")
	}
	return nil
}

// PolicyRoute returns the latest route override recorded via policy/set{key:"route"}.
func PolicyRoute(store *eventstore.Store, sessionID string) string {
	return latestPolicyString(store, sessionID, "route")
}
