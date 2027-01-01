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

	snap := HookRuntimeSnapshot()
	if snap.SinceUnixMs <= 0 {
		t.Fatalf("SinceUnixMs = %d, want positive timestamp", snap.SinceUnixMs)
	}
	if snap.Total != 3 || snap.OK != 1 || snap.NonZero != 1 || snap.Errors != 1 || snap.Timeouts != 1 {
		t.Fatalf("unexpected totals: %+v", snap.HookRuntimeCounters)
	}
	if snap.TotalDurationMs != 20 || snap.LastDurationMs != 1 || snap.LastExitCode != -1 {
		t.Fatalf("unexpected aggregate timing/state: %+v", snap.HookRuntimeCounters)
	}
	preTool := snap.ByEvent["preTool"]
	if preTool.Total != 2 || preTool.OK != 1 || preTool.NonZero != 1 || preTool.TotalDurationMs != 19 {
		t.Fatalf("unexpected preTool counters: %+v", preTool)
	}
	postLLM := snap.ByEvent["postLLM"]
	if postLLM.Total != 1 || postLLM.Errors != 1 || postLLM.Timeouts != 1 {
		t.Fatalf("unexpected postLLM counters: %+v", postLLM)
	}
}
