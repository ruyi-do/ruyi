package ehabi

import (
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"
)

// TestRealBloodKernelSubagentCancellationPropagates pins that cancelling an
// in-flight child model request surfaces as a CANCELLED subagent outcome, stops
// the parent loop instead of issuing another model round, and ends the turn as
// cancelled.
func TestRealBloodKernelSubagentCancellationPropagates(t *testing.T) {
	childStarted := make(chan struct{})
	var childOnce sync.Once
	var mu sync.Mutex
	parentBodies := []string{}
	childBodies := []string{}

	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		raw, _ := io.ReadAll(r.Body)
		body := string(raw)
		if strings.Contains(body, "read-only research subagent") {
			mu.Lock()
			childBodies = append(childBodies, body)
			mu.Unlock()
			childOnce.Do(func() { close(childStarted) })
			select {
			case <-r.Context().Done():
			case <-time.After(5 * time.Second):
				w.WriteHeader(http.StatusGatewayTimeout)
			}
			return
		}
		mu.Lock()
		parentBodies = append(parentBodies, body)
		round := len(parentBodies) - 1
		mu.Unlock()
		w.Header().Set("Content-Type", "text/event-stream")
		flusher, _ := w.(http.Flusher)
		var chunks []string
		if round == 0 {
			chunks = sseToolCallChunks([][3]string{{"c1", "subagent", `{"task":"hang until cancelled","maxSteps":3}`}})
		} else {
			chunks = subagentApprovalTextChunks("unexpected parent continuation after cancel")
		}
		for _, c := range chunks {
			fmt.Fprint(w, c)
			flusher.Flush()
		}
	}))
	defer ts.Close()

	sessionID := "ses_subagent_cancel_live"
	store, sm, _ := liveKernelWriteApprovalSession(t, sessionID, ts, nil)
	if _, _, err := store.AdmitInput(sessionID, "steer", "prompt", "prompt-sub-cancel", map[string]string{"text": "delegate then cancel"}); err != nil {
		t.Fatal(err)
	}

	select {
	case <-childStarted:
	case <-time.After(5 * time.Second):
		t.Fatal("child model request never started")
	}
	if n := sm.CancelActive(sessionID); n == 0 {
		t.Fatal("CancelActive signalled no in-flight effects")
	}

	evs := driveWriteApprovalTurn(t, store, sm, sessionID, func(p PendingApprovalInfo, _ int) {
		t.Fatalf("unexpected approval during cancellation test: %+v", p)
	})

	completed := subagentEventMaps(t, evs, "subagent/completed")
	if len(completed) != 1 {
		t.Fatalf("subagent/completed = %+v, want 1 event", completed)
	}
	if completed[0]["ok"] != false || completed[0]["code"] != "CANCELLED" {
		t.Fatalf("subagent/completed = %+v, want ok=false code=CANCELLED", completed[0])
	}
	var turnReason string
	for _, ev := range evs {
		if ev.Type != "turn/end" {
			continue
		}
		var data map[string]any
		if err := json.Unmarshal(ev.Data, &data); err != nil {
			t.Fatal(err)
		}
		turnReason = fmt.Sprint(data["reason"])
	}
	if turnReason != "cancelled" {
		t.Fatalf("turn/end reason = %q, want cancelled", turnReason)
	}
	sawCancelledTool := false
	for _, data := range subagentEventMaps(t, evs, "tool/result") {
		if data["callId"] != "c1" {
			continue
		}
		if errObj, _ := data["error"].(map[string]any); errObj != nil && errObj["code"] == "CANCELLED" {
			sawCancelledTool = true
		}
	}
	if !sawCancelledTool {
		t.Fatalf("parent tool/result missing CANCELLED error: %+v", subagentEventMaps(t, evs, "tool/result"))
	}
	mu.Lock()
	defer mu.Unlock()
	if len(parentBodies) != 1 {
		t.Fatalf("parent model rounds = %d, want 1 (must not continue after child cancellation)", len(parentBodies))
	}
	if len(childBodies) != 1 {
		t.Fatalf("child model rounds = %d, want 1", len(childBodies))
	}
}
