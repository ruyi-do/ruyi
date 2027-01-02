package httpapi

import (
	"context"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"ruyi.local/host/eventstore"
)

func TestHandleStreamReplaysLongHistoryInBatches(t *testing.T) {
	store := openTestStore(t)
	const sid = "ses_stream_replay_long"
	if _, err := store.OpenSession(sid, []string{t.TempDir()}, "real"); err != nil {
		t.Fatal(err)
	}
	const total = 240
	pad := strings.Repeat("x", 1024)
	inputs := make([]eventstore.EventInput, 0, total)
	for i := 0; i < total; i++ {
		inputs = append(inputs, eventstore.EventInput{
			Type: "assistant/message",
			Data: map[string]any{"text": fmt.Sprintf("%d:%s", i, pad)},
			Time: int64(1000 + i),
		})
	}
	if _, err := store.Append(sid, inputs); err != nil {
		t.Fatal(err)
	}
	srv := New(Options{Store: store})

	ctx, cancel := context.WithTimeout(context.Background(), 100*time.Millisecond)
	defer cancel()
	w := httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/sessions/"+sid+"/stream?after=-1", nil).WithContext(ctx))
	body := w.Body.String()
	if w.Code != http.StatusOK {
		t.Fatalf("status=%d body=%s", w.Code, body)
	}
	last := -1
	for i := 0; i < total; i++ {
		marker := fmt.Sprintf("id: %d\nevent: session.event\ndata: ", i)
		idx := strings.Index(body, marker)
		if idx < 0 {
			t.Fatalf("missing replay frame for seq %d", i)
		}
		if idx <= last {
			t.Fatalf("replay frame %d out of order", i)
		}
		last = idx
	}

	// Resuming from a cursor only replays the tail.
	ctx2, cancel2 := context.WithTimeout(context.Background(), 50*time.Millisecond)
	defer cancel2()
	w2 := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodGet, fmt.Sprintf("/sessions/%s/stream?after=%d", sid, total-2), nil).WithContext(ctx2)
	srv.ServeHTTP(w2, req)
	tail := w2.Body.String()
	if !strings.Contains(tail, fmt.Sprintf("id: %d\nevent: session.event\ndata: ", total-1)) {
		t.Fatalf("tail replay missing last event: %s", tail)
	}
	if strings.Contains(tail, fmt.Sprintf("id: %d\nevent: session.event\n", 0)) {
		t.Fatalf("tail replay should not include seq 0")
	}
}
