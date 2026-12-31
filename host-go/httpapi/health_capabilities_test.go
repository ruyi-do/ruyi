package httpapi

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"runtime"
	"strings"
	"testing"

	"ruyi.local/host/browser"
)

func TestDetectSandboxCapabilityIsPlatformHonest(t *testing.T) {
	always := func(string) bool { return true }
	never := func(string) bool { return false }

	got := detectSandboxCapability("darwin", always)
	if !got.Available || got.Backend != "seatbelt" {
		t.Fatalf("darwin with sandbox-exec = %+v", got)
	}
	got = detectSandboxCapability("darwin", never)
	if got.Available || !strings.Contains(got.Reason, "sandbox-exec") {
		t.Fatalf("darwin without sandbox-exec = %+v", got)
	}
	got = detectSandboxCapability("linux", always)
	if !got.Available || got.Backend != "bwrap" {
		t.Fatalf("linux with bwrap = %+v", got)
	}
	got = detectSandboxCapability("linux", never)
	if got.Available || !strings.Contains(got.Reason, "bwrap") {
		t.Fatalf("linux without bwrap = %+v", got)
	}
	got = detectSandboxCapability("windows", always)
	if got.Available || !strings.Contains(got.Reason, "windows") {
		t.Fatalf("windows must stay unavailable = %+v", got)
	}
}

func TestDetectPTYCapabilityMatchesPlatformBuild(t *testing.T) {
	exists := func(string) bool { return true }
	got := detectPTYCapability("darwin", exists)
	if !got.Available || got.Backend != "posix-pty" {
		t.Fatalf("darwin pty = %+v", got)
	}
	got = detectPTYCapability("darwin", func(string) bool { return false })
	if got.Available || !strings.Contains(got.Reason, "/dev/ptmx") {
		t.Fatalf("darwin without /dev/ptmx = %+v", got)
	}
	for _, goos := range []string{"linux", "windows"} {
		got = detectPTYCapability(goos, exists)
		if got.Available {
			t.Fatalf("%s pty must stay unavailable until implemented: %+v", goos, got)
		}
	}
}

func TestDetectPlatformCapabilities(t *testing.T) {
	if got := detectCredentialsCapability(); !got.Available {
		t.Fatalf("auth.json credentials should be available: %+v", got)
	}
	if got := detectComputerUseCapability(); got.Available {
		t.Fatalf("computer use is not implemented yet: %+v", got)
	}
	if got := detectUpdaterCapability("darwin"); !got.Available {
		t.Fatalf("macOS desktop updater should be reported available: %+v", got)
	}
	for _, goos := range []string{"linux", "windows"} {
		if got := detectUpdaterCapability(goos); got.Available {
			t.Fatalf("%s updater must stay unavailable: %+v", goos, got)
		}
	}
}

type fakeBrowserBackend struct {
	name string
}

func (f fakeBrowserBackend) Execute(context.Context, browser.Action) (browser.ActionResult, error) {
	return browser.ActionResult{OK: true}, nil
}

func (f fakeBrowserBackend) CurrentURL() string { return "https://example.com" }
func (f fakeBrowserBackend) Close() error       { return nil }
func (f fakeBrowserBackend) Name() string       { return f.name }

func TestHealthExposesCapabilityMatrix(t *testing.T) {
	srv := New(Options{DefaultRoots: []string{"/tmp"}})
	w := httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/health", nil))
	if w.Code != http.StatusOK {
		t.Fatalf("health status = %d body=%s", w.Code, w.Body.String())
	}
	var body struct {
		Capabilities healthCapabilities `json:"capabilities"`
	}
	if err := json.Unmarshal(w.Body.Bytes(), &body); err != nil {
		t.Fatalf("decode health: %v", err)
	}
	caps := body.Capabilities
	if caps.Platform != runtime.GOOS {
		t.Fatalf("platform = %q, want %q", caps.Platform, runtime.GOOS)
	}
	if caps.Sandbox.Backend == "" && caps.Sandbox.Available {
		t.Fatalf("available sandbox must name a backend: %+v", caps.Sandbox)
	}
	if caps.Browser.Available {
		t.Fatalf("no browser backend is attached, browser must report unavailable: %+v", caps.Browser)
	}
	if !strings.Contains(caps.Browser.Reason, "backend") {
		t.Fatalf("browser unavailable reason = %q", caps.Browser.Reason)
	}
	if caps.ComputerUse.Available {
		t.Fatalf("computer use must be reported unavailable: %+v", caps.ComputerUse)
	}
	if !caps.Credentials.Available || caps.Credentials.Backend != "auth.json" {
		t.Fatalf("credentials = %+v", caps.Credentials)
	}
	if caps.Updater.Available != (runtime.GOOS == "darwin") {
		t.Fatalf("updater availability on %s = %+v", runtime.GOOS, caps.Updater)
	}
}

func TestHealthReportsBrowserOnlyWithAttachedBackend(t *testing.T) {
	ctrl := browser.NewController(fakeBrowserBackend{name: "cdp-test"}, false)
	srv := New(Options{DefaultRoots: []string{"/tmp"}, Browser: ctrl})
	w := httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/health", nil))
	var body struct {
		Capabilities healthCapabilities `json:"capabilities"`
	}
	if err := json.Unmarshal(w.Body.Bytes(), &body); err != nil {
		t.Fatalf("decode health: %v", err)
	}
	if !body.Capabilities.Browser.Available || body.Capabilities.Browser.Backend != "cdp-test" {
		t.Fatalf("expected attached browser backend to be reported: %+v", body.Capabilities.Browser)
	}
}
