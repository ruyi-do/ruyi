package ehabi

import (
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"sort"

	"ruyi.local/host/eventstore"
)

// PolicyRule field order MUST stay alphabetically sorted (action, resource, ruleId)
// to match RFC 8785 canonical JSON in protocol/src/policy.ts.
type PolicyRule struct {
	Action   string `json:"action"`
	Resource string `json:"resource"`
	RuleID   string `json:"ruleId,omitempty"`
}

func FoldPolicy(store *eventstore.Store, sessionID string, workspaceRoots []string) (digest, preset, approval string, rules []PolicyRule) {
	approval = "ask"
	preset = "build"
	rulesMap := map[string]PolicyRule{}
	roots := append([]string(nil), workspaceRoots...)
	sort.Strings(roots)

	if store != nil && sessionID != "" {
		events, err := store.ReadAfter(sessionID, -1)
		if err == nil {
			for _, ev := range events {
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
	// Deterministic SHA-256 digest matching RFC 8785 canonical JSON (no HTML escaping).
	snap := map[string]any{
		"approval":       approval,
		"preset":         preset,
		"rules":          []any{},
		"savedRules":     rules,
		"workspaceRoots": roots,
	}
	raw, _ := marshalNoEscapeHTML(snap)
	sum := sha256.Sum256(raw)
	digest = hex.EncodeToString(sum[:])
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
