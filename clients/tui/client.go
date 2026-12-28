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

// ProviderSummary mirrors GET /providers items (secrets are never exposed).
type ProviderSummary struct {
	ID           string   `json:"id"`
	Name         string   `json:"name"`
	BaseURL      string   `json:"baseUrl"`
	Env          []string `json:"env"`
	Configured   bool     `json:"configured"`
	AuthSource   string   `json:"authSource"`
	AuthOptional bool     `json:"authOptional"`
	ModelCount   int      `json:"modelCount"`
	Source       string   `json:"source"`
}

// ModelSummary mirrors GET /models items.
type ModelSummary struct {
	ID           string `json:"id"`
	ProviderID   string `json:"providerId"`
	ModelID      string `json:"modelId"`
	Name         string `json:"name"`
	Configured   bool   `json:"configured"`
	ContextLimit int    `json:"contextLimit"`
	Reasoning    bool   `json:"reasoning"`
	ToolCall     bool   `json:"toolCall"`
}

// SessionSummary mirrors GET /sessions items.
type SessionSummary struct {
	SessionID      string   `json:"sessionId"`
	WorkspaceRoots []string `json:"workspaceRoots,omitempty"`
	Archived       bool     `json:"archived,omitempty"`
}

// JobOutput mirrors GET /sessions/:id/jobs/:jobId/output.
type JobOutput struct {
	JobID      string `json:"jobId"`
	Status     string `json:"status"`
	Live       bool   `json:"live"`
	Available  bool   `json:"available"`
	Content    string `json:"content"`
	Offset     int    `json:"offset"`
	NextOffset int    `json:"nextOffset"`
	TotalBytes int    `json:"totalBytes"`
	Truncated  bool   `json:"truncated"`
	EOF        bool   `json:"eof"`
}

// SavedRule represents a project-level saved permission rule.
type SavedRule struct {
	RuleID   string `json:"ruleId,omitempty"`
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
	Route        string      `json:"route,omitempty"`
	SavedRules   []SavedRule `json:"savedRules"`
	Rules        []SavedRule `json:"rules,omitempty"`
}

// MetricsSummary mirrors the status-bar fields from GET /sessions/:id/metrics.
type MetricsSummary struct {
	Cache struct {
		InputTokens     int     `json:"inputTokens"`
		CacheReadTokens int     `json:"cacheReadTokens"`
		HitRate         float64 `json:"hitRate"`
	} `json:"cache"`
	Cost struct {
		TotalUSD float64 `json:"totalUsd"`
	} `json:"cost"`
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
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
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

func (c *Client) GetHealth(ctx context.Context) (json.RawMessage, error) {
	var raw json.RawMessage
	err := c.doJSON(ctx, http.MethodGet, "/health", nil, &raw)
	return raw, err
}

func (c *Client) ListProviders(ctx context.Context) (string, []ProviderSummary, error) {
	var resp struct {
		DefaultModel string            `json:"defaultModel"`
		Providers    []ProviderSummary `json:"providers"`
	}
	err := c.doJSON(ctx, http.MethodGet, "/providers", nil, &resp)
	return resp.DefaultModel, resp.Providers, err
}

func (c *Client) ListModelsFiltered(ctx context.Context, providerID string) (string, []ModelSummary, error) {
	path := "/models"
	if providerID != "" {
		path += "?provider=" + url.QueryEscape(providerID)
	}
	var resp struct {
		DefaultModel string         `json:"defaultModel"`
		Models       []ModelSummary `json:"models"`
	}
	err := c.doJSON(ctx, http.MethodGet, path, nil, &resp)
	return resp.DefaultModel, resp.Models, err
}

func (c *Client) GetRaw(ctx context.Context, path string) ([]byte, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, c.BaseURL+path, nil)
	if err != nil {
		return nil, err
	}
	if c.Token != "" {
		req.Header.Set("Authorization", "Bearer "+c.Token)
	}
	resp, err := c.HTTP.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	data, err := io.ReadAll(resp.Body)
	if err != nil {
		return nil, err
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return nil, fmt.Errorf("HTTP %d %s: %s", resp.StatusCode, path, strings.TrimSpace(string(data)))
	}
	return data, nil
}

func (c *Client) ListModels(ctx context.Context) (string, []ModelSummary, error) {
	return c.ListModelsFiltered(ctx, "")
}

func (c *Client) SetModel(ctx context.Context, sessionID, modelRef string) error {
	return c.doJSON(ctx, http.MethodPost, "/sessions/"+url.PathEscape(sessionID)+"/mode", map[string]any{
		"route": modelRef,
	}, nil)
}

func (c *Client) GetEventsAfter(ctx context.Context, sessionID string, after int) ([]SessionEvent, error) {
	var resp struct {
		Events []SessionEvent `json:"events"`
	}
	path := fmt.Sprintf("/sessions/%s/events?after=%d", url.PathEscape(sessionID), after)
	err := c.doJSON(ctx, http.MethodGet, path, nil, &resp)
	return resp.Events, err
}

func (c *Client) GetJob(ctx context.Context, sessionID, jobID string) (json.RawMessage, error) {
	var raw json.RawMessage
	err := c.doJSON(ctx, http.MethodGet, "/sessions/"+url.PathEscape(sessionID)+"/jobs/"+url.PathEscape(jobID), nil, &raw)
	return raw, err
}

func (c *Client) GetSession(ctx context.Context, sessionID string) (int, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, c.BaseURL+"/sessions/"+url.PathEscape(sessionID), nil)
	if err != nil {
		return 0, err
	}
	if c.Token != "" {
		req.Header.Set("Authorization", "Bearer "+c.Token)
	}
	resp, err := c.HTTP.Do(req)
	if err != nil {
		return 0, err
	}
	defer resp.Body.Close()
	_, _ = io.Copy(io.Discard, resp.Body)
	return resp.StatusCode, nil
}

func (c *Client) ListSessions(ctx context.Context) ([]SessionSummary, error) {
	var resp struct {
		Sessions []SessionSummary `json:"sessions"`
	}
	err := c.doJSON(ctx, http.MethodGet, "/sessions", nil, &resp)
	return resp.Sessions, err
}

func (c *Client) ForkSession(ctx context.Context, sessionID, childSessionID string) (string, error) {
	body := map[string]any{}
	if childSessionID != "" {
		body["childSessionId"] = childSessionID
	}
	var resp struct {
		ChildID string `json:"childId"`
	}
	if err := c.doJSON(ctx, http.MethodPost, "/sessions/"+url.PathEscape(sessionID)+"/fork", body, &resp); err != nil {
		return "", err
	}
	return resp.ChildID, nil
}

func (c *Client) Compact(ctx context.Context, sessionID string) error {
	return c.doJSON(ctx, http.MethodPost, "/sessions/"+url.PathEscape(sessionID)+"/control", map[string]any{
		"control": "compact",
	}, nil)
}

func (c *Client) Interrupt(ctx context.Context, sessionID string) (int, error) {
	var resp struct {
		CancelledInputIDs []string `json:"cancelledInputs"`
	}
	if err := c.doJSON(ctx, http.MethodPost, "/sessions/"+url.PathEscape(sessionID)+"/interrupt", map[string]any{}, &resp); err != nil {
		return 0, err
	}
	return len(resp.CancelledInputIDs), nil
}

func (c *Client) RemoveRule(ctx context.Context, sessionID, ruleID string) error {
	return c.doJSON(ctx, http.MethodPost, "/sessions/"+url.PathEscape(sessionID)+"/rules/"+url.PathEscape(ruleID)+"/remove", map[string]any{}, nil)
}

func (c *Client) GetJobOutput(ctx context.Context, sessionID, jobID string, offset, limit int) (JobOutput, error) {
	var out JobOutput
	path := fmt.Sprintf("/sessions/%s/jobs/%s/output?offset=%d&limit=%d", url.PathEscape(sessionID), url.PathEscape(jobID), offset, limit)
	err := c.doJSON(ctx, http.MethodGet, path, nil, &out)
	return out, err
}

func (c *Client) SendJobInput(ctx context.Context, sessionID, jobID, data string) error {
	return c.doJSON(ctx, http.MethodPost, "/sessions/"+url.PathEscape(sessionID)+"/jobs/"+url.PathEscape(jobID)+"/input", map[string]any{
		"data": data,
	}, nil)
}

func (c *Client) CommitRevert(ctx context.Context, sessionID string, targetSeq int) error {
	return c.doJSON(ctx, http.MethodPost, "/sessions/"+url.PathEscape(sessionID)+"/revert/commit", map[string]any{
		"targetSeq": targetSeq,
	}, nil)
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

func (c *Client) StageRevert(ctx context.Context, sessionID string, targetSeq int, snapshotID ...string) error {
	body := map[string]any{"targetSeq": targetSeq}
	if len(snapshotID) > 0 && snapshotID[0] != "" {
		body["snapshotId"] = snapshotID[0]
	}
	return c.doJSON(ctx, http.MethodPost, "/sessions/"+url.PathEscape(sessionID)+"/revert/stage", body, nil)
}

func (c *Client) CancelRevert(ctx context.Context, sessionID string, targetSeq int) error {
	return c.doJSON(ctx, http.MethodPost, "/sessions/"+url.PathEscape(sessionID)+"/revert/cancel", map[string]any{
		"targetSeq": targetSeq,
	}, nil)
}

// ParseSSEEvent extracts a single SessionEvent from an SSE frame's lines.
// Per the SSE spec, multiple data: lines in one frame are joined with "\n".
func ParseSSEEvent(lines []string) (*SessionEvent, bool, error) {
	var dataLines []string
	for _, line := range lines {
		if strings.HasPrefix(line, "data:") {
			val := strings.TrimPrefix(line, "data:")
			if strings.HasPrefix(val, " ") {
				val = val[1:]
			}
			dataLines = append(dataLines, val)
		}
	}
	if len(dataLines) == 0 {
		return nil, false, nil
	}
	data := strings.Join(dataLines, "\n")
	if strings.TrimSpace(data) == "" {
		return nil, false, nil
	}
	var ev SessionEvent
	if err := json.Unmarshal([]byte(data), &ev); err != nil {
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
	flush := func() {
		if len(frame) == 0 {
			return
		}
		if ev, ok, err := ParseSSEEvent(frame); err == nil && ok && ev != nil {
			onEvent(*ev)
		}
		frame = frame[:0]
	}
	for scanner.Scan() {
		line := strings.TrimRight(scanner.Text(), "\r")
		if line == "" {
			flush()
			continue
		}
		frame = append(frame, line)
	}
	flush()
	return scanner.Err()
}
