package mcpclient

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"os/exec"
	"strings"
	"sync"
	"sync/atomic"
	"syscall"
	"time"

	"ruyi.local/host/executil"
)

const (
	mcpProtocolVersion = "2024-11-05"
	maxFrameBytes      = 16 * 1024 * 1024
)

var errFrameTooLarge = errors.New("MCP frame exceeds 16 MiB limit")

type rpcError struct {
	Code    int             `json:"code"`
	Message string          `json:"message"`
	Data    json.RawMessage `json:"data,omitempty"`
}

type rpcEnvelope struct {
	JSONRPC string          `json:"jsonrpc"`
	ID      json.RawMessage `json:"id,omitempty"`
	Method  string          `json:"method,omitempty"`
	Result  json.RawMessage `json:"result,omitempty"`
	Error   *rpcError       `json:"error,omitempty"`
}

func (e *rpcError) String() string {
	if e == nil {
		return ""
	}
	return fmt.Sprintf("MCP JSON-RPC error %d: %s", e.Code, e.Message)
}

type transport interface {
	request(ctx context.Context, method string, params any, result any) error
	notify(ctx context.Context, method string, params any) error
	close() error
	diagnostics() string
}

type mcpCapabilities struct {
	Resources bool
	Prompts   bool
}

type ringBuffer struct {
	mu  sync.Mutex
	max int
	buf []byte
}

func (r *ringBuffer) Write(p []byte) (int, error) {
	r.mu.Lock()
	defer r.mu.Unlock()
	n := len(p)
	r.buf = append(r.buf, p...)
	if len(r.buf) > r.max {
		r.buf = append([]byte(nil), r.buf[len(r.buf)-r.max:]...)
	}
	return n, nil
}

func (r *ringBuffer) String() string {
	r.mu.Lock()
	defer r.mu.Unlock()
	return strings.TrimSpace(string(r.buf))
}

type stdioTransport struct {
	cmd       *exec.Cmd
	stdin     io.WriteCloser
	nextID    atomic.Int64
	writeMu   sync.Mutex
	mu        sync.Mutex
	pending   map[int64]chan rpcEnvelope
	done      chan struct{}
	closeOnce sync.Once
	stderr    *ringBuffer
}

func newStdioTransport(_ context.Context, entry map[string]any) (*stdioTransport, error) {
	command := stringField(entry, "command")
	if command == "" {
		return nil, errors.New("MCP stdio server requires command")
	}
	args := stringSliceField(entry, "args")
	cmd := exec.Command(command, args...)
	cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
	if cwd := stringField(entry, "cwd"); cwd != "" {
		cmd.Dir = cwd
	}
	cmd.Env = mergeEnv(os.Environ(), stringMapField(entry, "env"))
	stdin, err := cmd.StdinPipe()
	if err != nil {
		return nil, fmt.Errorf("stdin pipe: %w", err)
	}
	stdout, err := cmd.StdoutPipe()
	if err != nil {
		return nil, fmt.Errorf("stdout pipe: %w", err)
	}
	t := &stdioTransport{
		cmd:     cmd,
		stdin:   stdin,
		pending: make(map[int64]chan rpcEnvelope),
		done:    make(chan struct{}),
		stderr:  &ringBuffer{max: 32 * 1024},
	}
	cmd.Stderr = t.stderr
	if err := cmd.Start(); err != nil {
		return nil, fmt.Errorf("start MCP stdio command %q: %w", command, err)
	}
	go t.readLoop(stdout)
	return t, nil
}

func mergeEnv(base []string, overrides map[string]string) []string {
	if len(overrides) == 0 {
		return base
	}
	out := make([]string, 0, len(base)+len(overrides))
	for _, kv := range base {
		key, _, ok := strings.Cut(kv, "=")
		if ok {
			if _, replaced := overrides[key]; replaced {
				continue
			}
		}
		out = append(out, kv)
	}
	for k, v := range overrides {
		out = append(out, k+"="+v)
	}
	return out
}

func readBoundedLine(reader *bufio.Reader, maxBytes int) ([]byte, error) {
	var line []byte
	for {
		frag, err := reader.ReadSlice('\n')
		if len(line)+len(frag) > maxBytes {
			// Discard the remainder of the oversized line if not yet terminated.
			if errors.Is(err, bufio.ErrBufferFull) {
				for errors.Is(err, bufio.ErrBufferFull) {
					_, err = reader.ReadSlice('\n')
				}
			}
			return nil, errFrameTooLarge
		}
		line = append(line, frag...)
		if !errors.Is(err, bufio.ErrBufferFull) {
			return line, err
		}
	}
}

func (t *stdioTransport) failAllPending(err error) {
	t.mu.Lock()
	pending := t.pending
	t.pending = make(map[int64]chan rpcEnvelope)
	t.mu.Unlock()
	if err == nil {
		return
	}
	msg := err.Error()
	for _, ch := range pending {
		ch <- rpcEnvelope{Error: &rpcError{Code: -32603, Message: msg}}
	}
}

func (t *stdioTransport) readLoop(stdout io.Reader) {
	var exitErr error
	defer func() {
		_ = t.stdin.Close()
		_ = t.cmd.Wait()
		t.failAllPending(exitErr)
		close(t.done)
	}()
	reader := bufio.NewReaderSize(stdout, 64*1024)
	for {
		line, err := readBoundedLine(reader, maxFrameBytes)
		if errors.Is(err, errFrameTooLarge) {
			exitErr = err
			return
		}
		trimmed := bytes.TrimSpace(line)
		if len(trimmed) > 0 {
			var env rpcEnvelope
			if json.Unmarshal(trimmed, &env) == nil && len(env.ID) > 0 {
				var id int64
				if json.Unmarshal(env.ID, &id) == nil {
					t.mu.Lock()
					ch, ok := t.pending[id]
					if ok {
						delete(t.pending, id)
					}
					t.mu.Unlock()
					if ok {
						ch <- env
					}
				}
			}
		}
		if err != nil {
			return
		}
	}
}

func (t *stdioTransport) writeFrame(frame any) error {
	b, err := json.Marshal(frame)
	if err != nil {
		return err
	}
	b = append(b, '\n')
	t.writeMu.Lock()
	defer t.writeMu.Unlock()
	_, err = t.stdin.Write(b)
	return err
}

func (t *stdioTransport) notify(ctx context.Context, method string, params any) error {
	if err := ctx.Err(); err != nil {
		return err
	}
	return t.writeFrame(map[string]any{"jsonrpc": "2.0", "method": method, "params": params})
}

func (t *stdioTransport) request(ctx context.Context, method string, params any, result any) error {
	id := t.nextID.Add(1)
	ch := make(chan rpcEnvelope, 1)
	t.mu.Lock()
	select {
	case <-t.done:
		t.mu.Unlock()
		return fmt.Errorf("MCP stdio process exited: %s", t.diagnostics())
	default:
	}
	t.pending[id] = ch
	t.mu.Unlock()

	frame := map[string]any{"jsonrpc": "2.0", "id": id, "method": method}
	if params != nil {
		frame["params"] = params
	}
	if err := t.writeFrame(frame); err != nil {
		t.mu.Lock()
		delete(t.pending, id)
		t.mu.Unlock()
		return fmt.Errorf("write to MCP stdio process: %w (%s)", err, t.diagnostics())
	}
	select {
	case <-ctx.Done():
		t.mu.Lock()
		delete(t.pending, id)
		t.mu.Unlock()
		return ctx.Err()
	case <-t.done:
		return fmt.Errorf("MCP stdio process exited during %s: %s", method, t.diagnostics())
	case env := <-ch:
		if env.Error != nil {
			return errors.New(env.Error.String())
		}
		if result != nil && len(env.Result) > 0 {
			if err := json.Unmarshal(env.Result, result); err != nil {
				return fmt.Errorf("decode MCP %s result: %w", method, err)
			}
		}
		return nil
	}
}

func (t *stdioTransport) close() error {
	t.closeOnce.Do(func() {
		_ = t.stdin.Close()
		if t.cmd.Process != nil {
			pgid := t.cmd.Process.Pid
			executil.KillGroup(pgid, syscall.SIGTERM)
			select {
			case <-t.done:
				return
			case <-time.After(250 * time.Millisecond):
			}
			executil.KillGroup(pgid, syscall.SIGKILL)
		}
	})
	select {
	case <-t.done:
	case <-time.After(2 * time.Second):
	}
	return nil
}

func (t *stdioTransport) diagnostics() string {
	return t.stderr.String()
}

type httpTransport struct {
	url         string
	headers     map[string]string
	client      *http.Client
	nextID      atomic.Int64
	mu          sync.RWMutex
	sessionID   string
	initialized bool
	closed      atomic.Bool
}

var defaultHTTPTransport = &http.Transport{
	MaxIdleConns:          64,
	MaxIdleConnsPerHost:   16,
	IdleConnTimeout:       90 * time.Second,
	ResponseHeaderTimeout: 30 * time.Second,
}

func newHTTPTransport(entry map[string]any) (*httpTransport, error) {
	rawURL := stringField(entry, "url")
	if rawURL == "" {
		return nil, errors.New("MCP http server requires url")
	}
	return &httpTransport{
		url:     rawURL,
		headers: stringMapField(entry, "headers"),
		client: &http.Client{
			Transport: defaultHTTPTransport,
			Timeout:   60 * time.Second,
		},
	}, nil
}

func (t *httpTransport) close() error {
	t.closed.Store(true)
	return nil
}

func (t *httpTransport) diagnostics() string {
	return ""
}

func (t *httpTransport) setSessionID(id string) {
	t.mu.Lock()
	t.sessionID = id
	t.mu.Unlock()
}

func (t *httpTransport) getSessionID() string {
	t.mu.RLock()
	defer t.mu.RUnlock()
	return t.sessionID
}

func (t *httpTransport) notify(ctx context.Context, method string, params any) error {
	body := map[string]any{"jsonrpc": "2.0", "method": method}
	if params != nil {
		body["params"] = params
	}
	_, err := t.post(ctx, body, false, 0)
	return err
}

func (t *httpTransport) request(ctx context.Context, method string, params any, result any) error {
	if t.closed.Load() {
		return errors.New("MCP http client is closed")
	}
	id := t.nextID.Add(1)
	frame := map[string]any{"jsonrpc": "2.0", "id": id, "method": method}
	if params != nil {
		frame["params"] = params
	}
	env, err := t.post(ctx, frame, true, id)
	if err != nil {
		return err
	}
	if env.Error != nil {
		return errors.New(env.Error.String())
	}
	if result != nil && len(env.Result) > 0 {
		if err := json.Unmarshal(env.Result, result); err != nil {
			return fmt.Errorf("decode MCP %s result: %w", method, err)
		}
	}
	return nil
}

func (t *httpTransport) post(ctx context.Context, payload any, wantResponse bool, wantID int64) (*rpcEnvelope, error) {
	b, err := json.Marshal(payload)
	if err != nil {
		return nil, err
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, t.url, bytes.NewReader(b))
	if err != nil {
		return nil, err
	}
	for k, v := range t.headers {
		req.Header.Set(k, v)
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Accept", "application/json, text/event-stream")
	if sid := t.getSessionID(); sid != "" {
		req.Header.Set("Mcp-Session-Id", sid)
		t.mu.RLock()
		inited := t.initialized
		t.mu.RUnlock()
		if inited {
			req.Header.Set("MCP-Protocol-Version", mcpProtocolVersion)
		}
	}
	resp, err := t.client.Do(req)
	if err != nil {
		return nil, fmt.Errorf("MCP HTTP POST %s: %w", t.url, err)
	}
	defer resp.Body.Close()
	if sid := resp.Header.Get("Mcp-Session-Id"); sid != "" {
		t.setSessionID(sid)
	}
	raw, err := io.ReadAll(io.LimitReader(resp.Body, maxFrameBytes+1))
	if err != nil {
		return nil, err
	}
	if len(raw) > maxFrameBytes {
		return nil, errFrameTooLarge
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		msg := strings.TrimSpace(string(raw))
		if len(msg) > 512 {
			msg = msg[:512]
		}
		return nil, fmt.Errorf("MCP HTTP %s returned status %d: %s", t.url, resp.StatusCode, msg)
	}
	if !wantResponse {
		return nil, nil
	}
	trimmed := bytes.TrimSpace(raw)
	if len(trimmed) == 0 {
		return nil, fmt.Errorf("MCP HTTP server returned empty response body (status %d)", resp.StatusCode)
	}
	ctype := strings.ToLower(resp.Header.Get("Content-Type"))
	if strings.Contains(ctype, "text/event-stream") || bytes.HasPrefix(trimmed, []byte("event:")) || bytes.HasPrefix(trimmed, []byte("data:")) {
		for _, frame := range sseDataFrames(raw) {
			var env rpcEnvelope
			if err := json.Unmarshal(frame, &env); err != nil {
				continue
			}
			if envMatchesID(env.ID, wantID) {
				return &env, nil
			}
		}
		return nil, errors.New("MCP SSE response did not include matching JSON-RPC response")
	}
	var env rpcEnvelope
	if err := json.Unmarshal(trimmed, &env); err != nil {
		return nil, fmt.Errorf("decode MCP HTTP JSON response: %w", err)
	}
	return &env, nil
}

func envMatchesID(raw json.RawMessage, want int64) bool {
	var id int64
	if err := json.Unmarshal(raw, &id); err == nil {
		return id == want
	}
	var s string
	if err := json.Unmarshal(raw, &s); err == nil {
		return s == fmt.Sprint(want)
	}
	return false
}

var sseDataPrefix = []byte("data:")

func sseDataFrames(raw []byte) [][]byte {
	var out [][]byte
	var dataLines [][]byte
	flush := func() {
		switch len(dataLines) {
		case 0:
			return
		case 1:
			out = append(out, dataLines[0])
		default:
			out = append(out, bytes.Join(dataLines, []byte("\n")))
		}
		dataLines = dataLines[:0]
	}
	for len(raw) > 0 {
		idx := bytes.IndexByte(raw, '\n')
		var line []byte
		if idx < 0 {
			line = raw
			raw = nil
		} else {
			line = raw[:idx]
			raw = raw[idx+1:]
		}
		if len(line) > 0 && line[len(line)-1] == '\r' {
			line = line[:len(line)-1]
		}
		if len(line) == 0 {
			flush()
			continue
		}
		if line[0] == ':' {
			continue
		}
		if bytes.HasPrefix(line, sseDataPrefix) {
			val := line[len(sseDataPrefix):]
			if len(val) > 0 && val[0] == ' ' {
				val = val[1:]
			}
			dataLines = append(dataLines, val)
		}
	}
	flush()
	return out
}

func stringField(m map[string]any, key string) string {
	v, _ := m[key].(string)
	return strings.TrimSpace(v)
}

func stringSliceField(m map[string]any, key string) []string {
	raw, ok := m[key].([]any)
	if !ok {
		if typed, ok := m[key].([]string); ok {
			return append([]string(nil), typed...)
		}
		return []string{}
	}
	out := make([]string, 0, len(raw))
	for _, item := range raw {
		if s, ok := item.(string); ok {
			out = append(out, s)
		}
	}
	return out
}

func stringMapField(m map[string]any, key string) map[string]string {
	out := map[string]string{}
	switch raw := m[key].(type) {
	case map[string]any:
		for k, v := range raw {
			if s, ok := v.(string); ok {
				out[k] = s
			}
		}
	case map[string]string:
		for k, v := range raw {
			out[k] = v
		}
	}
	return out
}

func normalizeTransport(entry map[string]any) string {
	tr := strings.ToLower(stringField(entry, "transport"))
	if tr == "http" || tr == "streamable-http" || tr == "streamable_http" || tr == "streamablehttp" {
		return "http"
	}
	if tr == "stdio" {
		return "stdio"
	}
	if stringField(entry, "url") != "" && stringField(entry, "command") == "" {
		return "http"
	}
	return "stdio"
}

func isDisabledEntry(entry map[string]any) bool {
	if d, ok := entry["disabled"].(bool); ok && d {
		return true
	}
	if e, ok := entry["enabled"].(bool); ok && !e {
		return true
	}
	return false
}

func connectTransport(ctx context.Context, entry map[string]any) (transport, mcpCapabilities, error) {
	var t transport
	var err error
	if normalizeTransport(entry) == "http" {
		t, err = newHTTPTransport(entry)
	} else {
		t, err = newStdioTransport(ctx, entry)
	}
	if err != nil {
		return nil, mcpCapabilities{}, err
	}
	initParams := map[string]any{
		"protocolVersion": mcpProtocolVersion,
		"capabilities":    map[string]any{},
		"clientInfo":      map[string]any{"name": "ruyi-host", "version": "1.0"},
	}
	var initResult struct {
		Capabilities map[string]json.RawMessage `json:"capabilities"`
	}
	if err := t.request(ctx, "initialize", initParams, &initResult); err != nil {
		diag := t.diagnostics()
		_ = t.close()
		if diag != "" {
			return nil, mcpCapabilities{}, fmt.Errorf("MCP initialize failed: %w (%s)", err, diag)
		}
		return nil, mcpCapabilities{}, fmt.Errorf("MCP initialize failed: %w", err)
	}
	caps := mcpCapabilities{
		Resources: capabilityDeclared(initResult.Capabilities, "resources"),
		Prompts:   capabilityDeclared(initResult.Capabilities, "prompts"),
	}
	if h, ok := t.(*httpTransport); ok {
		h.mu.Lock()
		h.initialized = true
		h.mu.Unlock()
	}
	if err := t.notify(ctx, "notifications/initialized", map[string]any{}); err != nil {
		_ = t.close()
		return nil, mcpCapabilities{}, fmt.Errorf("MCP initialized notification failed: %w", err)
	}
	return t, caps, nil
}

func capabilityDeclared(caps map[string]json.RawMessage, key string) bool {
	raw, ok := caps[key]
	if !ok {
		return false
	}
	trimmed := strings.TrimSpace(string(raw))
	return trimmed != "" && trimmed != "null"
}

type mcpToolDef struct {
	Name        string          `json:"name"`
	Description string          `json:"description"`
	InputSchema json.RawMessage `json:"inputSchema"`
}

func listTools(ctx context.Context, t transport) ([]mcpToolDef, error) {
	var all []mcpToolDef
	cursor := ""
	for page := 0; page < 32; page++ {
		params := map[string]any{}
		if cursor != "" {
			params["cursor"] = cursor
		}
		var res struct {
			Tools      []mcpToolDef `json:"tools"`
			NextCursor string       `json:"nextCursor"`
		}
		if err := t.request(ctx, "tools/list", params, &res); err != nil {
			return nil, fmt.Errorf("tools/list failed: %w", err)
		}
		for _, td := range res.Tools {
			if strings.TrimSpace(td.Name) != "" {
				all = append(all, td)
			}
		}
		if res.NextCursor == "" || res.NextCursor == cursor {
			break
		}
		cursor = res.NextCursor
	}
	return all, nil
}

func callRemoteTool(ctx context.Context, t transport, rawName string, arguments json.RawMessage) (string, bool, error) {
	var args any = map[string]any{}
	if len(bytes.TrimSpace(arguments)) > 0 {
		if err := json.Unmarshal(arguments, &args); err != nil {
			return "", false, fmt.Errorf("invalid tool arguments JSON: %w", err)
		}
	}
	var res struct {
		Content []struct {
			Type string `json:"type"`
			Text string `json:"text"`
		} `json:"content"`
		IsError           bool `json:"isError"`
		StructuredContent any  `json:"structuredContent"`
	}
	err := t.request(ctx, "tools/call", map[string]any{"name": rawName, "arguments": args}, &res)
	if err != nil {
		return "", false, err
	}
	var texts []string
	for _, part := range res.Content {
		if part.Type == "text" || part.Text != "" {
			if part.Text != "" {
				texts = append(texts, part.Text)
			}
		}
	}
	text := strings.Join(texts, "\n")
	if text == "" && res.StructuredContent != nil {
		if b, err := json.Marshal(res.StructuredContent); err == nil {
			text = string(b)
		}
	}
	return text, res.IsError, nil
}
