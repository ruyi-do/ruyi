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
	snap := SessionEvent{Seq: 4, Type: "snapshot/created", Data: json.RawMessage(`{"phase":"pre"}`)}
	m, _ = Update(m, EventMsg{Event: snap})
	// duplicate seq ignored
	m, _ = Update(m, EventMsg{Event: snap})
	if m.LastSeq != 4 || m.LastPreSnapSeq == nil || *m.LastPreSnapSeq != 4 {
		t.Fatalf("unexpected snapshot state: seq=%d pre=%v", m.LastSeq, m.LastPreSnapSeq)
	}
	m, actions := Update(m, KeyMsg{Key: "ctrl+z"})
	if len(actions) != 1 || actions[0].Kind != "undo" || actions[0].TargetSeq != 4 {
		t.Fatalf("expected undo action, got %+v", actions)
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
