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
		events, err := store.ReadAfter(sessionID, -1)
		if err == nil {
			for _, ev := range events {
				if ev.Type == "policy/set" || ev.Type == "permission/rule-added" || ev.Type == "permission/rule-removed" {
					lastPolicySeq = ev.Seq
				}
				var data map[string]any
				if err := json.Unmarshal(ev.Data, &data); err != nil {
					continue
				}
				switch ev.Type {
				case "policy/set":
					k, _ := data["key"].(string)
					if k == "preset" {
						if v, ok := data["value"].(string); ok && v != "" {
							preset = v
						}
					} else if k == "approval" {
						if v, ok := data["value"].(string); ok && (v == "ask" || v == "never") {
							approval = v
						}
					} else if k == "workspace-roots" {
						if rawList, ok := data["value"].([]any); ok {
							next := make([]string, 0, len(rawList))
							allValid := true
							for _, item := range rawList {
								s, ok := item.(string)
								if !ok || s == "" {
									allValid = false
									break
								}
								next = append(next, s)
							}
							if allValid {
								sort.Strings(next)
								roots = next
							}
						}
					}
				case "permission/rule-added":
					rid, _ := data["ruleId"].(string)
					act, _ := data["action"].(string)
					res, _ := data["resource"].(string)
					dec, _ := data["decision"].(string)
					if rid != "" && act != "" && res != "" {
						rulesMap[rid] = PolicyRule{Action: act, Resource: res, RuleID: rid, Decision: dec}
					}
				case "permission/rule-removed":
					if rid, ok := data["ruleId"].(string); ok {
						delete(rulesMap, rid)
					}
				}
			}
		}
	}

	keys := make([]string, 0, len(rulesMap))
	for k := range rulesMap {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	rules = make([]PolicyRule, 0, len(keys))
	for _, k := range keys {
		rules = append(rules, rulesMap[k])
	}
	// Host-owned monotonic revision: any policy-affecting append advances it, so
	// capability tokens bound to this digest go stale on the next policy change.
	// The kernel treats the value as opaque.
	digest = "pol.v2:" + sessionID + ":" + strconv.Itoa(lastPolicySeq)
	return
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

// PolicyThinking returns the latest policy/set key "thinking" override, if any.
func PolicyThinking(store *eventstore.Store, sessionID string) string {
	thinking := ""
	if store == nil || sessionID == "" {
		return thinking
	}
	events, err := store.ReadAfter(sessionID, -1)
	if err != nil {
		return thinking
	}
	for _, ev := range events {
		if ev.Type != "policy/set" {
			continue
		}
		var data map[string]any
		if json.Unmarshal(ev.Data, &data) != nil {
			continue
		}
		if key, _ := data["key"].(string); key == "thinking" {
			if v, ok := data["value"].(string); ok && v != "" {
				thinking = v
			}
		}
	}
	return thinking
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

func (s *Server) syncPolicyCacheLocked(sessionID string) (digest, preset, approval string, rules []PolicyRule, thinking, route string) {
	c := &s.policyCache
	if !c.initialized || c.sessionID != sessionID {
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
	if s.store != nil && sessionID != "" {
		events, err := s.store.ReadAfter(sessionID, c.lastSeq)
		if err == nil && len(events) > 0 {
			rulesDirty := false
			for _, ev := range events {
				if ev.Seq > c.lastSeq {
					c.lastSeq = ev.Seq
				}
				if ev.Type == "policy/set" || ev.Type == "permission/rule-added" || ev.Type == "permission/rule-removed" {
					c.lastPolicySeq = ev.Seq
				}
				var data map[string]any
				if json.Unmarshal(ev.Data, &data) != nil {
					continue
				}
				switch ev.Type {
				case "policy/set":
					k, _ := data["key"].(string)
					v, _ := data["value"].(string)
					switch k {
					case "preset":
						if v != "" {
							c.preset = v
						}
					case "approval":
						if v == "ask" || v == "never" {
							c.approval = v
						}
					case "thinking":
						if v != "" {
							c.thinking = v
						}
					case "route":
						if v != "" {
							c.route = v
						}
					}
				case "permission/rule-added":
					rid, _ := data["ruleId"].(string)
					act, _ := data["action"].(string)
					res, _ := data["resource"].(string)
					dec, _ := data["decision"].(string)
					if rid != "" && act != "" && res != "" {
						c.rulesMap[rid] = PolicyRule{Action: act, Resource: res, RuleID: rid, Decision: dec}
						rulesDirty = true
					}
				case "permission/rule-removed":
					if rid, ok := data["ruleId"].(string); ok {
						delete(c.rulesMap, rid)
						rulesDirty = true
					}
				}
			}
			c.digest = "pol.v2:" + sessionID + ":" + strconv.Itoa(c.lastPolicySeq)
			if rulesDirty {
				keys := make([]string, 0, len(c.rulesMap))
				for k := range c.rulesMap {
					keys = append(keys, k)
				}
				sort.Strings(keys)
				sorted := make([]PolicyRule, 0, len(keys))
				for _, k := range keys {
					sorted = append(sorted, c.rulesMap[k])
				}
				c.sortedRules = sorted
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
	route := ""
	if store == nil || sessionID == "" {
		return route
	}
	events, err := store.ReadAfter(sessionID, -1)
	if err != nil {
		return route
	}
	for _, ev := range events {
		if ev.Type != "policy/set" {
			continue
		}
		var data map[string]any
		if json.Unmarshal(ev.Data, &data) != nil {
			continue
		}
		if key, _ := data["key"].(string); key == "route" {
			if v, ok := data["value"].(string); ok && v != "" {
				route = v
			}
		}
	}
	return route
}
