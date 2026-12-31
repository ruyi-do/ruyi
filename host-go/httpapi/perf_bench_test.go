package httpapi

import (
	"bufio"
	"context"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"ruyi.local/host/ehabi"
	"ruyi.local/host/eventstore"
	"ruyi.local/host/jobs"
)

func openBenchStore(b *testing.B) *eventstore.Store {
	b.Helper()
	st, err := eventstore.Open(":memory:")
	if err != nil {
		b.Fatal(err)
	}
	b.Cleanup(func() { _ = st.Close() })
	return st
}

func BenchmarkComputeSessionSummaryIncremental(b *testing.B) {
	store := openBenchStore(b)
	const sid = "ses_bench_sum"
	if _, err := store.OpenSession(sid, []string{b.TempDir()}, "real"); err != nil {
		b.Fatal(err)
	}
	seed := make([]eventstore.EventInput, 0, 1000)
	for i := 0; i < 1000; i++ {
		seed = append(seed, eventstore.EventInput{
			Type: "assistant/message",
			Data: map[string]any{"text": "msg", "i": i},
			Time: int64(1000 + i),
		})
	}
	if _, err := store.Append(sid, seed); err != nil {
		b.Fatal(err)
	}
	srv := New(Options{Store: store})
	_ = srv.computeSessionSummary(sid, 0)

	b.ResetTimer()
	b.ReportAllocs()
	for i := 0; i < b.N; i++ {
		if _, err := store.Append(sid, []eventstore.EventInput{{
			Type: "turn/start",
			Data: map[string]any{"turn": i},
			Time: int64(2000 + i),
		}}); err != nil {
			b.Fatal(err)
		}
		_ = srv.computeSessionSummary(sid, 0)
	}
}

func BenchmarkJobOutputStreamLatency(b *testing.B) {
	store := openBenchStore(b)
	const sid = "ses_bench_job"
	if _, err := store.OpenSession(sid, []string{b.TempDir()}, "real"); err != nil {
		b.Fatal(err)
	}
	jm := jobs.NewManager()
	srv := New(Options{Store: store, Jobs: jm, DefaultRoots: []string{b.TempDir()}})
	ts := httptest.NewServer(srv)
	defer ts.Close()

	job, err := jm.Register("job_bench", sid, "shell", 12345, &nopWriteCloser{})
	if err != nil {
		b.Fatal(err)
	}
	defer jm.MarkDone("job_bench", 0)

	resp, err := http.Get(fmt.Sprintf("%s/sessions/%s/jobs/job_bench/output/stream?offset=0", ts.URL, sid))
	if err != nil {
		b.Fatal(err)
	}
	defer resp.Body.Close()

	sc := bufio.NewScanner(resp.Body)
	lines := make(chan string, 256)
	go func() {
		for sc.Scan() {
			lines <- sc.Text()
		}
		close(lines)
	}()

	// Warm up one message to ensure the server goroutine is in its wait loop.
	job.AppendOutput([]byte("warmup\n"), 1<<20)
	for line := range lines {
		if strings.HasPrefix(line, "data:") && strings.Contains(line, "warmup") {
			break
		}
	}

	b.ResetTimer()
	for i := 0; i < b.N; i++ {
		marker := fmt.Sprintf("chunk-%d", i)
		job.AppendOutput([]byte(marker+"\n"), 1<<20)
		for line := range lines {
			if strings.HasPrefix(line, "data:") && strings.Contains(line, marker) {
				break
			}
		}
	}
}

func BenchmarkHandleStreamDeltaBurst(b *testing.B) {
	store := openBenchStore(b)
	const sid = "ses_bench_delta"
	if _, err := store.OpenSession(sid, []string{b.TempDir()}, "real"); err != nil {
		b.Fatal(err)
	}
	mgr := ehabi.NewSessionManager(store, nil, nil, "", "")
	srv := New(Options{Store: store, Sessions: mgr})

	const burst = 50
	b.ResetTimer()
	b.ReportAllocs()
	var totalFrames int64
	var totalBytes int64
	for i := 0; i < b.N; i++ {
		ctx, cancel := context.WithCancel(context.Background())
		req := httptest.NewRequest(http.MethodGet, "/sessions/"+sid+"/stream?after=-1", nil).WithContext(ctx)
		w := httptest.NewRecorder()
		done := make(chan struct{})
		go func() {
			srv.ServeHTTP(w, req)
			close(done)
		}()
		time.Sleep(5 * time.Millisecond)
		for j := 0; j < burst; j++ {
			mgr.EmitStream(sid, "eff_1", "text-delta", "tok ")
		}
		time.Sleep(25 * time.Millisecond)
		cancel()
		<-done
		body := w.Body.String()
		totalFrames += int64(strings.Count(body, "event: stream.delta"))
		totalBytes += int64(len(body))
	}
	b.ReportMetric(float64(totalFrames)/float64(b.N), "frames/op")
	b.ReportMetric(float64(totalBytes)/float64(b.N), "bytes/op")
}

func BenchmarkGetEventsPage(b *testing.B) {
	store := openBenchStore(b)
	const sid = "ses_bench_events"
	if _, err := store.OpenSession(sid, []string{b.TempDir()}, "real"); err != nil {
		b.Fatal(err)
	}
	seed := make([]eventstore.EventInput, 0, 1000)
	for i := 0; i < 1000; i++ {
		seed = append(seed, eventstore.EventInput{
			Type: "assistant/message",
			Data: map[string]any{"text": "payload line for pagination benchmark", "i": i},
			Time: int64(1000 + i),
		})
	}
	if _, err := store.Append(sid, seed); err != nil {
		b.Fatal(err)
	}
	srv := New(Options{Store: store})

	for _, tc := range []struct {
		name string
		path string
	}{
		{"Unbounded1000", "/sessions/" + sid + "/events?after=-1"},
		{"Latest50", "/sessions/" + sid + "/events?before=1000&limit=50"},
	} {
		b.Run(tc.name, func(b *testing.B) {
			b.ReportAllocs()
			var bytesOut int64
			for i := 0; i < b.N; i++ {
				w := httptest.NewRecorder()
				srv.ServeHTTP(w, httptest.NewRequest(http.MethodGet, tc.path, nil))
				if w.Code != http.StatusOK {
					b.Fatalf("status=%d", w.Code)
				}
				bytesOut += int64(w.Body.Len())
			}
			b.ReportMetric(float64(bytesOut)/float64(b.N), "resp-bytes/op")
		})
	}
}

func BenchmarkStreamReplayHistory(b *testing.B) {
	store := openBenchStore(b)
	const sid = "ses_bench_replay"
	if _, err := store.OpenSession(sid, []string{b.TempDir()}, "real"); err != nil {
		b.Fatal(err)
	}
	pad := strings.Repeat("x", 256)
	seed := make([]eventstore.EventInput, 0, 5000)
	for i := 0; i < 5000; i++ {
		seed = append(seed, eventstore.EventInput{
			Type: "assistant/message",
			Data: map[string]any{"text": pad, "i": i},
			Time: int64(1000 + i),
		})
	}
	if _, err := store.Append(sid, seed); err != nil {
		b.Fatal(err)
	}
	srv := New(Options{Store: store})
	ts := httptest.NewServer(srv)
	defer ts.Close()
	target := fmt.Sprintf("%s/sessions/%s/stream?after=-1", ts.URL, sid)
	b.ResetTimer()
	b.ReportAllocs()
	for i := 0; i < b.N; i++ {
		ctx, cancel := context.WithCancel(context.Background())
		req, err := http.NewRequestWithContext(ctx, http.MethodGet, target, nil)
		if err != nil {
			b.Fatal(err)
		}
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			b.Fatal(err)
		}
		br := bufio.NewReader(resp.Body)
		for {
			line, err := br.ReadString('\n')
			if err != nil {
				b.Fatalf("read replay: %v", err)
			}
			if strings.HasPrefix(line, "id: 4999") {
				break
			}
		}
		cancel()
		resp.Body.Close()
	}
}
