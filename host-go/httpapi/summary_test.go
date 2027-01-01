package httpapi

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"ruyi.local/host/ehabi"
	"ruyi.local/host/eventstore"
)

func TestComputeSessionSummaryIncrementalAndReset(t *testing.T) {
	store := openTestStore(t)
	const sid = "ses_sum_inc"
	if _, err := store.OpenSession(sid, []string{t.TempDir()}, "real"); err != nil {
		t.Fatal(err)
	}
	srv := New(Options{Store: store})

	// Initial empty state.
	got := srv.computeSessionSummary(sid, 0)
	if got.LastSeq != -1 || got.TurnRunning || got.PendingApprovals != 0 || got.PendingQuestions != 0 {
		t.Fatalf("unexpected empty summary: %+v", got)
	}

	// Append turn/start, two approvals, and one question.
	if _, err := store.Append(sid, []eventstore.EventInput{
		{Type: "turn/start", Data: map[string]any{}, Time: 100},
		{Type: "approval/asked", Data: map[string]any{"approvalId": "ap_1"}, Time: 101},
		{Type: "approval/asked", Data: map[string]any{"approvalId": "ap_2"}, Time: 102},
		{Type: "question/asked", Data: map[string]any{"questionId": "q_1"}, Time: 103},
	}); err != nil {
		t.Fatal(err)
	}
	got = srv.computeSessionSummary(sid, 0)
	if !got.TurnRunning || got.PendingApprovals != 2 || got.PendingQuestions != 1 || got.LastSeq != 3 || got.UpdatedAt < 103 {
		t.Fatalf("unexpected active summary: %+v", got)
	}

	// Incremental update: decide one approval, answer question, record failure.
	if _, err := store.Append(sid, []eventstore.EventInput{
		{Type: "approval/decided", Data: map[string]any{"approvalId": "ap_1"}, Time: 110},
		{Type: "question/answered", Data: map[string]any{"questionId": "q_1"}, Time: 111},
		{Type: "assistant/attempt", Data: map[string]any{"failure": map[string]any{"code": "RATE_LIMIT", "message": "slow down"}}, Time: 112},
	}); err != nil {
		t.Fatal(err)
	}
	got = srv.computeSessionSummary(sid, 0)
	if !got.TurnRunning || got.PendingApprovals != 1 || got.PendingQuestions != 0 || got.LastError != "RATE_LIMIT: slow down" || got.LastSeq != 6 {
		t.Fatalf("unexpected incremental summary: %+v", got)
	}

	// Incremental update: assistant/message clears error, turn/end stops turn.
	if _, err := store.Append(sid, []eventstore.EventInput{
		{Type: "assistant/message", Data: map[string]any{"text": "ok"}, Time: 120},
		{Type: "turn/end", Data: map[string]any{}, Time: 121},
	}); err != nil {
		t.Fatal(err)
	}
	got = srv.computeSessionSummary(sid, 0)
	if got.TurnRunning || got.LastError != "" || got.PendingApprovals != 1 || got.LastSeq != 8 {
		t.Fatalf("unexpected completed summary: %+v", got)
	}

	// Delete and recreate session with the same ID -> cache must reset rather than keep stale counts.
	if err := store.DeleteSession(sid); err != nil {
		t.Fatal(err)
	}
	if _, err := store.OpenSession(sid, []string{t.TempDir()}, "real"); err != nil {
		t.Fatal(err)
	}
	got = srv.computeSessionSummary(sid, 0)
	if got.TurnRunning || got.PendingApprovals != 0 || got.PendingQuestions != 0 || got.LastSeq != -1 {
		t.Fatalf("summary kept stale state after session reset: %+v", got)
	}
}

func TestHandleStreamBatchesAndOrdersDeltas(t *testing.T) {
	store := openTestStore(t)
	const sid = "ses_delta_batch"
	if _, err := store.OpenSession(sid, []string{t.TempDir()}, "real"); err != nil {
		t.Fatal(err)
	}
	mgr := ehabi.NewSessionManager(store, nil, nil, "", "")
	srv := New(Options{Store: store, Sessions: mgr})

	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	w := httptest.NewRecorder()
	done := make(chan struct{})
	go func() {
		srv.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/sessions/"+sid+"/stream?after=-1", nil).WithContext(ctx))
		close(done)
	}()

	time.Sleep(10 * time.Millisecond)
	mgr.EmitStream(sid, "eff_1", "text-delta", "he")
	mgr.EmitStream(sid, "eff_1", "text-delta", "llo ")
	mgr.EmitStream(sid, "eff_1", "text-delta", "world")
	mgr.EmitStream(sid, "eff_1", "reasoning-delta", "why")
	if _, err := store.Append(sid, []eventstore.EventInput{{Type: "turn/end", Data: map[string]any{}}}); err != nil {
		t.Fatal(err)
	}
	time.Sleep(30 * time.Millisecond)
	cancel()
	<-done

	body := w.Body.String()
	textIdx := strings.Index(body, `"text":"hello world"`)
	reasonIdx := strings.Index(body, `"text":"why"`)
	eventIdx := strings.Index(body, "event: session.event")
	if textIdx < 0 || reasonIdx < 0 || eventIdx < 0 {
		t.Fatalf("missing expected SSE frames:\n%s", body)
	}
	if !(textIdx < reasonIdx && reasonIdx < eventIdx) {
		t.Fatalf("expected text delta < reasoning delta < session.event, got text=%d reason=%d event=%d\n%s", textIdx, reasonIdx, eventIdx, body)
	}
}

func TestHandleGetEventsPagination(t *testing.T) {
	store := openTestStore(t)
	const sid = "ses_ev_page"
	if _, err := store.OpenSession(sid, []string{t.TempDir()}, "real"); err != nil {
		t.Fatal(err)
	}
	inputs := make([]eventstore.EventInput, 0, 10)
	for i := 0; i < 10; i++ {
		inputs = append(inputs, eventstore.EventInput{Type: "assistant/message", Data: map[string]any{"i": i}})
	}
	if _, err := store.Append(sid, inputs); err != nil {
		t.Fatal(err)
	}
	srv := New(Options{Store: store})

	getPage := func(query string) ([]eventstore.Event, bool, int) {
		t.Helper()
		w := httptest.NewRecorder()
		srv.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/sessions/"+sid+"/events"+query, nil))
		if w.Code != http.StatusOK {
			return nil, false, w.Code
		}
		var doc struct {
			Events  []eventstore.Event `json:"events"`
			HasMore bool               `json:"hasMore"`
		}
		if err := json.Unmarshal(w.Body.Bytes(), &doc); err != nil {
			t.Fatalf("decode page: %v", err)
		}
		return doc.Events, doc.HasMore, w.Code
	}

	// Default unbounded read stays compatible.
	all, hasMore, code := getPage("?after=-1")
	if code != http.StatusOK || len(all) != 10 || hasMore {
		t.Fatalf("unbounded read failed: code=%d len=%d hasMore=%v", code, len(all), hasMore)
	}

	// Forward page from start.
	fwd, hasMore, code := getPage("?after=-1&limit=3")
	if code != http.StatusOK || len(fwd) != 3 || !hasMore || fwd[0].Seq != 0 || fwd[2].Seq != 2 {
		t.Fatalf("forward page failed: code=%d hasMore=%v events=%+v", code, hasMore, fwd)
	}

	// Backward page before seq 10 returns latest 3 in ascending order.
	tail, hasMore, code := getPage("?before=10&limit=3")
	if code != http.StatusOK || len(tail) != 3 || !hasMore || tail[0].Seq != 7 || tail[2].Seq != 9 {
		t.Fatalf("backward page failed: code=%d hasMore=%v events=%+v", code, hasMore, tail)
	}

	// tail reads the newest events directly without requiring a client cursor.
	latest, hasMore, code := getPage("?tail=3")
	if code != http.StatusOK || len(latest) != 3 || !hasMore || latest[0].Seq != 7 || latest[2].Seq != 9 {
		t.Fatalf("tail read failed: code=%d hasMore=%v events=%+v", code, hasMore, latest)
	}
	fullTail, hasMore, code := getPage("?tail=20")
	if code != http.StatusOK || len(fullTail) != 10 || hasMore || fullTail[0].Seq != 0 || fullTail[9].Seq != 9 {
		t.Fatalf("full tail read failed: code=%d hasMore=%v len=%d", code, hasMore, len(fullTail))
	}

	// Final backward page with after bound sets hasMore=false.
	head, hasMore, code := getPage("?after=4&before=7&limit=3")
	if code != http.StatusOK || len(head) != 2 || hasMore || head[0].Seq != 5 || head[1].Seq != 6 {
		t.Fatalf("bounded page failed: code=%d hasMore=%v events=%+v", code, hasMore, head)
	}

	// Invalid parameters return 400.
	for _, q := range []string{
		"?before=-1", "?limit=0", "?limit=1001",
		"?tail=0", "?tail=1001", "?tail=5&before=3", "?tail=5&after=0",
	} {
		if _, _, code := getPage(q); code != http.StatusBadRequest {
			t.Fatalf("expected 400 for %s, got %d", q, code)
		}
	}
}
