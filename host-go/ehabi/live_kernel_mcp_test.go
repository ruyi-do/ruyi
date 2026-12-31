package ehabi

import (
	"context"
	"encoding/json"
	"strings"
	"sync/atomic"
	"testing"

	"ruyi.local/host/eventstore"
)

type liveMcpClient struct {
	tools   []McpTool
	content string
	isErr   bool
	calls   atomic.Int32
}

func (f *liveMcpClient) ListTools() []McpTool { return f.tools }
func (f *liveMcpClient) CallTool(_ context.Context, _ string, _ json.RawMessage) (string, bool, error) {
	f.calls.Add(1)
	return f.content, f.isErr, nil
}

// runLiveMcpToolTurn drives one MCP tool call through the real kernel and host.
func runLiveMcpToolTurn(t *testing.T, sessionID, content string, isErr bool) ([]eventstore.Event, *liveMcpClient, PendingApprovalInfo) {
	t.Helper()
	mcp := &liveMcpClient{
		tools:   []McpTool{{Name: "echo", Description: "Echo input", ParametersJSON: `{"type":"object"}`}},
		content: content,
		isErr:   isErr,
	}
	llm := fakeLLMServer(t, [][][3]string{
		{{"c1", "echo", `{"message":"hi"}`}},
	})
	store, sm, _ := liveKernelWriteApprovalSession(t, sessionID, llm, func(sm *SessionManager) {
		sm.MCP = mcp
	})
	if _, _, err := store.AdmitInput(sessionID, "steer", "prompt", "prompt-mcp", map[string]string{"text": "call echo"}); err != nil {
		t.Fatal(err)
	}
	var asked PendingApprovalInfo
	evs := driveWriteApprovalTurn(t, store, sm, sessionID, func(p PendingApprovalInfo, _ int) {
		asked = p
		if _, err := sm.GetServer(sessionID).RespondApproval(p.ApprovalID, "allow", nil); err != nil {
			t.Fatalf("RespondApproval allow: %v", err)
		}
	})
	return evs, mcp, asked
}

// TestRealBloodKernelMcpToolIsError pins that an MCP tool result with
// isError=true is surfaced as a failed tool call: effect outcome error,
// tool/result isError=true carrying MCP_TOOL_ERROR and the tool's message.
func TestRealBloodKernelMcpToolIsError(t *testing.T) {
	const sessionID = "ses_mcp_tool_error"
	evs, mcp, asked := runLiveMcpToolTurn(t, sessionID, "tool blew up: bad args", true)
	if mcp.calls.Load() != 1 {
		t.Fatalf("mcp calls = %d, want 1", mcp.calls.Load())
	}
	if asked.ToolName != "echo" || asked.Action != "echo" {
		t.Fatalf("unexpected MCP approval info: %+v", asked)
	}
	result := mcpToolResult(t, evs, "c1")
	if !result.isError {
		t.Fatalf("tool/result isError = false, want true: %+v", result)
	}
	if result.content != "MCP_TOOL_ERROR: tool blew up: bad args" {
		t.Fatalf("tool/result content = %q", result.content)
	}
	if result.errorCode != "MCP_TOOL_ERROR" {
		t.Fatalf("tool/result error code = %q, want MCP_TOOL_ERROR", result.errorCode)
	}
	outcome := netFetchOutcome(t, evs)
	if outcome["status"] != "error" {
		t.Fatalf("NetFetch effect outcome status = %v, want error", outcome["status"])
	}
	errMap, _ := outcome["error"].(map[string]any)
	if errMap["code"] != "MCP_TOOL_ERROR" {
		t.Fatalf("NetFetch effect error code = %v, want MCP_TOOL_ERROR", errMap["code"])
	}
	if errMap["message"] != "tool blew up: bad args" {
		t.Fatalf("NetFetch effect error message = %v", errMap["message"])
	}
}

// TestRealBloodKernelMcpToolSuccess pins the non-error path stays successful.
func TestRealBloodKernelMcpToolSuccess(t *testing.T) {
	const sessionID = "ses_mcp_tool_success"
	evs, mcp, _ := runLiveMcpToolTurn(t, sessionID, "echo ok", false)
	if mcp.calls.Load() != 1 {
		t.Fatalf("mcp calls = %d, want 1", mcp.calls.Load())
	}
	result := mcpToolResult(t, evs, "c1")
	if result.isError {
		t.Fatalf("tool/result isError = true, want false: %+v", result)
	}
	if result.content != "echo ok" {
		t.Fatalf("tool/result content = %q, want echo ok", result.content)
	}
	if result.errorCode != "" {
		t.Fatalf("tool/result error code = %q, want none", result.errorCode)
	}
	outcome := netFetchOutcome(t, evs)
	if outcome["status"] != "ok" {
		t.Fatalf("NetFetch effect outcome status = %v, want ok", outcome["status"])
	}
}

type mcpToolResultInfo struct {
	content   string
	isError   bool
	errorCode string
}

func mcpToolResult(t *testing.T, evs []eventstore.Event, callID string) mcpToolResultInfo {
	t.Helper()
	for _, ev := range evs {
		if ev.Type != "tool/result" {
			continue
		}
		var data map[string]any
		_ = json.Unmarshal(ev.Data, &data)
		if data["callId"] != callID {
			continue
		}
		out := mcpToolResultInfo{}
		if msg, ok := data["message"].(map[string]any); ok {
			out.isError, _ = msg["isError"].(bool)
			if cts, ok := msg["content"].([]any); ok {
				var b strings.Builder
				for _, ct := range cts {
					if m, ok := ct.(map[string]any); ok && m["type"] == "text" {
						b.WriteString(m["text"].(string))
					}
				}
				out.content = b.String()
			}
		}
		if errMap, ok := data["error"].(map[string]any); ok {
			out.errorCode, _ = errMap["code"].(string)
		}
		return out
	}
	t.Fatalf("tool/result %s not found", callID)
	return mcpToolResultInfo{}
}

func netFetchOutcome(t *testing.T, evs []eventstore.Event) map[string]any {
	t.Helper()
	effectID := ""
	for _, ev := range evs {
		if ev.Type != "effect/intent" {
			continue
		}
		var data map[string]any
		_ = json.Unmarshal(ev.Data, &data)
		if data["kind"] == "NetFetch" {
			effectID, _ = data["effectId"].(string)
			break
		}
	}
	if effectID == "" {
		t.Fatal("NetFetch effect/intent not found")
	}
	for _, ev := range evs {
		if ev.Type != "effect/outcome" {
			continue
		}
		var data map[string]any
		_ = json.Unmarshal(ev.Data, &data)
		if data["effectId"] == effectID {
			return data
		}
	}
	t.Fatalf("effect/outcome for %s not found", effectID)
	return nil
}
