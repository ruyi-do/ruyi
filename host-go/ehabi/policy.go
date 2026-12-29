package ehabi

import (
	"bytes"
	"encoding/json"
	"sort"
	"strconv"

	"ruyi.local/host/eventstore"
)

// PolicyRule field order is stable for host JSON responses; policyDigest is a
// host-owned revision token derived from the append-only policy event sequence.
type PolicyRule struct {
	Action   string `json:"action"`
	Resource string `json:"resource"`
	RuleID   string `json:"ruleId,omitempty"`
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
					if rid != "" && act != "" && res != "" {
						rulesMap[rid] = PolicyRule{Action: act, Resource: res, RuleID: rid}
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

func (s *Server) foldedPolicy(sessionID string) (digest, preset, approval string, rules []PolicyRule) {
	return FoldPolicy(s.store, sessionID, s.roots)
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
