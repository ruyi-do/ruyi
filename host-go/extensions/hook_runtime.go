package extensions

import (
	"sync"
	"time"
)

// HookRuntimeCounters summarizes hook executions for one event or for the
// whole host process. Counters are in-memory and reset when the host restarts.
type HookRuntimeCounters struct {
	Total           int   `json:"total"`
	OK              int   `json:"ok"`
	NonZero         int   `json:"nonZero"`
	Errors          int   `json:"errors"`
	Timeouts        int   `json:"timeouts"`
	TotalDurationMs int64 `json:"totalDurationMs"`
	LastDurationMs  int64 `json:"lastDurationMs,omitempty"`
	LastRunAtUnixMs int64 `json:"lastRunAtUnixMs,omitempty"`
	LastExitCode    int   `json:"lastExitCode"`
}

// HookRuntimeStats is the runtime activity payload returned by GET /hooks.
type HookRuntimeStats struct {
	SinceUnixMs int64 `json:"sinceUnixMs"`
	HookRuntimeCounters
	ByEvent map[string]HookRuntimeCounters `json:"byEvent"`
}

var hookRuntimeState = struct {
	mu     sync.Mutex
	since  time.Time
	stats  HookRuntimeCounters
	events map[string]HookRuntimeCounters
}{
	since:  time.Now(),
	events: map[string]HookRuntimeCounters{},
}

// RecordHookRuntime records one hook command execution. Non-zero exits are
// counted separately from spawn/timeout errors so ignored postTool failures
// remain visible without being misclassified as transport failures.
func RecordHookRuntime(event string, durationMs int64, exitCode int, runErr error, timedOut bool) {
	if event == "" {
		event = "unknown"
	}
	if durationMs < 0 {
		durationMs = 0
	}
	now := time.Now().UnixMilli()
	hookRuntimeState.mu.Lock()
	defer hookRuntimeState.mu.Unlock()
	apply := func(c *HookRuntimeCounters) {
		c.Total++
		c.TotalDurationMs += durationMs
		c.LastDurationMs = durationMs
		c.LastRunAtUnixMs = now
		switch {
		case runErr != nil:
			c.Errors++
			c.LastExitCode = -1
			if timedOut {
				c.Timeouts++
			}
		case exitCode != 0:
			c.NonZero++
			c.LastExitCode = exitCode
		default:
			c.OK++
			c.LastExitCode = 0
		}
	}
	apply(&hookRuntimeState.stats)
	eventStats := hookRuntimeState.events[event]
	apply(&eventStats)
	hookRuntimeState.events[event] = eventStats
}

// HookRuntimeSnapshot returns a concurrency-safe copy of runtime hook counters.
func HookRuntimeSnapshot() HookRuntimeStats {
	hookRuntimeState.mu.Lock()
	defer hookRuntimeState.mu.Unlock()
	byEvent := make(map[string]HookRuntimeCounters, len(hookRuntimeState.events))
	for event, counters := range hookRuntimeState.events {
		byEvent[event] = counters
	}
	return HookRuntimeStats{
		SinceUnixMs:         hookRuntimeState.since.UnixMilli(),
		HookRuntimeCounters: hookRuntimeState.stats,
		ByEvent:             byEvent,
	}
}

// ResetHookRuntimeStats clears counters. It is intended for deterministic tests.
func ResetHookRuntimeStats() {
	hookRuntimeState.mu.Lock()
	defer hookRuntimeState.mu.Unlock()
	hookRuntimeState.since = time.Now()
	hookRuntimeState.stats = HookRuntimeCounters{}
	hookRuntimeState.events = map[string]HookRuntimeCounters{}
}
