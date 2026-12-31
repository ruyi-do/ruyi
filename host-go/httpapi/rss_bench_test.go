package httpapi

import (
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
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

func processCurrentRSSBytes() uint64 {
	out, err := exec.Command("ps", "-o", "rss=", "-p", strconv.Itoa(os.Getpid())).Output()
	if err == nil {
		if kb, parseErr := strconv.ParseUint(strings.TrimSpace(string(out)), 10, 64); parseErr == nil && kb > 0 {
			return kb * 1024
		}
	}
	return currentRSSBytes()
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

// TestHostLongSessionRSS measures the host-go process RSS across a single
// 10,000-event session, including append, summary, metrics, event paging and
// session search. It uses current RSS via ps rather than peak Maxrss so
// temporary batch allocations do not dominate. Run with:
//
//	RUYI_BENCH_RSS=1 go test ./httpapi -run TestHostLongSessionRSS -v -count=1
func TestHostLongSessionRSS(t *testing.T) {
	if os.Getenv("RUYI_BENCH_RSS") != "1" {
		t.Skip("set RUYI_BENCH_RSS=1 to run the long-session RSS benchmark")
	}
	events := 10000
	if v := os.Getenv("RUYI_BENCH_LONG_RSS_EVENTS"); v != "" {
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
	sid := "ses_long_rss"
	if _, err := store.OpenSession(sid, []string{t.TempDir()}, "real"); err != nil {
		t.Fatal(err)
	}
	srv := New(Options{Store: store})

	runtime.GC()
	base := processCurrentRSSBytes()
	const batchSize = 100
	for start := 0; start < events; start += batchSize {
		end := start + batchSize
		if end > events {
			end = events
		}
		batch := make([]eventstore.EventInput, 0, end-start)
		for i := start; i < end; i++ {
			text := fmt.Sprintf("seeded message %d payload payload payload", i)
			if i%100 == 0 {
				text += " needle"
			}
			batch = append(batch, eventstore.EventInput{
				Type: "assistant/message",
				Time: int64(1700000000000 + i),
				Data: map[string]any{
					"message": map[string]any{
						"id":   fmt.Sprintf("msg_long_%d", i),
						"role": "assistant",
						"content": []map[string]any{{
							"type": "text",
							"text": text,
						}},
					},
				},
			})
		}
		if _, err := store.Append(sid, batch); err != nil {
			t.Fatal(err)
		}
	}
	runtime.GC()
	afterAppend := processCurrentRSSBytes()

	_ = srv.computeSessionSummary(sid, 0)
	_, _, _ = srv.collectSessionMetrics(sid)
	_, _, _ = store.ReadPage(sid, -1, -1, 200)
	_, _ = store.SearchSessionMessagesPage("needle", eventstore.SearchSessionOptions{Limit: 20})
	runtime.GC()
	afterReads := processCurrentRSSBytes()

	appendDeltaMB := float64(int64(afterAppend)-int64(base)) / (1024 * 1024)
	readsDeltaMB := float64(int64(afterReads)-int64(afterAppend)) / (1024 * 1024)
	fmt.Printf("HOST_LONG_SESSION_RSS events=%d baseBytes=%d afterAppendBytes=%d afterReadsBytes=%d appendDeltaMB=%.2f readsDeltaMB=%.2f\n",
		events, base, afterAppend, afterReads, appendDeltaMB, readsDeltaMB)
	runtime.KeepAlive(srv)
}
