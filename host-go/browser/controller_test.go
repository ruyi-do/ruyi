package browser

import (
	"context"
	"errors"
	"strings"
	"testing"
)

type fakeBackend struct {
	url  string
	last Action
}

func (f *fakeBackend) Execute(_ context.Context, a Action) (ActionResult, error) {
	f.last = a
	switch a.Op {
	case "navigate":
		f.url = a.URL
		return ActionResult{OK: true, URL: f.url, Title: "Example"}, nil
	case "snapshot":
		return ActionResult{OK: true, URL: f.url, Content: strings.Repeat("a", MaxOutputBytes+100)}, nil
	case "click":
		return ActionResult{OK: true, URL: f.url, Content: "clicked " + a.Selector}, nil
	case "type":
		return ActionResult{OK: true, URL: f.url, Content: "typed"}, nil
	case "screenshot":
		return ActionResult{OK: true, URL: f.url, ImageBase64: "iVBORw0KGgo="}, nil
	default:
		return ActionResult{OK: true, URL: f.url, Content: "eval ok"}, nil
	}
}

func (f *fakeBackend) CurrentURL() string { return f.url }
func (f *fakeBackend) Close() error       { return nil }

func TestBrowserValidateURLSecurityBoundaries(t *testing.T) {
	blocked := []string{
		"file:///etc/passwd",
		"javascript:alert(1)",
		"data:text/html,<h1>hi</h1>",
		"http://127.0.0.1:8080/",
		"http://localhost:3000/",
		"http://169.254.169.254/latest/meta-data/",
		"http://10.0.0.1/",
		"http://metadata.google.internal/",
		"http://metadata.google.internal./",
		"http://localhost./",
		"http://[::ffff:127.0.0.1]/",
		"http://[::ffff:169.254.169.254]/latest/meta-data/",
		"http://[::ffff:10.0.0.1]/",
		"http://[::ffff:0.0.0.0]/",
	}
	for _, raw := range blocked {
		if _, err := ValidateURL(raw, false); !errors.Is(err, ErrURLBlocked) {
			t.Errorf("ValidateURL(%q, false) = %v, want ErrURLBlocked", raw, err)
		}
	}
	// Mapped metadata remains blocked even when allowLoopback=true.
	if _, err := ValidateURL("http://[::ffff:169.254.169.254]/", true); !errors.Is(err, ErrURLBlocked) {
		t.Fatalf("expected mapped link-local metadata blocked even with allowLoopback=true, got %v", err)
	}
	if _, err := ValidateURL("https://example.com/docs", false); err != nil {
		t.Fatalf("expected public https URL allowed, got %v", err)
	}
	if _, err := ValidateURL("http://127.0.0.1:3000", true); err != nil {
		t.Fatalf("expected loopback allowed when allowLoopback=true, got %v", err)
	}
	// Cloud metadata remains blocked even when allowLoopback=true.
	if _, err := ValidateURL("http://169.254.169.254/", true); !errors.Is(err, ErrURLBlocked) {
		t.Fatalf("expected link-local metadata blocked even with allowLoopback=true, got %v", err)
	}
}

func TestBrowserControllerExecuteAndTruncation(t *testing.T) {
	fb := &fakeBackend{}
	ctrl := NewController(fb, false)

	res, err := ctrl.Execute(context.Background(), Action{Op: "navigate", URL: "https://example.com"})
	if err != nil || !res.OK || res.Title != "Example" {
		t.Fatalf("navigate = (%+v, %v)", res, err)
	}
	snap, err := ctrl.Execute(context.Background(), Action{Op: "snapshot"})
	if err != nil || !snap.Truncated || len(snap.Content) != MaxOutputBytes {
		t.Fatalf("expected truncated snapshot (%d bytes), got truncated=%v len=%d err=%v", MaxOutputBytes, snap.Truncated, len(snap.Content), err)
	}
	if _, err := ctrl.Execute(context.Background(), Action{Op: "click"}); !errors.Is(err, ErrInvalidAction) {
		t.Fatalf("expected ErrInvalidAction for click without selector, got %v", err)
	}
	if !IsMutatingAction("click") || !IsMutatingAction("type") || !IsMutatingAction("eval") || IsMutatingAction("snapshot") {
		t.Fatal("IsMutatingAction classification mismatch")
	}
	// Nil backend returns ErrBrowserUnavailable.
	nilCtrl := NewController(nil, false)
	if _, err := nilCtrl.Execute(context.Background(), Action{Op: "snapshot"}); !errors.Is(err, ErrBrowserUnavailable) {
		t.Fatalf("expected ErrBrowserUnavailable, got %v", err)
	}
}
