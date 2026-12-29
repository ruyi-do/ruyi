package ehabi

import (
	"strings"
	"testing"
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
