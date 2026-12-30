package adapter

import (
	"encoding/json"
	"testing"

	"ruyi.local/host/provider"
)

// TestBuildBodyThinkingContractEveryLevelTakesEffect pins the GAP-02 contract:
// every accepted thinking level maps to a wire field on a deepseek-object provider
// and nothing is silently dropped.
func TestBuildBodyThinkingContractEveryLevelTakesEffect(t *testing.T) {
	ds := &Client{ProviderName: "DeepSeek", ThinkingFormat: provider.ThinkingDeepSeekObject}
	cases := []struct {
		mode      string
		wantField bool   // thinking field present?
		wantType  string // thinking.type when present
	}{
		{"off", true, "disabled"},
		{"on", true, "enabled"},
		{"low", true, "enabled"},
		{"medium", true, "enabled"},
		{"high", true, "enabled"},
		{"max", true, "enabled"},
		{"auto", false, ""},
		{"", false, ""},
	}
	for _, tc := range cases {
		body := ds.BuildBody("deepseek-flash", nil, tc.mode)
		if tc.wantField {
			if body.Thinking == nil || body.Thinking.Type != tc.wantType {
				t.Fatalf("mode %q: want thinking.type=%q, got %+v", tc.mode, tc.wantType, body.Thinking)
			}
		} else if body.Thinking != nil {
			t.Fatalf("mode %q: expected no thinking field, got %+v", tc.mode, body.Thinking)
		}
		// Round-trip through JSON to confirm what the wire actually carries.
		raw, err := json.Marshal(body)
		if err != nil {
			t.Fatalf("marshal: %v", err)
		}
		var got map[string]any
		if err := json.Unmarshal(raw, &got); err != nil {
			t.Fatalf("unmarshal: %v", err)
		}
		if _, present := got["thinking"]; present != tc.wantField {
			t.Fatalf("mode %q: wire thinking present=%v want %v (%s)", tc.mode, present, tc.wantField, raw)
		}
	}
}

// TestBuildBodyThinkingContractHonoursReasoningEffort pins the passthrough for
// reasoning_effort-compatible providers: effort levels become reasoning_effort.
func TestBuildBodyThinkingContractHonoursReasoningEffort(t *testing.T) {
	re := &Client{ProviderName: "Compatible", ThinkingFormat: provider.ThinkingReasoningEffort}
	cases := []struct {
		mode       string
		wantEffort string
	}{
		{"low", "low"},
		{"medium", "medium"},
		{"high", "high"},
		{"max", "max"},
		{"on", provider.ThinkingLevelHigh},
		{"off", ""},
		{"auto", ""},
	}
	for _, tc := range cases {
		body := re.BuildBody("compat-model", nil, tc.mode)
		if body.ReasoningEffort != tc.wantEffort {
			t.Fatalf("mode %q: reasoning_effort=%q want %q", tc.mode, body.ReasoningEffort, tc.wantEffort)
		}
		// reasoning_effort providers never get the deepseek thinking object.
		if body.Thinking != nil {
			t.Fatalf("mode %q: reasoning_effort provider must not set thinking, got %+v", tc.mode, body.Thinking)
		}
	}
}

// TestBuildBodyThinkingNoneProviderOmitsField: a provider with no thinking
// parameter must not get a thinking field for any level.
func TestBuildBodyThinkingNoneProviderOmitsField(t *testing.T) {
	none := &Client{ProviderName: "Ollama", ThinkingFormat: provider.ThinkingNone}
	for _, mode := range provider.ThinkingLevels() {
		body := none.BuildBody("qwen3-coder", nil, mode)
		if body.Thinking != nil || body.ReasoningEffort != "" {
			t.Fatalf("mode %q: thinking-none provider must omit thinking+reasoning_effort, got %+v %q", mode, body.Thinking, body.ReasoningEffort)
		}
	}
}