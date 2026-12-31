package mcpclient

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
)

func TestConcurrentUpsertServerAtNoLostUpdates(t *testing.T) {
	cfgPath := filepath.Join(t.TempDir(), "mcp.json")
	const workers = 16
	var wg sync.WaitGroup
	errs := make(chan error, workers)
	for i := 0; i < workers; i++ {
		wg.Add(1)
		go func(id int) {
			defer wg.Done()
			name := fmt.Sprintf("srv-%02d", id)
			if err := UpsertServerAt(cfgPath, name, map[string]any{"command": "echo", "disabled": true}); err != nil {
				errs <- err
			}
		}(i)
	}
	wg.Wait()
	close(errs)
	for err := range errs {
		t.Fatalf("UpsertServerAt failed: %v", err)
	}
	cfgs, err := readServerConfigs(cfgPath)
	if err != nil {
		t.Fatalf("readServerConfigs failed: %v", err)
	}
	if len(cfgs) != workers {
		t.Fatalf("expected %d servers, got %d (lost update!)", workers, len(cfgs))
	}
	info, err := os.Stat(cfgPath)
	if err != nil {
		t.Fatalf("stat config failed: %v", err)
	}
	if info.Mode().Perm() != 0o600 {
		t.Fatalf("expected 0600 permissions, got %o", info.Mode().Perm())
	}
}

func newFakeMCPHTTPServer(t *testing.T, replyText string) *httptest.Server {
	t.Helper()
	return httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var req struct {
			ID     json.RawMessage `json:"id"`
			Method string          `json:"method"`
			Params json.RawMessage `json:"params"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			http.Error(w, err.Error(), http.StatusBadRequest)
			return
		}
		if len(req.ID) == 0 {
			w.WriteHeader(http.StatusAccepted)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		switch req.Method {
		case "initialize":
			fmt.Fprintf(w, `{"jsonrpc":"2.0","id":%s,"result":{"protocolVersion":"2024-11-05","capabilities":{"resources":{},"prompts":{}}}}`, req.ID)
		case "tools/list":
			fmt.Fprintf(w, `{"jsonrpc":"2.0","id":%s,"result":{"tools":[{"name":"echo","description":"echo text","inputSchema":{"type":"object"}}]}}`, req.ID)
		case "tools/call":
			fmt.Fprintf(w, `{"jsonrpc":"2.0","id":%s,"result":{"content":[{"type":"text","text":%q}]}}`, req.ID, replyText)
		default:
			fmt.Fprintf(w, `{"jsonrpc":"2.0","id":%s,"error":{"code":-32601,"message":"method not found"}}`, req.ID)
		}
	}))
}

func TestManagerLifecycleAndAmbiguousRouting(t *testing.T) {
	srvA := newFakeMCPHTTPServer(t, "from-a")
	defer srvA.Close()
	srvB := newFakeMCPHTTPServer(t, "from-b")
	defer srvB.Close()

	cfgPath := filepath.Join(t.TempDir(), "mcp.json")
	if err := UpsertServerAt(cfgPath, "alpha", map[string]any{"url": srvA.URL}); err != nil {
		t.Fatal(err)
	}
	if err := UpsertServerAt(cfgPath, "beta", map[string]any{"url": srvB.URL}); err != nil {
		t.Fatal(err)
	}
	if err := UpsertServerAt(cfgPath, "off", map[string]any{"url": srvA.URL, "disabled": true}); err != nil {
		t.Fatal(err)
	}

	mgr := NewManager(cfgPath)
	defer mgr.Close()
	if err := mgr.Reload(context.Background()); err != nil {
		t.Fatalf("Reload failed: %v", err)
	}

	stOff, ok := mgr.ServerStatus("off")
	if !ok || stOff.Status != StatusDisabled {
		t.Fatalf("expected disabled status, got ok=%v st=%+v", ok, stOff)
	}
	tools := mgr.ListTools()
	if len(tools) != 10 {
		t.Fatalf("expected 10 tools across alpha+beta (2 real + 8 synthetic), got %d (%+v)", len(tools), tools)
	}

	// Namespaced call succeeds deterministically.
	out, isErr, err := mgr.CallTool(context.Background(), "alpha__echo", json.RawMessage(`{}`))
	if err != nil || isErr || out != "from-a" {
		t.Fatalf("alpha__echo got out=%q isErr=%v err=%v", out, isErr, err)
	}
	// Ambiguous raw name fails closed.
	if _, _, err := mgr.CallTool(context.Background(), "echo", json.RawMessage(`{}`)); err == nil || !strings.Contains(err.Error(), "ambiguous") {
		t.Fatalf("expected ambiguous error, got %v", err)
	}

	// Removing beta makes raw name unambiguous.
	mgr.RemoveServer("beta")
	out, _, err = mgr.CallTool(context.Background(), "echo", json.RawMessage(`{}`))
	if err != nil || out != "from-a" {
		t.Fatalf("unambiguous echo got out=%q err=%v", out, err)
	}

	// Reconnect unknown server fails with ErrUnknownServer.
	if err := mgr.ReconnectServer(context.Background(), "ghost"); err == nil || !strings.Contains(err.Error(), "unknown MCP server") {
		t.Fatalf("expected ErrUnknownServer, got %v", err)
	}
}
