package ehabi

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"ruyi.local/host/eventstore"
	"ruyi.local/host/provider"
	"ruyi.local/host/snapshot"
)

func liveKernelWriteApprovalSession(t *testing.T, sessionID string, llm *httptest.Server, configure func(*SessionManager)) (*eventstore.Store, *SessionManager, string) {
	t.Helper()
	kernelBin := filepath.Join("..", "..", ".probe-out", "ruyi_kernel")
	if _, err := os.Stat(kernelBin); err != nil {
		t.Skipf("ruyi_kernel not built at %s; skipping live write approval test", kernelBin)
	}
	isolateSkillEnv(t)
	ws := t.TempDir()
	root, err := filepath.EvalSymlinks(ws)
	if err != nil {
		t.Fatal(err)
	}
	cfgPath := filepath.Join(t.TempDir(), "ruyi.json")
	cfgJSON, _ := json.Marshal(map[string]any{
		"providers": map[string]any{
			"local": map[string]any{
				"name":         "Local Mock",
				"baseUrl":      llm.URL,
				"authOptional": true,
				"models":       map[string]any{"mock-1": map[string]any{"name": "Mock 1"}},
			},
		},
	})
	if err := os.WriteFile(cfgPath, cfgJSON, 0o600); err != nil {
		t.Fatal(err)
	}
	reg := provider.NewRegistry(provider.RegistryOptions{AuthFilePath: "/nonexistent/auth.json", ConfigPaths: []string{cfgPath}, DefaultModel: "local/mock-1"})
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { store.Close() })
	if _, err := store.OpenSession(sessionID, []string{root}, ModeReal); err != nil {
		t.Fatal(err)
	}
	sm := NewSessionManager(store, reg, snapshot.New(t.TempDir()), kernelBin, "local/mock-1")
	if configure != nil {
		configure(sm)
	}
	if err := sm.StartSession(context.Background(), sessionID, []string{root}, "local/mock-1"); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(sm.StopAll)
	return store, sm, root
}

func driveWriteApprovalTurn(t *testing.T, store *eventstore.Store, sm *SessionManager, sessionID string, respond func(PendingApprovalInfo, int)) []eventstore.Event {
	t.Helper()
	deadline := time.Now().Add(20 * time.Second)
	seen := map[string]bool{}
	answered := 0
	for time.Now().Before(deadline) {
		if srv := sm.GetServer(sessionID); srv != nil {
			for _, p := range srv.ListPendingApprovals() {
				if seen[p.ApprovalID] {
					continue
				}
				seen[p.ApprovalID] = true
				respond(p, answered)
				answered++
			}
		}
		evs, _ := store.ReadAfter(sessionID, -1)
		for _, ev := range evs {
			if ev.Type == "turn/end" {
				return evs
			}
		}
		time.Sleep(20 * time.Millisecond)
	}
	t.Fatalf("timed out waiting for turn/end in %s", sessionID)
	return nil
}

func writeToolResultTexts(evs []eventstore.Event) map[string]string {
	out := map[string]string{}
	for _, ev := range evs {
		if ev.Type != "tool/result" {
			continue
		}
		var d map[string]any
		_ = json.Unmarshal(ev.Data, &d)
		cid, _ := d["callId"].(string)
		if msg, ok := d["message"].(map[string]any); ok {
			if cts, ok := msg["content"].([]any); ok {
				for _, ct := range cts {
					if m, ok := ct.(map[string]any); ok && m["type"] == "text" {
						out[cid] += fmt.Sprint(m["text"])
					}
				}
			}
		}
	}
	return out
}

func countEvent(evs []eventstore.Event, kind string, match func(string) bool) int {
	n := 0
	for _, ev := range evs {
		if ev.Type == kind && (match == nil || match(string(ev.Data))) {
			n++
		}
	}
	return n
}

func TestInitializeWriteApprovalEnabledFlag(t *testing.T) {
	for _, tc := range []struct {
		name    string
		enabled bool
	}{{"default", false}, {"enabled", true}} {
		t.Run(tc.name, func(t *testing.T) {
			srv := NewServer(Options{WorkspaceRoots: []string{t.TempDir()}, WriteApprovalEnabled: tc.enabled})
			raw, err := json.Marshal(map[string]any{
				"jsonrpc": "2.0", "id": 1, "method": "ehabi.initialize",
				"params": map[string]any{"protocolVersion": "1", "sessionId": "ses_init_write_approval_" + tc.name},
			})
			if err != nil {
				t.Fatal(err)
			}
			resp := srv.Handle(context.Background(), raw)
			if resp == nil || resp.Error != nil {
				t.Fatalf("initialize failed: %+v", resp)
			}
			result, ok := resp.Result.(map[string]any)
			if !ok {
				t.Fatalf("unexpected initialize result: %+v", resp.Result)
			}
			got, ok := result["writeApprovalEnabled"].(bool)
			if !ok || got != tc.enabled {
				t.Fatalf("initialize writeApprovalEnabled = %v, want %v", result["writeApprovalEnabled"], tc.enabled)
			}
		})
	}
}

func TestRealBloodKernelWriteApprovalDenied(t *testing.T) {
	llm := fakeLLMServer(t, [][][3]string{
		{{"c1", "write", `{"path":"denied.txt","content":"nope"}`}},
	})
	sessionID := "ses_write_approval_deny"
	store, sm, root := liveKernelWriteApprovalSession(t, sessionID, llm, func(sm *SessionManager) {
		sm.RequireWriteApproval = true
	})
	target := filepath.Join(root, "denied.txt")
	if err := os.WriteFile(target, []byte("original"), 0o600); err != nil {
		t.Fatal(err)
	}
	if _, _, err := store.AdmitInput(sessionID, "steer", "prompt", "prompt-deny", map[string]string{"text": "write denied.txt"}); err != nil {
		t.Fatal(err)
	}
	var asked PendingApprovalInfo
	evs := driveWriteApprovalTurn(t, store, sm, sessionID, func(p PendingApprovalInfo, _ int) {
		asked = p
		if _, err := sm.GetServer(sessionID).RespondApproval(p.ApprovalID, "deny", nil); err != nil {
			t.Fatalf("RespondApproval deny: %v", err)
		}
	})
	if asked.ToolName != "write" || asked.Action != "write" || asked.Resource != target {
		t.Fatalf("unexpected approval info: %+v", asked)
	}
	if asked.SuggestedRule == nil || *asked.SuggestedRule != (SavedRule{Action: "write", Resource: target}) {
		t.Fatalf("unexpected suggestedRule: %+v", asked.SuggestedRule)
	}
	data, err := os.ReadFile(target)
	if err != nil {
		t.Fatal(err)
	}
	if string(data) != "original" {
		t.Fatalf("denied write modified file: %q empirically", string(data))
	}
	results := writeToolResultTexts(evs)
	if !strings.Contains(results["c1"], "PERMISSION_DENIED") {
		t.Fatalf("write result missing PERMISSION_DENIED: %+v", results)
	}
	if n := countEvent(evs, "approval/asked", nil); n != 1 {
		t.Fatalf("approval/asked count = %d, want 1", n)
	}
	if n := countEvent(evs, "approval/decided", nil); n != 1 {
		t.Fatalf("approval/decided count = %d, want 1", n)
	}
	if n := countEvent(evs, "effect/intent", func(d string) bool { return strings.Contains(d, "FsWrite") }); n != 0 {
		t.Fatalf("denied write logged %d FsWrite intents, want 0", n)
	}
}

func TestRealBloodKernelWriteApprovalSavedRule(t *testing.T) {
	llm := fakeLLMServer(t, [][][3]string{
		{{"c1", "read", `{"path":"notes.txt"}`}},
		{{"c2", "edit", `{"path":"notes.txt","oldString":"alpha","newString":"beta"}`}},
		{{"c3", "edit", `{"path":"notes.txt","oldString":"beta","newString":"gamma"}`}},
		{{"c4", "write", `{"path":"second.txt","content":"one"}`}},
		{{"c5", "write", `{"path":"second.txt","content":"two"}`}},
	})
	sessionID := "ses_write_approval_saved_rule"
	store, sm, root := liveKernelWriteApprovalSession(t, sessionID, llm, func(sm *SessionManager) {
		sm.RequireWriteApproval = true
	})
	if err := os.WriteFile(filepath.Join(root, "notes.txt"), []byte("alpha\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if _, _, err := store.AdmitInput(sessionID, "steer", "prompt", "prompt-allow", map[string]string{"text": "edit then write"}); err != nil {
		t.Fatal(err)
	}
	asked := make([]PendingApprovalInfo, 0, 2)
	evs := driveWriteApprovalTurn(t, store, sm, sessionID, func(p PendingApprovalInfo, _ int) {
		asked = append(asked, p)
		if p.SuggestedRule == nil {
			t.Fatalf("write approval missing suggestedRule: %+v", p)
		}
		if _, err := sm.GetServer(sessionID).RespondApproval(p.ApprovalID, "allow", p.SuggestedRule); err != nil {
			t.Fatalf("RespondApproval allow: %v", err)
		}
	})
	if len(asked) != 2 {
		t.Fatalf("approvals requested %d times, want 2 (edit + write): %+v", len(asked), asked)
	}
	if asked[0].Action != "edit" || asked[0].Resource != filepath.Join(root, "notes.txt") {
		t.Fatalf("unexpected edit approval: %+v", asked[0])
	}
	if asked[1].Action != "write" || asked[1].Resource != filepath.Join(root, "second.txt") {
		t.Fatalf("unexpected write approval: %+v", asked[1])
	}
	results := writeToolResultTexts(evs)
	notes, err := os.ReadFile(filepath.Join(root, "notes.txt"))
	if err != nil {
		t.Fatal(err)
	}
	if string(notes) != "gamma\n" {
		t.Fatalf("notes.txt = %q, want gamma; results=%+v", string(notes), results)
	}
	second, err := os.ReadFile(filepath.Join(root, "second.txt"))
	if err != nil {
		t.Fatal(err)
	}
	if string(second) != "two" {
		t.Fatalf("second.txt = %q, want two; results=%+v", string(second), results)
	}
	if n := countEvent(evs, "approval/asked", nil); n != 2 {
		t.Fatalf("approval/asked count = %d, want 2", n)
	}
	for _, cid := range []string{"c2", "c3", "c4", "c5"} {
		if strings.Contains(results[cid], "PERMISSION_DENIED") {
			t.Fatalf("allowed call %s returned PERMISSION_DENIED: %+v", cid, results)
		}
	}
	if !strings.Contains(results["c3"], "edited notes.txt") || !strings.Contains(results["c5"], "wrote second.txt") {
		t.Fatalf("expected edit/write results missing: %+v", results)
	}
	if n := countEvent(evs, "effect/intent", func(d string) bool { return strings.Contains(d, "FsWrite") }); n != 4 {
		t.Fatalf("FsWrite intent count = %d, want 4", n)
	}
}

func TestRealBloodKernelWriteApprovalPatch(t *testing.T) {
	patchArgs := func(oldText, newText string) string {
		raw, _ := json.Marshal(map[string]any{
			"patch": "--- a/patch.txt\n+++ b/patch.txt\n@@ -1 +1 @@\n-" + oldText + "\n+" + newText + "\n",
		})
		return string(raw)
	}
	llm := fakeLLMServer(t, [][][3]string{
		{{"c1", "read", `{"path":"patch.txt"}`}},
		{{"c2", "patch", patchArgs("alpha", "beta")}},
		{{"c3", "patch", patchArgs("beta", "gamma")}},
	})
	sessionID := "ses_write_approval_patch"
	store, sm, root := liveKernelWriteApprovalSession(t, sessionID, llm, func(sm *SessionManager) {
		sm.RequireWriteApproval = true
		sm.PatchEnabled = true
	})
	if err := os.WriteFile(filepath.Join(root, "patch.txt"), []byte("alpha\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if _, _, err := store.AdmitInput(sessionID, "steer", "prompt", "prompt-patch", map[string]string{"text": "patch twice"}); err != nil {
		t.Fatal(err)
	}
	asked := make([]PendingApprovalInfo, 0, 1)
	evs := driveWriteApprovalTurn(t, store, sm, sessionID, func(p PendingApprovalInfo, _ int) {
		asked = append(asked, p)
		if p.SuggestedRule == nil {
			t.Fatalf("patch approval missing suggestedRule: %+v", p)
		}
		if _, err := sm.GetServer(sessionID).RespondApproval(p.ApprovalID, "allow", p.SuggestedRule); err != nil {
			t.Fatalf("RespondApproval allow: %v", err)
		}
	})
	if len(asked) != 1 {
		t.Fatalf("approvals requested %d times, want 1: %+v", len(asked), asked)
	}
	if asked[0].Action != "patch" || asked[0].Resource != filepath.Join(root, "patch.txt") {
		t.Fatalf("unexpected patch approval: %+v", asked[0])
	}
	results := writeToolResultTexts(evs)
	data, err := os.ReadFile(filepath.Join(root, "patch.txt"))
	if err != nil {
		t.Fatal(err)
	}
	if string(data) != "gamma\n" {
		t.Fatalf("patch.txt = %q, want gamma; results=%+v", string(data), results)
	}
	if !strings.Contains(results["c3"], "patched 1 file") {
		t.Fatalf("second patch result missing: %+v", results)
	}
}
