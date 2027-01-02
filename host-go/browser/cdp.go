package browser

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"time"
)

const cdpStartupTimeout = 20 * time.Second

// CDPBackend drives a lazily-launched headless Chromium-compatible browser
// over the Chrome DevTools Protocol using a minimal stdlib WebSocket client.
type CDPBackend struct {
	binaryPath string

	mu          sync.Mutex
	cmd         *exec.Cmd
	conn        *wsConn
	userDataDir string
	nextID      int64
	closed      bool

	urlMu      sync.RWMutex
	currentURL string
}

// NewCDPBackend constructs a backend for an installed Chromium-compatible
// browser. The browser process starts on first Execute so an idle host pays
// no startup cost.
func NewCDPBackend(binaryPath string) (*CDPBackend, error) {
	if strings.TrimSpace(binaryPath) == "" {
		binaryPath = FindBrowserBinary()
	}
	if binaryPath == "" {
		return nil, fmt.Errorf("%w: no Chromium-compatible browser binary found", ErrBrowserUnavailable)
	}
	return &CDPBackend{binaryPath: binaryPath}, nil
}

func (b *CDPBackend) Name() string { return "cdp" }

func (b *CDPBackend) CurrentURL() string {
	b.urlMu.RLock()
	defer b.urlMu.RUnlock()
	return b.currentURL
}

func (b *CDPBackend) setCurrentURL(u string) {
	b.urlMu.Lock()
	b.currentURL = u
	b.urlMu.Unlock()
}

func (b *CDPBackend) ensureStarted(ctx context.Context) error {
	if b.conn != nil {
		return nil
	}
	if b.closed {
		return ErrBrowserUnavailable
	}
	dir, err := os.MkdirTemp("", "ruyi-cdp-*")
	if err != nil {
		return err
	}
	args := []string{
		"--headless=new",
		"--disable-gpu",
		"--no-first-run",
		"--no-default-browser-check",
		"--disable-background-networking",
		"--disable-extensions",
		"--disable-sync",
		"--metrics-recording-only",
		"--mute-audio",
		"--hide-scrollbars",
		"--remote-debugging-port=0",
		"--user-data-dir=" + dir,
	}
	if runtime.GOOS == "linux" {
		args = append(args, "--disable-dev-shm-usage")
		if os.Getenv("CI") != "" || os.Getenv("RUYI_BROWSER_NO_SANDBOX") == "1" || os.Geteuid() == 0 {
			args = append(args, "--no-sandbox")
		}
	}
	args = append(args, "about:blank")
	var stderr bytes.Buffer
	cmd := exec.Command(b.binaryPath, args...)
	cmd.Stdout = io.Discard
	cmd.Stderr = &stderr
	if err := cmd.Start(); err != nil {
		_ = os.RemoveAll(dir)
		return err
	}
	cleanup := func() {
		_ = cmd.Process.Kill()
		_ = cmd.Wait()
		_ = os.RemoveAll(dir)
	}
	port, err := waitDevToolsPort(ctx, filepath.Join(dir, "DevToolsActivePort"))
	if err != nil {
		cleanup()
		if detail := strings.TrimSpace(stderr.String()); detail != "" {
			if len(detail) > 512 {
				detail = detail[len(detail)-512:]
			}
			return fmt.Errorf("%w: %s", err, detail)
		}
		return err
	}
	wsURL, err := waitPageTarget(ctx, port)
	if err != nil {
		cleanup()
		return err
	}
	conn, err := dialWS(ctx, wsURL)
	if err != nil {
		cleanup()
		return err
	}
	b.cmd = cmd
	b.conn = conn
	b.userDataDir = dir
	return nil
}

func waitDevToolsPort(ctx context.Context, portFile string) (string, error) {
	deadline := time.Now().Add(cdpStartupTimeout)
	if ctxDeadline, ok := ctx.Deadline(); ok && ctxDeadline.Before(deadline) {
		deadline = ctxDeadline
	}
	for {
		if raw, err := os.ReadFile(portFile); err == nil {
			lines := strings.Split(strings.TrimSpace(string(raw)), "\n")
			if len(lines) > 0 && strings.TrimSpace(lines[0]) != "" {
				return strings.TrimSpace(lines[0]), nil
			}
		}
		if time.Now().After(deadline) {
			return "", errors.New("browser DevTools port did not become ready")
		}
		select {
		case <-ctx.Done():
			return "", ctx.Err()
		case <-time.After(50 * time.Millisecond):
		}
	}
}

func waitPageTarget(ctx context.Context, port string) (string, error) {
	client := &http.Client{Timeout: 2 * time.Second}
	listURL := "http://127.0.0.1:" + port + "/json/list"
	deadline := time.Now().Add(cdpStartupTimeout)
	if ctxDeadline, ok := ctx.Deadline(); ok && ctxDeadline.Before(deadline) {
		deadline = ctxDeadline
	}
	var lastErr error
	for {
		req, err := http.NewRequestWithContext(ctx, http.MethodGet, listURL, nil)
		if err != nil {
			return "", err
		}
		resp, err := client.Do(req)
		if err == nil {
			var targets []struct {
				Type                 string `json:"type"`
				URL                  string `json:"url"`
				WebSocketDebuggerURL string `json:"webSocketDebuggerUrl"`
			}
			decErr := json.NewDecoder(resp.Body).Decode(&targets)
			_ = resp.Body.Close()
			if resp.StatusCode == http.StatusOK && decErr == nil {
				for _, target := range targets {
					if wsURL := wsURLFromTarget(target.WebSocketDebuggerURL); wsURL != "" && target.Type == "page" {
						return wsURL, nil
					}
				}
				lastErr = errors.New("no page target available")
			} else {
				lastErr = fmt.Errorf("target list HTTP %d: %v", resp.StatusCode, decErr)
			}
		} else {
			lastErr = err
		}
		if time.Now().After(deadline) {
			if lastErr != nil {
				return "", fmt.Errorf("browser page target did not become ready: %w", lastErr)
			}
			return "", errors.New("browser page target did not become ready")
		}
		select {
		case <-ctx.Done():
			return "", ctx.Err()
		case <-time.After(50 * time.Millisecond):
		}
	}
}

func (b *CDPBackend) call(ctx context.Context, method string, params any, result any) error {
	if b.conn == nil {
		return ErrBrowserUnavailable
	}
	b.nextID++
	id := b.nextID
	req := map[string]any{"id": id, "method": method}
	if params != nil {
		req["params"] = params
	}
	payload, err := json.Marshal(req)
	if err != nil {
		return err
	}
	if deadline, ok := ctx.Deadline(); ok {
		_ = b.conn.setDeadline(deadline)
		defer func() { _ = b.conn.setDeadline(time.Time{}) }()
	}
	if err := b.conn.writeText(payload); err != nil {
		return err
	}
	for {
		if err := ctx.Err(); err != nil {
			return err
		}
		raw, err := b.conn.readMessage()
		if err != nil {
			return err
		}
		var resp struct {
			ID     *int64          `json:"id"`
			Result json.RawMessage `json:"result"`
			Error  *struct {
				Code    int    `json:"code"`
				Message string `json:"message"`
			} `json:"error"`
		}
		if json.Unmarshal(raw, &resp) != nil {
			continue
		}
		if resp.ID == nil || *resp.ID != id {
			continue
		}
		if resp.Error != nil {
			return fmt.Errorf("cdp %s: %s (%d)", method, resp.Error.Message, resp.Error.Code)
		}
		if result != nil && len(resp.Result) > 0 {
			return json.Unmarshal(resp.Result, result)
		}
		return nil
	}
}

func (b *CDPBackend) evaluate(ctx context.Context, expression string, awaitPromise bool) (string, error) {
	var res struct {
		Result struct {
			Type  string          `json:"type"`
			Value json.RawMessage `json:"value"`
		} `json:"result"`
		ExceptionDetails *struct {
			Text      string `json:"text"`
			Exception *struct {
				Description string `json:"description"`
			} `json:"exception"`
		} `json:"exceptionDetails"`
	}
	params := map[string]any{
		"expression":    expression,
		"returnByValue": true,
		"awaitPromise":  awaitPromise,
	}
	if err := b.call(ctx, "Runtime.evaluate", params, &res); err != nil {
		return "", err
	}
	if res.ExceptionDetails != nil {
		msg := res.ExceptionDetails.Text
		if res.ExceptionDetails.Exception != nil && res.ExceptionDetails.Exception.Description != "" {
			msg = res.ExceptionDetails.Exception.Description
		}
		return "", fmt.Errorf("%w: %s", ErrInvalidAction, msg)
	}
	if len(res.Result.Value) == 0 {
		return "", nil
	}
	var text string
	if json.Unmarshal(res.Result.Value, &text) == nil {
		return text, nil
	}
	return string(res.Result.Value), nil
}

func jsStringLiteral(s string) string {
	encoded, _ := json.Marshal(s)
	return string(encoded)
}

func (b *CDPBackend) waitReady(ctx context.Context) {
	waitCtx, cancel := context.WithTimeout(ctx, 8*time.Second)
	defer cancel()
	for {
		state, err := b.evaluate(waitCtx, "document.readyState", false)
		if err == nil && state == "complete" {
			return
		}
		select {
		case <-waitCtx.Done():
			return
		case <-time.After(100 * time.Millisecond):
		}
	}
}

func (b *CDPBackend) pageInfo(ctx context.Context) (pageURL, title, text string, err error) {
	const expr = `JSON.stringify({url: location.href, title: document.title, text: (document.body && document.body.innerText) || (document.documentElement && document.documentElement.innerText) || ''})`
	raw, err := b.evaluate(ctx, expr, false)
	if err != nil {
		return "", "", "", err
	}
	var info struct {
		URL   string `json:"url"`
		Title string `json:"title"`
		Text  string `json:"text"`
	}
	if err := json.Unmarshal([]byte(raw), &info); err != nil {
		return "", "", "", fmt.Errorf("decode page info: %w", err)
	}
	if info.URL != "" {
		b.setCurrentURL(info.URL)
	}
	return info.URL, info.Title, info.Text, nil
}

func (b *CDPBackend) Execute(ctx context.Context, action Action) (res ActionResult, err error) {
	b.mu.Lock()
	defer b.mu.Unlock()
	defer func() {
		if err != nil && (errors.Is(err, context.DeadlineExceeded) || errors.Is(err, context.Canceled)) {
			b.cleanupLocked()
		}
	}()
	if err := b.ensureStarted(ctx); err != nil {
		return ActionResult{OK: false, Op: action.Op}, err
	}
	switch action.Op {
	case "navigate":
		var nav struct {
			ErrorText string `json:"errorText"`
		}
		if err := b.call(ctx, "Page.navigate", map[string]any{"url": action.URL}, &nav); err != nil {
			return ActionResult{OK: false, Op: action.Op}, err
		}
		if nav.ErrorText != "" {
			return ActionResult{OK: false, Op: action.Op}, fmt.Errorf("navigate failed: %s", nav.ErrorText)
		}
		b.waitReady(ctx)
		pageURL, title, _, err := b.pageInfo(ctx)
		if err != nil {
			return ActionResult{OK: false, Op: action.Op}, err
		}
		return ActionResult{OK: true, Op: action.Op, URL: pageURL, Title: title}, nil

	case "snapshot":
		pageURL, title, text, err := b.pageInfo(ctx)
		if err != nil {
			return ActionResult{OK: false, Op: action.Op}, err
		}
		return ActionResult{OK: true, Op: action.Op, URL: pageURL, Title: title, Content: text}, nil

	case "click":
		sel := jsStringLiteral(action.Selector)
		expr := "(() => { const el = document.querySelector(" + sel + "); if (!el) throw new Error('selector not found: ' + " + sel + "); el.click(); return 'clicked ' + " + sel + "; })()"
		content, err := b.evaluate(ctx, expr, false)
		if err != nil {
			return ActionResult{OK: false, Op: action.Op}, err
		}
		pageURL, _, _, _ := b.pageInfo(ctx)
		return ActionResult{OK: true, Op: action.Op, URL: pageURL, Content: content}, nil

	case "type":
		sel := jsStringLiteral(action.Selector)
		text := jsStringLiteral(action.Text)
		expr := "(() => { const el = document.querySelector(" + sel + "); if (!el) throw new Error('selector not found: ' + " + sel + "); el.focus(); if ('value' in el) { el.value = " + text + "; el.dispatchEvent(new Event('input', {bubbles: true})); el.dispatchEvent(new Event('change', {bubbles: true})); } else { el.textContent = " + text + "; el.dispatchEvent(new Event('input', {bubbles: true})); } return 'typed ' + " + sel + "; })()"
		content, err := b.evaluate(ctx, expr, false)
		if err != nil {
			return ActionResult{OK: false, Op: action.Op}, err
		}
		pageURL, _, _, _ := b.pageInfo(ctx)
		return ActionResult{OK: true, Op: action.Op, URL: pageURL, Content: content}, nil

	case "screenshot":
		var shot struct {
			Data string `json:"data"`
		}
		if err := b.call(ctx, "Page.captureScreenshot", map[string]any{"format": "png"}, &shot); err != nil {
			return ActionResult{OK: false, Op: action.Op}, err
		}
		pageURL, title, _, _ := b.pageInfo(ctx)
		return ActionResult{OK: true, Op: action.Op, URL: pageURL, Title: title, ImageBase64: shot.Data}, nil

	case "eval":
		content, err := b.evaluate(ctx, action.Script, true)
		if err != nil {
			return ActionResult{OK: false, Op: action.Op}, err
		}
		pageURL, _, _, _ := b.pageInfo(ctx)
		return ActionResult{OK: true, Op: action.Op, URL: pageURL, Content: content}, nil

	default:
		return ActionResult{OK: false, Op: action.Op}, fmt.Errorf("%w: unknown op %q", ErrInvalidAction, action.Op)
	}
}

func (b *CDPBackend) cleanupLocked() {
	if b.conn != nil {
		_ = b.conn.close()
		b.conn = nil
	}
	if b.cmd != nil {
		_ = b.cmd.Process.Kill()
		done := make(chan struct{})
		go func(cmd *exec.Cmd) {
			_ = cmd.Wait()
			close(done)
		}(b.cmd)
		select {
		case <-done:
		case <-time.After(2 * time.Second):
		}
		b.cmd = nil
	}
	if b.userDataDir != "" {
		_ = os.RemoveAll(b.userDataDir)
		b.userDataDir = ""
	}
}

// Close terminates the headless browser process and removes its temp profile.
func (b *CDPBackend) Close() error {
	b.mu.Lock()
	defer b.mu.Unlock()
	b.closed = true
	b.cleanupLocked()
	return nil
}
