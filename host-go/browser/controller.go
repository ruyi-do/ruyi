package browser

import (
	"context"
	"errors"
	"fmt"
	"net"
	"net/url"
	"os/exec"
	"strings"
	"sync"
	"time"
)

const (
	MaxOutputBytes = 64 * 1024
	DefaultTimeout = 20 * time.Second
)

var (
	ErrBrowserUnavailable = errors.New("BROWSER_UNAVAILABLE")
	ErrURLBlocked         = errors.New("URL_BLOCKED")
	ErrInvalidAction      = errors.New("INVALID_BROWSER_ACTION")
)

// Action represents one controlled headless browser operation.
type Action struct {
	Op       string `json:"op"`                 // navigate | snapshot | click | type | screenshot | eval
	URL      string `json:"url,omitempty"`      // required for navigate
	Selector string `json:"selector,omitempty"` // required for click, type
	Text     string `json:"text,omitempty"`     // required for type
	Script   string `json:"script,omitempty"`   // required for eval
}

// ActionResult is the normalized, bounded result of a browser action.
type ActionResult struct {
	OK          bool   `json:"ok"`
	Op          string `json:"op"`
	URL         string `json:"url,omitempty"`
	Title       string `json:"title,omitempty"`
	Content     string `json:"content,omitempty"`
	ImageBase64 string `json:"imageBase64,omitempty"`
	Truncated   bool   `json:"truncated,omitempty"`
	DurationMs  int64  `json:"durationMs"`
}

// Status reports whether a local Chromium-compatible binary is available.
type Status struct {
	Available  bool   `json:"available"`
	BinaryPath string `json:"binaryPath,omitempty"`
	CurrentURL string `json:"currentUrl,omitempty"`
}

// Backend executes browser actions against a headless browser engine (e.g. CDP)
// or a deterministic test double.
type Backend interface {
	Execute(ctx context.Context, action Action) (ActionResult, error)
	CurrentURL() string
	Close() error
}

// Controller enforces URL boundaries, action validation, timeouts, and output
// truncation in front of a Backend.
type Controller struct {
	mu            sync.Mutex
	backend       Backend
	allowLoopback bool
	binaryPath    string
}

func NewController(backend Backend, allowLoopback bool) *Controller {
	return &Controller{
		backend:       backend,
		allowLoopback: allowLoopback,
		binaryPath:    FindBrowserBinary(),
	}
}

func (c *Controller) Status() Status {
	c.mu.Lock()
	defer c.mu.Unlock()
	st := Status{
		Available:  c.backend != nil || c.binaryPath != "",
		BinaryPath: c.binaryPath,
	}
	if c.backend != nil {
		st.CurrentURL = c.backend.CurrentURL()
	}
	return st
}

// HasBackend reports whether a real execution backend is attached. A
// discovered browser binary alone cannot execute actions until a backend
// (for example CDP) is wired in.
func (c *Controller) HasBackend() bool {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.backend != nil
}

// BackendName identifies the attached backend when it reports a name.
func (c *Controller) BackendName() string {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.backend == nil {
		return ""
	}
	if named, ok := c.backend.(interface{ Name() string }); ok {
		if name := strings.TrimSpace(named.Name()); name != "" {
			return name
		}
	}
	return "attached"
}

// IsMutatingAction reports whether an action can modify page state or execute JS.
func IsMutatingAction(op string) bool {
	switch strings.ToLower(strings.TrimSpace(op)) {
	case "click", "type", "eval":
		return true
	default:
		return false
	}
}

// ValidateURL restricts navigation strictly to http/https and blocks local,
// private, link-local, and metadata addresses unless allowLoopback is set.
func ValidateURL(raw string, allowLoopback bool) (*url.URL, error) {
	u, err := url.Parse(strings.TrimSpace(raw))
	if err != nil || u.Host == "" {
		return nil, fmt.Errorf("%w: invalid URL", ErrURLBlocked)
	}
	scheme := strings.ToLower(u.Scheme)
	if scheme != "http" && scheme != "https" {
		return nil, fmt.Errorf("%w: scheme %q is not allowed", ErrURLBlocked, scheme)
	}
	host := strings.TrimSuffix(strings.ToLower(u.Hostname()), ".")
	if host == "" {
		return nil, fmt.Errorf("%w: missing host", ErrURLBlocked)
	}
	if host == "metadata.google.internal" {
		return nil, fmt.Errorf("%w: cloud metadata host blocked", ErrURLBlocked)
	}
	if ip := net.ParseIP(host); ip != nil {
		if v4 := ip.To4(); v4 != nil {
			ip = v4
		}
		if ip.IsLinkLocalUnicast() || ip.IsLinkLocalMulticast() || ip.IsUnspecified() {
			return nil, fmt.Errorf("%w: link-local or unspecified IP blocked", ErrURLBlocked)
		}
		if ip.IsLoopback() && !allowLoopback {
			return nil, fmt.Errorf("%w: loopback IP blocked", ErrURLBlocked)
		}
		if ip.IsPrivate() && !allowLoopback {
			return nil, fmt.Errorf("%w: private IP blocked", ErrURLBlocked)
		}
	} else if (host == "localhost" || strings.HasSuffix(host, ".localhost")) && !allowLoopback {
		return nil, fmt.Errorf("%w: localhost blocked", ErrURLBlocked)
	}
	return u, nil
}

func ValidateAction(action Action, allowLoopback bool) (Action, error) {
	action.Op = strings.ToLower(strings.TrimSpace(action.Op))
	switch action.Op {
	case "navigate":
		u, err := ValidateURL(action.URL, allowLoopback)
		if err != nil {
			return action, err
		}
		action.URL = u.String()
	case "snapshot", "screenshot":
	case "click":
		if strings.TrimSpace(action.Selector) == "" {
			return action, fmt.Errorf("%w: click requires selector", ErrInvalidAction)
		}
	case "type":
		if strings.TrimSpace(action.Selector) == "" {
			return action, fmt.Errorf("%w: type requires selector", ErrInvalidAction)
		}
	case "eval":
		if strings.TrimSpace(action.Script) == "" {
			return action, fmt.Errorf("%w: eval requires script", ErrInvalidAction)
		}
	default:
		return action, fmt.Errorf("%w: unknown op %q", ErrInvalidAction, action.Op)
	}
	return action, nil
}

func (c *Controller) Execute(ctx context.Context, action Action) (ActionResult, error) {
	validated, err := ValidateAction(action, c.allowLoopback)
	if err != nil {
		return ActionResult{OK: false, Op: validated.Op}, err
	}
	c.mu.Lock()
	backend := c.backend
	c.mu.Unlock()
	if backend == nil {
		return ActionResult{OK: false, Op: validated.Op}, fmt.Errorf("%w: no active headless browser backend", ErrBrowserUnavailable)
	}
	execCtx, cancel := context.WithTimeout(ctx, DefaultTimeout)
	defer cancel()
	start := time.Now()
	res, err := backend.Execute(execCtx, validated)
	res.Op = validated.Op
	res.DurationMs = time.Since(start).Milliseconds()
	if len(res.Content) > MaxOutputBytes {
		res.Content = res.Content[:MaxOutputBytes]
		res.Truncated = true
	}
	return res, err
}

// FindBrowserBinary locates an installed Chromium-compatible browser binary.
func FindBrowserBinary() string {
	candidates := []string{
		"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
		"/Applications/Chromium.app/Contents/MacOS/Chromium",
		"/Applications/Brave Browser.app/Contents/MacOS/Brave Browser",
		"/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge",
		"chromium",
		"chromium-browser",
		"google-chrome",
	}
	for _, c := range candidates {
		if path, err := exec.LookPath(c); err == nil {
			return path
		}
	}
	return ""
}
