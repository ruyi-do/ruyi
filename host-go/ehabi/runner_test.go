package ehabi

import (
	"context"
	"encoding/json"
	"testing"
)

func TestIsBlockingEhabiMethod(t *testing.T) {
	for _, method := range []string{
		"permission.ask", "question.ask", "llm.call", "compact.summarize", "inbox.claim",
		"shell.exec", "fs.read", "fs.write", "fs.edit", "fs.patch", "lsp.query", "mcp.call",
		"snapshot.create", "snapshot.restore",
	} {
		raw, _ := json.Marshal(map[string]any{"jsonrpc": "2.0", "id": 1, "method": method})
		if !isBlockingEhabiMethod(raw) {
			t.Fatalf("expected %s to run concurrently", method)
		}
	}
	for _, method := range []string{"log.append", "clock.now", "policy.get", "mcp.list", "unknown.method"} {
		raw, _ := json.Marshal(map[string]any{"jsonrpc": "2.0", "id": 1, "method": method})
		if isBlockingEhabiMethod(raw) {
			t.Fatalf("expected %s to stay ordered inline", method)
		}
	}
	if isBlockingEhabiMethod([]byte("not-json")) {
		t.Fatal("invalid JSON must not be classified as blocking")
	}
}

func TestHandleEhabiSafelyRecoversPanicWithRequestID(t *testing.T) {
	// Zero-value server has a nil verifier; a structurally valid token reaches v.Now() and panics.
	srv := &Server{initialized: true, sessionID: "ses_panic"}
	digest, _, _, _ := FoldPolicy(nil, "ses_panic", nil)
	raw, _ := json.Marshal(map[string]any{
		"jsonrpc": "2.0", "id": 42, "method": "mcp.call",
		"params": map[string]any{
			"name": "echo",
			"token": map[string]any{
				"capId": "c1", "sessionId": "ses_panic", "turn": 1, "step": 1,
				"effectKind": "NetFetch", "ops": []string{"mcp"}, "resources": []string{"echo"},
				"write": true, "preset": "build", "policyDigest": digest, "issuedAt": 1, "expiresAt": 9999999999999,
			},
		},
	})
	resp := handleEhabiSafely(context.Background(), srv, raw)
	if resp == nil || resp.Error == nil || resp.Error.Code != -32603 {
		t.Fatalf("expected recovered internal error, got %+v", resp)
	}
	if string(resp.ID) != "42" {
		t.Fatalf("expected request id 42 preserved, got %s", string(resp.ID))
	}
	if data, ok := resp.Error.Data.(map[string]string); !ok || data["code"] != "INTERNAL_ERROR" {
		t.Fatalf("expected INTERNAL_ERROR data, got %+v", resp.Error.Data)
	}
}
