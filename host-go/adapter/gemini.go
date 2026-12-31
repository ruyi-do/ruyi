package adapter

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/url"
	"strings"
)

// geminiRequest is the native Google Gemini generateContent request body.
type geminiRequest struct {
	Contents          []geminiContent         `json:"contents"`
	SystemInstruction *geminiContent          `json:"systemInstruction,omitempty"`
	Tools             []geminiTool            `json:"tools,omitempty"`
	GenerationConfig  *geminiGenerationConfig `json:"generationConfig,omitempty"`
}

type geminiContent struct {
	Role  string       `json:"role,omitempty"`
	Parts []geminiPart `json:"parts"`
}

type geminiPart struct {
	Text             string                  `json:"text,omitempty"`
	Thought          bool                    `json:"thought,omitempty"`
	InlineData       *geminiInlineData       `json:"inlineData,omitempty"`
	FunctionCall     *geminiFunctionCall     `json:"functionCall,omitempty"`
	FunctionResponse *geminiFunctionResponse `json:"functionResponse,omitempty"`
}

type geminiInlineData struct {
	MimeType string `json:"mimeType"`
	Data     string `json:"data"`
}

type geminiFunctionCall struct {
	Name string         `json:"name"`
	Args map[string]any `json:"args,omitempty"`
}

type geminiFunctionResponse struct {
	Name     string         `json:"name"`
	Response map[string]any `json:"response"`
}

type geminiTool struct {
	FunctionDeclarations []geminiFunctionDeclaration `json:"functionDeclarations"`
}

type geminiFunctionDeclaration struct {
	Name        string `json:"name"`
	Description string `json:"description,omitempty"`
	Parameters  any    `json:"parameters"`
}

type geminiGenerationConfig struct {
	MaxOutputTokens int `json:"maxOutputTokens,omitempty"`
}

type geminiUsageMetadata struct {
	PromptTokenCount        int `json:"promptTokenCount"`
	CandidatesTokenCount    int `json:"candidatesTokenCount"`
	CachedContentTokenCount int `json:"cachedContentTokenCount"`
	TotalTokenCount         int `json:"totalTokenCount"`
	ThoughtsTokenCount      int `json:"thoughtsTokenCount"`
}

type geminiError struct {
	Code    int    `json:"code"`
	Message string `json:"message"`
	Status  string `json:"status"`
}

type geminiStreamChunk struct {
	Candidates []struct {
		Content      *geminiContent `json:"content"`
		FinishReason string         `json:"finishReason"`
		Index        int            `json:"index"`
	} `json:"candidates"`
	PromptFeedback *struct {
		BlockReason string `json:"blockReason"`
	} `json:"promptFeedback"`
	UsageMetadata *geminiUsageMetadata `json:"usageMetadata"`
	Error         *geminiError         `json:"error"`
}

func geminiArguments(raw string) map[string]any {
	args := map[string]any{}
	trimmed := strings.TrimSpace(raw)
	if trimmed == "" {
		return args
	}
	var parsed map[string]any
	if err := json.Unmarshal([]byte(trimmed), &parsed); err == nil && parsed != nil {
		return parsed
	}
	return args
}

func geminiUserParts(m Message) []geminiPart {
	if s, ok := m.Content.(string); ok {
		if s == "" {
			return nil
		}
		return []geminiPart{{Text: s}}
	}
	var parts []geminiPart
	for _, block := range messageBlocks(m.Content) {
		typ, _ := block["type"].(string)
		switch typ {
		case "text":
			if txt, ok := block["text"].(string); ok && txt != "" {
				parts = append(parts, geminiPart{Text: txt})
			}
		case "image_url":
			raw := strings.TrimSpace(messageImageURL(block))
			if mediaType, data, ok := parseImageDataURL(raw); ok {
				parts = append(parts, geminiPart{InlineData: &geminiInlineData{MimeType: mediaType, Data: data}})
			} else if raw != "" {
				parts = append(parts, geminiPart{Text: "[image omitted: only inline base64 data URLs are supported]"})
			}
		case "file":
			parts = append(parts, geminiPart{Text: "[file attachment omitted: use the read tool with its blob handle to inspect it]"})
		}
	}
	return parts
}

func geminiModelParts(m Message, callNames map[string]string, synthetic *int) []geminiPart {
	var parts []geminiPart
	seen := map[string]bool{}
	addCall := func(id, name, args string) {
		if name == "" {
			return
		}
		if id == "" {
			*synthetic = *synthetic + 1
			id = fmt.Sprintf("call_%d", *synthetic)
		}
		if seen[id] {
			return
		}
		seen[id] = true
		callNames[id] = name
		parts = append(parts, geminiPart{FunctionCall: &geminiFunctionCall{Name: name, Args: geminiArguments(args)}})
	}
	if s, ok := m.Content.(string); ok && s != "" {
		parts = append(parts, geminiPart{Text: s})
	}
	for _, block := range messageBlocks(m.Content) {
		typ, _ := block["type"].(string)
		switch typ {
		case "text":
			if txt, ok := block["text"].(string); ok && txt != "" {
				parts = append(parts, geminiPart{Text: txt})
			}
		case "tool-call":
			id, _ := block["id"].(string)
			name, _ := block["name"].(string)
			args, _ := block["argumentsRaw"].(string)
			addCall(id, name, args)
		}
	}
	for _, tc := range m.ToolCalls {
		addCall(tc.ID, tc.Function.Name, tc.Function.Arguments)
	}
	return parts
}

// BuildGeminiBody converts Ruyi messages into Gemini contents/parts. System
// messages become systemInstruction; assistant text and tool calls become
// role "model" parts; tool results become user functionResponse parts whose
// name is resolved from the prior assistant tool-call id->name map.
func (c *Client) BuildGeminiBody(model string, messages []Message, tools ...ToolSchema) geminiRequest {
	_ = model
	req := geminiRequest{}
	if c.MaxTokens > 0 {
		req.GenerationConfig = &geminiGenerationConfig{MaxOutputTokens: c.MaxTokens}
	}
	appendContent := func(role string, parts []geminiPart) {
		if len(parts) == 0 {
			return
		}
		if n := len(req.Contents); n > 0 && req.Contents[n-1].Role == role {
			req.Contents[n-1].Parts = append(req.Contents[n-1].Parts, parts...)
			return
		}
		req.Contents = append(req.Contents, geminiContent{Role: role, Parts: parts})
	}
	var systemParts []string
	callNames := map[string]string{}
	synthetic := 0
	for _, m := range messages {
		switch m.Role {
		case "system":
			if txt := messagePlainText(m); txt != "" {
				systemParts = append(systemParts, txt)
			}
		case "assistant":
			appendContent("model", geminiModelParts(m, callNames, &synthetic))
		case "tool", "tool-result":
			id := m.ToolCallID
			if id == "" {
				id = m.LegacyToolCallID
			}
			name := callNames[id]
			if name == "" {
				name = id
			}
			if name == "" {
				name = "unknown"
			}
			appendContent("user", []geminiPart{{
				FunctionResponse: &geminiFunctionResponse{
					Name:     name,
					Response: map[string]any{"result": messagePlainText(m)},
				},
			}})
		default:
			appendContent("user", geminiUserParts(m))
		}
	}
	if len(systemParts) > 0 {
		req.SystemInstruction = &geminiContent{Parts: []geminiPart{{Text: strings.Join(systemParts, "\n\n")}}}
	}
	if len(tools) > 0 {
		decls := make([]geminiFunctionDeclaration, 0, len(tools))
		for _, tool := range tools {
			if tool.Function.Name == "" {
				continue
			}
			schema := tool.Function.Parameters
			if schema == nil {
				schema = map[string]any{"type": "object", "properties": map[string]any{}}
			}
			decls = append(decls, geminiFunctionDeclaration{
				Name:        tool.Function.Name,
				Description: tool.Function.Description,
				Parameters:  schema,
			})
		}
		if len(decls) > 0 {
			req.Tools = []geminiTool{{FunctionDeclarations: decls}}
		}
	}
	return req
}

// mapGeminiFinishReason maps a Gemini finishReason to the adapter finish
// vocabulary. It returns a non-empty error code for safety/blocked or
// malformed-call terminal reasons.
func mapGeminiFinishReason(reason string, hasToolCalls bool) (finish, errCode string) {
	switch strings.ToUpper(strings.TrimSpace(reason)) {
	case "":
		return "", ""
	case "STOP":
		if hasToolCalls {
			return "tool_calls", ""
		}
		return "stop", ""
	case "MAX_TOKENS":
		return "length", ""
	case "SAFETY", "RECITATION", "BLOCKLIST", "PROHIBITED_CONTENT", "SPII", "IMAGE_SAFETY", "IMAGE_PROHIBITED_CONTENT":
		return "", "CONTENT_FILTER"
	case "MALFORMED_FUNCTION_CALL", "UNEXPECTED_TOOL_CALL":
		return "", "INVALID_REQUEST"
	default:
		return strings.ToLower(strings.TrimSpace(reason)), ""
	}
}

func classifyGeminiStreamError(status string, code int, message string) string {
	up := strings.ToUpper(strings.TrimSpace(status))
	switch {
	case code == http.StatusUnauthorized || code == http.StatusForbidden || up == "UNAUTHENTICATED" || up == "PERMISSION_DENIED":
		return "AUTH"
	case code == http.StatusTooManyRequests || up == "RESOURCE_EXHAUSTED":
		return "RATE_LIMITED"
	case code == http.StatusRequestTimeout || code == http.StatusGatewayTimeout || up == "DEADLINE_EXCEEDED":
		return "TIMEOUT"
	case code >= 500 || up == "INTERNAL" || up == "UNAVAILABLE":
		return "TRANSPORT"
	}
	lower := strings.ToLower(strings.TrimSpace(message + " " + up))
	if mapped := classifyBodyCode(lower); mapped != "INVALID_REQUEST" {
		return mapped
	}
	switch {
	case containsAny(lower, "content filter", "content_filter", "safety", "blocked", "prohibited"):
		return "CONTENT_FILTER"
	case containsAny(lower, "rate limit", "quota", "resource exhausted"):
		return "RATE_LIMITED"
	case containsAny(lower, "timeout", "timed out"):
		return "TIMEOUT"
	}
	return "INVALID_REQUEST"
}

// streamGemini sends a streaming POST to
// {BaseURL}/v1beta/models/{model}:streamGenerateContent?alt=sse and translates
// Gemini SSE chunks into StreamChunks. Gemini has no tool call ids, so streamed
// functionCall parts get deterministic synthetic ids call_1, call_2, ...
func (c *Client) streamGemini(ctx context.Context, model string, messages []Message, thinkingMode string, onChunk func(StreamChunk), tools ...ToolSchema) error {
	_ = thinkingMode
	if err := c.ensureAPIKey(); err != nil {
		return err
	}
	payload, err := json.Marshal(c.BuildGeminiBody(model, messages, tools...))
	if err != nil {
		return err
	}
	endpoint := strings.TrimRight(c.BaseURL, "/") + "/v1beta/models/" + url.PathEscape(strings.TrimSpace(model)) + ":streamGenerateContent?alt=sse"
	stream, err := c.openStream(ctx, endpoint, payload, func(req *http.Request) {
		if strings.TrimSpace(c.APIKey) != "" {
			req.Header.Set("x-goog-api-key", c.APIKey)
		}
	})
	if err != nil {
		return err
	}
	defer stream.Close()

	assembler := NewToolCallAssembler()
	toolSeq := 0
	dataPrefix := []byte("data:")
	doneToken := []byte("[DONE]")
	for stream.Scan() {
		line := bytes.TrimSpace(stream.scanner.Bytes())
		if !bytes.HasPrefix(line, dataPrefix) {
			continue
		}
		raw := bytes.TrimSpace(line[len(dataPrefix):])
		if len(raw) == 0 || bytes.Equal(raw, doneToken) {
			continue
		}
		var chunk geminiStreamChunk
		if err := json.Unmarshal(raw, &chunk); err != nil {
			continue
		}
		if chunk.Error != nil {
			msg := strings.TrimSpace(chunk.Error.Message)
			if msg == "" {
				msg = strings.TrimSpace(chunk.Error.Status)
			}
			if msg == "" {
				msg = "gemini stream error"
			}
			return &StreamError{
				Code:       classifyGeminiStreamError(chunk.Error.Status, chunk.Error.Code, msg),
				StatusCode: stream.resp.StatusCode,
				Message:    sanitizeErrorSnippet(msg, 512),
			}
		}
		if chunk.PromptFeedback != nil && strings.TrimSpace(chunk.PromptFeedback.BlockReason) != "" {
			reason := strings.TrimSpace(chunk.PromptFeedback.BlockReason)
			return &StreamError{
				Code:       "CONTENT_FILTER",
				StatusCode: stream.resp.StatusCode,
				Message:    "gemini prompt blocked: " + sanitizeErrorSnippet(reason, 128),
			}
		}
		var textBuf, reasonBuf strings.Builder
		var deltas []ToolCallDelta
		finishReason := ""
		if len(chunk.Candidates) > 0 {
			cand := chunk.Candidates[0]
			if cand.Content != nil {
				for _, part := range cand.Content.Parts {
					if part.FunctionCall != nil && part.FunctionCall.Name != "" {
						toolSeq++
						id := fmt.Sprintf("call_%d", toolSeq)
						args := "{}"
						if part.FunctionCall.Args != nil {
							if encoded, err := json.Marshal(part.FunctionCall.Args); err == nil {
								args = string(encoded)
							}
						}
						delta := ToolCallDelta{Index: toolSeq - 1, ID: id, Name: part.FunctionCall.Name, ArgumentsRaw: args}
						assembler.Push([]ToolCallDelta{delta})
						deltas = append(deltas, delta)
						continue
					}
					if part.Text != "" {
						if part.Thought {
							reasonBuf.WriteString(part.Text)
						} else {
							textBuf.WriteString(part.Text)
						}
					}
				}
			}
			if cand.FinishReason != "" {
				finishReason = cand.FinishReason
			}
		}
		if textBuf.Len() > 0 || reasonBuf.Len() > 0 || len(deltas) > 0 {
			onChunk(StreamChunk{Text: textBuf.String(), Reasoning: reasonBuf.String(), ToolDeltas: deltas})
		}
		finish := ""
		if finishReason != "" {
			mapped, errCode := mapGeminiFinishReason(finishReason, len(assembler.Result()) > 0)
			if errCode != "" {
				return &StreamError{
					Code:       errCode,
					StatusCode: stream.resp.StatusCode,
					Message:    "gemini finish reason: " + sanitizeErrorSnippet(finishReason, 128),
				}
			}
			finish = mapped
		}
		usageChunk := StreamChunk{FinishReason: finish}
		if chunk.UsageMetadata != nil {
			usageChunk.PromptTokens = chunk.UsageMetadata.PromptTokenCount
			usageChunk.OutputTokens = chunk.UsageMetadata.CandidatesTokenCount + chunk.UsageMetadata.ThoughtsTokenCount
			usageChunk.CacheRead = chunk.UsageMetadata.CachedContentTokenCount
		}
		if usageChunk.FinishReason != "" || usageChunk.PromptTokens > 0 || usageChunk.OutputTokens > 0 || usageChunk.CacheRead > 0 {
			onChunk(usageChunk)
		}
	}
	if err := stream.Err(); err != nil {
		return err
	}
	onChunk(StreamChunk{Done: true, ToolCalls: assembler.Result()})
	return nil
}
