package httpapi

import (
	"encoding/json"
	"regexp"
	"strings"

	"ruyi.local/host/eventstore"
)

const redactedPlaceholder = "[REDACTED]"

var exportSecretPatterns = []*regexp.Regexp{
	regexp.MustCompile(`(?i)\b(bearer\s+)[A-Za-z0-9._~+/=-]{8,}`),
	regexp.MustCompile(`\bsk-[A-Za-z0-9_-]{12,}\b`),
	regexp.MustCompile(`\b(gh[pousr]_[A-Za-z0-9]{12,}|github_pat_[A-Za-z0-9_]{12,})\b`),
	regexp.MustCompile(`\bAKIA[0-9A-Z]{16}\b`),
	regexp.MustCompile(`\bAIza[0-9A-Za-z_-]{20,}\b`),
	regexp.MustCompile(`\bxox[baprs]-[A-Za-z0-9-]{10,}\b`),
	regexp.MustCompile(`(?s)-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----.*?-----END [A-Z0-9 ]*PRIVATE KEY-----`),
}

// redactStringForExport replaces known secret formats and the active host
// client token with [REDACTED] for outbound session exports.
func redactStringForExport(s string, hostToken string) string {
	if hostToken != "" && strings.Contains(s, hostToken) {
		s = strings.ReplaceAll(s, hostToken, redactedPlaceholder)
	}
	for i, re := range exportSecretPatterns {
		if i == 0 {
			s = re.ReplaceAllString(s, "${1}"+redactedPlaceholder)
			continue
		}
		s = re.ReplaceAllString(s, redactedPlaceholder)
	}
	return s
}

func redactValueForExport(v any, hostToken string) any {
	switch x := v.(type) {
	case string:
		return redactStringForExport(x, hostToken)
	case []any:
		out := make([]any, len(x))
		for i, elem := range x {
			out[i] = redactValueForExport(elem, hostToken)
		}
		return out
	case map[string]any:
		out := make(map[string]any, len(x))
		for k, val := range x {
			out[k] = redactValueForExport(val, hostToken)
		}
		return out
	default:
		return v
	}
}

// redactEventsForExport returns a copy of events with secret values redacted in
// event Data payloads. The underlying SQLite append-only log is never modified.
func redactEventsForExport(events []eventstore.Event, hostToken string) []eventstore.Event {
	out := make([]eventstore.Event, len(events))
	for i, ev := range events {
		out[i] = ev
		if len(ev.Data) == 0 {
			continue
		}
		var decoded any
		if err := json.Unmarshal(ev.Data, &decoded); err != nil {
			redacted := redactStringForExport(string(ev.Data), hostToken)
			out[i].Data = json.RawMessage(redacted)
			continue
		}
		cleaned := redactValueForExport(decoded, hostToken)
		encoded, err := json.Marshal(cleaned)
		if err != nil {
			continue
		}
		out[i].Data = json.RawMessage(encoded)
	}
	return out
}
