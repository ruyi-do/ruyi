package httpapi

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"ruyi.local/host/blob"
	"ruyi.local/host/ehabi"
	"ruyi.local/host/eventstore"
	"ruyi.local/host/jobs"
	"ruyi.local/host/provider"
	"ruyi.local/host/snapshot"
)

func TestServerSecurityAndEndpoints(t *testing.T) {
	blobs := blob.New(t.TempDir())
	rec, err := blobs.Put([]byte("artifact-bytes"), "job-output")
	if err != nil {
		t.Fatalf("blob put failed: %v", err)
	}
	reg := provider.NewRegistry(provider.RegistryOptions{
		Env:          map[string]string{"DEEPSEEK_API_KEY": "sk-http-go-secret"},
		AuthFilePath: "/nonexistent/auth.json",
	})
	srv := New(Options{ClientToken: "tok_go", Providers: reg, Blobs: blobs})

	// /health is always accessible without token.
	w := httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/health", nil))
	if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), `"ruyi-host-go"`) {
		t.Fatalf("health failed: code=%d body=%s", w.Code, w.Body.String())
	}

	// Cross-origin rejected.
	req := httptest.NewRequest(http.MethodGet, "/providers", nil)
	req.Header.Set("Origin", "https://evil.example")
	req.Header.Set("Authorization", "Bearer tok_go")
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, req)
	if w.Code != http.StatusForbidden {
		t.Fatalf("expected 403 cross-origin, got %d", w.Code)
	}

	// Missing Bearer rejected.
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/providers", nil))
	if w.Code != http.StatusUnauthorized {
		t.Fatalf("expected 401 unauthorized, got %d", w.Code)
	}

	// Authorized /providers omits secrets.
	req = httptest.NewRequest(http.MethodGet, "/providers", nil)
	req.Header.Set("Authorization", "Bearer tok_go")
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, req)
	if w.Code != http.StatusOK || strings.Contains(w.Body.String(), "sk-http-go-secret") {
		t.Fatalf("providers failed or leaked secret: code=%d body=%s", w.Code, w.Body.String())
	}

	// Authorized /blobs/{hash} returns exact bytes.
	req = httptest.NewRequest(http.MethodGet, "/blobs/"+rec.Hash, nil)
	req.Header.Set("Authorization", "Bearer tok_go")
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, req)
	if w.Code != http.StatusOK || w.Body.String() != "artifact-bytes" {
		t.Fatalf("blob fetch failed: code=%d body=%q", w.Code, w.Body.String())
	}
}

func TestServerSessionsPromptAndSSEWithSQLite(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore.Open failed: %v", err)
	}
	defer store.Close()

	fakeKernel := filepath.Join(t.TempDir(), "fake-kernel.sh")
	if err := os.WriteFile(fakeKernel, []byte("#!/bin/sh\nread -r _ || true\n"), 0o755); err != nil {
		t.Fatalf("write fake kernel: %v", err)
	}
	sm := ehabi.NewSessionManager(store, nil, nil, fakeKernel, "")
	defer sm.StopAll()
	srv := New(Options{Store: store, Sessions: sm, DefaultRoots: []string{"/tmp"}})

	// Create session.
	req := httptest.NewRequest(http.MethodPost, "/sessions", bytes.NewBufferString(`{"sessionId":"ses_sse"}`))
	w := httptest.NewRecorder()
	srv.ServeHTTP(w, req)
	if w.Code != http.StatusCreated {
		t.Fatalf("create session failed: code=%d body=%s", w.Code, w.Body.String())
	}

	// Admit prompt (idempotent).
	req = httptest.NewRequest(http.MethodPost, "/sessions/ses_sse/prompt", bytes.NewBufferString(`{"text":"hello go host","idempotencyKey":"k1"}`))
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, req)
	if w.Code != http.StatusAccepted || !strings.Contains(w.Body.String(), `"duplicate":false`) {
		t.Fatalf("prompt failed: code=%d body=%s", w.Code, w.Body.String())
	}

	// Stream replays admitted event over SSE and closes on context cancel.
	ctx, cancel := context.WithTimeout(context.Background(), 50*time.Millisecond)
	defer cancel()
	req = httptest.NewRequest(http.MethodGet, "/sessions/ses_sse/stream?after=-1", nil).WithContext(ctx)
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, req)
	if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), "input/admitted") {
		t.Fatalf("SSE stream missing event: code=%d body=%s", w.Code, w.Body.String())
	}

	// Archive session hides it from default list.
	req = httptest.NewRequest(http.MethodPost, "/sessions/ses_sse/archive", bytes.NewBufferString(`{"archived":true}`))
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, req)
	if w.Code != http.StatusOK {
		t.Fatalf("archive failed: code=%d body=%s", w.Code, w.Body.String())
	}
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/sessions", nil))
	if w.Code != http.StatusOK || strings.Contains(w.Body.String(), "ses_sse") {
		t.Fatalf("archived session should be hidden: body=%s", w.Body.String())
	}
}

func TestServerBrokerPolicyAndSnapshotEndpoints(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore.Open failed: %v", err)
	}
	defer store.Close()

	ws := t.TempDir()
	// Minimal fake kernel script speaking NDJSON: initialize, permission.ask, question.ask.
	fakeKernel := filepath.Join(t.TempDir(), "fake-kernel.sh")
	script := `#!/bin/sh
echo '{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"'"$2"'"}}'
read -r _
echo '{"jsonrpc":"2.0","id":2,"method":"permission.ask","params":{"toolName":"shell","action":"shell","resource":"echo hi","suggestedRule":{"action":"shell","resource":"echo *"}}}'
echo '{"jsonrpc":"2.0","id":3,"method":"question.ask","params":{"questions":[{"id":"q1","prompt":"continue?"}]}}'
read -r _
read -r _
`
	if err := os.WriteFile(fakeKernel, []byte(script), 0o755); err != nil {
		t.Fatalf("write fake kernel failed: %v", err)
	}

	sm := ehabi.NewSessionManager(store, nil, nil, fakeKernel, "")
	defer sm.StopAll()
	srv := New(Options{Store: store, Sessions: sm, DefaultRoots: []string{ws}})

	// Create session without kernel first via store to test non-live paths.
	if _, err := store.OpenSession("ses_offline", []string{ws}, "real"); err != nil {
		t.Fatalf("OpenSession failed: %v", err)
	}
	if err := store.InsertSnapshot(eventstore.SnapshotRecord{
		SnapshotID: "snap_1", SessionID: "ses_offline", Turn: 1, Step: 1, Phase: "pre", RepoOID: "abc123",
	}); err != nil {
		t.Fatalf("InsertSnapshot failed: %v", err)
	}

	w := httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/sessions/ses_offline/snapshots", nil))
	if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), `"snap_1"`) {
		t.Fatalf("snapshots endpoint failed: code=%d body=%s", w.Code, w.Body.String())
	}

	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/sessions/ses_offline/policy", nil))
	if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), `"policyDigest"`) {
		t.Fatalf("policy endpoint failed: code=%d body=%s", w.Code, w.Body.String())
	}

	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions/ses_offline/approvals/apr_x/respond", bytes.NewBufferString(`{"decision":"allow"}`)))
	if w.Code != http.StatusConflict {
		t.Fatalf("expected 409 SESSION_NOT_LIVE, got %d body=%s", w.Code, w.Body.String())
	}

	// Live session round-trip for /approvals and /questions via concurrent RunKernel.
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions", bytes.NewBufferString(`{"sessionId":"ses_live"}`)))
	if w.Code != http.StatusCreated {
		t.Fatalf("create live session failed: code=%d body=%s", w.Code, w.Body.String())
	}

	var approvalID, questionID string
	deadline := time.Now().Add(3 * time.Second)
	for time.Now().Before(deadline) && (approvalID == "" || questionID == "") {
		if approvalID == "" {
			wa := httptest.NewRecorder()
			srv.ServeHTTP(wa, httptest.NewRequest(http.MethodGet, "/sessions/ses_live/approvals", nil))
			var pa struct {
				Approvals []ehabi.PendingApprovalInfo `json:"approvals"`
			}
			_ = json.Unmarshal(wa.Body.Bytes(), &pa)
			if len(pa.Approvals) > 0 {
				approvalID = pa.Approvals[0].ApprovalID
			}
		}
		if questionID == "" {
			wq := httptest.NewRecorder()
			srv.ServeHTTP(wq, httptest.NewRequest(http.MethodGet, "/sessions/ses_live/questions", nil))
			var pq struct {
				Questions []ehabi.PendingQuestionInfo `json:"questions"`
			}
			_ = json.Unmarshal(wq.Body.Bytes(), &pq)
			if len(pq.Questions) > 0 {
				questionID = pq.Questions[0].QuestionID
			}
		}
		if approvalID == "" || questionID == "" {
			time.Sleep(10 * time.Millisecond)
		}
	}
	if approvalID == "" || questionID == "" {
		t.Fatalf("timed out waiting for live approval/question: approval=%q question=%q", approvalID, questionID)
	}

	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions/ses_live/approvals/"+approvalID+"/respond",
		bytes.NewBufferString(`{"decision":"allow","savedRule":{"action":"shell","resource":"echo *"}}`)))
	if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), `"allowed-once"`) {
		t.Fatalf("respond approval failed: code=%d body=%s", w.Code, w.Body.String())
	}

	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions/ses_live/questions/"+questionID+"/answer",
		bytes.NewBufferString(`{"answer":"yes"}`)))
	if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), `"answered":true`) {
		t.Fatalf("answer question failed: code=%d body=%s", w.Code, w.Body.String())
	}

	// Policy reflects saved rule added via approval response.
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/sessions/ses_live/policy", nil))
	if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), `"echo *"`) {
		t.Fatalf("policy missing saved rule: code=%d body=%s", w.Code, w.Body.String())
	}
}

func TestServerJobEndpoints(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore.Open failed: %v", err)
	}
	defer store.Close()
	_, _ = store.OpenSession("ses_jobs", []string{"/tmp"}, "real")

	jm := jobs.NewManager()
	j, err := jm.Register("job_http_1", "ses_jobs", "shell", 999999, nil)
	if err != nil {
		t.Fatalf("Register failed: %v", err)
	}
	j.AppendOutput([]byte("hello job"), 1024)
	srv := New(Options{Store: store, Jobs: jm, DefaultRoots: []string{"/tmp"}})

	w := httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/sessions/ses_jobs/jobs", nil))
	if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), `"job_http_1"`) {
		t.Fatalf("list jobs failed: code=%d body=%s", w.Code, w.Body.String())
	}

	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/sessions/ses_jobs/jobs/job_http_1/output?offset=0&limit=64", nil))
	if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), `"hello job"`) {
		t.Fatalf("job output failed: code=%d body=%s", w.Code, w.Body.String())
	}

	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions/ses_jobs/jobs/job_http_1/kill", nil))
	if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), `"ok":true`) {
		t.Fatalf("job kill failed: code=%d body=%s", w.Code, w.Body.String())
	}
}

func TestServerControlPlaneAndDeleteRestoreTrigger(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore.Open failed: %v", err)
	}
	defer store.Close()
	srv := New(Options{Store: store, DefaultRoots: []string{"/tmp"}})

	// Create + seed events
	w := httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions", bytes.NewBufferString(`{"sessionId":"ses_ctrl"}`)))
	if w.Code != http.StatusCreated {
		t.Fatalf("create failed: %d %s", w.Code, w.Body.String())
	}
	_, _ = store.Append("ses_ctrl", []eventstore.EventInput{
		{Type: "turn/start", Data: map[string]any{"turn": 1}},
		{Type: "permission/rule-added", Data: map[string]any{"ruleId": "r1", "action": "shell", "resource": "echo *"}},
		{Type: "effect/outcome", Data: map[string]any{"effectId": "e1", "status": "ok", "usage": map[string]any{"inputTokens": 10, "outputTokens": 5}}},
	})
	_, _, _ = store.AdmitInput("ses_ctrl", "queue", "prompt", "ik1", map[string]string{"text": "pending"})

	// Mode switch
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions/ses_ctrl/mode", bytes.NewBufferString(`{"preset":"plan","approval":"never"}`)))
	if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), `"preset":"plan"`) {
		t.Fatalf("mode failed: %d %s", w.Code, w.Body.String())
	}

	// Remove rule
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions/ses_ctrl/rules/r1/remove", nil))
	if w.Code != http.StatusOK || strings.Contains(w.Body.String(), `"echo *"`) {
		t.Fatalf("rule remove failed: %d %s", w.Code, w.Body.String())
	}

	// Interrupt cancels admitted input
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions/ses_ctrl/interrupt", nil))
	if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), `"inp_`) {
		t.Fatalf("interrupt failed: %d %s", w.Code, w.Body.String())
	}

	// Resume reconciles open turn 1
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions/ses_ctrl/resume", nil))
	if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), `"recovered":true`) {
		t.Fatalf("resume failed: %d %s", w.Code, w.Body.String())
	}

	// Metrics
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/sessions/ses_ctrl/metrics", nil))
	if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), `"input":10`) || !strings.Contains(w.Body.String(), `"turns":1`) {
		t.Fatalf("metrics failed: %d %s", w.Code, w.Body.String())
	}

	// Export JSONL
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/sessions/ses_ctrl/export?format=jsonl", nil))
	if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), `"recordType":"session"`) {
		t.Fatalf("export failed: %d %s", w.Code, w.Body.String())
	}

	// Fork
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions/ses_ctrl/fork", bytes.NewBufferString(`{"sessionId":"ses_fork"}`)))
	if w.Code != http.StatusCreated || !strings.Contains(w.Body.String(), `"ses_fork"`) {
		t.Fatalf("fork failed: %d %s", w.Code, w.Body.String())
	}

	// Delete session & confirm event_no_delete trigger is restored on surviving forked session!
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodDelete, "/sessions/ses_ctrl", nil))
	if w.Code != http.StatusOK {
		t.Fatalf("delete failed: %d %s", w.Code, w.Body.String())
	}
	if _, err := store.DB().Exec(`DELETE FROM event WHERE session_id = 'ses_fork'`); err == nil {
		t.Fatal("expected event_no_delete trigger restored after DeleteSession")
	}
}

func TestServerGCRevertAndControls(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore.Open failed: %v", err)
	}
	defer store.Close()
	blobs := blob.New(t.TempDir())
	keptRec, _ := blobs.Put([]byte("keep-me"), "job-output")
	_, _ = blobs.Put([]byte("orphan-me"), "job-output")
	_, _ = store.DB().Exec(`INSERT INTO blob_ref (hash, session_id, seq) VALUES (?, 'ses_gc', 0)`, keptRec.Hash)

	srv := New(Options{Store: store, Blobs: blobs, DefaultRoots: []string{"/tmp"}})
	_, _ = store.OpenSession("ses_gc", []string{"/tmp"}, "real")
	_ = store.InsertSnapshot(eventstore.SnapshotRecord{SnapshotID: "s1", SessionID: "ses_gc", Turn: 1, Step: 1, Phase: "pre", RepoOID: "o1"})
	_ = store.InsertSnapshot(eventstore.SnapshotRecord{SnapshotID: "s2", SessionID: "ses_gc", Turn: 1, Step: 2, Phase: "post", RepoOID: "o2"})
	_ = store.InsertSnapshot(eventstore.SnapshotRecord{SnapshotID: "s3", SessionID: "ses_gc", Turn: 2, Step: 3, Phase: "post", RepoOID: "o3"})

	// Blob GC removes only unreferenced blob.
	w := httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/blobs/gc", bytes.NewBufferString(`{"dryRun":false}`)))
	if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), `"kept":1`) {
		t.Fatalf("blob gc failed: %d %s", w.Code, w.Body.String())
	}

	// Stage revert pins s1 so snapshot GC skips it and only deletes s2.
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions/ses_gc/revert/stage", bytes.NewBufferString(`{"targetSeq":1,"snapshotId":"s1"}`)))
	if w.Code != http.StatusOK {
		t.Fatalf("stage revert failed: %d %s", w.Code, w.Body.String())
	}
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions/ses_gc/snapshots/gc", bytes.NewBufferString(`{"retainSteps":1}`)))
	if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), `"s2"`) || strings.Contains(w.Body.String(), `"s1"`) {
		t.Fatalf("snapshot gc should delete s2 and preserve pinned s1: %d %s", w.Code, w.Body.String())
	}

	// Commit revert transitions status cleanly.
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions/ses_gc/revert/commit", bytes.NewBufferString(`{"targetSeq":1}`)))
	if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), `"committed"`) {
		t.Fatalf("commit revert failed: %d %s", w.Code, w.Body.String())
	}

	// Control endpoint rejects unknown and accepts mode.set.
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions/ses_gc/control", bytes.NewBufferString(`{"control":"bogus"}`)))
	if w.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 on unknown control, got %d", w.Code)
	}
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions/ses_gc/control", bytes.NewBufferString(`{"control":"mode.set","preset":"plan"}`)))
	if w.Code != http.StatusAccepted {
		t.Fatalf("control mode.set failed: %d %s", w.Code, w.Body.String())
	}
}

func TestServerRejectsMalformedJSONBodies(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore.Open failed: %v", err)
	}
	defer store.Close()
	srv := New(Options{Store: store, Blobs: blob.New(t.TempDir()), DefaultRoots: []string{"/tmp"}})

	// Empty body remains valid for optional-body endpoints.
	w := httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions", nil))
	if w.Code != http.StatusCreated {
		t.Fatalf("empty create session body should succeed, got %d %s", w.Code, w.Body.String())
	}
	// Seed a session for endpoint checks.
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions", strings.NewReader(`{"sessionId":"ses_badjson"}`)))
	if w.Code != http.StatusCreated {
		t.Fatalf("seed session failed: %d %s", w.Code, w.Body.String())
	}

	cases := []struct {
		path string
		body string
	}{
		{"/sessions", `{"sessionId":`},
		{"/sessions", `{"sessionId":"a"} garbage`},
		{"/sessions/ses_badjson/archive", `{bad`},
		{"/sessions/ses_badjson/fork", `[]`},
		{"/sessions/ses_badjson/fork", `{"sessionId":"c"} {"sessionId":"d"}`},
		{"/blobs/gc", `{`},
		{"/sessions/ses_badjson/snapshots/gc", `{"retainSteps":"nope"}`},
		{"/sessions/ses_badjson/revert/commit", `{"targetSeq":}`},
	}
	for _, tc := range cases {
		req := httptest.NewRequest(http.MethodPost, tc.path, strings.NewReader(tc.body))
		w := httptest.NewRecorder()
		srv.ServeHTTP(w, req)
		if w.Code != http.StatusBadRequest || !strings.Contains(w.Body.String(), "INVALID_BODY") {
			t.Fatalf("POST %s body=%q: expected 400 INVALID_BODY, got %d %s", tc.path, tc.body, w.Code, w.Body.String())
		}
	}
}

func TestServerSSELastEventIDAndBackpressureDisconnect(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore.Open failed: %v", err)
	}
	defer store.Close()
	srv := New(Options{Store: store, DefaultRoots: []string{"/tmp"}})
	w := httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions", strings.NewReader(`{"sessionId":"ses_sse2"}`)))
	if w.Code != http.StatusCreated {
		t.Fatalf("seed session failed: %d %s", w.Code, w.Body.String())
	}
	for i := 0; i < 3; i++ {
		if _, err := store.Append("ses_sse2", []eventstore.EventInput{{Type: "turn/start", Data: map[string]any{"turn": i + 1}}}); err != nil {
			t.Fatalf("append %d: %v", i, err)
		}
	}
	ctx, cancel := context.WithTimeout(context.Background(), 80*time.Millisecond)
	defer cancel()
	req := httptest.NewRequest(http.MethodGet, "/sessions/ses_sse2/stream?after=-1", nil).WithContext(ctx)
	req.Header.Set("Last-Event-ID", "1")
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, req)
	body := w.Body.String()
	if w.Code != http.StatusOK || strings.Contains(body, `"seq":0`) || strings.Contains(body, `"seq":1`) || !strings.Contains(body, `"seq":2`) {
		t.Fatalf("Last-Event-ID should resume after seq 1: code=%d body=%s", w.Code, body)
	}

	// Slow writer triggers overflow handling: stream must terminate instead of silently dropping events.
	blocking := &blockingResponseWriter{header: http.Header{}, release: make(chan struct{}), first: make(chan struct{})}
	if _, err := store.OpenSession("ses_slow", []string{"/tmp"}, "real"); err != nil {
		t.Fatalf("open slow session: %v", err)
	}
	done := make(chan struct{})
	go func() {
		defer close(done)
		srv.ServeHTTP(blocking, httptest.NewRequest(http.MethodGet, "/sessions/ses_slow/stream?after=-1", nil))
	}()
	// First live event blocks inside Write while we flood the buffer.
	go func() {
		_, _ = store.Append("ses_slow", []eventstore.EventInput{{Type: "turn/start", Data: map[string]any{"turn": 1}}})
	}()
	select {
	case <-blocking.first:
	case <-time.After(2 * time.Second):
		t.Fatal("stream did not write first event")
	}
	for i := 0; i < 400; i++ {
		if _, err := store.Append("ses_slow", []eventstore.EventInput{{Type: "turn/start", Data: map[string]any{"turn": i + 2}}}); err != nil {
			t.Fatalf("flood append: %v", err)
		}
	}
	close(blocking.release)
	select {
	case <-done:
	case <-time.After(2 * time.Second):
		t.Fatal("stream did not terminate after live channel overflow")
	}
}

type blockingResponseWriter struct {
	header  http.Header
	first   chan struct{}
	release chan struct{}
	once    sync.Once
	writes  int
}

func (b *blockingResponseWriter) Header() http.Header { return b.header }
func (b *blockingResponseWriter) WriteHeader(int)     {}
func (b *blockingResponseWriter) Flush()              {}
func (b *blockingResponseWriter) Write(p []byte) (int, error) {
	b.writes++
	b.once.Do(func() { close(b.first) })
	<-b.release
	return len(p), nil
}

func TestServerForkContractAndModeInheritance(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore.Open failed: %v", err)
	}
	defer store.Close()
	srv := New(Options{Store: store, DefaultRoots: []string{"/tmp"}})
	w := httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions", strings.NewReader(`{"sessionId":"ses_parent","mode":"dry-run"}`)))
	if w.Code != http.StatusCreated {
		t.Fatalf("seed parent failed: %d %s", w.Code, w.Body.String())
	}
	if _, err := store.Append("ses_parent", []eventstore.EventInput{
		{Type: "turn/start", Data: map[string]any{"turn": 1}},
		{Type: "turn/end", Data: map[string]any{"turn": 1, "reason": "completed"}},
		{Type: "turn/start", Data: map[string]any{"turn": 2}},
	}); err != nil {
		t.Fatalf("append parent events: %v", err)
	}

	req := httptest.NewRequest(http.MethodPost, "/sessions/ses_parent/fork", strings.NewReader(`{"childSessionId":"ses_child","upToSeq":1}`))
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, req)
	if w.Code != http.StatusCreated {
		t.Fatalf("fork failed: %d %s", w.Code, w.Body.String())
	}
	var resp map[string]any
	if err := json.Unmarshal(w.Body.Bytes(), &resp); err != nil {
		t.Fatalf("decode fork response: %v", err)
	}
	if resp["childId"] != "ses_child" || resp["parentId"] != "ses_parent" || resp["parentSessionId"] != "ses_parent" ||
		resp["mode"] != "dry-run" || resp["copiedEvents"].(float64) != 2 || resp["endSeedSeq"].(float64) != 2 {
		t.Fatalf("unexpected fork response: %+v", resp)
	}
	evs, err := store.ReadAfter("ses_child", -1)
	if err != nil || len(evs) != 3 || evs[0].Type != "turn/start" || evs[1].Type != "turn/end" || evs[2].Type != "session/end-seed" {
		t.Fatalf("unexpected child events: %+v err=%v", evs, err)
	}
	child, ok, err := store.GetSession("ses_child")
	if err != nil || !ok || child.ParentID == nil || *child.ParentID != "ses_parent" {
		t.Fatalf("expected child parent_id recorded, got %+v ok=%v err=%v", child, ok, err)
	}
	if got := store.SessionMode("ses_child"); got != "dry-run" {
		t.Fatalf("expected inherited dry-run mode, got %q", got)
	}

	// Conflicting ids or invalid upToSeq are rejected.
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions/ses_parent/fork", strings.NewReader(`{"sessionId":"a","childSessionId":"b"}`)))
	if w.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 for conflicting ids, got %d %s", w.Code, w.Body.String())
	}
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions/ses_parent/fork", strings.NewReader(`{"upToSeq":-2}`)))
	if w.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 for invalid upToSeq, got %d %s", w.Code, w.Body.String())
	}
}

func TestServerForkPreservesEventMetadata(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore.Open failed: %v", err)
	}
	defer store.Close()
	srv := New(Options{Store: store, DefaultRoots: []string{"/tmp"}})
	w := httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions", strings.NewReader(`{"sessionId":"ses_meta_src"}`)))
	if w.Code != http.StatusCreated {
		t.Fatalf("seed parent failed: %d %s", w.Code, w.Body.String())
	}
	if _, err := store.Append("ses_meta_src", []eventstore.EventInput{
		{Type: "system/message", Data: map[string]any{"message": map[string]any{"id": "m0", "role": "system", "content": []any{map[string]any{"type": "text", "text": "sys"}}}}, SurfaceOp: json.RawMessage(`"append"`)},
		{Type: "user/message", Data: map[string]any{"content": []any{map[string]any{"type": "text", "text": "u1"}}, "source": map[string]any{"kind": "user"}}, SurfaceOp: json.RawMessage(`"append"`)},
		{Type: "assistant/message", Data: map[string]any{"message": map[string]any{"id": "a1", "role": "assistant", "content": []any{map[string]any{"type": "text", "text": "a1"}}}}, SurfaceOp: json.RawMessage(`"append"`), Ignorable: true},
		{Type: "compaction/summary", Data: map[string]any{"summary": "compacted", "replacedSeqs": []int{1, 2}, "sourceEventSeqs": []int{1, 2}, "strategy": "mechanical"}, SurfaceOp: json.RawMessage(`{"op":"replace","startSeq":1,"endSeq":2}`), SourceEventSeqs: json.RawMessage(`[1,2]`)},
		{Type: "user/message", Data: map[string]any{"content": []any{map[string]any{"type": "text", "text": "u2"}}, "source": map[string]any{"kind": "user"}}, SurfaceOp: json.RawMessage(`"append"`)},
	}); err != nil {
		t.Fatalf("append parent events: %v", err)
	}

	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions/ses_meta_src/fork", strings.NewReader(`{"sessionId":"ses_meta_child"}`)))
	if w.Code != http.StatusCreated {
		t.Fatalf("fork failed: %d %s", w.Code, w.Body.String())
	}

	evs, err := store.ReadAfter("ses_meta_child", -1)
	if err != nil {
		t.Fatalf("read child events: %v", err)
	}
	if len(evs) != 6 || evs[5].Type != "session/end-seed" {
		t.Fatalf("unexpected child event count/types: %+v", evs)
	}
	// surfaceOp round-trips verbatim.
	if string(evs[1].SurfaceOp) != `"append"` {
		t.Fatalf("append surfaceOp lost: %q", string(evs[1].SurfaceOp))
	}
	if string(evs[3].SurfaceOp) != `{"op":"replace","startSeq":1,"endSeq":2}` {
		t.Fatalf("replace surfaceOp lost: %q", string(evs[3].SurfaceOp))
	}
	// sourceEventSeqs round-trips verbatim.
	if string(evs[3].SourceEventSeqs) != `[1,2]` {
		t.Fatalf("sourceEventSeqs lost: %q", string(evs[3].SourceEventSeqs))
	}
	// ignorable round-trips.
	if !evs[2].Ignorable {
		t.Fatalf("ignorable flag lost on assistant/message")
	}
	if evs[1].Ignorable {
		t.Fatalf("unexpected ignorable on user/message")
	}
}

func TestServerForkUpToSeqTruncationPolicy(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore.Open failed: %v", err)
	}
	defer store.Close()
	srv := New(Options{Store: store, DefaultRoots: []string{"/tmp"}})
	w := httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions", strings.NewReader(`{"sessionId":"ses_cut_src"}`)))
	if w.Code != http.StatusCreated {
		t.Fatalf("seed parent failed: %d %s", w.Code, w.Body.String())
	}
	if _, err := store.Append("ses_cut_src", []eventstore.EventInput{
		{Type: "user/message", Data: map[string]any{"content": []any{map[string]any{"type": "text", "text": "u1"}}, "source": map[string]any{"kind": "user"}}, SurfaceOp: json.RawMessage(`"append"`)},                                                                                       // seq 0
		{Type: "assistant/message", Data: map[string]any{"message": map[string]any{"id": "a1", "role": "assistant", "content": []any{map[string]any{"type": "text", "text": "a1"}}}}, SurfaceOp: json.RawMessage(`"append"`)},                                                                // seq 1
		{Type: "user/message", Data: map[string]any{"content": []any{map[string]any{"type": "text", "text": "u2"}}, "source": map[string]any{"kind": "user"}}, SurfaceOp: json.RawMessage(`"append"`)},                                                                                       // seq 2
		{Type: "compaction/summary", Data: map[string]any{"summary": "compacted", "replacedSeqs": []int{0, 2}, "sourceEventSeqs": []int{0, 2}, "strategy": "mechanical"}, SurfaceOp: json.RawMessage(`{"op":"replace","startSeq":0,"endSeq":2}`), SourceEventSeqs: json.RawMessage(`[0,2]`)}, // seq 3
		{Type: "user/message", Data: map[string]any{"content": []any{map[string]any{"type": "text", "text": "u3"}}, "source": map[string]any{"kind": "user"}}, SurfaceOp: json.RawMessage(`"append"`)},                                                                                       // seq 4
	}); err != nil {
		t.Fatalf("append parent events: %v", err)
	}

	// Cutting at the summary keeps the summary with its replace range and provenance.
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions/ses_cut_src/fork", strings.NewReader(`{"sessionId":"ses_cut_ok","upToSeq":3}`)))
	if w.Code != http.StatusCreated {
		t.Fatalf("cut at summary should succeed: %d %s", w.Code, w.Body.String())
	}
	evs, err := store.ReadAfter("ses_cut_ok", -1)
	if err != nil || len(evs) != 5 || evs[3].Type != "compaction/summary" {
		t.Fatalf("unexpected cut=3 child events: %+v err=%v", evs, err)
	}
	if string(evs[3].SurfaceOp) != `{"op":"replace","startSeq":0,"endSeq":2}` {
		t.Fatalf("replace surfaceOp not preserved after cut: %q", string(evs[3].SurfaceOp))
	}

	// Cutting before the summary drops the summary (child sees pre-compaction state) and
	// must not leave a dangling replace reference.
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions/ses_cut_src/fork", strings.NewReader(`{"sessionId":"ses_cut_before","upToSeq":2}`)))
	if w.Code != http.StatusCreated {
		t.Fatalf("cut before range should succeed: %d %s", w.Code, w.Body.String())
	}
	evs, err = store.ReadAfter("ses_cut_before", -1)
	if err != nil || len(evs) != 4 || evs[3].Type != "session/end-seed" {
		t.Fatalf("unexpected cut=2 child events: %+v err=%v", evs, err)
	}

	// upToSeq == -1 keeps its original meaning: an empty copy (allowed by validation).
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions/ses_cut_src/fork", strings.NewReader(`{"sessionId":"ses_cut_neg","upToSeq":-1}`)))
	if w.Code != http.StatusCreated {
		t.Fatalf("upToSeq=-1 should succeed: %d %s", w.Code, w.Body.String())
	}
	evs, err = store.ReadAfter("ses_cut_neg", -1)
	if err != nil || len(evs) != 1 || evs[0].Type != "session/end-seed" {
		t.Fatalf("upToSeq=-1 should copy zero events plus end-seed, got %+v err=%v", evs, err)
	}

	// Defensive guard: a crafted compaction/summary whose replace range ends past the cut
	// would degrade to append in the kernel and re-expose hidden messages -> reject.
	if _, err := store.Append("ses_cut_src", []eventstore.EventInput{
		{Type: "compaction/summary", Data: map[string]any{"summary": "wide", "replacedSeqs": []int{0, 6}, "sourceEventSeqs": []int{0, 6}, "strategy": "mechanical"}, SurfaceOp: json.RawMessage(`{"op":"replace","startSeq":0,"endSeq":6}`)}, // seq 5
	}); err != nil {
		t.Fatalf("append crafted summary: %v", err)
	}
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions/ses_cut_src/fork", strings.NewReader(`{"sessionId":"ses_cut_split","upToSeq":5}`)))
	if w.Code != http.StatusConflict || !strings.Contains(w.Body.String(), "FORK_CUT_CONFLICT") {
		t.Fatalf("expected 409 FORK_CUT_CONFLICT for split replace range, got %d %s", w.Code, w.Body.String())
	}
}

func TestServerForkUpToSeqDanglingStagedRevertIsHarmless(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore.Open failed: %v", err)
	}
	defer store.Close()
	srv := New(Options{Store: store, DefaultRoots: []string{"/tmp"}})
	w := httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions", strings.NewReader(`{"sessionId":"ses_rev_cut_src"}`)))
	if w.Code != http.StatusCreated {
		t.Fatalf("seed parent failed: %d %s", w.Code, w.Body.String())
	}
	if _, err := store.Append("ses_rev_cut_src", []eventstore.EventInput{
		{Type: "user/message", Data: map[string]any{"content": []any{map[string]any{"type": "text", "text": "u1"}}, "source": map[string]any{"kind": "user"}}, SurfaceOp: json.RawMessage(`"append"`)},
		{Type: "assistant/message", Data: map[string]any{"message": map[string]any{"id": "a1", "role": "assistant", "content": []any{map[string]any{"type": "text", "text": "a1"}}}}, SurfaceOp: json.RawMessage(`"append"`)},
		{Type: "revert/staged", Data: map[string]any{"targetSeq": 0, "snapshotId": "s1"}},
		{Type: "revert/committed", Data: map[string]any{"targetSeq": 0, "snapshotId": "s1"}},
		{Type: "user/message", Data: map[string]any{"content": []any{map[string]any{"type": "text", "text": "u2"}}, "source": map[string]any{"kind": "user"}}, SurfaceOp: json.RawMessage(`"append"`)},
	}); err != nil {
		t.Fatalf("append parent events: %v", err)
	}

	// upToSeq=2 keeps revert/staged (seq 2) but drops its revert/committed (seq 3).
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions/ses_rev_cut_src/fork", strings.NewReader(`{"sessionId":"ses_rev_cut_child","upToSeq":2}`)))
	if w.Code != http.StatusCreated {
		t.Fatalf("dangling staged fork should succeed: %d %s", w.Code, w.Body.String())
	}
	evs, err := store.ReadAfter("ses_rev_cut_child", -1)
	if err != nil {
		t.Fatalf("read child events: %v", err)
	}
	if len(evs) != 4 || evs[2].Type != "revert/staged" || evs[3].Type != "session/end-seed" {
		t.Fatalf("expected dangling revert/staged copied verbatim, got %+v", evs)
	}
	// A lone revert/staged hides nothing: the kernel only hides via revert/committed.
	for _, ev := range evs {
		if ev.Type == "revert/committed" {
			t.Fatalf("revert/committed should have been cut off, got %+v", ev)
		}
	}
	// upToSeq=3 includes the committed pair and both are copied.
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions/ses_rev_cut_src/fork", strings.NewReader(`{"sessionId":"ses_rev_cut_pair","upToSeq":3}`)))
	if w.Code != http.StatusCreated {
		t.Fatalf("paired revert fork should succeed: %d %s", w.Code, w.Body.String())
	}
	evs, err = store.ReadAfter("ses_rev_cut_pair", -1)
	if err != nil || len(evs) != 5 || evs[2].Type != "revert/staged" || evs[3].Type != "revert/committed" || evs[4].Type != "session/end-seed" {
		t.Fatalf("expected paired revert events copied, got %+v err=%v", evs, err)
	}
}

func TestServerControlValidation(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore.Open failed: %v", err)
	}
	defer store.Close()
	srv := New(Options{Store: store, DefaultRoots: []string{"/tmp"}})
	w := httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions", strings.NewReader(`{"sessionId":"ses_ctl"}`)))
	if w.Code != http.StatusCreated {
		t.Fatalf("seed session failed: %d %s", w.Code, w.Body.String())
	}
	bad := []struct {
		body string
		code string
	}{
		{`{"control":"mode.set"}`, "INVALID_BODY"},
		{`{"control":"mode.set","preset":"yolo"}`, "INVALID_PRESET"},
		{`{"control":"mode.set","approval":"always"}`, "INVALID_APPROVAL"},
		{`{"control":"wat"}`, "UNKNOWN_CONTROL"},
	}
	for _, tc := range bad {
		w := httptest.NewRecorder()
		srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions/ses_ctl/control", strings.NewReader(tc.body)))
		if w.Code != http.StatusBadRequest || !strings.Contains(w.Body.String(), tc.code) {
			t.Fatalf("body=%s: expected 400 %s, got %d %s", tc.body, tc.code, w.Code, w.Body.String())
		}
	}
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions/ses_ctl/control", strings.NewReader(`{"control":"mode.set","preset":"plan","approval":"never"}`)))
	if w.Code != http.StatusAccepted {
		t.Fatalf("valid mode.set control failed: %d %s", w.Code, w.Body.String())
	}
	digest, preset, approval, _ := ehabi.FoldPolicy(store, "ses_ctl", []string{"/tmp"})
	if preset != "plan" || approval != "never" || digest == "" {
		t.Fatalf("expected folded plan/never policy, got preset=%s approval=%s digest=%s", preset, approval, digest)
	}
}

func TestServerControlGoalClearAppendsEvent(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore.Open failed: %v", err)
	}
	defer store.Close()
	srv := New(Options{Store: store, DefaultRoots: []string{"/tmp"}})
	w := httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions", strings.NewReader(`{"sessionId":"ses_goalctl"}`)))
	if w.Code != http.StatusCreated {
		t.Fatalf("seed session failed: %d %s", w.Code, w.Body.String())
	}
	if _, err := store.Append("ses_goalctl", []eventstore.EventInput{{
		Type: "goal/updated",
		Data: map[string]any{
			"goal":      "ship the feature",
			"active":    true,
			"rounds":    2,
			"maxRounds": 5,
			"turn":      1,
		},
	}}); err != nil {
		t.Fatal(err)
	}

	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions/ses_goalctl/control", strings.NewReader(`{"control":"goal.clear"}`)))
	if w.Code != http.StatusAccepted || !strings.Contains(w.Body.String(), `"cleared":true`) {
		t.Fatalf("goal.clear failed: %d %s", w.Code, w.Body.String())
	}
	goal := ehabi.FoldGoal(store, "ses_goalctl")
	if goal.Active || goal.Text != "" || goal.Rounds != 2 || goal.MaxRounds != 5 {
		t.Fatalf("folded goal after clear = %+v", goal)
	}

	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions/ses_goalctl/control", strings.NewReader(`{"control":"goal.clear"}`)))
	if w.Code != http.StatusAccepted || !strings.Contains(w.Body.String(), `"cleared":false`) {
		t.Fatalf("second goal.clear should be idempotent: %d %s", w.Code, w.Body.String())
	}
	events, err := store.ReadAfter("ses_goalctl", -1)
	if err != nil {
		t.Fatal(err)
	}
	goalEvents := 0
	for _, ev := range events {
		if ev.Type == "goal/updated" {
			goalEvents++
		}
	}
	if goalEvents != 2 {
		t.Fatalf("goal/updated events = %d, want 2 (set + single clear)", goalEvents)
	}
}

func TestServerControlGoalPauseResumeAppendsEvents(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore.Open failed: %v", err)
	}
	defer store.Close()
	srv := New(Options{Store: store, DefaultRoots: []string{"/tmp"}})
	w := httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions", strings.NewReader(`{"sessionId":"ses_goalpause"}`)))
	if w.Code != http.StatusCreated {
		t.Fatalf("seed session failed: %d %s", w.Code, w.Body.String())
	}
	if _, err := store.Append("ses_goalpause", []eventstore.EventInput{{
		Type: "goal/updated",
		Data: map[string]any{
			"goal": "ship the feature", "active": true, "paused": false, "rounds": 1, "maxRounds": 5, "turn": 1,
		},
	}}); err != nil {
		t.Fatal(err)
	}
	post := func(control string) *httptest.ResponseRecorder {
		rec := httptest.NewRecorder()
		srv.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/sessions/ses_goalpause/control", strings.NewReader(`{"control":"`+control+`"}`)))
		return rec
	}

	if rec := post("goal.pause"); rec.Code != http.StatusAccepted || !strings.Contains(rec.Body.String(), `"paused":true`) {
		t.Fatalf("goal.pause failed: %d %s", rec.Code, rec.Body.String())
	}
	goal := ehabi.FoldGoal(store, "ses_goalpause")
	if !goal.Active || !goal.Paused || goal.Text != "ship the feature" || goal.Rounds != 1 {
		t.Fatalf("goal after pause = %+v", goal)
	}
	// Idempotent repeat must not append a duplicate event.
	if rec := post("goal.pause"); rec.Code != http.StatusAccepted || !strings.Contains(rec.Body.String(), `"paused":true`) {
		t.Fatalf("second goal.pause failed: %d %s", rec.Code, rec.Body.String())
	}
	if rec := post("goal.resume"); rec.Code != http.StatusAccepted || !strings.Contains(rec.Body.String(), `"paused":false`) {
		t.Fatalf("goal.resume failed: %d %s", rec.Code, rec.Body.String())
	}
	goal = ehabi.FoldGoal(store, "ses_goalpause")
	if !goal.Active || goal.Paused || goal.Text != "ship the feature" {
		t.Fatalf("goal after resume = %+v", goal)
	}
	if rec := post("goal.resume"); rec.Code != http.StatusAccepted || !strings.Contains(rec.Body.String(), `"paused":false`) {
		t.Fatalf("second goal.resume failed: %d %s", rec.Code, rec.Body.String())
	}
	events, err := store.ReadAfter("ses_goalpause", -1)
	if err != nil {
		t.Fatal(err)
	}
	goalEvents := 0
	for _, ev := range events {
		if ev.Type == "goal/updated" {
			goalEvents++
		}
	}
	if goalEvents != 3 {
		t.Fatalf("goal/updated events = %d, want 3 (set + pause + resume, no duplicates)", goalEvents)
	}
}

func TestServerSessionMetricsNestedContract(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore.Open failed: %v", err)
	}
	defer store.Close()
	reg := provider.NewRegistry(provider.RegistryOptions{
		Env:          map[string]string{"DEEPSEEK_API_KEY": "k"},
		AuthFilePath: "/nonexistent/auth.json",
		DefaultModel: "deepseek/deepseek-flash",
	})
	srv := New(Options{Store: store, Providers: reg, DefaultRoots: []string{"/tmp"}})
	w := httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions", strings.NewReader(`{"sessionId":"ses_met"}`)))
	if w.Code != http.StatusCreated {
		t.Fatalf("seed session failed: %d %s", w.Code, w.Body.String())
	}
	_, err = store.Append("ses_met", []eventstore.EventInput{
		{Type: "turn/start", Data: map[string]any{"turn": 1}},
		{Type: "step/start", Data: map[string]any{"turn": 1, "step": 1}},
		{Type: "step/start", Data: map[string]any{"turn": 1, "step": 2}},
		{Type: "tool/result", Data: map[string]any{"callId": "c1"}},
		{Type: "effect/outcome", Data: map[string]any{"effectId": "e1", "status": "ok", "usage": map[string]any{
			"inputTokens": 1000, "outputTokens": 200, "cacheReadTokens": 400,
		}}},
		{Type: "approval/asked", Data: map[string]any{"approvalId": "a1"}},
		{Type: "approval/decided", Data: map[string]any{"approvalId": "a1", "outcome": "allowed-once"}},
	})
	if err != nil {
		t.Fatalf("append metrics events: %v", err)
	}
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/sessions/ses_met/metrics", nil))
	if w.Code != http.StatusOK {
		t.Fatalf("metrics failed: %d %s", w.Code, w.Body.String())
	}
	var body struct {
		Turns  int `json:"turns"`
		Steps  int `json:"steps"`
		Tokens struct {
			Input     int64 `json:"input"`
			Output    int64 `json:"output"`
			CacheRead int64 `json:"cacheRead"`
		} `json:"tokens"`
		Cache struct {
			InputTokens     int64   `json:"inputTokens"`
			CacheReadTokens int64   `json:"cacheReadTokens"`
			HitRate         float64 `json:"hitRate"`
		} `json:"cache"`
		Cost struct {
			TotalUSD float64 `json:"totalUsd"`
		} `json:"cost"`
		Quality struct {
			Turns int `json:"turns"`
			Steps int `json:"steps"`
		} `json:"quality"`
	}
	if err := json.Unmarshal(w.Body.Bytes(), &body); err != nil {
		t.Fatalf("decode metrics: %v", err)
	}
	if body.Turns != 1 || body.Steps != 2 || body.Quality.Turns != 1 || body.Quality.Steps != 2 {
		t.Fatalf("unexpected quality metrics: %+v", body)
	}
	if body.Tokens.Input != 1000 || body.Tokens.Output != 200 || body.Tokens.CacheRead != 400 {
		t.Fatalf("unexpected token metrics: %+v", body.Tokens)
	}
	if body.Cache.InputTokens != 1000 || body.Cache.CacheReadTokens != 400 || body.Cache.HitRate < 0.399 || body.Cache.HitRate > 0.401 {
		t.Fatalf("unexpected cache metrics: %+v", body.Cache)
	}
	// deepseek-flash: input 0.27, cacheRead 0.07, output 1.1 per million.
	wantCost := (600*0.27 + 400*0.07 + 200*1.1) / 1_000_000
	if body.Cost.TotalUSD < wantCost-1e-9 || body.Cost.TotalUSD > wantCost+1e-9 {
		t.Fatalf("expected cost %.8f, got %.8f", wantCost, body.Cost.TotalUSD)
	}

	// Verify assistant/message usage + LLMCall intent/outcome timing -> tps & contextTokens.
	_, err = store.Append("ses_met", []eventstore.EventInput{
		{Type: "effect/intent", Time: 1000, Data: map[string]any{"effectId": "eff_llm_2", "kind": "LLMCall"}},
		{Type: "effect/outcome", Time: 2000, Data: map[string]any{"effectId": "eff_llm_2", "status": "ok"}},
		{Type: "assistant/message", Time: 2001, Data: map[string]any{
			"message": map[string]any{"id": "m2", "role": "assistant", "content": []any{}},
			"usage":   map[string]any{"inputTokens": 2000, "outputTokens": 300, "cacheReadTokens": 1500},
		}},
	})
	if err != nil {
		t.Fatalf("append assistant usage events: %v", err)
	}
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/sessions/ses_met/metrics", nil))
	if w.Code != http.StatusOK {
		t.Fatalf("metrics 2 failed: %d %s", w.Code, w.Body.String())
	}
	var body2 struct {
		ContextTokens int64   `json:"contextTokens"`
		LlmDurationMs int64   `json:"llmDurationMs"`
		Tps           float64 `json:"tps"`
		Tokens        struct {
			Input     int64 `json:"input"`
			Output    int64 `json:"output"`
			CacheRead int64 `json:"cacheRead"`
			Context   int64 `json:"context"`
			Total     int64 `json:"total"`
		} `json:"tokens"`
	}
	if err := json.Unmarshal(w.Body.Bytes(), &body2); err != nil {
		t.Fatalf("decode metrics 2: %v", err)
	}
	if body2.Tokens.Input != 3000 || body2.Tokens.Output != 500 || body2.Tokens.CacheRead != 1900 {
		t.Fatalf("unexpected aggregated tokens: %+v", body2.Tokens)
	}
	if body2.ContextTokens != 2000 || body2.Tokens.Context != 2000 || body2.Tokens.Total != 3500 {
		t.Fatalf("unexpected context/total tokens: %+v", body2)
	}
	if body2.LlmDurationMs != 1000 || body2.Tps < 499.9 || body2.Tps > 500.1 {
		t.Fatalf("expected llmDurationMs=1000 and tps=500, got %+v", body2)
	}
}

func TestServerJobLifecyclePersistedToLogAndTable(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore.Open failed: %v", err)
	}
	defer store.Close()
	if _, err := store.OpenSession("ses_jlog", []string{"/tmp"}, "real"); err != nil {
		t.Fatalf("open session: %v", err)
	}
	jm := jobs.NewManager()
	_ = New(Options{Store: store, Jobs: jm, DefaultRoots: []string{"/tmp"}})
	j, err := jm.Register("job_log_1", "ses_jlog", "shell", 990300, nil)
	if err != nil {
		t.Fatalf("Register failed: %v", err)
	}
	j.SetCallID("call_1")
	mgrStatus, ok := jm.Get("ses_jlog", "job_log_1")
	if !ok || mgrStatus.Status != "running" {
		t.Fatalf("unexpected job summary: %+v ok=%v", mgrStatus, ok)
	}
	evs, err := store.ReadAfter("ses_jlog", -1)
	if err != nil || len(evs) == 0 || evs[0].Type != "job/started" || !strings.Contains(string(evs[0].Data), "job_log_1") {
		t.Fatalf("expected job/started event, got %+v err=%v", evs, err)
	}
	rows, err := store.ListJobs("ses_jlog")
	if err != nil || len(rows) != 1 || rows[0].JobID != "job_log_1" || rows[0].Status != "running" {
		t.Fatalf("expected running job row, got %+v err=%v", rows, err)
	}
	jm.MarkDone("job_log_1", 0)
	rows, _ = store.ListJobs("ses_jlog")
	if len(rows) != 1 || rows[0].Status != "exited" || rows[0].ExitCode == nil || *rows[0].ExitCode != 0 || rows[0].EndedAt == nil {
		t.Fatalf("expected exited job row, got %+v", rows)
	}
	evs, _ = store.ReadAfter("ses_jlog", -1)
	var exited *eventstore.Event
	for i := range evs {
		if evs[i].Type == "job/exited" {
			exited = &evs[i]
		}
	}
	if exited == nil || !strings.Contains(string(exited.Data), `"exitCode":0`) {
		t.Fatalf("expected job/exited event, got %+v", evs)
	}
}

func TestServerJobOutputPersistedBlobFallback(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore.Open failed: %v", err)
	}
	defer store.Close()
	blobs := blob.New(t.TempDir())
	if _, err := store.OpenSession("ses_jblob", []string{"/tmp"}, "real"); err != nil {
		t.Fatalf("open session: %v", err)
	}
	jm := jobs.NewManager()
	srv := New(Options{Store: store, Blobs: blobs, Jobs: jm, DefaultRoots: []string{"/tmp"}})
	j, err := jm.Register("job_blob_1", "ses_jblob", "shell", 990400, nil)
	if err != nil {
		t.Fatalf("Register: %v", err)
	}
	j.AppendOutput([]byte("persisted output"), 1024)
	jm.MarkDone("job_blob_1", 0)

	evs, _ := store.ReadAfter("ses_jblob", -1)
	var exited *eventstore.Event
	for i := range evs {
		if evs[i].Type == "job/exited" {
			exited = &evs[i]
		}
	}
	if exited == nil || !strings.Contains(string(exited.Data), `"outputBlob":"`) {
		t.Fatalf("expected job/exited with outputBlob, got %+v", evs)
	}
	rec, ok, err := store.GetJob("ses_jblob", "job_blob_1")
	if err != nil || !ok || rec.OutputBlob == nil || !blobs.Has(*rec.OutputBlob) {
		t.Fatalf("expected persisted blob on job row, got %+v ok=%v err=%v", rec, ok, err)
	}
	refs, _ := store.ReferencedBlobHashes()
	if !refs[*rec.OutputBlob] {
		t.Fatal("expected blob_ref recorded for job output")
	}

	// Simulated host restart: fresh in-memory jobs manager still serves persisted output.
	jm2 := jobs.NewManager()
	srv2 := New(Options{Store: store, Blobs: blobs, Jobs: jm2, DefaultRoots: []string{"/tmp"}})
	w := httptest.NewRecorder()
	srv2.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/sessions/ses_jblob/jobs/job_blob_1/output?offset=0&limit=4", nil))
	if w.Code != http.StatusOK {
		t.Fatalf("persisted output failed: %d %s", w.Code, w.Body.String())
	}
	var slice jobs.OutputSlice
	if err := json.Unmarshal(w.Body.Bytes(), &slice); err != nil {
		t.Fatalf("decode output slice: %v", err)
	}
	if slice.Content != "pers" || slice.TotalBytes != 16 || slice.EOF || slice.NextOffset != 4 {
		t.Fatalf("unexpected persisted output slice: %+v", slice)
	}
	// Full read hits EOF.
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/sessions/ses_jblob/jobs/job_blob_1/output?offset=0&limit=1024", nil))
	if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), "persisted output") {
		t.Fatalf("live job output failed: %d %s", w.Code, w.Body.String())
	}
}

func TestServerRevertRestoresSnapshotAndCancelRedoes(t *testing.T) {
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore.Open failed: %v", err)
	}
	defer store.Close()
	snaps := snapshot.New(t.TempDir())
	if _, err := store.OpenSession("ses_rev", []string{root}, "real"); err != nil {
		t.Fatalf("open session: %v", err)
	}
	writeFile := func(name, content string) {
		t.Helper()
		if err := os.WriteFile(filepath.Join(root, name), []byte(content), 0o644); err != nil {
			t.Fatalf("write %s: %v", name, err)
		}
	}
	writeFile("a.txt", "v1")
	writeFile("b.txt", "keep")
	preOid, err := snaps.CreateSnapshot("ses_rev", root, "pre")
	if err != nil {
		t.Fatalf("pre snapshot: %v", err)
	}
	_ = store.InsertSnapshot(eventstore.SnapshotRecord{SnapshotID: "s_pre", SessionID: "ses_rev", Turn: 1, Step: 1, Phase: "pre", RepoOID: preOid})
	_, _ = store.Append("ses_rev", []eventstore.EventInput{{Type: "snapshot/created", Data: map[string]any{"snapshotId": "s_pre", "phase": "pre", "turn": 1, "step": 1}}})

	// Mutate workspace after the pre snapshot.
	writeFile("a.txt", "v2")
	writeFile("c.txt", "temp")
	postOid, _ := snaps.CreateSnapshot("ses_rev", root, "post")
	_ = store.InsertSnapshot(eventstore.SnapshotRecord{SnapshotID: "s_post", SessionID: "ses_rev", Turn: 1, Step: 2, Phase: "post", RepoOID: postOid})
	_, _ = store.Append("ses_rev", []eventstore.EventInput{{Type: "snapshot/created", Data: map[string]any{"snapshotId": "s_post", "phase": "post", "turn": 1, "step": 2}}})

	srv := New(Options{Store: store, Snapshots: snaps, DefaultRoots: []string{root}})
	// Stage using only targetSeq (auto-resolves the snapshot recorded at seq 0).
	w := httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions/ses_rev/revert/stage", strings.NewReader(`{"targetSeq":0}`)))
	if w.Code != http.StatusOK {
		t.Fatalf("stage revert failed: %d %s", w.Code, w.Body.String())
	}
	var staged map[string]any
	_ = json.Unmarshal(w.Body.Bytes(), &staged)
	rec := staged["revert"].(map[string]any)
	redoID, _ := rec["redoSnapshotId"].(string)
	if redoID == "" {
		t.Fatalf("expected redoSnapshotId, got %+v", staged)
	}
	if got, _ := os.ReadFile(filepath.Join(root, "a.txt")); string(got) != "v1" {
		t.Fatalf("expected a.txt restored to v1, got %q", string(got))
	}
	if _, err := os.Stat(filepath.Join(root, "c.txt")); !os.IsNotExist(err) {
		t.Fatalf("expected c.txt deleted by revert, err=%v", err)
	}
	if got, _ := os.ReadFile(filepath.Join(root, "b.txt")); string(got) != "keep" {
		t.Fatalf("untouched file b.txt changed: %q", string(got))
	}
	// Cancel restores the redo snapshot (a.txt back to v2, c.txt recreated).
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions/ses_rev/revert/cancel", strings.NewReader(`{"targetSeq":0}`)))
	if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), `"cancelled"`) {
		t.Fatalf("cancel revert failed: %d %s", w.Code, w.Body.String())
	}
	if got, _ := os.ReadFile(filepath.Join(root, "a.txt")); string(got) != "v2" {
		t.Fatalf("expected cancel to restore a.txt v2, got %q", string(got))
	}
	if got, _ := os.ReadFile(filepath.Join(root, "c.txt")); string(got) != "temp" {
		t.Fatalf("expected cancel to restore c.txt, got %q", string(got))
	}

	// Stage again and commit: files stay restored and status becomes committed.
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions/ses_rev/revert/stage", strings.NewReader(`{"targetSeq":0}`)))
	if w.Code != http.StatusOK {
		t.Fatalf("re-stage failed: %d %s", w.Code, w.Body.String())
	}
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions/ses_rev/revert/commit", strings.NewReader(`{"targetSeq":0}`)))
	if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), `"committed"`) {
		t.Fatalf("commit revert failed: %d %s", w.Code, w.Body.String())
	}
	if got, _ := os.ReadFile(filepath.Join(root, "a.txt")); string(got) != "v1" {
		t.Fatalf("expected committed revert to keep v1, got %q", string(got))
	}
}

func TestServerJobOutputParameterValidationAndKernelStartError(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore.Open failed: %v", err)
	}
	defer store.Close()
	_, _ = store.OpenSession("ses_jobval", []string{"/tmp"}, "real")
	jm := jobs.NewManager()
	if _, err := jm.Register("job_v1", "ses_jobval", "shell", 990600, nil); err != nil {
		t.Fatalf("Register: %v", err)
	}
	srv := New(Options{Store: store, Jobs: jm, DefaultRoots: []string{"/tmp"}})
	for _, query := range []string{"offset=-1", "offset=abc", "limit=0", "limit=-5", "limit=2000000", "limit=xyz"} {
		w := httptest.NewRecorder()
		srv.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/sessions/ses_jobval/jobs/job_v1/output?"+query, nil))
		if w.Code != http.StatusBadRequest {
			t.Fatalf("query %s: expected 400, got %d %s", query, w.Code, w.Body.String())
		}
	}

	// Kernel binary missing => create fails explicitly and does not leave an orphan session.
	sessions := ehabi.NewSessionManager(store, nil, nil, "/nonexistent/ruyi_kernel", "")
	srvK := New(Options{Store: store, Sessions: sessions, DefaultRoots: []string{"/tmp"}})
	w := httptest.NewRecorder()
	srvK.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions", strings.NewReader(`{"sessionId":"ses_badk"}`)))
	if w.Code != http.StatusInternalServerError || !strings.Contains(w.Body.String(), "KERNEL_START_FAILED") {
		t.Fatalf("expected KERNEL_START_FAILED, got %d %s", w.Code, w.Body.String())
	}
	if _, ok, _ := store.GetSession("ses_badk"); ok {
		t.Fatal("orphan session should be removed after kernel start failure")
	}

	// Resume also surfaces kernel start failures while keeping the persisted session.
	if _, err := store.OpenSession("ses_keep", []string{"/tmp"}, "real"); err != nil {
		t.Fatalf("seed ses_keep: %v", err)
	}
	w = httptest.NewRecorder()
	srvK.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions/ses_keep/resume", nil))
	if w.Code != http.StatusInternalServerError || !strings.Contains(w.Body.String(), "KERNEL_START_FAILED") {
		t.Fatalf("expected resume KERNEL_START_FAILED, got %d %s", w.Code, w.Body.String())
	}
	if _, ok, _ := store.GetSession("ses_keep"); !ok {
		t.Fatal("resume failure must keep persisted session")
	}

	// Resume on a live session returns alreadyLive without running recovery.
	fakeKernel := filepath.Join(t.TempDir(), "fake-live-kernel.sh")
	if err := os.WriteFile(fakeKernel, []byte("#!/bin/sh\nsleep 5\n"), 0o755); err != nil {
		t.Fatalf("write fake kernel failed: %v", err)
	}
	liveSessions := ehabi.NewSessionManager(store, nil, nil, fakeKernel, "")
	defer liveSessions.StopAll()
	srvLive := New(Options{Store: store, Sessions: liveSessions, DefaultRoots: []string{"/tmp"}})
	if _, err := store.OpenSession("ses_live_ok", []string{"/tmp"}, "dry-run"); err != nil {
		t.Fatalf("seed ses_live_ok: %v", err)
	}
	_, _ = store.Append("ses_live_ok", []eventstore.EventInput{
		{Type: "user/message", Data: map[string]any{"content": []map[string]string{{"type": "text", "text": "Fix login bug"}}}},
	})
	if err := liveSessions.StartSession(context.Background(), "ses_live_ok", []string{"/tmp"}, ""); err != nil {
		t.Fatalf("StartSession failed: %v", err)
	}
	w = httptest.NewRecorder()
	srvLive.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions/ses_live_ok/resume", nil))
	if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), `"alreadyLive":true`) {
		t.Fatalf("expected alreadyLive on live resume, got %d %s", w.Code, w.Body.String())
	}

	// Session list surfaces mode and first prompt title.
	w = httptest.NewRecorder()
	srvLive.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/sessions", nil))
	if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), `"mode":"dry-run"`) || !strings.Contains(w.Body.String(), `"title":"Fix login bug"`) {
		t.Fatalf("expected mode and title in /sessions, got %d %s", w.Code, w.Body.String())
	}

	// Ephemeral stream.delta frames are forwarded over SSE without altering seq.
	sCtx, sCancel := context.WithCancel(context.Background())
	defer sCancel()
	sReq := httptest.NewRequest(http.MethodGet, "/sessions/ses_live_ok/stream?after=-1", nil).WithContext(sCtx)
	sw := httptest.NewRecorder()
	doneCh := make(chan struct{})
	go func() {
		srvLive.ServeHTTP(sw, sReq)
		close(doneCh)
	}()
	time.Sleep(30 * time.Millisecond)
	liveSessions.EmitStream("ses_live_ok", "eff_1", "text-delta", "hello ")
	liveSessions.EmitStream("ses_live_ok", "eff_1", "reasoning-delta", "think ")
	time.Sleep(30 * time.Millisecond)
	sCancel()
	<-doneCh
	sseBody := sw.Body.String()
	if !strings.Contains(sseBody, "event: stream.delta") || !strings.Contains(sseBody, `"text":"hello "`) || !strings.Contains(sseBody, `"type":"reasoning-delta"`) {
		t.Fatalf("expected stream.delta SSE events, got %s", sseBody)
	}
}

func TestServerModelRoutePolicy(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore.Open failed: %v", err)
	}
	defer store.Close()
	reg := provider.NewRegistry(provider.RegistryOptions{Env: map[string]string{}, AuthFilePath: "/nonexistent/auth.json"})
	srv := New(Options{Store: store, Providers: reg, DefaultRoots: []string{"/tmp"}})
	w := httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions", strings.NewReader(`{"sessionId":"ses_route"}`)))
	if w.Code != http.StatusCreated {
		t.Fatalf("seed session failed: %d %s", w.Code, w.Body.String())
	}
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions/ses_route/mode", strings.NewReader(`{"route":"magpie/claude-sonnet-4"}`)))
	if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), `"route":"magpie/claude-sonnet-4"`) {
		t.Fatalf("set route failed: %d %s", w.Code, w.Body.String())
	}
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/sessions/ses_route/policy", nil))
	if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), `"route":"magpie/claude-sonnet-4"`) {
		t.Fatalf("get route failed: %d %s", w.Code, w.Body.String())
	}
	if got := ehabi.PolicyRoute(store, "ses_route"); got != "magpie/claude-sonnet-4" {
		t.Fatalf("PolicyRoute mismatch: %q", got)
	}
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions/ses_route/mode", strings.NewReader(`{"route":"unknown/model"}`)))
	if w.Code != http.StatusBadRequest || !strings.Contains(w.Body.String(), "INVALID_ROUTE") {
		t.Fatalf("expected INVALID_ROUTE, got %d %s", w.Code, w.Body.String())
	}
	// ehabi policy.get exposes route to the kernel.
	eSrv := ehabi.NewServer(ehabi.Options{Store: store, Providers: reg, WorkspaceRoots: []string{"/tmp"}})
	eSrv.Handle(context.Background(), []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_route"}}`))
	resp := eSrv.Handle(context.Background(), []byte(`{"jsonrpc":"2.0","id":2,"method":"policy.get","params":{}}`))
	m := resp.Result.(map[string]any)
	if m["route"] != "magpie/claude-sonnet-4" {
		t.Fatalf("expected policy.get route, got %+v", m)
	}
}

func TestServerOTELTraceExport(t *testing.T) {
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("eventstore.Open failed: %v", err)
	}
	defer store.Close()
	srv := New(Options{Store: store, DefaultRoots: []string{"/tmp"}})
	w := httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/sessions", strings.NewReader(`{"sessionId":"ses_otel"}`)))
	if w.Code != http.StatusCreated {
		t.Fatalf("seed session failed: %d %s", w.Code, w.Body.String())
	}
	_, err = store.Append("ses_otel", []eventstore.EventInput{
		{Type: "turn/start", Data: map[string]any{"turn": 1}, Time: 1000},
		{Type: "step/start", Data: map[string]any{"turn": 1, "step": 1}, Time: 1010},
		{Type: "tool/call", Data: map[string]any{"turn": 1, "step": 1, "callId": "c1", "name": "read"}, Time: 1020},
		{Type: "tool/call", Data: map[string]any{"turn": 1, "step": 1, "callId": "c2", "name": "edit"}, Time: 1030},
		{Type: "step/end", Data: map[string]any{"turn": 1, "step": 1}, Time: 1050},
		{Type: "step/start", Data: map[string]any{"turn": 1, "step": 2}, Time: 1060},
		{Type: "step/end", Data: map[string]any{"turn": 1, "step": 2}, Time: 1100},
		{Type: "turn/end", Data: map[string]any{"turn": 1, "reason": "completed"}, Time: 1110},
		{Type: "turn/start", Data: map[string]any{"turn": 2}, Time: 2000},
		{Type: "turn/end", Data: map[string]any{"turn": 2, "reason": "aborted"}, Time: 2100},
	})
	if err != nil {
		t.Fatalf("append events: %v", err)
	}
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/sessions/ses_otel/export?format=otel", nil))
	if w.Code != http.StatusOK {
		t.Fatalf("otel export failed: %d %s", w.Code, w.Body.String())
	}
	var doc struct {
		ResourceSpans []struct {
			Resource struct {
				Attributes []struct {
					Key   string `json:"key"`
					Value struct {
						StringValue string `json:"stringValue"`
					} `json:"value"`
				} `json:"attributes"`
			} `json:"resource"`
			ScopeSpans []struct {
				Scope struct {
					Name string `json:"name"`
				} `json:"scope"`
				Spans []struct {
					TraceID           string `json:"traceId"`
					SpanID            string `json:"spanId"`
					ParentSpanID      string `json:"parentSpanId"`
					Name              string `json:"name"`
					Kind              int    `json:"kind"`
					StartTimeUnixNano string `json:"startTimeUnixNano"`
					EndTimeUnixNano   string `json:"endTimeUnixNano"`
					Status            struct {
						Code int `json:"code"`
					} `json:"status"`
					Attributes []struct {
						Key   string `json:"key"`
						Value struct {
							IntValue string `json:"intValue"`
						} `json:"value"`
					} `json:"attributes"`
				} `json:"spans"`
			} `json:"scopeSpans"`
		} `json:"resourceSpans"`
	}
	if err := json.Unmarshal(w.Body.Bytes(), &doc); err != nil {
		t.Fatalf("decode otel export: %v", err)
	}
	if len(doc.ResourceSpans) != 1 || len(doc.ResourceSpans[0].Resource.Attributes) == 0 {
		t.Fatalf("unexpected resourceSpans: %+v", doc)
	}
	foundService := false
	for _, a := range doc.ResourceSpans[0].Resource.Attributes {
		if a.Key == "service.name" && a.Value.StringValue == "ruyi-host" {
			foundService = true
		}
	}
	if !foundService {
		t.Fatalf("missing service.name attribute: %+v", doc.ResourceSpans[0].Resource.Attributes)
	}
	spans := doc.ResourceSpans[0].ScopeSpans[0].Spans
	byName := map[string]int{}
	for i, sp := range spans {
		byName[sp.Name] = i
		if len(sp.TraceID) != 32 || len(sp.SpanID) != 16 {
			t.Fatalf("invalid span ids: %+v", sp)
		}
		if sp.StartTimeUnixNano == "" || sp.EndTimeUnixNano == "" {
			t.Fatalf("missing span timestamps: %+v", sp)
		}
	}
	if len(spans) != 4 {
		t.Fatalf("expected 4 spans (2 turns + 2 steps), got %d: %+v", len(spans), spans)
	}
	turn1 := spans[byName["turn.1"]]
	step1 := spans[byName["turn.1.step.1"]]
	step2 := spans[byName["turn.1.step.2"]]
	turn2 := spans[byName["turn.2"]]
	if step1.ParentSpanID != turn1.SpanID || step2.ParentSpanID != turn1.SpanID || step1.TraceID != turn1.TraceID {
		t.Fatalf("step spans must parent to turn span: turn=%+v step1=%+v", turn1, step1)
	}
	if turn1.Status.Code != 1 || turn2.Status.Code != 2 {
		t.Fatalf("expected OK/ERROR statuses, got turn1=%+v turn2=%+v", turn1.Status, turn2.Status)
	}
	if step1.EndTimeUnixNano != "1050000000" || turn1.EndTimeUnixNano != "1110000000" {
		t.Fatalf("unexpected span timing: step1=%s turn1=%s", step1.EndTimeUnixNano, turn1.EndTimeUnixNano)
	}
	toolCalls := ""
	for _, a := range step1.Attributes {
		if a.Key == "ruyi.tool_calls" {
			toolCalls = a.Value.IntValue
		}
	}
	if toolCalls != "2" {
		t.Fatalf("expected 2 tool calls attributed to step 1, got %q", toolCalls)
	}
}

func TestServerSnapshotDiffAndProviderReload(t *testing.T) {
	dir := t.TempDir()
	authPath := filepath.Join(dir, "auth.json")
	_ = os.WriteFile(authPath, []byte(`{}`), 0o600)
	reg := provider.NewRegistry(provider.RegistryOptions{
		Env:          map[string]string{},
		AuthFilePath: authPath,
	})
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	defer store.Close()

	ws := t.TempDir()
	snaps := snapshot.New(t.TempDir())
	srv := New(Options{
		ClientToken:  "tok_diff",
		Providers:    reg,
		Store:        store,
		Snapshots:    snaps,
		DefaultRoots: []string{ws},
	})

	// 1. Reload auth.json via POST /providers/reload
	_ = os.WriteFile(authPath, []byte(`{"deepseek":{"key":"sk-reloaded"}}`), 0o600)
	req := httptest.NewRequest(http.MethodPost, "/providers/reload", nil)
	req.Header.Set("Authorization", "Bearer tok_diff")
	w := httptest.NewRecorder()
	srv.ServeHTTP(w, req)
	if w.Code != http.StatusOK {
		t.Fatalf("POST /providers/reload failed: code=%d body=%s", w.Code, w.Body.String())
	}
	if _, src, ok := reg.ResolveAuth("deepseek"); !ok || src != "auth-file" {
		t.Fatalf("expected deepseek configured from auth-file after reload, got ok=%v src=%s", ok, src)
	}

	// 2. Create session + 2 shadow-git snapshots and fetch unified diff
	createReq := httptest.NewRequest(http.MethodPost, "/sessions", bytes.NewBufferString(`{"sessionId":"ses_diff_http"}`))
	createReq.Header.Set("Authorization", "Bearer tok_diff")
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, createReq)
	if w.Code != http.StatusCreated && w.Code != http.StatusOK {
		t.Fatalf("POST /sessions failed: code=%d body=%s", w.Code, w.Body.String())
	}
	_ = os.WriteFile(filepath.Join(ws, "app.txt"), []byte("one\n"), 0o644)
	oid1, err := snaps.CreateSnapshot("ses_diff_http", ws, "pre")
	if err != nil {
		t.Fatalf("snap 1: %v", err)
	}
	_ = store.InsertSnapshot(eventstore.SnapshotRecord{SnapshotID: "snap_1", SessionID: "ses_diff_http", Turn: 1, Step: 1, Phase: "pre", RepoOID: oid1})

	_ = os.WriteFile(filepath.Join(ws, "app.txt"), []byte("one\ntwo\n"), 0o644)
	oid2, err := snaps.CreateSnapshot("ses_diff_http", ws, "post")
	if err != nil {
		t.Fatalf("snap 2: %v", err)
	}
	_ = store.InsertSnapshot(eventstore.SnapshotRecord{SnapshotID: "snap_2", SessionID: "ses_diff_http", Turn: 1, Step: 1, Phase: "post", RepoOID: oid2})

	diffReq := httptest.NewRequest(http.MethodGet, "/sessions/ses_diff_http/snapshots/diff?from=snap_1&to=snap_2", nil)
	diffReq.Header.Set("Authorization", "Bearer tok_diff")
	w = httptest.NewRecorder()
	srv.ServeHTTP(w, diffReq)
	if w.Code != http.StatusOK {
		t.Fatalf("GET /snapshots/diff failed: code=%d body=%s", w.Code, w.Body.String())
	}
	var payload struct {
		FromSnapshotID string   `json:"fromSnapshotId"`
		ToSnapshotID   string   `json:"toSnapshotId"`
		Paths          []string `json:"paths"`
		Diff           string   `json:"diff"`
		Truncated      bool     `json:"truncated"`
	}
	if err := json.Unmarshal(w.Body.Bytes(), &payload); err != nil {
		t.Fatalf("decode diff response: %v", err)
	}
	if payload.FromSnapshotID != "snap_1" || payload.ToSnapshotID != "snap_2" || payload.Truncated {
		t.Fatalf("unexpected diff metadata: %+v", payload)
	}
	if len(payload.Paths) != 1 || payload.Paths[0] != "app.txt" || !strings.Contains(payload.Diff, "+two") {
		t.Fatalf("unexpected diff body: %+v", payload)
	}
}
