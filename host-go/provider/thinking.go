package provider

// Thinking mode contract (single source of truth for the ruyi thinking level enum).
//
// The host accepts one canonical set of thinking levels from POST /sessions/{id}/mode
// and the kernel carries the same value in request/header.config.thinkingMode. The
// adapter maps that level onto the provider wire format. Every accepted level must
// take effect — a level must never be accepted and then silently dropped.
//
// Levels:
//
//	off    -> DeepSeek thinking {type:"disabled"} (thinking is off).
//	on     -> DeepSeek thinking {type:"enabled"} (thinking on).
//	low | medium | high | max -> effort-style levels. On a deepseek-object provider
//	                            they enable thinking; on a reasoning_effort provider
//	                            they are passed through verbatim as reasoning_effort.
//	auto   -> omit the thinking field; let the provider use its own default.
const (
	ThinkingLevelOff    = "off"
	ThinkingLevelOn     = "on"
	ThinkingLevelLow    = "low"
	ThinkingLevelMedium = "medium"
	ThinkingLevelHigh   = "high"
	ThinkingLevelMax    = "max"
	ThinkingLevelAuto   = "auto"
)

// ThinkingLevels returns the canonical accepted thinking levels in documentation
// order. Callers must use this list instead of hardcoding a copy.
func ThinkingLevels() []string {
	return []string{
		ThinkingLevelAuto,
		ThinkingLevelOff,
		ThinkingLevelOn,
		ThinkingLevelLow,
		ThinkingLevelMedium,
		ThinkingLevelHigh,
		ThinkingLevelMax,
	}
}

// ValidThinkingMode reports whether v is one of the canonical thinking levels.
func ValidThinkingMode(v string) bool {
	switch v {
	case ThinkingLevelOff, ThinkingLevelOn, ThinkingLevelAuto,
		ThinkingLevelLow, ThinkingLevelMedium, ThinkingLevelHigh, ThinkingLevelMax:
		return true
	}
	return false
}

// ThinkingDecision describes how one thinking level maps onto a wire format.
// Enabled is true when the level turns thinking on; Effort is non-empty when the
// level is an effort-style passthrough for reasoning_effort providers.
type ThinkingDecision struct {
	Enabled bool
	Effort  string
	// BudgetTokens is the extended-thinking budget for wire formats that take
	// a token budget (ThinkingAnthropicBudget). Zero means unset.
	BudgetTokens int
}

// ResolveThinking maps a canonical thinking level onto a provider wire format.
// For ThinkingDeepSeekObject: off -> disabled, on/low/medium/high/max -> enabled,
// auto -> omit the field. For ThinkingReasoningEffort: low/medium/high/max pass
// through as the reasoning_effort value, on -> "high", off/auto -> omit. Unknown
// levels return ok=false so a caller never silently accepts an invalid level.
func ResolveThinking(mode string, format ThinkingFormat) (ThinkingDecision, bool) {
	switch format {
	case ThinkingDeepSeekObject:
		switch mode {
		case ThinkingLevelOff:
			return ThinkingDecision{Enabled: false}, true
		case ThinkingLevelOn, ThinkingLevelLow, ThinkingLevelMedium, ThinkingLevelHigh, ThinkingLevelMax:
			return ThinkingDecision{Enabled: true}, true
		case ThinkingLevelAuto, "":
			return ThinkingDecision{}, true
		}
	case ThinkingReasoningEffort:
		switch mode {
		case ThinkingLevelLow, ThinkingLevelMedium, ThinkingLevelHigh, ThinkingLevelMax:
			return ThinkingDecision{Enabled: true, Effort: mode}, true
		case ThinkingLevelOn:
			return ThinkingDecision{Enabled: true, Effort: ThinkingLevelHigh}, true
		case ThinkingLevelOff, ThinkingLevelAuto, "":
			return ThinkingDecision{}, true
		}
	case ThinkingAnthropicBudget:
		switch mode {
		case ThinkingLevelOff:
			return ThinkingDecision{Enabled: false}, true
		case ThinkingLevelLow:
			return ThinkingDecision{Enabled: true, BudgetTokens: 1024}, true
		case ThinkingLevelMedium:
			return ThinkingDecision{Enabled: true, BudgetTokens: 2048}, true
		case ThinkingLevelHigh, ThinkingLevelOn:
			return ThinkingDecision{Enabled: true, BudgetTokens: 4096}, true
		case ThinkingLevelMax:
			return ThinkingDecision{Enabled: true, BudgetTokens: 8192}, true
		case ThinkingLevelAuto, "":
			return ThinkingDecision{}, true
		}
	case ThinkingNone:
		// Providers with no thinking parameter accept any canonical level as a no-op
		// (the UI level cannot take effect there, but the level is still valid).
		if ValidThinkingMode(mode) || mode == "" {
			return ThinkingDecision{}, true
		}
	}
	return ThinkingDecision{}, false
}
