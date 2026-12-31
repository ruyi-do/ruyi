package adapter

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"strings"

	"ruyi.local/host/provider"
)

const (
	anthropicAPIVersion       = "2023-06-01"
	defaultAnthropicMaxTokens = 8192
)

// anthropicRequest is the native Anthropic Messages API request body.
type anthropicRequest struct {
	Model     string             `json:"model"`
	MaxTokens int                `json:"max_tokens"`
	System    []any              `json:"system,omitempty"`
	Messages  []anthropicMessage `json:"messages"`
	Tools     []anthropicTool    `json:"tools,omitempty"`
	Thinking  *anthropicThinking `json:"thinking,omitempty"`
	Stream    bool               `json:"stream"`
}

type anthropicThinking struct {
	Type         string `json:"type"`
	BudgetTokens int    `json:"budget_tokens,omitempty"`
}

type anthropicMessage struct {
	Role    string `json:"role"`
	Content []any  `json:"content"`
}

type anthropicTool struct {
	Name         string                 `json:"name"`
	Description  string                 `json:"description,omitempty"`
	InputSchema  any                    `json:"input_schema"`
	CacheControl *anthropicCacheControl `json:"cache_control,omitempty"`
}

type anthropicCacheControl struct {
	Type string `json:"type"`
}

type anthropicStreamEvent struct {
	Type    string `json:"type"`
	Index   int    `json:"index"`
	Message *struct {
		Usage anthropicUsage `json:"usage"`
	} `json:"message"`
	ContentBlock *struct {
		Type      string          `json:"type"`
		ID        string          `json:"id"`
		Name      string          `json:"name"`
		Text      string          `json:"text"`
		Thinking  string          `json:"thinking"`
		Signature string          `json:"signature"`
		Input     json.RawMessage `json:"input"`
	} `json:"content_block"`
	Delta *struct {
		Type        string `json:"type"`
		Text        string `json:"text"`
		Thinking    string `json:"thinking"`
		Signature   string `json:"signature"`
		PartialJSON string `json:"partial_json"`
		StopReason  string `json:"stop_reason"`
	} `json:"delta"`
	Usage *anthropicUsage `json:"usage"`
	Error *struct {
		Type    string `json:"type"`
		Message string `json:"message"`
	} `json:"error"`
}

type anthropicUsage struct {
	InputTokens              int `json:"input_tokens"`
	OutputTokens             int `json:"output_tokens"`
	CacheReadInputTokens     int `json:"cache_read_input_tokens"`
	CacheCreationInputTokens int `json:"cache_creation_input_tokens"`
}

func (u anthropicUsage) streamChunk() StreamChunk {
	return StreamChunk{
		PromptTokens: u.InputTokens + u.CacheReadInputTokens + u.CacheCreationInputTokens,
		OutputTokens: u.OutputTokens,
		CacheRead:    u.CacheReadInputTokens,
		CacheWrite:   u.CacheCreationInputTokens,
	}
}

func (c *Client) anthropicMaxTokens() int {
	if c.MaxTokens > 0 {
		return c.MaxTokens
	}
	return defaultAnthropicMaxTokens
}

func messageBlocks(content any) []map[string]any {
	switch v := content.(type) {
	case []any:
		out := make([]map[string]any, 0, len(v))
		for _, raw := range v {
			if block, ok := raw.(map[string]any); ok {
				out = append(out, block)
			}
		}
		return out
	case []map[string]any:
		return v
	}
	return nil
}

func messagePlainText(m Message) string {
	if s, ok := m.Content.(string); ok {
		return s
	}
	var b strings.Builder
	for _, block := range messageBlocks(m.Content) {
		if typ, _ := block["type"].(string); typ == "text" {
			if txt, ok := block["text"].(string); ok {
				b.WriteString(txt)
			}
		}
	}
	return b.String()
}

func anthropicToolInput(raw string) map[string]any {
	input := map[string]any{}
	trimmed := strings.TrimSpace(raw)
	if trimmed == "" {
		return input
	}
	var parsed map[string]any
	if err := json.Unmarshal([]byte(trimmed), &parsed); err == nil && parsed != nil {
		return parsed
	}
	return input
}

func anthropicToolUseBlock(id, name, argumentsRaw string) map[string]any {
	return map[string]any{
		"type":  "tool_use",
		"id":    id,
		"name":  name,
		"input": anthropicToolInput(argumentsRaw),
	}
}

// anthropicImageBlock converts an OpenAI-style image_url URL into an Anthropic
// image block. Inline base64 data URLs become base64 image sources; any other
// URL (including http/https) degrades to a short text notice because the
// Messages API version used here does not accept remote image URLs.
func anthropicImageBlock(rawURL string) map[string]any {
	trimmed := strings.TrimSpace(rawURL)
	if strings.HasPrefix(trimmed, "data:") {
		rest := strings.TrimPrefix(trimmed, "data:")
		if comma := strings.IndexByte(rest, ','); comma > 0 {
			header := rest[:comma]
			if strings.HasSuffix(strings.ToLower(header), ";base64") {
				mediaType := header[:len(header)-len(";base64")]
				if mediaType == "" {
					mediaType = "image/png"
				}
				return map[string]any{
					"type": "image",
					"source": map[string]any{
						"type":       "base64",
						"media_type": mediaType,
						"data":       rest[comma+1:],
					},
				}
			}
		}
	}
	return map[string]any{"type": "text", "text": "[image omitted: only inline base64 data URLs are supported]"}
}

func convertAnthropicUserBlocks(m Message) []any {
	if s, ok := m.Content.(string); ok {
		if s == "" {
			return nil
		}
		return []any{map[string]any{"type": "text", "text": s}}
	}
	var blocks []any
	for _, block := range messageBlocks(m.Content) {
		typ, _ := block["type"].(string)
		switch typ {
		case "text":
			if txt, ok := block["text"].(string); ok && txt != "" {
				blocks = append(blocks, map[string]any{"type": "text", "text": txt})
			}
		case "image_url":
			blocks = append(blocks, anthropicImageBlock(messageImageURL(block)))
		case "file":
			blocks = append(blocks, map[string]any{"type": "text", "text": "[file attachment omitted: use the read tool with its blob handle to inspect it]"})
		}
	}
	return blocks
}

func convertAnthropicAssistantBlocks(m Message, replayThinking bool) []any {
	var blocks []any
	seenToolUse := map[string]bool{}
	if s, ok := m.Content.(string); ok && s != "" {
		blocks = append(blocks, map[string]any{"type": "text", "text": s})
	}
	for _, block := range messageBlocks(m.Content) {
		typ, _ := block["type"].(string)
		switch typ {
		case "reasoning":
			// Anthropic extended thinking requires the exact thinking block and
			// its signature to be replayed on assistant turns with tool_use.
			// Blocks without a signature cannot be replayed and are omitted.
			if !replayThinking {
				continue
			}
			thinking, _ := block["thinking"].(string)
			if thinking == "" {
				thinking, _ = block["reasoning"].(string)
			}
			signature, _ := block["signature"].(string)
			if thinking == "" || signature == "" {
				continue
			}
			blocks = append(blocks, map[string]any{
				"type":      "thinking",
				"thinking":  thinking,
				"signature": signature,
			})
		case "text":
			if txt, ok := block["text"].(string); ok && txt != "" {
				blocks = append(blocks, map[string]any{"type": "text", "text": txt})
			}
		case "tool-call":
			id, _ := block["id"].(string)
			name, _ := block["name"].(string)
			args, _ := block["argumentsRaw"].(string)
			if name == "" {
				continue
			}
			if id != "" {
				if seenToolUse[id] {
					continue
				}
				seenToolUse[id] = true
			}
			blocks = append(blocks, anthropicToolUseBlock(id, name, args))
		}
	}
	for _, tc := range m.ToolCalls {
		if tc.Function.Name == "" {
			continue
		}
		if tc.ID != "" {
			if seenToolUse[tc.ID] {
				continue
			}
			seenToolUse[tc.ID] = true
		}
		blocks = append(blocks, anthropicToolUseBlock(tc.ID, tc.Function.Name, tc.Function.Arguments))
	}
	return blocks
}

func convertAnthropicTools(tools []ToolSchema) []anthropicTool {
	out := make([]anthropicTool, 0, len(tools))
	for _, tool := range tools {
		if tool.Function.Name == "" {
			continue
		}
		schema := tool.Function.Parameters
		if schema == nil {
			schema = map[string]any{"type": "object", "properties": map[string]any{}}
		}
		out = append(out, anthropicTool{
			Name:        tool.Function.Name,
			Description: tool.Function.Description,
			InputSchema: schema,
		})
	}
	return out
}

func anthropicEphemeralCache() map[string]any {
	return map[string]any{"type": "ephemeral"}
}

func anthropicCacheableBlockType(typ string) bool {
	switch typ {
	case "text", "image", "document", "tool_use", "tool_result":
		return true
	}
	return false
}

const maxAnthropicMessageCacheBreakpoints = 3

// attachAnthropicMessageCache marks the last cache-eligible block of the newest
// up-to-three messages so each of the last few turn boundaries has an explicit
// cache breakpoint. Anthropic allows four breakpoints total (system or tools
// use one), and only looks back a bounded number of blocks from a breakpoint;
// rolling boundaries keep large parallel tool-result batches cacheable across
// turns. Thinking blocks are skipped because mutating them would invalidate
// their signature.
func attachAnthropicMessageCache(messages []anthropicMessage) bool {
	marked := 0
	for i := len(messages) - 1; i >= 0; i-- {
		if marked >= maxAnthropicMessageCacheBreakpoints {
			break
		}
		content := messages[i].Content
		didMark := false
		for j := len(content) - 1; j >= 0; j-- {
			block, ok := content[j].(map[string]any)
			if !ok {
				continue
			}
			typ, _ := block["type"].(string)
			if !anthropicCacheableBlockType(typ) {
				continue
			}
			block["cache_control"] = anthropicEphemeralCache()
			didMark = true
			break
		}
		if didMark {
			marked++
		}
	}
	return marked > 0
}

func (c *Client) BuildAnthropicBody(model string, messages []Message, tools ...ToolSchema) anthropicRequest {
	return c.BuildAnthropicBodyWithThinking(model, messages, "", tools...)
}

// BuildAnthropicBodyWithThinking builds the Messages API request, mapping the
// canonical thinking level onto Anthropic extended thinking when the client
// uses ThinkingAnthropicBudget and replaying signed thinking blocks.
func (c *Client) BuildAnthropicBodyWithThinking(model string, messages []Message, thinkingMode string, tools ...ToolSchema) anthropicRequest {
	req := anthropicRequest{
		Model:     model,
		MaxTokens: c.anthropicMaxTokens(),
		Stream:    true,
	}
	thinkingEnabled := false
	if c.ThinkingFormat == provider.ThinkingAnthropicBudget {
		if dec, ok := provider.ResolveThinking(strings.ToLower(strings.TrimSpace(thinkingMode)), c.ThinkingFormat); ok && dec.Enabled {
			budget := dec.BudgetTokens
			if budget < 1024 {
				budget = 1024
			}
			req.Thinking = &anthropicThinking{Type: "enabled", BudgetTokens: budget}
			if req.MaxTokens <= budget {
				req.MaxTokens = budget + 4096
			}
			thinkingEnabled = true
		}
	}
	var systemParts []string
	lastWasToolResult := false
	for _, m := range messages {
		switch m.Role {
		case "system":
			if txt := messagePlainText(m); txt != "" {
				systemParts = append(systemParts, txt)
			}
		case "tool", "tool-result":
			id := m.ToolCallID
			if id == "" {
				id = m.LegacyToolCallID
			}
			block := map[string]any{
				"type":        "tool_result",
				"tool_use_id": id,
				"content":     messagePlainText(m),
			}
			if lastWasToolResult && len(req.Messages) > 0 && req.Messages[len(req.Messages)-1].Role == "user" {
				req.Messages[len(req.Messages)-1].Content = append(req.Messages[len(req.Messages)-1].Content, block)
			} else {
				req.Messages = append(req.Messages, anthropicMessage{Role: "user", Content: []any{block}})
			}
			lastWasToolResult = true
		case "assistant":
			if blocks := convertAnthropicAssistantBlocks(m, thinkingEnabled); len(blocks) > 0 {
				req.Messages = append(req.Messages, anthropicMessage{Role: "assistant", Content: blocks})
				lastWasToolResult = false
			}
		default:
			if blocks := convertAnthropicUserBlocks(m); len(blocks) > 0 {
				req.Messages = append(req.Messages, anthropicMessage{Role: "user", Content: blocks})
				lastWasToolResult = false
			}
		}
	}
	if len(systemParts) > 0 {
		req.System = []any{map[string]any{
			"type":          "text",
			"text":          strings.Join(systemParts, "\n\n"),
			"cache_control": anthropicEphemeralCache(),
		}}
	}
	if len(tools) > 0 {
		if converted := convertAnthropicTools(tools); len(converted) > 0 {
			req.Tools = converted
			// A system breakpoint already caches the tool definitions that
			// precede it in the prompt prefix; without a system prompt, mark
			// the last tool instead.
			if len(req.System) == 0 {
				req.Tools[len(req.Tools)-1].CacheControl = &anthropicCacheControl{Type: "ephemeral"}
			}
		}
	}
	// Extend caching over the conversation prefix on system-prompted or
	// multi-turn requests. Single-shot systemless requests (such as compaction
	// summaries) are not reused, so paying a cache write for them is wasted.
	if len(req.Messages) > 0 && (len(req.System) > 0 || len(req.Messages) > 1) {
		attachAnthropicMessageCache(req.Messages)
	}
	return req
}

func mapAnthropicStopReason(reason string) string {
	switch reason {
	case "end_turn", "stop_sequence":
		return "stop"
	case "max_tokens":
		return "length"
	case "tool_use":
		return "tool_calls"
	default:
		return reason
	}
}

func classifyAnthropicStreamError(errorType, message string) string {
	switch strings.ToLower(strings.TrimSpace(errorType)) {
	case "authentication_error", "permission_error":
		return "AUTH"
	case "rate_limit_error":
		return "RATE_LIMITED"
	case "overloaded_error", "api_error":
		return "TRANSPORT"
	case "timeout_error":
		return "TIMEOUT"
	}
	if code := classifyBodyCode(strings.TrimSpace(message + " " + errorType)); code != "INVALID_REQUEST" {
		return code
	}
	lower := strings.ToLower(message + " " + errorType)
	switch {
	case strings.Contains(lower, "rate limit"), strings.Contains(lower, "overloaded"):
		return "RATE_LIMITED"
	case strings.Contains(lower, "timeout"), strings.Contains(lower, "timed out"):
		return "TIMEOUT"
	}
	return "INVALID_REQUEST"
}

// streamAnthropic sends a streaming request to {BaseURL}/v1/messages and
// translates the Anthropic SSE event stream into StreamChunks.
func (c *Client) streamAnthropic(ctx context.Context, req streamRequest) error {
	if err := c.ensureAPIKey(); err != nil {
		return err
	}
	if c.ThinkingFormat == provider.ThinkingAnthropicBudget {
		if _, ok := provider.ResolveThinking(strings.ToLower(strings.TrimSpace(req.thinkingMode)), c.ThinkingFormat); !ok {
			return &StreamError{Code: "INVALID_REQUEST", Message: fmt.Sprintf("invalid thinkingMode %q", req.thinkingMode)}
		}
	}
	payload, err := json.Marshal(c.BuildAnthropicBodyWithThinking(req.model, req.messages, req.thinkingMode, req.tools...))
	if err != nil {
		return err
	}
	endpoint := strings.TrimRight(c.BaseURL, "/") + "/v1/messages"
	stream, err := c.openStream(ctx, endpoint, payload, func(httpReq *http.Request) {
		if strings.TrimSpace(c.APIKey) != "" {
			httpReq.Header.Set("x-api-key", c.APIKey)
		}
		httpReq.Header.Set("anthropic-version", anthropicAPIVersion)
	})
	if err != nil {
		return err
	}
	defer stream.Close()

	assembler := NewToolCallAssembler()
	emittedDone := false
	_, err = forEachSSEData(stream, false, func(raw []byte) (bool, error) {
		done, err := handleAnthropicStreamEvent(raw, stream.resp.StatusCode, assembler, req.onChunk)
		if done {
			emittedDone = true
		}
		return done, err
	})
	if err != nil {
		return err
	}
	if !emittedDone {
		req.onChunk(StreamChunk{Done: true, ToolCalls: assembler.Result()})
	}
	return nil
}

func handleAnthropicStreamEvent(raw []byte, statusCode int, assembler *ToolCallAssembler, onChunk func(StreamChunk)) (done bool, err error) {
	var evt anthropicStreamEvent
	if err := json.Unmarshal(raw, &evt); err != nil {
		return false, nil
	}
	if evt.Error != nil {
		classification := strings.TrimSpace(evt.Error.Message + " " + evt.Error.Type)
		msg := sanitizeErrorSnippet(strings.TrimSpace(evt.Error.Message), 512)
		if msg == "" {
			msg = sanitizeErrorSnippet(classification, 512)
		}
		return false, &StreamError{
			Code:       classifyAnthropicStreamError(evt.Error.Type, evt.Error.Message),
			StatusCode: statusCode,
			Message:    msg,
		}
	}
	switch evt.Type {
	case "message_start":
		if evt.Message != nil {
			chunk := evt.Message.Usage.streamChunk()
			if chunk.PromptTokens > 0 || chunk.OutputTokens > 0 || chunk.CacheRead > 0 || chunk.CacheWrite > 0 {
				onChunk(chunk)
			}
		}
	case "content_block_start":
		emitAnthropicBlockStart(evt, assembler, onChunk)
	case "content_block_delta":
		emitAnthropicBlockDelta(evt, assembler, onChunk)
	case "message_delta":
		emitAnthropicMessageDelta(evt, onChunk)
	case "message_stop":
		onChunk(StreamChunk{Done: true, ToolCalls: assembler.Result()})
		return true, nil
	}
	return false, nil
}

func emitAnthropicBlockStart(evt anthropicStreamEvent, assembler *ToolCallAssembler, onChunk func(StreamChunk)) {
	if evt.ContentBlock == nil {
		return
	}
	var chunk StreamChunk
	switch evt.ContentBlock.Type {
	case "text":
		chunk.Text = evt.ContentBlock.Text
	case "thinking":
		chunk.Reasoning = evt.ContentBlock.Thinking
		chunk.Signature = evt.ContentBlock.Signature
	case "tool_use":
		delta := ToolCallDelta{
			Index: evt.Index,
			ID:    evt.ContentBlock.ID,
			Name:  evt.ContentBlock.Name,
		}
		if trimmed := strings.TrimSpace(string(evt.ContentBlock.Input)); trimmed != "" && trimmed != "{}" && trimmed != "null" {
			delta.ArgumentsRaw = trimmed
		}
		assembler.Push([]ToolCallDelta{delta})
		chunk.ToolDeltas = []ToolCallDelta{delta}
	}
	if chunk.Text != "" || chunk.Reasoning != "" || chunk.Signature != "" || len(chunk.ToolDeltas) > 0 {
		onChunk(chunk)
	}
}

func emitAnthropicBlockDelta(evt anthropicStreamEvent, assembler *ToolCallAssembler, onChunk func(StreamChunk)) {
	if evt.Delta == nil {
		return
	}
	var chunk StreamChunk
	switch evt.Delta.Type {
	case "text_delta":
		chunk.Text = evt.Delta.Text
	case "thinking_delta":
		chunk.Reasoning = evt.Delta.Thinking
	case "signature_delta":
		chunk.Signature = evt.Delta.Signature
	case "input_json_delta":
		if evt.Delta.PartialJSON != "" {
			delta := ToolCallDelta{Index: evt.Index, ArgumentsRaw: evt.Delta.PartialJSON}
			assembler.Push([]ToolCallDelta{delta})
			chunk.ToolDeltas = []ToolCallDelta{delta}
		}
	}
	if chunk.Text != "" || chunk.Reasoning != "" || chunk.Signature != "" || len(chunk.ToolDeltas) > 0 {
		onChunk(chunk)
	}
}

func emitAnthropicMessageDelta(evt anthropicStreamEvent, onChunk func(StreamChunk)) {
	var chunk StreamChunk
	if evt.Delta != nil && evt.Delta.StopReason != "" {
		chunk.FinishReason = mapAnthropicStopReason(evt.Delta.StopReason)
	}
	if evt.Usage != nil {
		usageChunk := evt.Usage.streamChunk()
		if usageChunk.PromptTokens > 0 {
			chunk.PromptTokens = usageChunk.PromptTokens
		}
		if usageChunk.OutputTokens > 0 {
			chunk.OutputTokens = usageChunk.OutputTokens
		}
		if usageChunk.CacheRead > 0 {
			chunk.CacheRead = usageChunk.CacheRead
		}
		if usageChunk.CacheWrite > 0 {
			chunk.CacheWrite = usageChunk.CacheWrite
		}
	}
	if chunk.FinishReason != "" || chunk.PromptTokens > 0 || chunk.OutputTokens > 0 || chunk.CacheRead > 0 || chunk.CacheWrite > 0 {
		onChunk(chunk)
	}
}
