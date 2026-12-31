package browser

import (
	"context"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func TestCDPBackendDrivesLocalPage(t *testing.T) {
	if testing.Short() {
		t.Skip("skipping real Chromium CDP test in short mode")
	}
	binary := FindBrowserBinary()
	if binary == "" {
		t.Skip("no Chromium-compatible browser installed")
	}
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		fmt.Fprint(w, `<!doctype html><html><head><title>Ruyi CDP</title></head><body>
<h1 id="heading">Hello CDP</h1>
<input id="name" />
<button id="go" onclick="document.getElementById('heading').textContent = 'Clicked ' + document.getElementById('name').value">Go</button>
</body></html>`)
	}))
	defer server.Close()

	backend, err := NewCDPBackend(binary)
	if err != nil {
		t.Fatalf("NewCDPBackend: %v", err)
	}
	defer backend.Close()
	ctrl := NewController(backend, true)
	ctx, cancel := context.WithTimeout(context.Background(), 45*time.Second)
	defer cancel()

	nav, err := ctrl.Execute(ctx, Action{Op: "navigate", URL: server.URL})
	if err != nil || !nav.OK {
		t.Fatalf("navigate = (%+v, %v)", nav, err)
	}
	if nav.Title != "Ruyi CDP" || nav.URL != server.URL+"/" {
		t.Fatalf("navigate result = %+v, want title Ruyi CDP at %s", nav, server.URL+"/")
	}

	snap, err := ctrl.Execute(ctx, Action{Op: "snapshot"})
	if err != nil || !snap.OK || !strings.Contains(snap.Content, "Hello CDP") {
		t.Fatalf("snapshot = (%+v, %v)", snap, err)
	}
	if _, err := ctrl.Execute(ctx, Action{Op: "type", Selector: "#name", Text: "Alice"}); err != nil {
		t.Fatalf("type: %v", err)
	}
	if _, err := ctrl.Execute(ctx, Action{Op: "click", Selector: "#go"}); err != nil {
		t.Fatalf("click: %v", err)
	}
	eval, err := ctrl.Execute(ctx, Action{Op: "eval", Script: "document.getElementById('heading').textContent"})
	if err != nil || !strings.Contains(eval.Content, "Clicked Alice") {
		t.Fatalf("eval after click = (%+v, %v)", eval, err)
	}
	shot, err := ctrl.Execute(ctx, Action{Op: "screenshot"})
	if err != nil || !shot.OK || len(shot.ImageBase64) < 100 {
		t.Fatalf("screenshot = (%d bytes, %v)", len(shot.ImageBase64), err)
	}
	if backend.CurrentURL() != server.URL+"/" {
		t.Fatalf("CurrentURL = %q, want %q", backend.CurrentURL(), server.URL+"/")
	}
}
