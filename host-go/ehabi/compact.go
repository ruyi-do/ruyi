package ehabi

import (
	"context"
	"encoding/json"
	"strings"
	"unicode/utf8"

	"ruyi.local/host/adapter"
)

const (
	maxCompactPromptBytes  = 2 * 1024 * 1024
	maxCompactSummaryBytes = 16 * 1024
)

// compactSummarizePrompt asks for a compact structured summary that preserves
// the state needed to resume work, instead of a generic gist. Sections are
// required whenever the corresponding facts appear in the input context.
const compactSummarizePrompt = `Summarize the following compacted conversation context for a coding agent. Produce a compact structured summary that preserves the state needed to continue the task. Include these sections in order (omit a section only if it is not present in the context):
- Original user goal: what the user asked for, including explicit requirements and constraints.
- Files changed and intent: each file path and the intent of its changes (made or still pending).
- Decisions and constraints: decisions taken and why, plus repository, environment, or policy constraints.
- Commands and tests run: exact commands and their results, including failures.
- Unresolved errors: active failures, error messages, and anything already tried.
- Open tasks and next steps: remaining work in order.
- Key file paths and identifiers: exact paths, symbols, IDs, branch and commit references.

Format the result as Markdown. The next model will only see this checkpoint plus the recent tail, so preserve decisions, constraints, exact paths/commands, and unfinished steps. Keep it concise, do not invent facts, and quote paths, commands, and identifiers verbatim.

`

func truncateRunes(s string, maxRunes int) string {
	if maxRunes <= 0 {
		return ""
	}
	count := 0
	for i := range s {
		if count == maxRunes {
			return s[:i] + "..."
		}
		count++
	}
	return s
}

// Mirrors kernel/compaction.blood:truncate_utf8_bytes.
func truncateUTF8Bytes(s string, maxBytes int) string {
	if len(s) <= maxBytes {
		return s
	}
	cut := maxBytes
	for cut > 0 && !utf8.RuneStart(s[cut]) {
		cut--
	}
	return s[:cut]
}

// Mirrors kernel/compaction.blood:suffix_utf8_bytes.
func suffixUTF8Bytes(s string, maxBytes int) string {
	if len(s) <= maxBytes {
		return s
	}
	cut := len(s) - maxBytes
	for cut < len(s) && !utf8.RuneStart(s[cut]) {
		cut++
	}
	return s[cut:]
}

// compactPromptBudgetBytes derives a conservative input budget from the
// summary model's real context window, leaving room for output and instructions.
// Mirrors kernel/compaction.blood:compact_prompt_budget_bytes.
func compactPromptBudgetBytes(contextWindow int) int {
	if contextWindow <= 0 {
		contextWindow = DefaultContextWindow
	}
	budget := contextWindow * 165 / 100
	if budget < 64*1024 {
		budget = 64 * 1024
	}
	if budget > maxCompactPromptBytes {
		budget = maxCompactPromptBytes
	}
	return budget
}

// compactPromptInput keeps the original goal at the head and the newest work at
// the tail when the compacted span exceeds the summary model's input budget.
// Mirrors kernel/compaction.blood:compact_prompt_input.
func compactPromptInput(texts []string, maxBytes int) string {
	joined := strings.Join(texts, "\n---\n")
	if maxBytes <= 0 || len(joined) <= maxBytes {
		return joined
	}
	const omission = "\n\n[... middle context omitted to fit the summary model window ...]\n\n"
	if maxBytes <= len(omission)+2 {
		return truncateUTF8Bytes(joined, maxBytes)
	}
	available := maxBytes - len(omission)
	headBytes := available * 2 / 5
	tailBytes := available - headBytes
	return truncateUTF8Bytes(joined, headBytes) + omission + suffixUTF8Bytes(joined, tailBytes)
}

func compactEntryText(raw string) string {
	trimmed := strings.TrimSpace(raw)
	if trimmed == "" || !strings.HasPrefix(trimmed, "{") {
		return trimmed
	}
	var msg struct {
		Role    string          `json:"role"`
		Content json.RawMessage `json:"content"`
	}
	if err := json.Unmarshal([]byte(trimmed), &msg); err != nil {
		return trimmed
	}
	if msg.Role == "" && len(msg.Content) == 0 {
		return trimmed
	}
	role := msg.Role
	switch role {
	case "tool-result", "tool":
		role = "tool result"
	case "":
		role = "context"
	}
	content := compactContentText(msg.Content)
	if content == "" {
		return trimmed
	}
	return role + ": " + content
}

func compactContentText(raw json.RawMessage) string {
	if len(raw) == 0 {
		return ""
	}
	var text string
	if json.Unmarshal(raw, &text) == nil {
		return strings.TrimSpace(text)
	}
	var blocks []map[string]any
	if json.Unmarshal(raw, &blocks) != nil {
		return ""
	}
	parts := make([]string, 0, len(blocks))
	reasoningParts := make([]string, 0, len(blocks))
	for _, block := range blocks {
		blockType, _ := block["type"].(string)
		switch blockType {
		case "text":
			if value, ok := block["text"].(string); ok && strings.TrimSpace(value) != "" {
				parts = append(parts, strings.TrimSpace(value))
			}
		case "reasoning":
			if value, ok := block["text"].(string); ok && strings.TrimSpace(value) != "" {
				reasoningParts = append(reasoningParts, strings.TrimSpace(value))
			} else if value, ok := block["thinking"].(string); ok && strings.TrimSpace(value) != "" {
				reasoningParts = append(reasoningParts, strings.TrimSpace(value))
			}
		case "tool-call", "tool_use":
			name, _ := block["name"].(string)
			args, _ := block["argumentsRaw"].(string)
			if args == "" {
				if input, ok := block["input"]; ok {
					if encoded, err := json.Marshal(input); err == nil {
						args = string(encoded)
					}
				}
			}
			if name != "" {
				parts = append(parts, strings.TrimSpace("tool_call "+name+" "+args))
			}
		}
	}
	if len(parts) == 0 {
		return strings.Join(reasoningParts, "\n")
	}
	return strings.Join(parts, "\n")
}

func buildMechanicalSummary(texts []string) string {
	var b strings.Builder
	b.WriteString("Compacted context summary:\n")
	for _, t := range texts {
		line := strings.TrimSpace(compactEntryText(t))
		if line == "" {
			continue
		}
		line = truncateRunes(line, 300)
		b.WriteString("- ")
		b.WriteString(strings.ReplaceAll(line, "\n", " "))
		b.WriteByte('\n')
		if b.Len() > 4000 {
			break
		}
	}
	return strings.TrimSpace(b.String())
}

func (s *Server) handleCompactSummarize(ctx context.Context, id, rawParams json.RawMessage) *rpcResponse {
	key := effectFixtureKey("compact.summarize", rawParams)
	if s.mode == ModeReplay {
		if rec, ok := s.fixtures.GetEffect(key); ok {
			return okResp(id, rec)
		}
		return okResp(id, map[string]any{
			"ok":    false,
			"error": map[string]string{"code": "REPLAY_MISMATCH", "message": "no recorded compact.summarize outcome"},
		})
	}
	var p struct {
		Texts []string `json:"texts"`
		Model string   `json:"model"`
	}
	if err := json.Unmarshal(rawParams, &p); err != nil || len(p.Texts) == 0 {
		return errResp(id, -32602, "compact.summarize requires a non-empty texts[] array of strings", nil)
	}
	summary := buildMechanicalSummary(p.Texts)
	strategy := "mechanical"
	fallbackReason := "provider registry not configured"

	if s.mode == ModeDryRun {
		res := map[string]any{
			"summary":   summary,
			"strategy":  strategy,
			"simulated": true,
		}
		s.fixtures.RecordEffect(key, res)
		return okResp(id, res)
	}

	var durationMs int64
	var promptTok, outTok, cacheRead, cacheWrite int
	var usedModel, fallbackFrom string

	if s.providers != nil {
		requestedModel := strings.TrimSpace(p.Model)
		if requestedModel == "" {
			requestedModel = s.policyRoute(s.sessionID)
		}
		if requestedModel == "" {
			requestedModel = s.initialModel
		}
		promptBudget := compactPromptBudgetBytes(s.contextWindowForRoute(requestedModel))
		joined := compactPromptInput(p.Texts, promptBudget)
		prompt := compactSummarizePrompt + joined
		rr := s.streamWithRouting(ctx, routedStreamRequest{
			PrimaryRef:        requestedModel,
			ThinkingMode:      "off",
			Messages:          []adapter.Message{{Role: "user", Content: prompt}},
			MaxTextBytes:      maxCompactSummaryBytes,
			RequireStopFinish: true,
			SkipEmptyAuth:     true,
		})
		durationMs = rr.DurationMs
		promptTok, outTok, cacheRead, cacheWrite = rr.PromptTokens, rr.OutputTokens, rr.CacheRead, rr.CacheWrite
		usedModel = rr.UsedModel
		fallbackFrom = rr.FallbackFrom
		if rr.OK && rr.FinishReason == "stop" {
			if trimmed := strings.TrimSpace(rr.Text); trimmed != "" {
				summary = trimmed
				strategy = "model"
				fallbackReason = ""
			} else {
				fallbackReason = "model returned an empty summary"
			}
		} else if rr.FailureCode != "" {
			fallbackReason = rr.FailureCode
			if strings.TrimSpace(rr.FailureMsg) != "" {
				fallbackReason += ": " + strings.TrimSpace(rr.FailureMsg)
			}
		} else if rr.FinishReason != "" && rr.FinishReason != "stop" {
			fallbackReason = "model finish reason " + rr.FinishReason
		} else {
			fallbackReason = "model summary unavailable"
		}
	}
	res := map[string]any{
		"summary":    summary,
		"strategy":   strategy,
		"durationMs": durationMs,
	}
	if strategy != "model" && fallbackReason != "" {
		res["fallbackReason"] = fallbackReason
	}
	hasUsage := promptTok > 0 || outTok > 0 || cacheRead > 0 || cacheWrite > 0
	if hasUsage {
		res["usage"] = map[string]any{
			"inputTokens":      promptTok,
			"cacheReadTokens":  cacheRead,
			"cacheWriteTokens": cacheWrite,
			"outputTokens":     outTok,
		}
	}
	if usedModel != "" && (strategy == "model" || hasUsage) {
		res["usedModel"] = usedModel
	}
	if fallbackFrom != "" && (strategy == "model" || hasUsage) {
		res["fallbackFrom"] = fallbackFrom
	}
	s.fixtures.RecordEffect(key, res)
	return okResp(id, res)
}
