package ehabi

import (
	"testing"
	"time"

	"ruyi.local/host/extensions"
)

func TestHookCommandRecordsRuntimeStats(t *testing.T) {
	extensions.ResetHookRuntimeStats()
	t.Cleanup(extensions.ResetHookRuntimeStats)
	root := t.TempDir()
	payload := hookPayload{Event: "preTool", SessionID: "ses_stats"}

	if _, err := runHookCommand([]string{root}, time.Second, hookEntry{Event: "preTool", Command: "exit 0"}, payload); err != nil {
		t.Fatalf("exit 0 hook failed: %v", err)
	}
	if res, err := runHookCommand([]string{root}, time.Second, hookEntry{Event: "preTool", Command: "exit 4"}, payload); err != nil || res.ExitCode != 4 {
		t.Fatalf("exit 4 hook = %+v err=%v", res, err)
	}
	if _, err := runHookCommand([]string{root}, 20*time.Millisecond, hookEntry{Event: "postLLM", Command: "sleep 5"}, hookPayload{Event: "postLLM"}); err == nil {
		t.Fatal("expected timeout error from sleeping hook")
	}

	snap := extensions.HookRuntimeSnapshot()
	if snap.Total != 3 || snap.OK != 1 || snap.NonZero != 1 || snap.Errors != 1 || snap.Timeouts != 1 {
		t.Fatalf("unexpected runtime totals: %+v", snap.HookRuntimeCounters)
	}
	if snap.ByEvent["preTool"].Total != 2 || snap.ByEvent["preTool"].NonZero != 1 {
		t.Fatalf("unexpected preTool stats: %+v", snap.ByEvent["preTool"])
	}
	if snap.ByEvent["postLLM"].Timeouts != 1 {
		t.Fatalf("unexpected postLLM stats: %+v", snap.ByEvent["postLLM"])
	}
}
