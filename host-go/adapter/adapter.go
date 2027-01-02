package adapter

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"sort"
	"strings"
	"sync/atomic"
	"time"

	"ruyi.local/host/provider"
)

// defaultStreamIdleTimeout bounds how long an SSE stream may sit idle between
// scanned lines before the adapter cancels the in-flight request with TIMEOUT.
const defaultStreamIdleTimeout = 60 * time.Second

var defaultHTTPClient = &http.Client{
	Transport: &http.Transport{
		Proxy:                 http.ProxyFromEnvironment,
		MaxIdleConns:          64,
		MaxIdleConnsPerHost:   32,
		IdleConnTimeout:       90 * time.Second,
		TLSHandshakeTimeout:   10 * time.Second,
		ResponseHeaderTimeout: 60 * time.Second,
		ForceAttemptHTTP2:     true,
	},
}

type Message struct {
	Role             string     `json:"role"`
	Content          any        `json:"content"`
	ReasoningContent string     `json:"reasoning_content,omitempty"`
	ToolCalls        []ToolCall `json:"tool_calls,omitempty"`
	ToolCallID       string     `json:"tool_call_id,omitempty"`
	LegacyToolCallID string     `json:"toolCallId,omitempty"`
}

type ToolCall struct {
	ID       string `json:"id"`
	Type     string `json:"type"`
	Function struct {
		Name      string `json:"name"`
		Arguments string `json:"arguments"`
	} `json:"function"`
}

type ToolSchema struct {
	Type     string `json:"type"`
	Function struct {
		Name        string `json:"name"`
		Description string `json:"description"`
		Parameters  any    `json:"parameters"`
	} `json:"function"`
}

type AssembledToolCall struct {
	ID           string `json:"id"`
	Name         string `json:"name"`
	ArgumentsRaw string `json:"argumentsRaw"`
}

type ToolCallDelta struct {
	Index        int    `json:"index"`
	ID           string `json:"id,omitempty"`
	Name         string `json:"name,omitempty"`
	ArgumentsRaw string `json:"arguments,omitempty"`
}

type RequestBody struct {
	Model         string    `json:"model"`
	Messages      []Message `json:"messages"`
	Stream        bool      `json:"stream"`
	StreamOptions *struct {
		IncludeUsage bool `json:"include_usage"`
	} `json:"stream_options,omitempty"`
	Tools    []ToolSchema `json:"tools,omitempty"`
	Thinking *struct {
		Type string `json:"type"`
	} `json:"thinking,omitempty"`
	ReasoningEffort string  `json:"reasoning_effort,omitempty"`
	MaxTokens       int     `json:"max_tokens,omitempty"`
	Temperature     float64 `json:"temperature,omitempty"`
	PromptCacheKey  string  `json:"prompt_cache_key,omitempty"`
}

type StreamChunk struct {
	Text         string              `json:"text,omitempty"`
	Reasoning    string              `json:"reasoning,omitempty"`
	Signature    string              `json:"signature,omitempty"`
	ToolDeltas   []ToolCallDelta     `json:"toolDeltas,omitempty"`
	ToolCalls    []AssembledToolCall `json:"toolCalls,omitempty"`
	FinishReason string              `json:"finishReason,omitempty"`
	PromptTokens int                 `json:"promptTokens,omitempty"`
	OutputTokens int                 `json:"outputTokens,omitempty"`
	CacheRead    int                 `json:"cacheReadTokens,omitempty"`
	CacheWrite   int                 `json:"cacheWriteTokens,omitempty"`
	Done         bool                `json:"done,omitempty"`
}

// ToolCallAssembler accumulates indexed streaming OpenAI tool_call deltas.
type ToolCallAssembler struct {
	order []int
	calls map[int]*assembledBuilder
}

type assembledBuilder struct {
	id   string
	name string
	args strings.Builder
}

func NewToolCallAssembler() *ToolCallAssembler {
	return &ToolCallAssembler{calls: map[int]*assembledBuilder{}}
}

func (a *ToolCallAssembler) Push(deltas []ToolCallDelta) {
	for _, d := range deltas {
		b, ok := a.calls[d.Index]
		if !ok {
			b = &assembledBuilder{}
			a.calls[d.Index] = b
			a.order = append(a.order, d.Index)
		}
		if d.ID != "" {
			b.id = d.ID
		}
		if d.Name != "" {
			b.name += d.Name
		}
		if d.ArgumentsRaw != "" {
			b.args.WriteString(d.ArgumentsRaw)
		}
	}
}

func (a *ToolCallAssembler) Result() []AssembledToolCall {
	order := append([]int(nil), a.order...)
	sort.Ints(order)
	out := make([]AssembledToolCall, 0, len(order))
	for _, idx := range order {
		b := a.calls[idx]
		raw := b.args.String()
		if raw == "" {
			raw = "{}"
		}
		out = append(out, AssembledToolCall{
			ID:           b.id,
			Name:         b.name,
			ArgumentsRaw: raw,
		})
	}
	return out
}

type Client struct {
	ProviderName string
	BaseURL      string
	APIKey       string
	AuthOptional bool
	Headers      map[string]string
	// Protocol selects the provider wire protocol: "anthropic" speaks the native
	// Anthropic Messages API (/v1/messages), "responses" the OpenAI Responses API
	// (/responses), and "gemini" the Google Gemini API
	// (/v1beta/models/{model}:streamGenerateContent?alt=sse). Empty or any other
	// value keeps the OpenAI-compatible /chat/completions path.
	Protocol       string
	ThinkingFormat provider.ThinkingFormat
	PromptCacheKey string
	// MaxTokens overrides the output token budget: Anthropic always sends it
	// (default 8192), while Responses and Gemini send it only when > 0.
	MaxTokens  int
	HTTPClient *http.Client
	// StreamIdleTimeout bounds the wait for each next SSE line after response
	// headers arrive. Zero uses defaultStreamIdleTimeout (60s).
	StreamIdleTimeout time.Duration
}

// StreamError is a structured provider failure classified at the adapter
// boundary. Code uses the kernel LlmFailure vocabulary (AUTH, RATE_LIMITED,
// TIMEOUT, TRANSPORT, CONTEXT_WINDOW_EXCEEDED, REASONING_REPLAY_REJECTED,
// INVALID_REQUEST).
type StreamError struct {
	Code       string
	StatusCode int
	RetryAfter string
	Message    string
}

func (e *StreamError) Error() string {
	if e.StatusCode >= 400 {
		if e.RetryAfter != "" && (e.StatusCode == http.StatusTooManyRequests || e.StatusCode == http.StatusServiceUnavailable) {
			return fmt.Sprintf("HTTP_%d (retry-after=%s): %s", e.StatusCode, e.RetryAfter, e.Message)
		}
		return fmt.Sprintf("HTTP_%d: %s", e.StatusCode, e.Message)
	}
	if e.Code == "AUTH" {
		return "AUTH: " + e.Message
	}
	if e.Code != "" {
		if e.Message != "" {
			return e.Code + ": " + e.Message
		}
		return e.Code
	}
	return e.Message
}

type streamErrorObject struct {
	Message string `json:"message"`
	Type    string `json:"type"`
	Code    any    `json:"code"`
}

func (o *streamErrorObject) classificationText() string {
	parts := []string{o.Message, o.Type}
	if o.Code != nil {
		if s, ok := o.Code.(string); ok {
			parts = append(parts, s)
		} else {
			parts = append(parts, fmt.Sprint(o.Code))
		}
	}
	return strings.Join(parts, " ")
}

func classifyHTTPError(status int, retryAfter, rawBody, msg string) *StreamError {
	se := &StreamError{StatusCode: status, RetryAfter: retryAfter, Message: msg}
	switch {
	case status == http.StatusUnauthorized || status == http.StatusForbidden:
		se.Code = "AUTH"
	case status == http.StatusTooManyRequests:
		se.Code = "RATE_LIMITED"
	case status == http.StatusRequestTimeout || status == http.StatusGatewayTimeout:
		se.Code = "TIMEOUT"
	case status >= 500:
		se.Code = "TRANSPORT"
	case status == http.StatusBadRequest || status == http.StatusUnprocessableEntity:
		se.Code = classifyBodyCode(rawBody)
	default:
		se.Code = "INVALID_REQUEST"
	}
	return se
}

func classifyBodyCode(raw string) string {
	lower := strings.ToLower(raw)
	if containsAny(lower, "context length", "context_length", "context window", "context_window", "maximum context", "max_tokens", "max tokens", "too long", "exceeds the maximum number of tokens", "maximum number of tokens") {
		return "CONTEXT_WINDOW_EXCEEDED"
	}
	if (strings.Contains(lower, "reasoning_content") || strings.Contains(lower, "reasoning content")) &&
		containsAny(lower, "must be passed back", "must pass back", "required", "missing", "must be provided") {
		return "REASONING_REPLAY_REJECTED"
	}
	if strings.Contains(lower, "thinking") &&
		containsAny(lower, "signature", "must be passed back", "must pass back", "field required", "blocks") {
		return "REASONING_REPLAY_REJECTED"
	}
	return "INVALID_REQUEST"
}

func containsAny(s string, subs ...string) bool {
	for _, sub := range subs {
		if strings.Contains(s, sub) {
			return true
		}
	}
	return false
}

func isTimeoutError(err error) bool {
	if err == nil {
		return false
	}
	if errors.Is(err, context.DeadlineExceeded) || os.IsTimeout(err) {
		return true
	}
	var ne net.Error
	return errors.As(err, &ne) && ne.Timeout()
}

func (c *Client) streamIdleTimeout() time.Duration {
	if c.StreamIdleTimeout > 0 {
		return c.StreamIdleTimeout
	}
	return defaultStreamIdleTimeout
}

func (c *Client) ensureAPIKey() error {
	if strings.TrimSpace(c.APIKey) == "" && !c.AuthOptional {
		return &StreamError{Code: "AUTH", Message: fmt.Sprintf("%s API key is not configured", c.ProviderName)}
	}
	return nil
}

func (c *Client) httpClient() *http.Client {
	if c.HTTPClient != nil {
		return c.HTTPClient
	}
	return defaultHTTPClient
}

// sseStream owns one streaming HTTP response and its idle watchdog.
type sseStream struct {
	ctx          context.Context
	resp         *http.Response
	scanner      *bufio.Scanner
	cancel       context.CancelFunc
	timer        *time.Timer
	idle         time.Duration
	idleTimedOut atomic.Bool
}

// openStream issues a streaming POST and returns a scanner over the response
// body. Failure classification, header handling and the idle timeout watchdog
// are shared by every wire protocol.
func (c *Client) openStream(ctx context.Context, endpoint string, payload []byte, applyAuth func(*http.Request)) (*sseStream, error) {
	streamCtx, cancelStream := context.WithCancel(ctx)
	req, err := http.NewRequestWithContext(streamCtx, http.MethodPost, endpoint, bytes.NewReader(payload))
	if err != nil {
		cancelStream()
		return nil, err
	}
	for k, v := range c.Headers {
		req.Header.Set(k, v)
	}
	if applyAuth != nil {
		applyAuth(req)
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Accept", "text/event-stream")
	req.Header.Set("User-Agent", "ruyi-host-go/0.12.0")

	resp, err := c.httpClient().Do(req)
	if err != nil {
		cancelStream()
		if errors.Is(ctx.Err(), context.Canceled) || errors.Is(err, context.Canceled) {
			return nil, err
		}
		code := "TRANSPORT"
		if isTimeoutError(err) || errors.Is(ctx.Err(), context.DeadlineExceeded) {
			code = "TIMEOUT"
		}
		return nil, &StreamError{Code: code, Message: sanitizeErrorSnippet(err.Error(), 512)}
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		body, _ := io.ReadAll(io.LimitReader(resp.Body, 4096))
		_ = resp.Body.Close()
		cancelStream()
		msg := sanitizeErrorSnippet(string(body), 512)
		retryAfter := ""
		if ra := strings.TrimSpace(resp.Header.Get("Retry-After")); ra != "" {
			retryAfter = sanitizeErrorSnippet(ra, 64)
		}
		return nil, classifyHTTPError(resp.StatusCode, retryAfter, string(body), msg)
	}

	idle := c.streamIdleTimeout()
	s := &sseStream{ctx: ctx, resp: resp, cancel: cancelStream, idle: idle}
	s.scanner = bufio.NewScanner(resp.Body)
	s.scanner.Buffer(make([]byte, 64*1024), 16*1024*1024)
	s.timer = time.AfterFunc(idle, func() {
		s.idleTimedOut.Store(true)
		cancelStream()
	})
	return s, nil
}

func (s *sseStream) Close() {
	s.timer.Stop()
	s.cancel()
	_ = s.resp.Body.Close()
}

func (s *sseStream) Scan() bool {
	ok := s.scanner.Scan()
	if ok {
		s.timer.Reset(s.idle)
	}
	return ok
}

// Err classifies the scanner failure using the existing StreamError vocabulary.
func (s *sseStream) Err() error {
	err := s.scanner.Err()
	if err == nil {
		return nil
	}
	if errors.Is(s.ctx.Err(), context.Canceled) {
		return s.ctx.Err()
	}
	if s.idleTimedOut.Load() && s.ctx.Err() == nil {
		return &StreamError{Code: "TIMEOUT", Message: fmt.Sprintf("stream idle timeout after %s", s.idle)}
	}
	code := "TRANSPORT"
	if isTimeoutError(err) || errors.Is(s.ctx.Err(), context.DeadlineExceeded) || errors.Is(err, context.DeadlineExceeded) {
		code = "TIMEOUT"
	}
	return &StreamError{Code: code, Message: sanitizeErrorSnippet(err.Error(), 512)}
}

func normalizeMessages(messages []Message) []Message {
	if len(messages) == 0 {
		return messages
	}
	out := make([]Message, 0, len(messages))
	for _, m := range messages {
		nm := Message{
			Role:             m.Role,
			ReasoningContent: m.ReasoningContent,
			ToolCalls:        m.ToolCalls,
			ToolCallID:       m.ToolCallID,
		}
		if nm.ToolCallID == "" && m.LegacyToolCallID != "" {
			nm.ToolCallID = m.LegacyToolCallID
		}
		if nm.Role == "tool-result" {
			nm.Role = "tool"
		}
		blocks, isSlice := m.Content.([]any)
		if !isSlice {
			nm.Content = m.Content
			out = append(out, nm)
			continue
		}
		var textParts []string
		var reasoningParts []string
		var otherParts []any
		var extractedCalls []ToolCall
		for _, raw := range blocks {
			b, ok := raw.(map[string]any)
			if !ok {
				continue
			}
			typ, _ := b["type"].(string)
			switch typ {
			case "text":
				if txt, ok := b["text"].(string); ok {
					textParts = append(textParts, txt)
				}
			case "reasoning":
				if th, ok := b["thinking"].(string); ok && th != "" {
					reasoningParts = append(reasoningParts, th)
				} else if txt, ok := b["text"].(string); ok && txt != "" {
					reasoningParts = append(reasoningParts, txt)
				}
			case "tool-call":
				id, _ := b["id"].(string)
				name, _ := b["name"].(string)
				args, _ := b["argumentsRaw"].(string)
				if args == "" {
					args = "{}"
				}
				var tc ToolCall
				tc.ID = id
				tc.Type = "function"
				tc.Function.Name = name
				tc.Function.Arguments = args
				extractedCalls = append(extractedCalls, tc)
			case "image_url", "file":
				otherParts = append(otherParts, b)
			}
		}
		if len(extractedCalls) > 0 && len(nm.ToolCalls) == 0 {
			nm.ToolCalls = extractedCalls
		}
		if len(reasoningParts) > 0 && nm.ReasoningContent == "" && len(nm.ToolCalls) > 0 {
			nm.ReasoningContent = strings.Join(reasoningParts, "")
		}
		if len(otherParts) > 0 {
			parts := make([]any, 0, len(otherParts)+1)
			if len(textParts) > 0 {
				parts = append(parts, map[string]any{
					"type": "text",
					"text": strings.Join(textParts, ""),
				})
			}
			parts = append(parts, otherParts...)
			nm.Content = parts
		} else if len(textParts) > 0 {
			nm.Content = strings.Join(textParts, "")
		} else {
			nm.Content = ""
		}
		out = append(out, nm)
	}
	return out
}

func sanitizeErrorSnippet(raw string, maxLen int) string {
	s := strings.Join(strings.Fields(raw), " ")
	if len(s) > maxLen {
		s = s[:maxLen]
	}
	return s
}

func (c *Client) BuildBody(model string, messages []Message, thinkingMode string, tools ...ToolSchema) RequestBody {
	body := RequestBody{
		Model:    model,
		Messages: normalizeMessages(messages),
		Stream:   true,
		StreamOptions: &struct {
			IncludeUsage bool `json:"include_usage"`
		}{IncludeUsage: true},
	}
	if len(tools) > 0 {
		body.Tools = tools
	}
	if key := strings.TrimSpace(c.PromptCacheKey); key != "" {
		body.PromptCacheKey = key
	}
	// Thinking contract: map every accepted level onto the provider wire format
	// via the single source of truth in provider.ResolveThinking. No accepted level
	// may be silently dropped here.
	mode := strings.ToLower(strings.TrimSpace(thinkingMode))
	if dec, ok := provider.ResolveThinking(mode, c.ThinkingFormat); ok {
		switch c.ThinkingFormat {
		case provider.ThinkingDeepSeekObject:
			// "auto" leaves thinking unset so the provider uses its default.
			if mode != "" && mode != provider.ThinkingLevelAuto {
				t := "disabled"
				if dec.Enabled {
					t = "enabled"
				}
				body.Thinking = &struct {
					Type string `json:"type"`
				}{Type: t}
			}
		case provider.ThinkingReasoningEffort:
			if dec.Effort != "" {
				body.ReasoningEffort = dec.Effort
			}
		}
	}
	return body
}

// Stream sends a streaming request to the provider and invokes onChunk for each
// SSE delta. Protocol "anthropic" uses the native Anthropic Messages API,
// "responses" the OpenAI Responses API, and "gemini" the Google Gemini API;
// every other value uses the OpenAI-compatible /chat/completions endpoint.
func (c *Client) Stream(ctx context.Context, model string, messages []Message, thinkingMode string, onChunk func(StreamChunk), tools ...ToolSchema) error {
	req := streamRequest{
		model:        model,
		messages:     messages,
		thinkingMode: thinkingMode,
		tools:        tools,
		onChunk:      onChunk,
	}
	switch strings.ToLower(strings.TrimSpace(c.Protocol)) {
	case "anthropic":
		return c.streamAnthropic(ctx, req)
	case "responses":
		return c.streamResponses(ctx, req)
	case "gemini":
		return c.streamGemini(ctx, req)
	default:
		return c.streamOpenAI(ctx, req)
	}
}

// streamRequest bundles the parameters shared by protocol-specific streamers.
type streamRequest struct {
	model        string
	messages     []Message
	thinkingMode string
	tools        []ToolSchema
	onChunk      func(StreamChunk)
}

var (
	sseDataPrefix = []byte("data:")
	sseDoneToken  = []byte("[DONE]")
)

// forEachSSEData iterates over non-empty SSE "data:" payloads from stream.
// If stopOnDone is true, encountering "[DONE]" ends iteration without calling handle.
func forEachSSEData(stream *sseStream, stopOnDone bool, handle func(raw []byte) (stop bool, err error)) (stopped bool, err error) {
	for stream.Scan() {
		line := bytes.TrimSpace(stream.scanner.Bytes())
		if !bytes.HasPrefix(line, sseDataPrefix) {
			continue
		}
		raw := bytes.TrimSpace(line[len(sseDataPrefix):])
		if len(raw) == 0 {
			continue
		}
		if bytes.Equal(raw, sseDoneToken) {
			if stopOnDone {
				return true, nil
			}
			continue
		}
		stop, err := handle(raw)
		if err != nil {
			return false, err
		}
		if stop {
			return true, nil
		}
	}
	if err := stream.Err(); err != nil {
		return false, err
	}
	return false, nil
}

func (c *Client) streamOpenAI(ctx context.Context, req streamRequest) error {
	if err := c.ensureAPIKey(); err != nil {
		return err
	}
	payload, err := json.Marshal(c.BuildBody(req.model, req.messages, req.thinkingMode, req.tools...))
	if err != nil {
		return err
	}
	endpoint := strings.TrimRight(c.BaseURL, "/") + "/chat/completions"
	stream, err := c.openStream(ctx, endpoint, payload, func(httpReq *http.Request) {
		if strings.TrimSpace(c.APIKey) != "" {
			httpReq.Header.Set("Authorization", "Bearer "+c.APIKey)
		}
	})
	if err != nil {
		return err
	}
	defer stream.Close()

	assembler := NewToolCallAssembler()
	var evt openAIStreamEvent
	_, err = forEachSSEData(stream, true, func(raw []byte) (bool, error) {
		return false, handleOpenAIStreamEventInto(&evt, raw, stream.resp.StatusCode, assembler, req.onChunk)
	})
	if err != nil {
		return err
	}
	req.onChunk(StreamChunk{Done: true, ToolCalls: assembler.Result()})
	return nil
}

type openAIStreamEvent struct {
	Error   *streamErrorObject `json:"error"`
	Choices []struct {
		Delta struct {
			Content          string `json:"content"`
			ReasoningContent string `json:"reasoning_content"`
			ToolCalls        []struct {
				Index    int    `json:"index"`
				ID       string `json:"id"`
				Function struct {
					Name      string `json:"name"`
					Arguments string `json:"arguments"`
				} `json:"function"`
			} `json:"tool_calls"`
		} `json:"delta"`
		FinishReason string `json:"finish_reason"`
	} `json:"choices"`
	Usage *openAIStreamUsage `json:"usage"`
}

type openAIStreamUsage struct {
	PromptTokens         int `json:"prompt_tokens"`
	CompletionTokens     int `json:"completion_tokens"`
	PromptCacheHitTokens int `json:"prompt_cache_hit_tokens"`
	CacheReadInputTokens int `json:"cache_read_input_tokens"`
	CachedTokens         int `json:"cached_tokens"`
	PromptTokensDetails  *struct {
		CachedTokens int `json:"cached_tokens"`
	} `json:"prompt_tokens_details"`
}

func (u *openAIStreamUsage) applyTo(chunk *StreamChunk) bool {
	if u == nil {
		return false
	}
	chunk.PromptTokens = u.PromptTokens
	chunk.OutputTokens = u.CompletionTokens
	switch {
	case u.PromptCacheHitTokens > 0:
		chunk.CacheRead = u.PromptCacheHitTokens
	case u.PromptTokensDetails != nil && u.PromptTokensDetails.CachedTokens > 0:
		chunk.CacheRead = u.PromptTokensDetails.CachedTokens
	case u.CacheReadInputTokens > 0:
		chunk.CacheRead = u.CacheReadInputTokens
	case u.CachedTokens > 0:
		chunk.CacheRead = u.CachedTokens
	}
	return chunk.PromptTokens > 0 || chunk.OutputTokens > 0 || chunk.CacheRead > 0
}

func handleOpenAIStreamEvent(raw []byte, statusCode int, assembler *ToolCallAssembler, onChunk func(StreamChunk)) error {
	var evt openAIStreamEvent
	return handleOpenAIStreamEventInto(&evt, raw, statusCode, assembler, onChunk)
}

func resetOpenAIStreamEvent(evt *openAIStreamEvent) {
	evt.Error = nil
	evt.Usage = nil
	for i := range evt.Choices {
		evt.Choices[i].Delta.Content = ""
		evt.Choices[i].Delta.ReasoningContent = ""
		tc := evt.Choices[i].Delta.ToolCalls
		clear(tc[:cap(tc)])
		evt.Choices[i].Delta.ToolCalls = tc[:0]
		evt.Choices[i].FinishReason = ""
	}
	evt.Choices = evt.Choices[:0]
}

func handleOpenAIStreamEventInto(evt *openAIStreamEvent, raw []byte, statusCode int, assembler *ToolCallAssembler, onChunk func(StreamChunk)) error {
	resetOpenAIStreamEvent(evt)
	if err := json.Unmarshal(raw, evt); err != nil {
		return nil
	}
	if evt.Error != nil {
		body := evt.Error.classificationText()
		msg := sanitizeErrorSnippet(strings.TrimSpace(evt.Error.Message), 512)
		if msg == "" {
			msg = sanitizeErrorSnippet(strings.TrimSpace(body), 512)
		}
		return &StreamError{Code: classifyBodyCode(body), StatusCode: statusCode, Message: msg}
	}
	var chunk StreamChunk
	hasData := false
	if len(evt.Choices) > 0 {
		delta := evt.Choices[0].Delta
		chunk.Text = delta.Content
		chunk.Reasoning = delta.ReasoningContent
		chunk.FinishReason = evt.Choices[0].FinishReason
		if chunk.Text != "" || chunk.Reasoning != "" || chunk.FinishReason != "" {
			hasData = true
		}
		if len(delta.ToolCalls) > 0 {
			deltas := make([]ToolCallDelta, 0, len(delta.ToolCalls))
			for _, tc := range delta.ToolCalls {
				deltas = append(deltas, ToolCallDelta{
					Index:        tc.Index,
					ID:           tc.ID,
					Name:         tc.Function.Name,
					ArgumentsRaw: tc.Function.Arguments,
				})
			}
			assembler.Push(deltas)
			chunk.ToolDeltas = deltas
			hasData = true
		}
	}
	if evt.Usage.applyTo(&chunk) {
		hasData = true
	}
	if hasData {
		onChunk(chunk)
	}
	return nil
}
