package main

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strings"
)

// Client is a stateless HTTP + SSE adapter over the Ruyi host API (§8.1).
// It owns no durable session state.
type Client struct {
	BaseURL string
	Token   string
	HTTP    *http.Client
}

// NewClient creates a host API client rooted at baseURL.
func NewClient(baseURL string) *Client {
	return &Client{
		BaseURL: strings.TrimRight(baseURL, "/"),
		HTTP:    &http.Client{},
	}
}

// PendingQuestion mirrors GET /sessions/:id/questions items.
type PendingQuestion struct {
	QuestionID string          `json:"questionId"`
	Questions  json.RawMessage `json:"questions"`
	CreatedAt  int64           `json:"createdAt"`
}

// JobRecord mirrors GET /sessions/:id/jobs items.
type JobRecord struct {
	JobID      string  `json:"jobId"`
	CallID     string  `json:"callId"`
	Kind       string  `json:"kind"`
	Status     string  `json:"status"`
	ExitCode   *int    `json:"exitCode,omitempty"`
	OutputBlob *string `json:"outputBlob,omitempty"`
}

// SessionEvent mirrors a persisted event pushed over SSE.
type SessionEvent struct {
	Seq  int             `json:"seq"`
	Time int64           `json:"time"`
	Type string          `json:"type"`
	Data json.RawMessage `json:"data"`
}

// SavedRule represents a project-level saved permission rule.
type SavedRule struct {
	Action   string `json:"action"`
	Resource string `json:"resource"`
}

// PendingApproval mirrors GET /sessions/:id/approvals items.
type PendingApproval struct {
	ApprovalID    string     `json:"approvalId"`
	ToolName      string     `json:"toolName"`
	Action        string     `json:"action"`
	Resource      string     `json:"resource"`
	Reason        string     `json:"reason,omitempty"`
	SuggestedRule *SavedRule `json:"suggestedRule,omitempty"`
}

// PolicyView mirrors GET /sessions/:id/policy.
type PolicyView struct {
	PolicyDigest string      `json:"policyDigest"`
	Preset       string      `json:"preset"`
	Approval     string      `json:"approval"`
	SavedRules   []SavedRule `json:"savedRules"`
}

// MetricsSummary mirrors the status-bar fields from GET /sessions/:id/metrics.
type MetricsSummary struct {
	Cache struct {
		InputTokens     int     `json:"inputTokens"`
		CacheReadTokens int     `json:"cacheReadTokens"`
		HitRate         float64 `json:"hitRate"`
	} `json:"cache"`
	Quality struct {
		Turns int `json:"turns"`
		Steps int `json:"steps"`
	} `json:"quality"`
}

func (c *Client) doJSON(ctx context.Context, method, path string, body any, out any) error {
	var rdr io.Reader
	if body != nil {
		b, err := json.Marshal(body)
		if err != nil {
			return err
		}
		rdr = bytes.NewReader(b)
	}
	req, err := http.NewRequestWithContext(ctx, method, c.BaseURL+path, rdr)
	if err != nil {
		return err
	}
	req.Header.Set("Content-Type", "application/json")
	if c.Token != "" {
		req.Header.Set("Authorization", "Bearer "+c.Token)
	}
	resp, err := c.HTTP.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	data, err := io.ReadAll(resp.Body)
	if err != nil {
		return err
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return fmt.Errorf("HTTP %d %s: %s", resp.StatusCode, path, strings.TrimSpace(string(data)))
	}
	if out != nil && len(data) > 0 {
		return json.Unmarshal(data, out)
	}
	return nil
}

func (c *Client) CreateSession(ctx context.Context, sessionID string) (string, error) {
	payload := map[string]any{}
	if sessionID != "" {
		payload["sessionId"] = sessionID
	}
	var resp struct {
		SessionID string `json:"sessionId"`
	}
	if err := c.doJSON(ctx, http.MethodPost, "/sessions", payload, &resp); err != nil {
		return "", err
	}
	return resp.SessionID, nil
}

func (c *Client) SendPrompt(ctx context.Context, sessionID, text, delivery string) error {
	return c.doJSON(ctx, http.MethodPost, "/sessions/"+url.PathEscape(sessionID)+"/prompt", map[string]any{
		"text":     text,
		"delivery": delivery,
	}, nil)
}

func (c *Client) SetMode(ctx context.Context, sessionID, preset string) error {
	return c.doJSON(ctx, http.MethodPost, "/sessions/"+url.PathEscape(sessionID)+"/mode", map[string]any{
		"preset": preset,
	}, nil)
}

func (c *Client) RespondApproval(ctx context.Context, sessionID, approvalID, decision string, savedRule *SavedRule) error {
	body := map[string]any{
		"decision": decision,
	}
	if savedRule != nil {
		body["savedRule"] = savedRule
	}
	return c.doJSON(ctx, http.MethodPost, "/sessions/"+url.PathEscape(sessionID)+"/approvals/"+url.PathEscape(approvalID)+"/respond", body, nil)
}

func (c *Client) GetPolicy(ctx context.Context, sessionID string) (PolicyView, error) {
	var view PolicyView
	err := c.doJSON(ctx, http.MethodGet, "/sessions/"+url.PathEscape(sessionID)+"/policy", nil, &view)
	return view, err
}

func (c *Client) GetMetrics(ctx context.Context, sessionID string) (MetricsSummary, error) {
	var summary MetricsSummary
	err := c.doJSON(ctx, http.MethodGet, "/sessions/"+url.PathEscape(sessionID)+"/metrics", nil, &summary)
	return summary, err
}

func (c *Client) ListApprovals(ctx context.Context, sessionID string) ([]PendingApproval, error) {
	var resp struct {
		Approvals []PendingApproval `json:"approvals"`
	}
	err := c.doJSON(ctx, http.MethodGet, "/sessions/"+url.PathEscape(sessionID)+"/approvals", nil, &resp)
	return resp.Approvals, err
}

func (c *Client) ListQuestions(ctx context.Context, sessionID string) ([]PendingQuestion, error) {
	var resp struct {
		Questions []PendingQuestion `json:"questions"`
	}
	err := c.doJSON(ctx, http.MethodGet, "/sessions/"+url.PathEscape(sessionID)+"/questions", nil, &resp)
	return resp.Questions, err
}

func (c *Client) AnswerQuestion(ctx context.Context, sessionID, questionID string, answer any) error {
	return c.doJSON(ctx, http.MethodPost, "/sessions/"+url.PathEscape(sessionID)+"/questions/"+url.PathEscape(questionID)+"/answer", map[string]any{
		"answer": answer,
	}, nil)
}

func (c *Client) ListJobs(ctx context.Context, sessionID string) ([]JobRecord, error) {
	var resp struct {
		Jobs []JobRecord `json:"jobs"`
	}
	err := c.doJSON(ctx, http.MethodGet, "/sessions/"+url.PathEscape(sessionID)+"/jobs", nil, &resp)
	return resp.Jobs, err
}

func (c *Client) KillJob(ctx context.Context, sessionID, jobID string) error {
	return c.doJSON(ctx, http.MethodPost, "/sessions/"+url.PathEscape(sessionID)+"/jobs/"+url.PathEscape(jobID)+"/kill", nil, nil)
}

func (c *Client) StageRevert(ctx context.Context, sessionID string, targetSeq int) error {
	return c.doJSON(ctx, http.MethodPost, "/sessions/"+url.PathEscape(sessionID)+"/revert/stage", map[string]any{
		"targetSeq": targetSeq,
	}, nil)
}

func (c *Client) CancelRevert(ctx context.Context, sessionID string, targetSeq int) error {
	return c.doJSON(ctx, http.MethodPost, "/sessions/"+url.PathEscape(sessionID)+"/revert/cancel", map[string]any{
		"targetSeq": targetSeq,
	}, nil)
}

// ParseSSEEvent extracts a single SessionEvent from an SSE frame's lines.
func ParseSSEEvent(lines []string) (*SessionEvent, bool, error) {
	var dataLine string
	for _, line := range lines {
		if strings.HasPrefix(line, "data:") {
			dataLine = strings.TrimSpace(strings.TrimPrefix(line, "data:"))
			break
		}
	}
	if dataLine == "" {
		return nil, false, nil
	}
	var ev SessionEvent
	if err := json.Unmarshal([]byte(dataLine), &ev); err != nil {
		return nil, false, err
	}
	return &ev, true, nil
}

// Subscribe streams SSE session.event frames starting after afterSeq.
func (c *Client) Subscribe(ctx context.Context, sessionID string, afterSeq int, onEvent func(SessionEvent)) error {
	endpoint := fmt.Sprintf("%s/sessions/%s/stream?after=%d", c.BaseURL, url.PathEscape(sessionID), afterSeq)
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, endpoint, nil)
	if err != nil {
		return err
	}
	if c.Token != "" {
		req.Header.Set("Authorization", "Bearer "+c.Token)
	}
	resp, err := c.HTTP.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("SSE HTTP %d", resp.StatusCode)
	}
	scanner := bufio.NewScanner(resp.Body)
	scanner.Buffer(make([]byte, 64*1024), 4*1024*1024)
	var frame []string
	for scanner.Scan() {
		line := scanner.Text()
		if line == "" {
			if len(frame) > 0 {
				if ev, ok, err := ParseSSEEvent(frame); err == nil && ok && ev != nil {
					onEvent(*ev)
				}
				frame = frame[:0]
			}
			continue
		}
		frame = append(frame, line)
	}
	return scanner.Err()
}
