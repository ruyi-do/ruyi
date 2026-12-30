package ehabi

import (
	"strings"
	"testing"

	"ruyi.local/host/eventstore"
)

func TestReconcileEffectMatrix(t *testing.T) {
	snaps := map[string]bool{"snap_ok": true}
	cases := []struct {
		name       string
		data       map[string]any
		wantStatus string
		wantSubstr string
	}{
		{"AskPermission", map[string]any{"kind": "AskPermission"}, "cancelled", ""},
		{"AskUser", map[string]any{"kind": "AskUser"}, "cancelled", ""},
		{"Snapshot found", map[string]any{"kind": "Snapshot", "recovery": map[string]any{"snapshotId": "snap_ok"}}, "ok", ""},
		{"Snapshot missing", map[string]any{"kind": "Snapshot", "recovery": map[string]any{"snapshotId": "snap_no"}}, "unknown", "no matching snapshot/created"},
		{"ShellExec with cmd", map[string]any{"kind": "ShellExec", "capability": map[string]any{"resources": []any{"go test"}}}, "unknown", "go test"},
		{"ShellExec bare", map[string]any{"kind": "ShellExec"}, "unknown", "may have executed"},
		{"LLMCall", map[string]any{"kind": "LLMCall"}, "unknown", "billed"},
		{"NetFetch", map[string]any{"kind": "NetFetch"}, "unknown", "external service"},
		{"FsRead", map[string]any{"kind": "FsRead"}, "unknown", "re-request"},
		{"LspQuery", map[string]any{"kind": "LspQuery"}, "unknown", "LspQuery"},
		{"Empty kind", map[string]any{}, "unknown", "unknown outcome"},
		{"FsWrite no files", map[string]any{"kind": "FsWrite"}, "unknown", "no recovery.files"},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			status, reason := reconcileEffect(tc.data, snaps, nil)
			if status != tc.wantStatus {
				t.Fatalf("status: want %q got %q (reason=%q)", tc.wantStatus, status, reason)
			}
			if tc.wantSubstr != "" && !strings.Contains(reason, tc.wantSubstr) {
				t.Fatalf("reason %q missing substring %q", reason, tc.wantSubstr)
			}
		})
	}
}

func TestRecoverSessionNoticeCarriesRecoveryNoticeSource(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	defer store.Close()
	if _, err := store.OpenSession("ses_recsrc", []string{t.TempDir()}, "real"); err != nil {
		t.Fatalf("open session: %v", err)
	}
	if _, err := store.Append("ses_recsrc", []eventstore.EventInput{
		{Type: "turn/start", Data: map[string]any{"turn": 1}},
	}); err != nil {
		t.Fatalf("append: %v", err)
	}
	rep, err := RecoverSession(store, "ses_recsrc")
	if err != nil {
		t.Fatalf("RecoverSession failed: %v", err)
	}
	if rep.NoticeInputID == "" {
		t.Fatalf("expected recovery notice input, got %+v", rep)
	}
	in, ok, err := store.GetInput("ses_recsrc", rep.NoticeInputID)
	if err != nil || !ok {
		t.Fatalf("GetInput failed: ok=%v err=%v", ok, err)
	}
	if !strings.Contains(string(in.Source), `"kind":"recovery-notice"`) {
		t.Fatalf("expected recovery-notice source, got %q", string(in.Source))
	}
	if in.Kind != "system" || in.Delivery != "queue" {
		t.Fatalf("expected queued system input, got kind=%q delivery=%q", in.Kind, in.Delivery)
	}
}
