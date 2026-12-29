package ehabi

import (
	"context"
	"encoding/json"
	"strings"
	"unicode/utf8"

	"ruyi.local/host/adapter"
	"ruyi.local/host/provider"
)

const (
	maxCompactPromptBytes  = 64 * 1024
	maxCompactSummaryBytes = 16 * 1024
)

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
					ThinkingFormat: def.ThinkingFormat,
				}
				joined := truncateUTF8Bytes(strings.Join(p.Texts, "\n---\n"), maxCompactPromptBytes)
				prompt := "Summarize the following compacted conversation context for a coding agent. Keep file paths, commands, decisions, and open tasks. Be concise.\n\n" + joined
				var out strings.Builder
				finish := ""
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
				})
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
		"summary":  summary,
		"strategy": strategy,
	}
	s.fixtures.RecordEffect(key, res)
	return okResp(id, res)
}
