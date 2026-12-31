package provider

import "testing"

// TestThinkingLevelContract pins the single-source-of-truth thinking enum:
// every level in ThinkingLevels() is accepted, junk is not, and ResolveThinking
// never silently drops a valid level.
func TestThinkingLevelContract(t *testing.T) {
	levels := ThinkingLevels()
	if len(levels) != 7 {
		t.Fatalf("expected 7 canonical thinking levels, got %v", levels)
	}
	for _, lv := range levels {
		if !ValidThinkingMode(lv) {
			t.Fatalf("level %q listed but rejected by ValidThinkingMode", lv)
		}
	}
	for _, bad := range []string{"", "turbo", "ON", "medium "} {
		if bad != "" && ValidThinkingMode(bad) {
			t.Fatalf("invalid level %q accepted", bad)
		}
	}

	// DeepSeek object mapping: off disables, on/low/medium/high/max enable, auto omits.
	for _, lv := range []string{"on", "low", "medium", "high", "max"} {
		dec, ok := ResolveThinking(lv, ThinkingDeepSeekObject)
		if !ok || !dec.Enabled {
			t.Fatalf("deepseek-object %q should enable thinking: dec=%+v ok=%v", lv, dec, ok)
		}
	}
	if dec, ok := ResolveThinking("off", ThinkingDeepSeekObject); !ok || dec.Enabled {
		t.Fatalf("deepseek-object off should disable thinking: %+v %v", dec, ok)
	}
	if dec, ok := ResolveThinking("auto", ThinkingDeepSeekObject); !ok || dec.Enabled || dec.Effort != "" {
		t.Fatalf("deepseek-object auto should leave thinking unset: %+v %v", dec, ok)
	}

	// reasoning_effort passthrough levels.
	for _, lv := range []string{"low", "medium", "high", "max"} {
		dec, ok := ResolveThinking(lv, ThinkingReasoningEffort)
		if !ok || dec.Effort != lv {
			t.Fatalf("reasoning-effort %q must pass through as effort: %+v %v", lv, dec, ok)
		}
	}

	// anthropic-budget maps levels onto extended-thinking token budgets.
	wantBudgets := map[string]int{"low": 1024, "medium": 2048, "high": 4096, "on": 4096, "max": 8192}
	for lv, want := range wantBudgets {
		dec, ok := ResolveThinking(lv, ThinkingAnthropicBudget)
		if !ok || !dec.Enabled || dec.BudgetTokens != want {
			t.Fatalf("anthropic-budget %q must enable thinking with budget %d: %+v %v", lv, want, dec, ok)
		}
	}
	if dec, ok := ResolveThinking("off", ThinkingAnthropicBudget); !ok || dec.Enabled {
		t.Fatalf("anthropic-budget off should disable thinking: %+v %v", dec, ok)
	}
	if dec, ok := ResolveThinking("auto", ThinkingAnthropicBudget); !ok || dec.Enabled || dec.BudgetTokens != 0 {
		t.Fatalf("anthropic-budget auto should leave thinking unset: %+v %v", dec, ok)
	}

	// Unknown level on a thinking-capable format must report not-ok (no silent drop).
	if _, ok := ResolveThinking("turbo", ThinkingDeepSeekObject); ok {
		t.Fatal("invalid level must not resolve on deepseek-object")
	}
}
