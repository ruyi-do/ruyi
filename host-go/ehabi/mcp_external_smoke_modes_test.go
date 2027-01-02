package ehabi_test

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"ruyi.local/host/ehabi"
	"ruyi.local/host/eventstore"
	"ruyi.local/host/mcpclient"
	"ruyi.local/host/provider"
	"ruyi.local/host/snapshot"
)

func TestRealMCPServerApprovalDenyAndPlanPreset(t *testing.T) {
	entry := strings.TrimSpace(os.Getenv("RUYI_MCP_SMOKE_ENTRY"))
	if entry == "" {
		t.Skip("set RUYI_MCP_SMOKE_ENTRY for external MCP deny/plan smoke")
	}
	nodeBin := strings.TrimSpace(os.Getenv("RUYI_MCP_SMOKE_NODE"))
	if nodeBin == "" {
		nodeBin = "node"
	}
	kernelBin := filepath.Join("..", "..", ".probe-out", "ruyi_kernel")
	if _, err := os.Stat(kernelBin); err != nil {
		t.Skipf("ruyi_kernel missing: %s", kernelBin)
	}
	for _, tc := range []struct{
		name        string
		preset      string
		decision    string
		wantCode    string
	}{
		{"approval-deny", "build", "deny", "PERMISSION_DENIED"},
		{"plan-preset-blocks-mcp", "plan", "allow", "CAPABILITY_DENIED"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			t.Setenv("HOME", t.TempDir())
			t.Setenv("RUYI_HOME", t.TempDir())
			cfgPath := filepath.Join(t.TempDir(), "mcp.json")
			cfgBytes, _ := json.Marshal(map[string]any{"mcpServers": map[string]any{"denySrv": map[string]any{"command": nodeBin, "args": []string{entry}, "transport": "stdio"}}})
			if err := os.WriteFile(cfgPath, cfgBytes, 0o600); err != nil {
				t.Fatal(err)
			}
			mgr := mcpclient.NewManager(cfgPath)
			defer mgr.Close()
			if err := mgr.Reload(context.Background()); err != nil {
				t.Fatal(err)
			}
			st, _ := mgr.ServerStatus("denySrv")
			if st.Status != mcpclient.StatusConnected {
				t.Fatalf("denySrv not connected: %+v", st)
			}
			echoTool := ""
			for _, n := range st.ToolNames {
				if strings.HasSuffix(n, "__echo") {
					echoTool = n
				}
			}
			if echoTool == "" {
				t.Fatalf("echo tool missing in %+v", st.ToolNames)
			}

			toolArgs := string(mustJSONBytes(map[string]any{"message": "SHOULD_NOT_EXECUTE"}))
			var round int
			llm := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				_, _ = io.ReadAll(r.Body)
				n := round
				round++
				w.Header().Set("Content-Type", "text/event-stream")
				fl, _ := w.(http.Flusher)
				var chunks []string
				if n == 0 {
					chunks = mcpSmokeSSEChunks([][3]string{{"m1", echoTool, toolArgs}})
				} else {
					chunks = []string{"data: {\"choices\":[{\"delta\":{\"content\":\"observed\"}}]}\n\n", "data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}],\"usage\":{\"prompt_tokens\":5,\"completion_tokens\":2}}\n\n", "data: [DONE]\n\n"}
				}
				for _, c := range chunks {
					fmt.Fprint(w, c); fl.Flush()
				}
			}))
			defer llm.Close()

			pCfg := filepath.Join(t.TempDir(), "ruyi.json")
			pb, _ := json.Marshal(map[string]any{"providers": map[string]any{"local": map[string]any{"name": "Local", "baseUrl": llm.URL, "authOptional": true, "models": map[string]any{"mock-1": map[string]any{"name": "Mock"}}}}})
			_ = os.WriteFile(pCfg, pb, 0o600)
			reg := provider.NewRegistry(provider.RegistryOptions{AuthFilePath: "/nonexistent/auth.json", ConfigPaths: []string{pCfg}, DefaultModel: "local/mock-1"})
			store, err := eventstore.Open(":memory:")
			if err != nil {
				t.Fatal(err)
			}
			defer store.Close()
			ws := t.TempDir()
			sid := "ses_mcp_" + tc.name
			if _, err := store.OpenSession(sid, []string{ws}, ehabi.ModeReal); err != nil {
				t.Fatal(err)
			}
			if tc.preset != "build" {
				if _, err := store.Append(sid, []eventstore.EventInput{{Type: "policy/set", Data: map[string]string{"key": "preset", "value": tc.preset}}}); err != nil {
					t.Fatal(err)
				}
			}
			sm := ehabi.NewSessionManager(store, reg, snapshot.New(t.TempDir()), kernelBin, "local/mock-1")
			sm.MCP = mgr
			if err := sm.StartSession(context.Background(), sid, []string{ws}, "local/mock-1"); err != nil {
				t.Fatal(err)
			}
			defer sm.StopAll()

			stop := make(chan struct{})
			defer close(stop)
			go func() {
				for {
					select {
					case <-stop: return
					default:
					}
					if s := sm.GetServer(sid); s != nil {
						for _, p := range s.ListPendingApprovals() {
							_, _ = s.RespondApproval(p.ApprovalID, tc.decision, nil)
						}
					}
					time.Sleep(20 * time.Millisecond)
				}
			}()
			if _, _, err := store.AdmitInput(sid, "steer", "prompt", "mcp-sc", map[string]string{"text": "call mcp tool"}); err != nil {
				t.Fatal(err)
			}
			deadline := time.Now().Add(15 * time.Second)
			found := false
			for time.Now().Before(deadline) {
				evs, _ := store.ReadAfter(sid, -1)
				for _, e := range evs {
					if e.Type == "tool/result" && strings.Contains(string(e.Data), tc.wantCode) {
						found = true
					}
				}
				if found {
					break
				}
				time.Sleep(25 * time.Millisecond)
			}
			if !found {
				t.Fatalf("expected tool/result containing %s not found", tc.wantCode)
			}
			t.Logf("%s mapped to %s as expected", tc.name, tc.wantCode)
		})
	}
}

func mustJSONBytes(v any) []byte {
	raw, _ := json.Marshal(v)
	return raw
}