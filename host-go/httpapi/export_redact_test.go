package httpapi

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"ruyi.local/host/eventstore"
)

func TestExportSessionRedactsSecretsAndPreservesCausalChain(t *testing.T) {
	store := openTestStore(t)
	ws := t.TempDir()
	const (
		hostToken = "ruyi-host-bearer-secret-98765"
		apiKey    = "sk-proj-supersecretkey123456"
		ghToken   = "ghp_secretGitHubToken1234567890"
		awsKey    = "AKIAIOSFODNN7EXAMPLE"
		pemKey    = "-----BEGIN RSA PRIVATE KEY-----\nMIIEowIBAAKCAQEA\n-----END RSA PRIVATE KEY-----"
	)

	ses, err := store.OpenSession("ses_export_audit", []string{ws}, "real")
	if err != nil {
		t.Fatal(err)
	}
	_, err = store.Append(ses.SessionID, []eventstore.EventInput{
		{Type: "turn/start", Data: map[string]any{"turn": 1}, Time: 1000},
		{Type: "step/start", Data: map[string]any{"turn": 1, "step": 1}, Time: 1010},
		{Type: "approval/asked", Data: map[string]any{"approvalId": "apr_1", "toolName": "shell.exec", "resource": "echo " + apiKey}, Time: 1020},
		{Type: "approval/decided", Data: map[string]any{"approvalId": "apr_1", "decision": "allowed-once"}, Time: 1030},
		{Type: "effect/intent", Data: map[string]any{"effectId": "eff_1", "kind": "ShellExec", "token": hostToken}, Time: 1040},
		{Type: "effect/outcome", Data: map[string]any{
			"effectId": "eff_1",
			"output":   "Authorization: Bearer abc1234567890 " + ghToken + " " + awsKey + "\n" + pemKey,
		}, Time: 1050},
		{Type: "step/end", Data: map[string]any{"turn": 1, "step": 1}, Time: 1060},
		{Type: "turn/end", Data: map[string]any{"turn": 1, "reason": "completed " + apiKey}, Time: 1070},
	})
	if err != nil {
		t.Fatal(err)
	}

	srv := New(Options{Store: store, ClientToken: hostToken})
	secrets := []string{hostToken, apiKey, ghToken, awsKey, "abc1234567890", "MIIEowIBAAKCAQEA"}
	causalOrder := []string{"approval/asked", "approval/decided", "effect/intent", "effect/outcome"}

	doExport := func(format string) string {
		t.Helper()
		req := httptest.NewRequest(http.MethodGet, "/sessions/"+ses.SessionID+"/export?format="+format, nil)
		req.Header.Set("Authorization", "Bearer "+hostToken)
		w := httptest.NewRecorder()
		srv.ServeHTTP(w, req)
		if w.Code != http.StatusOK {
			t.Fatalf("GET export?format=%s failed: %d %s", format, w.Code, w.Body.String())
		}
		return w.Body.String()
	}

	// JSONL export: no secret leakage, causal events preserved in order.
	jsonlBody := doExport("jsonl")
	for _, s := range secrets {
		if strings.Contains(jsonlBody, s) {
			t.Fatalf("jsonl export leaked secret %q", s)
		}
	}
	if !strings.Contains(jsonlBody, redactedPlaceholder) {
		t.Fatalf("expected %s marker in jsonl export", redactedPlaceholder)
	}
	var gotTypes []string
	for _, line := range strings.Split(strings.TrimSpace(jsonlBody), "\n") {
		var row struct {
			RecordType string `json:"recordType"`
			Type       string `json:"type"`
		}
		if err := json.Unmarshal([]byte(line), &row); err != nil {
			t.Fatalf("invalid jsonl line %q: %v", line, err)
		}
		if row.RecordType == "" && row.Type != "" {
			gotTypes = append(gotTypes, row.Type)
		}
	}
	idx := 0
	for _, typ := range gotTypes {
		if idx < len(causalOrder) && typ == causalOrder[idx] {
			idx++
		}
	}
	if idx != len(causalOrder) {
		t.Fatalf("jsonl export lost causal chain order: got %v, want subsequence %v", gotTypes, causalOrder)
	}

	// JSON export: no secret leakage.
	jsonBody := doExport("json")
	for _, s := range secrets {
		if strings.Contains(jsonBody, s) {
			t.Fatalf("json export leaked secret %q", s)
		}
	}

	// OTLP export: no secret leakage (including turn end reason).
	otlpBody := doExport("otlp")
	for _, s := range secrets {
		if strings.Contains(otlpBody, s) {
			t.Fatalf("otlp export leaked secret %q", s)
		}
	}

	// Verify underlying append-only store remains untouched.
	stored, err := store.ReadAfter(ses.SessionID, -1)
	if err != nil {
		t.Fatal(err)
	}
	if len(stored) != 8 {
		t.Fatalf("expected 8 stored events, got %d", len(stored))
	}
	if !strings.Contains(string(stored[2].Data), apiKey) {
		t.Fatalf("export redaction must not mutate stored event log")
	}
}
