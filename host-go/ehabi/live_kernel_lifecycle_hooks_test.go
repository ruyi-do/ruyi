package ehabi

import (
	"encoding/json"
	"fmt"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"ruyi.local/host/eventstore"
)

// TestRealBloodKernelStopHookContinuationLive pins the stop hook against the
// real Blood kernel: the stop hook blocks the first completion, the host admits
// a queued stop-hook continuation, and the second stop hook receives
// stopHookActive=true and lets the turn finish.
func TestRealBloodKernelStopHookContinuationLive(t *testing.T) {
	kernelBin := filepath.Join("..", "..", ".probe-out", "ruyi_kernel")
	if _, err := os.Stat(kernelBin); err != nil {
		t.Skipf("ruyi_kernel not built at %s; skipping live lifecycle hooks test", kernelBin)
	}
	var modelCalls atomic.Int32
	h := startLiveKernelHarness(t, "ses_lifecycle_hooks_live", kernelBin, func(h *liveKernelHarness, round int, w http.ResponseWriter, flusher http.Flusher) {
		modelCalls.Add(1)
		writeSSEChunks(w, flusher, finalStopChunks())
	})

	ruyiHome := os.Getenv("RUYI_HOME")
	if err := os.MkdirAll(ruyiHome, 0o700); err != nil {
		t.Fatal(err)
	}
	hooksJSON := `{"hooks":[{"event":"stop","command":"cat >> stop-payloads.jsonl; printf '\\n' >> stop-payloads.jsonl; if grep -q '\"stopHookActive\":true' stop-payloads.jsonl; then exit 0; fi; printf 'continue with verification'; exit 1"}]}`
	if err := os.WriteFile(filepath.Join(ruyiHome, "hooks.json"), []byte(hooksJSON), 0o600); err != nil {
		t.Fatal(err)
	}

	if _, _, err := h.store.AdmitInput(h.sessionID, "steer", "prompt", "lifecycle-1", map[string]string{"text": "finish the task"}); err != nil {
		t.Fatal(err)
	}
	deadline := time.Now().Add(12 * time.Second)
	var evs []eventstore.Event
	for time.Now().Before(deadline) {
		evs, _ = h.store.ReadAfter(h.sessionID, -1)
		ends := 0
		for _, ev := range evs {
			if ev.Type == "turn/end" {
				ends++
			}
		}
		if ends >= 2 {
			break
		}
		time.Sleep(25 * time.Millisecond)
	}
	if len(evs) == 0 {
		t.Fatal("no events persisted by live kernel")
	}
	turnStarts, turnEnds, stopHookMessages := 0, 0, 0
	for _, ev := range evs {
		var data map[string]any
		_ = json.Unmarshal(ev.Data, &data)
		switch ev.Type {
		case "turn/start":
			turnStarts++
		case "turn/end":
			turnEnds++
		case "user/message":
			src, _ := data["source"].(map[string]any)
			if src == nil || src["kind"] != "stop-hook" {
				continue
			}
			if !strings.Contains(fmt.Sprint(data["content"]), "continue with verification") {
				t.Fatalf("stop-hook user message content = %+v", data["content"])
			}
			stopHookMessages++
		}
	}
	if turnStarts != 2 || turnEnds != 2 {
		t.Fatalf("expected 2 turns after stop-hook continuation, got turnStarts=%d turnEnds=%d events=%d", turnStarts, turnEnds, len(evs))
	}
	if stopHookMessages != 1 {
		t.Fatalf("expected 1 stop-hook continuation user message, got %d", stopHookMessages)
	}
	if modelCalls.Load() != 2 {
		t.Fatalf("expected 2 model calls, got %d", modelCalls.Load())
	}
	var raw []byte
	var lines []string
	stopDeadline := time.Now().Add(3 * time.Second)
	for time.Now().Before(stopDeadline) {
		data, err := os.ReadFile(filepath.Join(h.root, "stop-payloads.jsonl"))
		if err == nil {
			raw = data
			lines = strings.Split(strings.TrimSpace(string(raw)), "\n")
			if len(lines) >= 2 {
				break
			}
		}
		time.Sleep(20 * time.Millisecond)
	}
	if len(lines) != 2 {
		t.Fatalf("expected 2 stop hook invocations, got %d: %q", len(lines), string(raw))
	}
	if !strings.Contains(lines[1], `"stopHookActive":true`) {
		t.Fatalf("second stop hook payload must report stopHookActive=true: %s", lines[1])
	}
}
