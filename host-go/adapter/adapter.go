package adapter

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"strings"

	"ruyi.local/host/provider"
)

type Message struct {
	Role             string     `json:"role"`
	Content          any        `json:"content"`
	ReasoningContent string     `json:"reasoning_content,omitempty"`
	ToolCalls        []ToolCall `json:"tool_calls,omitempty"`
	ToolCallID       string     `json:"tool_call_id,omitempty"`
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
	Model    string       `json:"model"`
	Messages []Message    `json:"messages"`
	Stream   bool         `json:"stream"`
	Tools    []ToolSchema `json:"tools,omitempty"`
	Thinking *struct {
		Type string `json:"type"`
	} `json:"thinking,omitempty"`
	MaxTokens   int     `json:"max_tokens,omitempty"`
	Temperature float64 `json:"temperature,omitempty"`
}

type StreamChunk struct {
	Text         string              `json:"text,omitempty"`
	Reasoning    string              `json:"reasoning,omitempty"`
	ToolDeltas   []ToolCallDelta     `json:"toolDeltas,omitempty"`
	ToolCalls    []AssembledToolCall `json:"toolCalls,omitempty"`
	FinishReason string              `json:"finishReason,omitempty"`
	PromptTokens int                 `json:"promptTokens,omitempty"`
	OutputTokens int                 `json:"outputTokens,omitempty"`
	CacheRead    int                 `json:"cacheReadTokens,omitempty"`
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
	out := make([]AssembledToolCall, 0, len(a.order))
	for _, idx := range a.order {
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
	ProviderName   string
	BaseURL        string
	APIKey         string
	AuthOptional   bool
	Headers        map[string]string
	ThinkingFormat provider.ThinkingFormat
	HTTPClient     *http.Client
}

func (c *Client) BuildBody(model string, messages []Message, thinkingMode string, tools ...ToolSchema) RequestBody {
	body := RequestBody{
		Model:    model,
		Messages: messages,
		Stream:   true,
	}
	if len(tools) > 0 {
		body.Tools = tools
	}
	if c.ThinkingFormat == provider.ThinkingDeepSeekObject && (thinkingMode == "on" || thinkingMode == "off") {
		t := "disabled"
		if thinkingMode == "on" {
			t = "enabled"
		}
		body.Thinking = &struct {
			Type string `json:"type"`
		}{Type: t}
	}
	return body
}

// Stream sends a streaming /chat/completions request and invokes onChunk for each SSE delta.
func (c *Client) Stream(ctx context.Context, model string, messages []Message, thinkingMode string, onChunk func(StreamChunk), tools ...ToolSchema) error {
	if strings.TrimSpace(c.APIKey) == "" && !c.AuthOptional {
		return fmt.Errorf("AUTH: %s API key is not configured", c.ProviderName)
	}
	payload, err := json.Marshal(c.BuildBody(model, messages, thinkingMode, tools...))
	if err != nil {
		return err
	}
	endpoint := strings.TrimRight(c.BaseURL, "/") + "/chat/completions"
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, endpoint, bytes.NewReader(payload))
	if err != nil {
		return err
	}
	for k, v := range c.Headers {
		req.Header.Set(k, v)
	}
	if strings.TrimSpace(c.APIKey) != "" {
		req.Header.Set("Authorization", "Bearer "+c.APIKey)
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Accept", "text/event-stream")
	req.Header.Set("User-Agent", "ruyi-host-go/0.3.0")

	hc := c.HTTPClient
	if hc == nil {
		hc = http.DefaultClient
	}
	resp, err := hc.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		body, _ := io.ReadAll(io.LimitReader(resp.Body, 4096))
		return fmt.Errorf("HTTP_%d: %s", resp.StatusCode, strings.TrimSpace(string(body)))
	}

	scanner := bufio.NewScanner(resp.Body)
	scanner.Buffer(make([]byte, 64*1024), 4*1024*1024)
	assembler := NewToolCallAssembler()
	emittedDone := false
	for scanner.Scan() {
		line := strings.TrimSpace(scanner.Text())
		if !strings.HasPrefix(line, "data:") {
			continue
		}
		raw := strings.TrimSpace(strings.TrimPrefix(line, "data:"))
		if raw == "" {
			continue
		}
		if raw == "[DONE]" {
			emittedDone = true
			onChunk(StreamChunk{Done: true, ToolCalls: assembler.Result()})
			return nil
		}
		var evt struct {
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
			Usage *struct {
				PromptTokens         int `json:"prompt_tokens"`
				CompletionTokens     int `json:"completion_tokens"`
				PromptCacheHitTokens int `json:"prompt_cache_hit_tokens"`
			} `json:"usage"`
		}
		if err := json.Unmarshal([]byte(raw), &evt); err != nil {
			continue
		}
		var chunk StreamChunk
		if len(evt.Choices) > 0 {
			delta := evt.Choices[0].Delta
			chunk.Text = delta.Content
			chunk.Reasoning = delta.ReasoningContent
			chunk.FinishReason = evt.Choices[0].FinishReason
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
			}
		}
		if evt.Usage != nil {
			chunk.PromptTokens = evt.Usage.PromptTokens
			chunk.OutputTokens = evt.Usage.CompletionTokens
			chunk.CacheRead = evt.Usage.PromptCacheHitTokens
		}
		onChunk(chunk)
	}
	if err := scanner.Err(); err != nil {
		return err
	}
	if !emittedDone {
		onChunk(StreamChunk{Done: true, ToolCalls: assembler.Result()})
	}
	return nil
}
