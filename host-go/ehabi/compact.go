package ehabi

import (
	"context"
	"encoding/json"
	"strings"
	"time"
	"unicode/utf8"

	"ruyi.local/host/adapter"
	"ruyi.local/host/provider"
)

const (
	maxCompactPromptBytes  = 128 * 1024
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

Keep it concise, do not invent facts, and quote paths, commands, and identifiers verbatim.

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

func buildMechanicalSummary(texts []string) string {
	var b strings.Builder
	b.WriteString("Compacted context summary:\n")
	for _, t := range texts {
		line := strings.TrimSpace(t)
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
	var usedModel string

	if s.providers != nil {
		modelRef := p.Model
		if modelRef == "" {
			modelRef = s.providers.DefaultModel()
		}
		parsed := provider.ParseModelRef(modelRef, "deepseek")
		if def, ok := s.providers.GetProvider(parsed.ProviderID); ok {
			keyAuth, _, _ := s.providers.ResolveAuth(def.ID)
			if strings.TrimSpace(keyAuth) != "" || def.AuthOptional {
				client := &adapter.Client{
					ProviderName:   def.Name,
					BaseURL:        def.BaseURL,
					APIKey:         keyAuth,
					AuthOptional:   def.AuthOptional,
					Headers:        s.providers.ResolveHeaders(def.ID),
					Protocol:       def.Protocol,
					ThinkingFormat: def.ThinkingFormat,
					MaxTokens:      anthropicModelMaxTokens(def, parsed.ModelID),
				}
				joined := truncateUTF8Bytes(strings.Join(p.Texts, "\n---\n"), maxCompactPromptBytes)
				prompt := compactSummarizePrompt + joined
				var out strings.Builder
				finish := ""
				start := time.Now()
				err := client.Stream(ctx, parsed.ModelID, []adapter.Message{
					{Role: "user", Content: prompt},
				}, "off", func(ch adapter.StreamChunk) {
					if ch.Text != "" && out.Len() < maxCompactSummaryBytes {
						rem := maxCompactSummaryBytes - out.Len()
						if len(ch.Text) > rem {
							out.WriteString(truncateUTF8Bytes(ch.Text, rem))
						} else {
							out.WriteString(ch.Text)
						}
					}
					if ch.FinishReason != "" {
						finish = ch.FinishReason
					}
					if ch.PromptTokens > 0 {
						promptTok = ch.PromptTokens
					}
					if ch.OutputTokens > 0 {
						outTok = ch.OutputTokens
					}
					if ch.CacheRead > 0 {
						cacheRead = ch.CacheRead
					}
					if ch.CacheWrite > 0 {
						cacheWrite = ch.CacheWrite
					}
				})
				if d := time.Since(start).Milliseconds(); d > 0 {
					durationMs = d
				}
				usedModel = def.ID + "/" + parsed.ModelID
				if err == nil && finish == "stop" {
					if trimmed := strings.TrimSpace(out.String()); trimmed != "" {
						summary = trimmed
						strategy = "model"
					}
				}
			}
		}
	}
	res := map[string]any{
		"summary":    summary,
		"strategy":   strategy,
		"durationMs": durationMs,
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
	s.fixtures.RecordEffect(key, res)
	return okResp(id, res)
}
