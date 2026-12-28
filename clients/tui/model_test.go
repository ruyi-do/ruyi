package main

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestParseSSEEvent(t *testing.T) {
	lines := []string{
		"id: 3",
		"event: session.event",
		`data: {"seq":3,"time":100,"type":"turn/start","data":{"turn":1}}`,
	}
	ev, ok, err := ParseSSEEvent(lines)
	if err != nil || !ok || ev == nil {
		t.Fatalf("expected event, got ok=%v err=%v", ok, err)
	}
	if ev.Seq != 3 || ev.Type != "turn/start" {
		t.Fatalf("unexpected event: %+v", ev)
	}
}

func TestMVUSteerQueueAndMode(t *testing.T) {
	m := NewModel("ses_1")
	m.Input = "fix bug"
	m, actions := Update(m, KeyMsg{Key: "enter"})
	if len(actions) != 1 || actions[0].Kind != "send-prompt" || actions[0].Delivery != "steer" || actions[0].Text != "fix bug" {
		t.Fatalf("expected steer prompt action, got %+v", actions)
	}

	m.Input = "run tests"
	m, _ = Update(m, KeyMsg{Key: "ctrl+x"})
	m, actions = Update(m, KeyMsg{Key: "enter"})
	if len(actions) != 1 || actions[0].Delivery != "queue" || actions[0].Text != "run tests" {
		t.Fatalf("expected queue prompt action, got %+v", actions)
	}

	m, actions = Update(m, KeyMsg{Key: "ctrl+p"})
	if m.Preset != "plan" || len(actions) != 1 || actions[0].Preset != "plan" {
		t.Fatalf("expected plan mode toggle, got preset=%s actions=%+v", m.Preset, actions)
	}
}

func TestMVUApprovalDisplaysExactPattern(t *testing.T) {
	m := NewModel("ses_2")
	m, _ = Update(m, ApprovalListMsg{
		Approvals: []PendingApproval{{
			ApprovalID:    "apr_1",
			ToolName:      "shell",
			Action:        "shell",
			Resource:      "printf hi",
			SuggestedRule: &SavedRule{Action: "shell", Resource: "printf *"},
		}},
	})
	view := View(m)
	if !strings.Contains(view, "printf *") {
		t.Fatalf("expected savedRule pattern in view, got:\n%s", view)
	}
	m, actions := Update(m, KeyMsg{Key: "a"})
	if len(actions) != 1 || actions[0].Kind != "approve" || actions[0].Decision != "allow" || actions[0].SavedRule == nil || actions[0].SavedRule.Resource != "printf *" {
		t.Fatalf("expected allow-always action, got %+v", actions)
	}
}

func TestMVUUndoRedoAndDedup(t *testing.T) {
	m := NewModel("ses_3")
	snap := SessionEvent{Seq: 4, Type: "snapshot/created", Data: json.RawMessage(`{"phase":"pre","snapshotId":"snap_1"}`)}
	m, _ = Update(m, EventMsg{Event: snap})
	// duplicate seq ignored
	m, _ = Update(m, EventMsg{Event: snap})
	if m.LastSeq != 4 || m.LastPreSnapSeq == nil || *m.LastPreSnapSeq != 4 {
		t.Fatalf("unexpected snapshot state: seq=%d pre=%v", m.LastSeq, m.LastPreSnapSeq)
	}
	m, actions := Update(m, KeyMsg{Key: "ctrl+z"})
	if len(actions) != 1 || actions[0].Kind != "undo" || actions[0].TargetSeq != 4 || actions[0].SnapshotID != "snap_1" {
		t.Fatalf("expected undo action with snapshot id, got %+v", actions)
	}
	m, _ = Update(m, EventMsg{Event: SessionEvent{Seq: 5, Type: "revert/staged", Data: json.RawMessage(`{"targetSeq":4}`)}})
	m, actions = Update(m, KeyMsg{Key: "ctrl+y"})
	if len(actions) != 1 || actions[0].Kind != "redo" || actions[0].TargetSeq != 4 {
		t.Fatalf("expected redo action, got %+v", actions)
	}
}

func TestHTTPClientCreateAndPrompt(t *testing.T) {
	var gotDelivery string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch {
		case r.Method == http.MethodPost && r.URL.Path == "/sessions":
			_, _ = w.Write([]byte(`{"sessionId":"ses_test"}`))
		case r.Method == http.MethodPost && r.URL.Path == "/sessions/ses_test/prompt":
			var body map[string]string
			_ = json.NewDecoder(r.Body).Decode(&body)
			gotDelivery = body["delivery"]
			w.WriteHeader(http.StatusAccepted)
			_, _ = w.Write([]byte(`{"inputId":"inp_1"}`))
		default:
			w.WriteHeader(http.StatusNotFound)
		}
	}))
	defer srv.Close()

	c := NewClient(srv.URL)
	sid, err := c.CreateSession(context.Background(), "")
	if err != nil || sid != "ses_test" {
		t.Fatalf("CreateSession failed: sid=%s err=%v", sid, err)
	}
	if err := c.SendPrompt(context.Background(), sid, "hello", "queue"); err != nil {
		t.Fatalf("SendPrompt failed: %v", err)
	}
	if gotDelivery != "queue" {
		t.Fatalf("expected queue delivery, got %q", gotDelivery)
	}
}

func TestMVUQuestionsJobsAndBearerAuth(t *testing.T) {
	m := NewModel("ses_q")
	m, _ = Update(m, QuestionListMsg{
		Questions: []PendingQuestion{{
			QuestionID: "q_1",
			Questions:  json.RawMessage(`[{"header":"Choice","question":"Pick one"}]`),
		}},
	})
	m, _ = Update(m, JobListMsg{
		Jobs: []JobRecord{{JobID: "job_1", Kind: "shell", Status: "running"}},
	})
	m, _ = Update(m, KeyMsg{Key: "ctrl+j"})
	view := View(m)
	if !strings.Contains(view, "[QUESTION PENDING]") || !strings.Contains(view, "q_1") {
		t.Fatalf("expected pending question in view, got:\n%s", view)
	}
	if !strings.Contains(view, "[Background Jobs]") || !strings.Contains(view, "job_1") {
		t.Fatalf("expected background job in view, got:\n%s", view)
	}
	m.Input = "/answer TypeScript"
	m, actions := Update(m, KeyMsg{Key: "enter"})
	if len(actions) != 1 || actions[0].Kind != "answer" || actions[0].QuestionID != "q_1" || actions[0].Text != "TypeScript" {
		t.Fatalf("expected answer action, got %+v", actions)
	}
	m.Input = "/kill job_1"
	m, actions = Update(m, KeyMsg{Key: "enter"})
	if len(actions) != 1 || actions[0].Kind != "kill-job" || actions[0].JobID != "job_1" {
		t.Fatalf("expected kill-job action, got %+v", actions)
	}

	var gotAuth string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		gotAuth = r.Header.Get("Authorization")
		_, _ = w.Write([]byte(`{"jobs":[]}`))
	}))
	defer srv.Close()
	c := NewClient(srv.URL)
	c.Token = "tok_secret"
	if _, err := c.ListJobs(context.Background(), "ses_q"); err != nil {
		t.Fatalf("ListJobs failed: %v", err)
	}
	if gotAuth != "Bearer tok_secret" {
		t.Fatalf("expected Bearer auth header, got %q", gotAuth)
	}
}

func TestParseSSEMultiLineAndSubscribeTrailingFrame(t *testing.T) {
	lines := []string{
		"event: session.event",
		`data: {"seq":7,"time":200,`,
		`data: "type":"turn/end","data":{"reason":"completed"}}`,
	}
	ev, ok, err := ParseSSEEvent(lines)
	if err != nil || !ok || ev == nil {
		t.Fatalf("expected multi-line event, got ok=%v err=%v", ok, err)
	}
	if ev.Seq != 7 || ev.Type != "turn/end" {
		t.Fatalf("unexpected event: %+v", ev)
	}

	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/event-stream")
		// Intentionally omit trailing blank line to verify EOF flush.
		_, _ = w.Write([]byte("id: 1\r\nevent: session.event\r\ndata: {\"seq\":1,\"time\":1,\"type\":\"turn/start\",\"data\":{\"turn\":1}}"))
	}))
	defer srv.Close()
	var got []SessionEvent
	if err := NewClient(srv.URL).Subscribe(context.Background(), "ses_eof", -1, func(ev SessionEvent) {
		got = append(got, ev)
	}); err != nil {
		t.Fatalf("Subscribe failed: %v", err)
	}
	if len(got) != 1 || got[0].Seq != 1 || got[0].Type != "turn/start" {
		t.Fatalf("expected trailing SSE frame on EOF, got %+v", got)
	}
}

func TestMVUSlashCommandsViewportAndNewEvents(t *testing.T) {
	m := NewModel("ses_cmd")
	m, actions := Update(m, SubmitLineMsg{Line: "/mode plan"})
	if m.Preset != "plan" || len(actions) != 1 || actions[0].Kind != "set-mode" || actions[0].Preset != "plan" {
		t.Fatalf("expected /mode plan, got preset=%s actions=%+v", m.Preset, actions)
	}
	m, actions = Update(m, SubmitLineMsg{Line: "/mode build"})
	if m.Preset != "build" || len(actions) != 1 || actions[0].Preset != "build" {
		t.Fatalf("expected /mode build, got preset=%s actions=%+v", m.Preset, actions)
	}
	m, actions = Update(m, SubmitLineMsg{Line: "/mode bogus"})
	if len(actions) != 0 || !strings.Contains(m.Notice, "usage:") {
		t.Fatalf("expected invalid mode notice, got notice=%q actions=%+v", m.Notice, actions)
	}

	checks := []struct {
		line string
		kind string
	}{
		{"/queue next step", "send-prompt"},
		{"/sessions", "list-sessions"},
		{"/switch ses_2", "switch-session"},
		{"/fork ses_fork", "fork-session"},
		{"/compact", "compact"},
		{"/interrupt", "interrupt"},
		{"/output job_9", "job-output"},
		{"/input job_9 yes", "job-input"},
		{"/unrule rule_1", "remove-rule"},
		{"/quit", "quit"},
	}
	for _, tc := range checks {
		_, acts := Update(m, SubmitLineMsg{Line: tc.line})
		if len(acts) != 1 || acts[0].Kind != tc.kind {
			t.Fatalf("%q: expected %s, got %+v", tc.line, tc.kind, acts)
		}
	}

	m, _ = Update(m, SubmitLineMsg{Line: "/help"})
	if !m.ShowHelp || !strings.Contains(View(m), "[Commands]") {
		t.Fatalf("expected help panel in view")
	}

	m, _ = Update(m, EventMsg{Event: SessionEvent{Seq: 1, Type: "turn/start", Data: json.RawMessage(`{"turn":1}`)}})
	if !m.TurnRunning {
		t.Fatalf("expected TurnRunning=true after turn/start")
	}
	m, _ = Update(m, EventMsg{Event: SessionEvent{Seq: 2, Type: "turn/end", Data: json.RawMessage(`{"reason":"completed"}`)}})
	if m.TurnRunning {
		t.Fatalf("expected TurnRunning=false after turn/end")
	}
	m, _ = Update(m, EventMsg{Event: SessionEvent{Seq: 3, Type: "loop/tripped", Data: json.RawMessage(`{"rule":"repeat_call","action":"L1"}`)}})
	m, _ = Update(m, EventMsg{Event: SessionEvent{Seq: 4, Type: "compaction/summary", Data: json.RawMessage(`{"strategy":"mechanical"}`)}})
	m, _ = Update(m, EventMsg{Event: SessionEvent{Seq: 5, Type: "policy/set", Data: json.RawMessage(`{"key":"approval","value":"never"}`)}})
	if m.ApprovalPolicy != "never" {
		t.Fatalf("expected approval policy never, got %q", m.ApprovalPolicy)
	}

	// Verify viewport windowing hides older cards beyond maxVisibleCards.
	for i := 6; i <= 40; i++ {
		m, _ = Update(m, EventMsg{Event: SessionEvent{Seq: i, Type: "job/started", Data: json.RawMessage(`{}`)}})
	}
	view := View(m)
	if !strings.Contains(view, "earlier cards hidden") {
		t.Fatalf("expected viewport truncation indicator, got:\n%s", view)
	}
	m, _ = Update(m, SubmitLineMsg{Line: "/clear"})
	if len(m.Cards) != 0 {
		t.Fatalf("expected /clear to clear local cards")
	}
}

func TestHTTPClientExtendedEndpoints(t *testing.T) {
	var seen []string
	var getContentType string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		seen = append(seen, r.Method+" "+r.URL.Path)
		if r.Method == http.MethodGet && r.URL.Path == "/sessions" {
			getContentType = r.Header.Get("Content-Type")
			_, _ = w.Write([]byte(`{"sessions":[{"sessionId":"ses_1"}]}`))
			return
		}
		if r.URL.Path == "/sessions/ses_1/fork" {
			_, _ = w.Write([]byte(`{"childId":"ses_child"}`))
			return
		}
		if r.URL.Path == "/sessions/ses_1/interrupt" {
			_, _ = w.Write([]byte(`{"cancelledInputs":["i1","i2"]}`))
			return
		}
		if r.URL.Path == "/sessions/ses_1/control" {
			var body map[string]any
			_ = json.NewDecoder(r.Body).Decode(&body)
			if body["control"] != "compact" {
				http.Error(w, "expected control=compact", http.StatusBadRequest)
				return
			}
			_, _ = w.Write([]byte(`{"ok":true}`))
			return
		}
		if r.URL.Path == "/sessions/ses_1/jobs/job_1/output" {
			_, _ = w.Write([]byte(`{"jobId":"job_1","status":"exited","content":"ok","offset":0,"nextOffset":2,"totalBytes":2,"eof":true}`))
			return
		}
		_, _ = w.Write([]byte(`{"ok":true}`))
	}))
	defer srv.Close()
	c := NewClient(srv.URL)
	ctx := context.Background()
	sessions, err := c.ListSessions(ctx)
	if err != nil || len(sessions) != 1 || sessions[0].SessionID != "ses_1" {
		t.Fatalf("ListSessions failed: %+v err=%v", sessions, err)
	}
	if getContentType != "" {
		t.Fatalf("expected empty Content-Type on GET, got %q", getContentType)
	}
	child, err := c.ForkSession(ctx, "ses_1", "ses_child")
	if err != nil || child != "ses_child" {
		t.Fatalf("ForkSession failed: child=%s err=%v", child, err)
	}
	if err := c.Compact(ctx, "ses_1"); err != nil {
		t.Fatalf("Compact failed: %v", err)
	}
	cancelled, err := c.Interrupt(ctx, "ses_1")
	if err != nil || cancelled != 2 {
		t.Fatalf("Interrupt failed: cancelled=%d err=%v", cancelled, err)
	}
	if err := c.RemoveRule(ctx, "ses_1", "rule_1"); err != nil {
		t.Fatalf("RemoveRule failed: %v", err)
	}
	out, err := c.GetJobOutput(ctx, "ses_1", "job_1", 0, 1024)
	if err != nil || out.Content != "ok" {
		t.Fatalf("GetJobOutput failed: %+v err=%v", out, err)
	}
	if err := c.SendJobInput(ctx, "ses_1", "job_1", "yes\n"); err != nil {
		t.Fatalf("SendJobInput failed: %v", err)
	}
	if err := c.CommitRevert(ctx, "ses_1", 4); err != nil {
		t.Fatalf("CommitRevert failed: %v", err)
	}
	if len(seen) != 8 {
		t.Fatalf("expected 8 requests, got %v", seen)
	}
}

func TestMVUModelsAndModelRouteSwitch(t *testing.T) {
	m := NewModel("ses_m")
	m, actions := Update(m, SubmitLineMsg{Line: "/models"})
	if len(actions) != 1 || actions[0].Kind != "list-models" {
		t.Fatalf("expected list-models action, got %+v", actions)
	}
	m, _ = Update(m, ModelListMsg{
		DefaultModel: "deepseek/deepseek-flash",
		Models: []ModelSummary{
			{ID: "deepseek/deepseek-flash", Configured: true},
			{ID: "openai/gpt-4.1", Configured: false},
		},
	})
	view := View(m)
	if !strings.Contains(view, "[Models]") || !strings.Contains(view, "deepseek/deepseek-flash [ready]") || !strings.Contains(view, "openai/gpt-4.1 [no-key]") {
		t.Fatalf("unexpected models view:\n%s", view)
	}
	m, actions = Update(m, SubmitLineMsg{Line: "/model ollama/qwen3-coder"})
	if m.ActiveModel != "ollama/qwen3-coder" || len(actions) != 1 || actions[0].Kind != "set-model" || actions[0].Model != "ollama/qwen3-coder" {
		t.Fatalf("expected set-model action, got model=%s actions=%+v", m.ActiveModel, actions)
	}
	m, _ = Update(m, EventMsg{Event: SessionEvent{Seq: 1, Type: "policy/set", Data: json.RawMessage(`{"key":"route","value":"openai/gpt-4.1"}`)}})
	if m.ActiveModel != "openai/gpt-4.1" {
		t.Fatalf("expected route event to update ActiveModel, got %q", m.ActiveModel)
	}

	var gotRoute string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method == http.MethodGet && r.URL.Path == "/models" {
			_, _ = w.Write([]byte(`{"defaultModel":"deepseek/deepseek-flash","models":[{"id":"deepseek/deepseek-flash","configured":true}]}`))
			return
		}
		if r.Method == http.MethodPost && r.URL.Path == "/sessions/ses_m/mode" {
			var body map[string]string
			_ = json.NewDecoder(r.Body).Decode(&body)
			gotRoute = body["route"]
			_, _ = w.Write([]byte(`{"ok":true}`))
			return
		}
		w.WriteHeader(http.StatusNotFound)
	}))
	defer srv.Close()
	c := NewClient(srv.URL)
	def, list, err := c.ListModels(context.Background())
	if err != nil || def != "deepseek/deepseek-flash" || len(list) != 1 {
		t.Fatalf("ListModels failed: def=%s list=%+v err=%v", def, list, err)
	}
	if err := c.SetModel(context.Background(), "ses_m", "ollama/qwen3-coder"); err != nil || gotRoute != "ollama/qwen3-coder" {
		t.Fatalf("SetModel failed: route=%q err=%v", gotRoute, err)
	}
}

func TestStageRevertSendsSnapshotID(t *testing.T) {
	var body map[string]any
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/sessions/ses_1/revert/stage" {
			http.NotFound(w, r)
			return
		}
		_ = json.NewDecoder(r.Body).Decode(&body)
		_, _ = w.Write([]byte(`{"ok":true}`))
	}))
	defer srv.Close()
	c := NewClient(srv.URL)
	if err := c.StageRevert(context.Background(), "ses_1", 4, "snap_1"); err != nil {
		t.Fatalf("StageRevert failed: %v", err)
	}
	if body["targetSeq"].(float64) != 4 || body["snapshotId"] != "snap_1" {
		t.Fatalf("unexpected stage revert body: %+v", body)
	}
}
