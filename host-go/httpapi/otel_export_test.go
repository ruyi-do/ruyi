package httpapi

import (
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"ruyi.local/host/eventstore"
)

type otelTestRequest struct {
	method      string
	contentType string
	headers     http.Header
	body        []byte
}

type otelTestCollector struct {
	mu       sync.Mutex
	requests []otelTestRequest
	statuses []int
}

func (c *otelTestCollector) handler(w http.ResponseWriter, r *http.Request) {
	body, _ := io.ReadAll(r.Body)
	c.mu.Lock()
	c.requests = append(c.requests, otelTestRequest{
		method:      r.Method,
		contentType: r.Header.Get("Content-Type"),
		headers:     r.Header.Clone(),
		body:        body,
	})
	idx := len(c.requests) - 1
	status := http.StatusOK
	if idx < len(c.statuses) {
		status = c.statuses[idx]
	}
	c.mu.Unlock()
	w.WriteHeader(status)
}

func (c *otelTestCollector) snapshot() []otelTestRequest {
	c.mu.Lock()
	defer c.mu.Unlock()
	return append([]otelTestRequest(nil), c.requests...)
}

func openOTelTestSession(t *testing.T, store *eventstore.Store, sessionID string) {
	t.Helper()
	if _, err := store.OpenSession(sessionID, []string{t.TempDir()}, "real"); err != nil {
		t.Fatalf("open session: %v", err)
	}
}

func appendOTelTestTurn(t *testing.T, store *eventstore.Store, sessionID string, turn int, reason string) {
	t.Helper()
	if _, err := store.Append(sessionID, []eventstore.EventInput{
		{Type: "turn/start", Data: map[string]any{"turn": turn}, Time: 1000},
		{Type: "step/start", Data: map[string]any{"turn": turn, "step": 1}, Time: 1010},
		{Type: "step/end", Data: map[string]any{"turn": turn, "step": 1}, Time: 1020},
		{Type: "turn/end", Data: map[string]any{"turn": turn, "reason": reason}, Time: 1030},
	}); err != nil {
		t.Fatalf("append turn %d: %v", turn, err)
	}
}

func decodeOTelTestSpans(t *testing.T, body []byte) []otelSpan {
	t.Helper()
	var doc otelTraceExport
	if err := json.Unmarshal(body, &doc); err != nil {
		t.Fatalf("decode OTLP payload: %v", err)
	}
	if len(doc.ResourceSpans) != 1 || len(doc.ResourceSpans[0].ScopeSpans) != 1 {
		t.Fatalf("unexpected resourceSpans: %+v", doc)
	}
	return doc.ResourceSpans[0].ScopeSpans[0].Spans
}

func findOTelTestSpan(spans []otelSpan, name string) (otelSpan, bool) {
	for _, span := range spans {
		if span.Name == name {
			return span, true
		}
	}
	return otelSpan{}, false
}

func TestExportPendingOTelPostsCompletedTurnsOnce(t *testing.T) {
	store := openTestStore(t)
	openOTelTestSession(t, store, "ses_push")
	const hostToken = "host-token-for-otel-test"
	const secretKey = "sk-abcdefghijklmnop1234"
	appendOTelTestTurn(t, store, "ses_push", 1, "completed "+hostToken+" "+secretKey)

	collector := &otelTestCollector{}
	ts := httptest.NewServer(http.HandlerFunc(collector.handler))
	defer ts.Close()

	srv := New(Options{
		Store:       store,
		ClientToken: hostToken,
		OTelHeaders: map[string]string{
			"Authorization": "Bearer collector-token",
			"X-Scope-OrgID": "ruyi-test",
		},
	})

	if posted := srv.ExportPendingOTel(context.Background(), ts.URL); posted != 1 {
		t.Fatalf("expected 1 posted session, got %d", posted)
	}
	reqs := collector.snapshot()
	if len(reqs) != 1 {
		t.Fatalf("expected 1 collector request, got %d", len(reqs))
	}
	req := reqs[0]
	if req.method != http.MethodPost {
		t.Fatalf("expected POST, got %s", req.method)
	}
	if req.contentType != "application/json" {
		t.Fatalf("expected Content-Type application/json, got %q", req.contentType)
	}
	if got := req.headers.Get("Authorization"); got != "Bearer collector-token" {
		t.Fatalf("expected configured Authorization header, got %q", got)
	}
	if got := req.headers.Get("X-Scope-OrgID"); got != "ruyi-test" {
		t.Fatalf("expected configured X-Scope-OrgID header, got %q", got)
	}
	if strings.Contains(string(req.body), hostToken) || strings.Contains(string(req.body), secretKey) {
		t.Fatalf("posted OTLP payload leaked secrets: %s", req.body)
	}
	if !strings.Contains(string(req.body), redactedPlaceholder) {
		t.Fatalf("expected %s marker in posted OTLP payload: %s", redactedPlaceholder, req.body)
	}
	spans := decodeOTelTestSpans(t, req.body)
	if len(spans) != 2 {
		t.Fatalf("expected turn and step spans, got %d", len(spans))
	}
	turn1, ok := findOTelTestSpan(spans, "turn.1")
	if !ok {
		t.Fatalf("missing turn.1 span: %+v", spans)
	}
	step1, ok := findOTelTestSpan(spans, "turn.1.step.1")
	if !ok {
		t.Fatalf("missing turn.1.step.1 span: %+v", spans)
	}
	if len(turn1.TraceID) != 32 || step1.ParentSpanID != turn1.SpanID {
		t.Fatalf("unexpected trace/span shape: turn=%+v step=%+v", turn1, step1)
	}

	if posted := srv.ExportPendingOTel(context.Background(), ts.URL); posted != 0 {
		t.Fatalf("expected 0 posted when no new turn ended, got %d", posted)
	}
	if len(collector.snapshot()) != 1 {
		t.Fatalf("expected no extra request without a new completed turn")
	}

	appendOTelTestTurn(t, store, "ses_push", 2, "completed")
	if posted := srv.ExportPendingOTel(context.Background(), ts.URL); posted != 1 {
		t.Fatalf("expected second completed turn to post, got %d", posted)
	}
	reqs = collector.snapshot()
	if len(reqs) != 2 {
		t.Fatalf("expected 2 collector requests, got %d", len(reqs))
	}
	spans2 := decodeOTelTestSpans(t, reqs[1].body)
	if len(spans2) != 4 {
		t.Fatalf("expected full trace repost with 4 spans, got %d", len(spans2))
	}
	turn1Again, ok := findOTelTestSpan(spans2, "turn.1")
	if !ok {
		t.Fatalf("missing turn.1 span on repost")
	}
	turn2, ok := findOTelTestSpan(spans2, "turn.2")
	if !ok {
		t.Fatalf("missing turn.2 span on repost")
	}
	if turn1Again.TraceID != turn1.TraceID || turn1Again.SpanID != turn1.SpanID {
		t.Fatalf("expected deterministic ids for turn.1 across reposts: first=%+v again=%+v", turn1, turn1Again)
	}
	if turn2.TraceID != turn1.TraceID || turn2.SpanID == turn1.SpanID {
		t.Fatalf("unexpected turn.2 ids: turn1=%+v turn2=%+v", turn1, turn2)
	}

	if posted := srv.ExportPendingOTel(context.Background(), ts.URL); posted != 0 {
		t.Fatalf("expected 0 posted after second turn exported, got %d", posted)
	}
	if len(collector.snapshot()) != 2 {
		t.Fatalf("expected no extra request after second turn exported")
	}
}

func TestExportPendingOTelExportsTurnEndAtSeqZero(t *testing.T) {
	store := openTestStore(t)
	openOTelTestSession(t, store, "ses_seq0")
	if _, err := store.Append("ses_seq0", []eventstore.EventInput{
		{Type: "turn/end", Data: map[string]any{"turn": 1, "reason": "completed"}, Time: 1000},
	}); err != nil {
		t.Fatalf("append turn/end at seq 0: %v", err)
	}
	collector := &otelTestCollector{}
	ts := httptest.NewServer(http.HandlerFunc(collector.handler))
	defer ts.Close()
	srv := New(Options{Store: store})

	if posted := srv.ExportPendingOTel(context.Background(), ts.URL); posted != 1 {
		t.Fatalf("expected turn/end at seq 0 to be exported, got %d", posted)
	}
	spans := decodeOTelTestSpans(t, collector.snapshot()[0].body)
	if len(spans) != 1 || spans[0].Name != "turn.1" {
		t.Fatalf("expected single turn.1 span, got %+v", spans)
	}
	if posted := srv.ExportPendingOTel(context.Background(), ts.URL); posted != 0 {
		t.Fatalf("expected 0 posted after exporting seq 0, got %d", posted)
	}
}

func TestExportPendingOTelRetriesAfterFailure(t *testing.T) {
	store := openTestStore(t)
	openOTelTestSession(t, store, "ses_retry")
	appendOTelTestTurn(t, store, "ses_retry", 1, "completed")
	collector := &otelTestCollector{statuses: []int{http.StatusInternalServerError}}
	ts := httptest.NewServer(http.HandlerFunc(collector.handler))
	defer ts.Close()
	srv := New(Options{Store: store})

	if posted := srv.ExportPendingOTel(context.Background(), ts.URL); posted != 0 {
		t.Fatalf("failed POST must not count as posted, got %d", posted)
	}
	if posted := srv.ExportPendingOTel(context.Background(), ts.URL); posted != 1 {
		t.Fatalf("retry after failed POST should post once, got %d", posted)
	}
	reqs := collector.snapshot()
	if len(reqs) != 2 {
		t.Fatalf("expected 2 collector attempts, got %d", len(reqs))
	}
	if string(reqs[0].body) != string(reqs[1].body) {
		t.Fatalf("retry payload changed between attempts")
	}
	if posted := srv.ExportPendingOTel(context.Background(), ts.URL); posted != 0 {
		t.Fatalf("expected 0 posted after successful retry, got %d", posted)
	}
	if len(collector.snapshot()) != 2 {
		t.Fatalf("expected no request after successful retry")
	}
}

func TestExportPendingOTelIgnoresEmptyEndpointAndIncompleteTurns(t *testing.T) {
	store := openTestStore(t)
	openOTelTestSession(t, store, "ses_pending")
	if _, err := store.Append("ses_pending", []eventstore.EventInput{
		{Type: "turn/start", Data: map[string]any{"turn": 1}, Time: 1000},
		{Type: "step/start", Data: map[string]any{"turn": 1, "step": 1}, Time: 1010},
	}); err != nil {
		t.Fatalf("append incomplete turn: %v", err)
	}
	collector := &otelTestCollector{}
	ts := httptest.NewServer(http.HandlerFunc(collector.handler))
	defer ts.Close()
	srv := New(Options{Store: store})

	if posted := srv.ExportPendingOTel(context.Background(), ""); posted != 0 {
		t.Fatalf("empty endpoint must be a no-op, got %d", posted)
	}
	if posted := srv.ExportPendingOTel(context.Background(), "   "); posted != 0 {
		t.Fatalf("blank endpoint must be a no-op, got %d", posted)
	}
	if posted := srv.ExportPendingOTel(context.Background(), "ftp://collector.example/v1/traces"); posted != 0 {
		t.Fatalf("non-http(s) endpoint must be a no-op, got %d", posted)
	}
	srv.StartOTelExporter(context.Background(), "", time.Millisecond)
	if posted := srv.ExportPendingOTel(context.Background(), ts.URL); posted != 0 {
		t.Fatalf("turn without turn/end must not post, got %d", posted)
	}
	if len(collector.snapshot()) != 0 {
		t.Fatalf("expected no collector request for incomplete turn")
	}
	if _, err := store.Append("ses_pending", []eventstore.EventInput{
		{Type: "step/end", Data: map[string]any{"turn": 1, "step": 1}, Time: 1020},
		{Type: "turn/end", Data: map[string]any{"turn": 1, "reason": "completed"}, Time: 1030},
	}); err != nil {
		t.Fatalf("append turn completion: %v", err)
	}
	if posted := srv.ExportPendingOTel(context.Background(), ts.URL); posted != 1 {
		t.Fatalf("completed turn should post once, got %d", posted)
	}
	spans := decodeOTelTestSpans(t, collector.snapshot()[0].body)
	if len(spans) != 2 {
		t.Fatalf("expected turn and step spans, got %d", len(spans))
	}
}

func TestExportPendingOTelConcurrentCallsPostOnce(t *testing.T) {
	store := openTestStore(t)
	openOTelTestSession(t, store, "ses_parallel")
	appendOTelTestTurn(t, store, "ses_parallel", 1, "completed")
	collector := &otelTestCollector{}
	ts := httptest.NewServer(http.HandlerFunc(collector.handler))
	defer ts.Close()
	srv := New(Options{Store: store})

	counts := make([]int, 4)
	var wg sync.WaitGroup
	for i := range counts {
		wg.Add(1)
		go func(i int) {
			defer wg.Done()
			counts[i] = srv.ExportPendingOTel(context.Background(), ts.URL)
		}(i)
	}
	wg.Wait()
	total := 0
	for _, n := range counts {
		total += n
	}
	if total != 1 {
		t.Fatalf("concurrent calls should post the session exactly once, got %v", counts)
	}
	if len(collector.snapshot()) != 1 {
		t.Fatalf("expected 1 collector request, got %d", len(collector.snapshot()))
	}
}

func TestStartOTelExporterTicksAndStops(t *testing.T) {
	store := openTestStore(t)
	openOTelTestSession(t, store, "ses_tick")
	appendOTelTestTurn(t, store, "ses_tick", 1, "completed")
	collector := &otelTestCollector{}
	ts := httptest.NewServer(http.HandlerFunc(collector.handler))
	defer ts.Close()
	srv := New(Options{Store: store})
	ctx, cancel := context.WithCancel(context.Background())
	srv.StartOTelExporter(ctx, ts.URL, 5*time.Millisecond)
	deadline := time.Now().Add(2 * time.Second)
	for len(collector.snapshot()) == 0 {
		if time.Now().After(deadline) {
			cancel()
			t.Fatal("otel exporter loop did not post completed turn")
		}
		time.Sleep(5 * time.Millisecond)
	}
	cancel()
	time.Sleep(50 * time.Millisecond)
	before := len(collector.snapshot())
	appendOTelTestTurn(t, store, "ses_tick", 2, "completed")
	time.Sleep(80 * time.Millisecond)
	if after := len(collector.snapshot()); after != before {
		t.Fatalf("exporter kept posting after context cancel: before=%d after=%d", before, after)
	}
}

func TestOTelWatermarkPersistsAcrossRestart(t *testing.T) {
	wmPath := filepath.Join(t.TempDir(), "otel-watermarks.json")
	in := map[string]int{"ses_a": 12, "ses_b": 4}
	saveOTelWatermarks(wmPath, in)
	loaded := loadOTelWatermarks(wmPath)
	if loaded["ses_a"] != 12 || loaded["ses_b"] != 4 {
		t.Fatalf("loaded watermarks = %+v, want %+v", loaded, in)
	}
}
