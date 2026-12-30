package httpapi

import (
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"strconv"
	"syscall"
	"testing"

	"ruyi.local/host/eventstore"
)

// currentRSSBytes reads the host process RSS from /proc or mach task_info via
// ps fallback is avoided to stay portable in Go: on darwin use rusage, on linux
// read /proc/self/statm.
func currentRSSBytes() uint64 {
	var ru syscall.Rusage
	if err := syscall.Getrusage(syscall.RUSAGE_SELF, &ru); err == nil && ru.Maxrss > 0 {
		if runtime.GOOS == "darwin" {
			return uint64(ru.Maxrss) // bytes on macOS
		}
		return uint64(ru.Maxrss) * 1024 // KiB on Linux
	}
	return 0
}

// TestHostMultiSessionRSS measures the host-go process RSS delta across 10
// active sessions x 50 appended events (§7.2 budget: <= 50 MB per active
// session). It is opt-in because it writes a real SQLite file:
//
//	RUYI_BENCH_RSS=1 go test ./httpapi -run TestHostMultiSessionRSS -v -count=1
func TestHostMultiSessionRSS(t *testing.T) {
	if os.Getenv("RUYI_BENCH_RSS") != "1" {
		t.Skip("set RUYI_BENCH_RSS=1 to run the multi-session RSS benchmark")
	}
	sessions := 10
	if v := os.Getenv("RUYI_BENCH_RSS_SESSIONS"); v != "" {
		if n, err := strconv.Atoi(v); err == nil && n > 0 {
			sessions = n
		}
	}
	events := 50
	if v := os.Getenv("RUYI_BENCH_RSS_EVENTS"); v != "" {
		if n, err := strconv.Atoi(v); err == nil && n > 0 {
			events = n
		}
	}
	dir := t.TempDir()
	store, err := eventstore.Open(filepath.Join(dir, "sessions.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	srv := New(Options{Store: store})
	ws := t.TempDir()

	// Warm the process (open store, httpapi wiring) before taking the baseline.
	runtime.GC()
	base := currentRSSBytes()

	for i := 0; i < sessions; i++ {
		sid := fmt.Sprintf("ses_rss_%d", i)
		if _, err := store.OpenSession(sid, []string{ws}, "real"); err != nil {
			t.Fatal(err)
		}
		inputs := make([]eventstore.EventInput, 0, events)
		for j := 0; j < events; j++ {
			inputs = append(inputs, eventstore.EventInput{
				Type: "assistant/message",
				Data: map[string]any{
					"content": []map[string]any{{"type": "text", "text": fmt.Sprintf("session %d event %d payload payload payload", i, j)}},
				},
				Time: int64(1700000000000 + i*1000 + j),
			})
		}
		if _, err := store.Append(sid, inputs); err != nil {
			t.Fatal(err)
		}
		// Touch the read paths the host uses (summary + event page).
		_ = srv.computeSessionSummary(sid, 0)
		_, _, _ = store.ReadPage(sid, -1, -1, 200)
	}
	runtime.GC()
	after := currentRSSBytes()
	delta := int64(after) - int64(base)
	perSessionMB := 0.0
	if sessions > 0 {
		perSessionMB = float64(delta) / float64(sessions) / (1024 * 1024)
	}
	fmt.Printf("HOST_RSS sessions=%d eventsPerSession=%d baseBytes=%d afterBytes=%d deltaBytes=%d perSessionMB=%.3f\n",
		sessions, events, base, after, delta, perSessionMB)
	runtime.KeepAlive(srv)
}
