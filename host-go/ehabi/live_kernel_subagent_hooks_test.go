package ehabi

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// TestRealBloodKernelReadOnlySubagentModelCallsTriggerHooks pins that
// model-initiated read-only child tool calls carry a callId, so preTool hooks
// can block them and postTool hook output flows back into the child result.
func TestRealBloodKernelReadOnlySubagentModelCallsTriggerHooks(t *testing.T) {
	llm, _, _ := scriptedSubagentServer(t,
		"read-only research subagent",
		[][][3]string{{{"c1", "subagent", `{"task":"inspect workspace with hooks","maxSteps":4}`}}},
		[][][3]string{{
			{"cc_read", "read", `{"path":"app.txt"}`},
			{"cc_list", "list_dir", `{"path":"."}`},
			{"cc_glob", "glob", `{"pattern":"*.txt"}`},
			{"cc_grep", "grep", `{"pattern":"needle-token"}`},
			{"cc_skill", "skill", `{"name":"demo"}`},
		}},
		"parent final: hooks verified", "child summary: hooks ran")
	sessionID := "ses_subagent_read_hooks_live"
	store, sm, root := liveKernelWriteApprovalSession(t, sessionID, llm, nil)
	if err := os.WriteFile(filepath.Join(root, "app.txt"), []byte("needle-token\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	skillDir := filepath.Join(root, ".agents", "skills", "demo")
	if err := os.MkdirAll(skillDir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(skillDir, "SKILL.md"), []byte("---\nname: demo\ndescription: Demo skill\n---\n\nSKILL-HOOK-BODY\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	ruyiHome := os.Getenv("RUYI_HOME")
	if err := os.MkdirAll(ruyiHome, 0o700); err != nil {
		t.Fatal(err)
	}
	hooksRaw, err := json.Marshal(map[string]any{
		"hooks": []map[string]any{
			{"event": "preTool", "tools": []string{"grep"}, "command": "printf 'grep blocked by hook' >&2; exit 1"},
			{"event": "postTool", "tools": []string{"read", "list_dir", "glob", "grep", "skill"}, "command": `printf '%s\n' "$RUYI_HOOK_TOOL" >> hook-fired.log; printf 'HOOK-OUT-%s' "$RUYI_HOOK_TOOL"`},
		},
	})
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(ruyiHome, "hooks.json"), hooksRaw, 0o600); err != nil {
		t.Fatal(err)
	}

	if _, _, err := store.AdmitInput(sessionID, "steer", "prompt", "prompt-sub-hooks", map[string]string{"text": "use a read subagent with hooks"}); err != nil {
		t.Fatal(err)
	}
	evs := driveWriteApprovalTurn(t, store, sm, sessionID, func(p PendingApprovalInfo, _ int) {
		t.Fatalf("unexpected approval in hooks subagent test: %+v", p)
	})

	results := childToolResultByCallID(t, evs)
	for _, tc := range []struct {
		callID string
		want   []string
	}{
		{"cc_read", []string{"needle-token", "HOOK-OUT-read"}},
		{"cc_list", []string{"app.txt", "HOOK-OUT-list_dir"}},
		{"cc_glob", []string{"app.txt", "HOOK-OUT-glob"}},
		{"cc_skill", []string{"SKILL-HOOK-BODY", "HOOK-OUT-skill"}},
	} {
		res, ok := results[tc.callID]
		if !ok || res["ok"] != true {
			t.Fatalf("%s result = %+v, want ok=true", tc.callID, res)
		}
		full := fmt.Sprint(res["text"])
		for _, want := range tc.want {
			if !strings.Contains(full, want) {
				t.Fatalf("%s result missing %q: %q", tc.callID, want, full)
			}
		}
	}
	grepRes, ok := results["cc_grep"]
	if !ok || grepRes["ok"] != false || grepRes["failureCode"] != "HOOK_BLOCKED" {
		t.Fatalf("cc_grep result = %+v, want HOOK_BLOCKED", grepRes)
	}
	if !strings.Contains(fmt.Sprint(grepRes["text"]), "grep blocked by hook") {
		t.Fatalf("cc_grep text = %q", fmt.Sprint(grepRes["text"]))
	}
	logRaw, err := os.ReadFile(filepath.Join(root, "hook-fired.log"))
	if err != nil {
		t.Fatalf("hook-fired.log missing: %v", err)
	}
	logText := string(logRaw)
	for _, tool := range []string{"read", "list_dir", "glob", "skill"} {
		if !strings.Contains(logText, tool+"\n") {
			t.Fatalf("hook-fired.log missing %s: %q", tool, logText)
		}
	}
	if strings.Contains(logText, "grep\n") {
		t.Fatalf("blocked grep should not run postTool hook: %q", logText)
	}
}
