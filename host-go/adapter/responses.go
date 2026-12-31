package adapter

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"strings"
)

// responsesRequest is the native OpenAI Responses API request body. System and
// user turns are sent as input message items, assistant tool calls as
// function_call items, and tool results as function_call_output items.
type responsesRequest struct {
	Model           string           `json:"model"`
	Input           []map[string]any `json:"input"`
	Tools           []responsesTool  `json:"tools,omitempty"`
	Stream          bool             `json:"stream"`
	MaxOutputTokens int              `json:"max_output_tokens,omitempty"`
	PromptCacheKey  string           `json:"prompt_cache_key,omitempty"`
}

type responsesTool struct {
	Type        string `json:"type"`
	Name        string `json:"name"`
	Description string `json:"description,omitempty"`
	Parameters  any    `json:"parameters"`
}

type responsesStreamItem struct {
	ID        string `json:"id"`
	Type      string `json:"type"`
	Role      string `json:"role"`
	CallID    string `json:"call_id"`
	Name      string `json:"name"`
	Arguments string `json:"arguments"`
	Status    string `json:"status"`
}

type responsesStreamResponse struct {
	ID                string                `json:"id"`
	Status            string                `json:"status"`
	Error             *streamErrorObject    `json:"error"`
	IncompleteDetails *responsesIncomplete  `json:"incomplete_details"`
	Output            []responsesStreamItem `json:"output"`
	Usage             *responsesUsage       `json:"usage"`
}

type responsesIncomplete struct {
	Reason string `json:"reason"`
}

type responsesUsage struct {
	InputTokens        int `json:"input_tokens"`
	OutputTokens       int `json:"output_tokens"`
	InputTokensDetails *struct {
		CachedTokens int `json:"cached_tokens"`
	} `json:"input_tokens_details"`
	OutputTokensDetails *struct {
		ReasoningTokens int `json:"reasoning_tokens"`
	} `json:"output_tokens_details"`
}

type responsesStreamEvent struct {
	Type        string                   `json:"type"`
	ItemID      string                   `json:"item_id"`
	OutputIndex *int                     `json:"output_index"`
	Delta       string                   `json:"delta"`
	Item        *responsesStreamItem     `json:"item"`
	Response    *responsesStreamResponse `json:"response"`
	Code        any                      `json:"code"`
	Message     string                   `json:"message"`
	Error       *streamErrorObject       `json:"error"`
}

// responsesTextType mirrors the Responses API item schema: user/system input
// messages carry input_text parts, while assistant history uses output_text
// parts (the same shape the API returns in output messages).
func responsesTextType(role string) string {
	if role == "assistant" {
		return "output_text"
	}
	return "input_text"
}

func responsesMessageContent(role string, m Message) []map[string]any {
	textType := responsesTextType(role)
	if s, ok := m.Content.(string); ok {
		if s == "" {
			return nil
		}
		return []map[string]any{{"type": textType, "text": s}}
	}
	var out []map[string]any
	for _, block := range messageBlocks(m.Content) {
		typ, _ := block["type"].(string)
		switch typ {
		case "text":
			if txt, ok := block["text"].(string); ok && txt != "" {
				out = append(out, map[string]any{"type": textType, "text": txt})
			}
		case "image_url":
			if role != "user" {
				continue
			}
			raw := strings.TrimSpace(messageImageURL(block))
			if raw == "" {
				continue
			}
			// The Responses API accepts both inline base64 data URLs and
			// remote http(s) image URLs in an input_image part.
			if strings.HasPrefix(raw, "data:") || strings.HasPrefix(raw, "http://") || strings.HasPrefix(raw, "https://") {
				out = append(out, map[string]any{"type": "input_image", "image_url": raw})
			} else {
				out = append(out, map[string]any{"type": "input_text", "text": "[image omitted: unsupported image URL]"})
			}
		case "file":
			out = append(out, map[string]any{"type": textType, "text": "[file attachment omitted: use the read tool with its blob handle to inspect it]"})
		}
	}
	return out
}

func responsesFunctionCalls(m Message) []map[string]any {
	var out []map[string]any
	seen := map[string]bool{}
	add := func(id, name, args string) {
		if name == "" {
			return
		}
		if id != "" {
			if seen[id] {
				return
			}
			seen[id] = true
		}
		if strings.TrimSpace(args) == "" {
			args = "{}"
		}
		out = append(out, map[string]any{
			"type":      "function_call",
			"call_id":   id,
			"name":      name,
			"arguments": args,
		})
	}
	for _, block := range messageBlocks(m.Content) {
		if typ, _ := block["type"].(string); typ == "tool-call" {
			id, _ := block["id"].(string)
			name, _ := block["name"].(string)
			args, _ := block["argumentsRaw"].(string)
			add(id, name, args)
		}
	}
	for _, tc := range m.ToolCalls {
		add(tc.ID, tc.Function.Name, tc.Function.Arguments)
	}
	return out
}

func convertResponsesTools(tools []ToolSchema) []responsesTool {
	out := make([]responsesTool, 0, len(tools))
	for _, tool := range tools {
		if tool.Function.Name == "" {
			continue
		}
		schema := tool.Function.Parameters
		if schema == nil {
			schema = map[string]any{"type": "object", "properties": map[string]any{}}
		}
		out = append(out, responsesTool{
			Type:        "function",
			Name:        tool.Function.Name,
			Description: tool.Function.Description,
			Parameters:  schema,
		})
	}
	return out
}

// BuildResponsesBody converts Ruyi messages into the native Responses API
// input item list. System prompts stay as role "system" input messages;
// assistant history text uses output_text parts; tool calls and results use
// function_call / function_call_output items keyed by call_id.
func (c *Client) BuildResponsesBody(model string, messages []Message, tools ...ToolSchema) responsesRequest {
	req := responsesRequest{Model: model, Stream: true}
	if c.MaxTokens > 0 {
		req.MaxOutputTokens = c.MaxTokens
	}
	if key := strings.TrimSpace(c.PromptCacheKey); key != "" {
		req.PromptCacheKey = key
	}
	for _, m := range messages {
		switch m.Role {
		case "system":
			if content := responsesMessageContent("system", m); len(content) > 0 {
				req.Input = append(req.Input, map[string]any{"role": "system", "content": content})
			}
		case "assistant":
			if content := responsesMessageContent("assistant", m); len(content) > 0 {
				req.Input = append(req.Input, map[string]any{"role": "assistant", "content": content})
			}
			req.Input = append(req.Input, responsesFunctionCalls(m)...)
		case "tool", "tool-result":
			id := m.ToolCallID
			if id == "" {
				id = m.LegacyToolCallID
			}
			req.Input = append(req.Input, map[string]any{
				"type":    "function_call_output",
				"call_id": id,
				"output":  messagePlainText(m),
			})
		default:
			if content := responsesMessageContent("user", m); len(content) > 0 {
				req.Input = append(req.Input, map[string]any{"role": "user", "content": content})
			}
		}
	}
	if len(tools) > 0 {
		if converted := convertResponsesTools(tools); len(converted) > 0 {
			req.Tools = converted
		}
	}
	return req
}

type responsesStreamState struct {
	assembler *ToolCallAssembler
	itemIndex map[string]int
	seenCall  map[int]bool
	argDeltas map[int]bool
	nextIndex int
}

func newResponsesStreamState() *responsesStreamState {
	return &responsesStreamState{
		assembler: NewToolCallAssembler(),
		itemIndex: map[string]int{},
		seenCall:  map[int]bool{},
		argDeltas: map[int]bool{},
	}
}

// indexFor resolves the stable tool-call index from output_index and item_id.
// Argument deltas only carry item_id in some implementations, so both are
// remembered in a shared map.
func (s *responsesStreamState) indexFor(itemID string, outputIndex *int) int {
	if itemID != "" {
		if idx, ok := s.itemIndex[itemID]; ok {
			return idx
		}
		if outputIndex != nil {
			s.itemIndex[itemID] = *outputIndex
			if *outputIndex >= s.nextIndex {
				s.nextIndex = *outputIndex + 1
			}
			return *outputIndex
		}
		idx := s.nextIndex
		s.nextIndex++
		s.itemIndex[itemID] = idx
		return idx
	}
	if outputIndex != nil {
		if *outputIndex >= s.nextIndex {
			s.nextIndex = *outputIndex + 1
		}
		return *outputIndex
	}
	idx := s.nextIndex
	s.nextIndex++
	return idx
}

func (s *responsesStreamState) pushCallStart(idx int, id, name string) (ToolCallDelta, bool) {
	if name == "" || s.seenCall[idx] {
		return ToolCallDelta{}, false
	}
	s.seenCall[idx] = true
	delta := ToolCallDelta{Index: idx, ID: id, Name: name}
	s.assembler.Push([]ToolCallDelta{delta})
	return delta, true
}

func (s *responsesStreamState) pushArgs(idx int, args string) ToolCallDelta {
	s.argDeltas[idx] = true
	delta := ToolCallDelta{Index: idx, ArgumentsRaw: args}
	s.assembler.Push([]ToolCallDelta{delta})
	return delta
}

func streamErrorCodeText(v any) string {
	if v == nil {
		return ""
	}
	if s, ok := v.(string); ok {
		return s
	}
	return fmt.Sprint(v)
}

func classifyResponsesStreamError(codeText, errorType, message string) string {
	lowerCode := strings.ToLower(strings.TrimSpace(codeText))
	lowerType := strings.ToLower(strings.TrimSpace(errorType))
	lower := strings.ToLower(strings.TrimSpace(message + " " + codeText + " " + errorType))
	switch {
	case strings.Contains(lower, "content_filter"), strings.Contains(lower, "content filter"), strings.Contains(lower, "content policy"):
		return "CONTENT_FILTER"
	case strings.Contains(lowerCode, "invalid_api_key"), strings.Contains(lowerCode, "authentication"),
		strings.Contains(lowerType, "authentication"), strings.Contains(lower, "incorrect api key"),
		strings.Contains(lower, "unauthorized"):
		return "AUTH"
	case strings.Contains(lowerCode, "rate_limit"), strings.Contains(lowerType, "rate_limit"),
		strings.Contains(lower, "rate limit"), strings.Contains(lower, "too many requests"),
		strings.Contains(lower, "insufficient_quota"), strings.Contains(lower, "quota"):
		return "RATE_LIMITED"
	case strings.Contains(lower, "timeout"), strings.Contains(lower, "timed out"):
		return "TIMEOUT"
	case strings.Contains(lowerCode, "server_error"), strings.Contains(lowerCode, "internal"),
		strings.Contains(lower, "server error"), strings.Contains(lower, "overloaded"),
		strings.Contains(lower, "internal error"):
		return "TRANSPORT"
	}
	if code := classifyBodyCode(lower); code != "INVALID_REQUEST" {
		return code
	}
	return "INVALID_REQUEST"
}

func responsesAPIError(statusCode int, errObj *streamErrorObject, fallback string) *StreamError {
	msg, codeText, errType := "", "", ""
	if errObj != nil {
		msg = strings.TrimSpace(errObj.Message)
		codeText = strings.TrimSpace(streamErrorCodeText(errObj.Code))
		errType = strings.TrimSpace(errObj.Type)
	}
	classification := strings.TrimSpace(strings.Join([]string{msg, codeText, errType}, " "))
	if msg == "" {
		msg = classification
	}
	if msg == "" {
		msg = fallback
	}
	return &StreamError{
		Code:       classifyResponsesStreamError(codeText, errType, classification),
		StatusCode: statusCode,
		Message:    sanitizeErrorSnippet(msg, 512),
	}
}

func responsesEventError(statusCode int, evt responsesStreamEvent) *StreamError {
	if evt.Error != nil {
		return responsesAPIError(statusCode, evt.Error, "responses stream error")
	}
	return responsesAPIError(statusCode, &streamErrorObject{Message: evt.Message, Type: evt.Type, Code: evt.Code}, "responses stream error")
}

// streamResponses sends a streaming POST to {BaseURL}/responses and translates
// OpenAI Responses SSE events into StreamChunks.
func (c *Client) streamResponses(ctx context.Context, req streamRequest) error {
	if err := c.ensureAPIKey(); err != nil {
		return err
	}
	payload, err := json.Marshal(c.BuildResponsesBody(req.model, req.messages, req.tools...))
	if err != nil {
		return err
	}
	endpoint := strings.TrimRight(c.BaseURL, "/") + "/responses"
	stream, err := c.openStream(ctx, endpoint, payload, func(httpReq *http.Request) {
		if strings.TrimSpace(c.APIKey) != "" {
			httpReq.Header.Set("Authorization", "Bearer "+c.APIKey)
		}
	})
	if err != nil {
		return err
	}
	defer stream.Close()

	state := newResponsesStreamState()
	emittedDone := false
	_, err = forEachSSEData(stream, false, func(raw []byte) (bool, error) {
		done, err := handleResponsesStreamEvent(raw, stream.resp.StatusCode, state, req.onChunk)
		if done {
			emittedDone = true
		}
		return done, err
	})
	if err != nil {
		return err
	}
	if !emittedDone {
		req.onChunk(StreamChunk{Done: true, ToolCalls: state.assembler.Result()})
	}
	return nil
}

func finishResponsesStream(resp *responsesStreamResponse, eventType string, statusCode int, state *responsesStreamState, onChunk func(StreamChunk)) error {
	if resp == nil {
		resp = &responsesStreamResponse{}
	}
	status := strings.ToLower(strings.TrimSpace(resp.Status))
	if status == "" {
		status = strings.ToLower(strings.TrimSpace(strings.TrimPrefix(eventType, "response.")))
	}
	// Some compatible providers only include final tool calls in the
	// completed/incomplete response output; ingest any not seen yet.
	for i := range resp.Output {
		item := resp.Output[i]
		if item.Type != "function_call" {
			continue
		}
		idx := state.indexFor(item.ID, &i)
		id := item.CallID
		if id == "" {
			id = item.ID
		}
		state.pushCallStart(idx, id, item.Name)
		if !state.argDeltas[idx] && item.Arguments != "" {
			state.pushArgs(idx, item.Arguments)
		}
	}
	finish := "stop"
	incomplete := status == "incomplete" || resp.IncompleteDetails != nil
	if incomplete {
		reason := ""
		if resp.IncompleteDetails != nil {
			reason = strings.ToLower(strings.TrimSpace(resp.IncompleteDetails.Reason))
		}
		switch reason {
		case "max_output_tokens":
			finish = "length"
		case "content_filter":
			return &StreamError{Code: "CONTENT_FILTER", StatusCode: statusCode, Message: "response incomplete: content_filter"}
		}
	} else {
		switch status {
		case "failed":
			return responsesAPIError(statusCode, resp.Error, "response failed")
		case "cancelled", "canceled":
			return &StreamError{Code: "INVALID_REQUEST", StatusCode: statusCode, Message: "response cancelled"}
		}
	}
	if !incomplete && finish == "stop" && len(state.assembler.Result()) > 0 {
		finish = "tool_calls"
	}
	chunk := StreamChunk{FinishReason: finish}
	if resp.Usage != nil {
		chunk.PromptTokens = resp.Usage.InputTokens
		chunk.OutputTokens = resp.Usage.OutputTokens
		if resp.Usage.InputTokensDetails != nil {
			chunk.CacheRead = resp.Usage.InputTokensDetails.CachedTokens
		}
	}
	if chunk.FinishReason != "" || chunk.PromptTokens > 0 || chunk.OutputTokens > 0 || chunk.CacheRead > 0 {
		onChunk(chunk)
	}
	onChunk(StreamChunk{Done: true, ToolCalls: state.assembler.Result()})
	return nil
}

func handleResponsesStreamEvent(raw []byte, statusCode int, state *responsesStreamState, onChunk func(StreamChunk)) (done bool, err error) {
	var evt responsesStreamEvent
	if err := json.Unmarshal(raw, &evt); err != nil {
		return false, nil
	}
	switch evt.Type {
	case "response.output_text.delta":
		if evt.Delta != "" {
			onChunk(StreamChunk{Text: evt.Delta})
		}
	case "response.reasoning_summary_text.delta", "response.reasoning_text.delta":
		if evt.Delta != "" {
			onChunk(StreamChunk{Reasoning: evt.Delta})
		}
	case "response.output_item.added":
		if evt.Item != nil && evt.Item.Type == "function_call" {
			idx := state.indexFor(evt.Item.ID, evt.OutputIndex)
			id := evt.Item.CallID
			if id == "" {
				id = evt.Item.ID
			}
			if delta, ok := state.pushCallStart(idx, id, evt.Item.Name); ok {
				onChunk(StreamChunk{ToolDeltas: []ToolCallDelta{delta}})
			}
		}
	case "response.function_call_arguments.delta":
		if evt.Delta != "" {
			idx := state.indexFor(evt.ItemID, evt.OutputIndex)
			delta := state.pushArgs(idx, evt.Delta)
			onChunk(StreamChunk{ToolDeltas: []ToolCallDelta{delta}})
		}
	case "response.output_item.done":
		if evt.Item != nil && evt.Item.Type == "function_call" {
			idx := state.indexFor(evt.Item.ID, evt.OutputIndex)
			id := evt.Item.CallID
			if id == "" {
				id = evt.Item.ID
			}
			var deltas []ToolCallDelta
			if delta, ok := state.pushCallStart(idx, id, evt.Item.Name); ok {
				deltas = append(deltas, delta)
			}
			if !state.argDeltas[idx] && evt.Item.Arguments != "" {
				deltas = append(deltas, state.pushArgs(idx, evt.Item.Arguments))
			}
			if len(deltas) > 0 {
				onChunk(StreamChunk{ToolDeltas: deltas})
			}
		}
	case "response.completed", "response.incomplete":
		if err := finishResponsesStream(evt.Response, evt.Type, statusCode, state, onChunk); err != nil {
			return false, err
		}
		return true, nil
	case "response.failed":
		if evt.Response != nil {
			return false, responsesAPIError(statusCode, evt.Response.Error, "response failed")
		}
		return false, &StreamError{Code: "INVALID_REQUEST", StatusCode: statusCode, Message: "response failed"}
	case "error":
		return false, responsesEventError(statusCode, evt)
	default:
		if evt.Error != nil {
			return false, responsesAPIError(statusCode, evt.Error, "responses stream error")
		}
	}
	return false, nil
}
