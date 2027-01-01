package extensions

import (
	"errors"
	"testing"
)

func TestHookRuntimeSnapshotAggregatesEvents(t *testing.T) {
	ResetHookRuntimeStats()
	t.Cleanup(ResetHookRuntimeStats)

	RecordHookRuntime("preTool", 12, 0, nil, false)
	RecordHookRuntime("preTool", 7, 2, nil, false)
	RecordHookRuntime("postLLM", 1, 0, errors.New("boom"), true)
	RecordHookRuntime("preTool", 2, 0, errors.New("  spawn failed\nsecond line  "), false)

	snap := HookRuntimeSnapshot()
	if snap.SinceUnixMs <= 0 {
		t.Fatalf("SinceUnixMs = %d, want positive timestamp", snap.SinceUnixMs)
	}
	if snap.Total != 4 || snap.OK != 1 || snap.NonZero != 1 || snap.Errors != 2 || snap.Timeouts != 1 {
		t.Fatalf("unexpected totals: %+v", snap.HookRuntimeCounters)
	}
	if snap.TotalDurationMs != 22 || snap.LastDurationMs != 2 || snap.LastExitCode != -1 {
		t.Fatalf("unexpected aggregate timing/state: %+v", snap.HookRuntimeCounters)
	}
	if snap.LastError != "spawn failed second line" || snap.LastFailedEvent != "preTool" || snap.LastFailedAtUnixMs <= 0 {
		t.Fatalf("unexpected last failure summary: %+v", snap.HookRuntimeCounters)
	}
	preTool := snap.ByEvent["preTool"]
	if preTool.Total != 3 || preTool.OK != 1 || preTool.NonZero != 1 || preTool.Errors != 1 || preTool.TotalDurationMs != 21 {
		t.Fatalf("unexpected preTool counters: %+v", preTool)
	}
	postLLM := snap.ByEvent["postLLM"]
	if postLLM.Total != 1 || postLLM.Errors != 1 || postLLM.Timeouts != 1 {
		t.Fatalf("unexpected postLLM counters: %+v", postLLM)
	}
}
