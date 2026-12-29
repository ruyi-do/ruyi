package httpapi

import (
	"encoding/json"
	"testing"

	"ruyi.local/host/eventstore"
)

func TestBuildOTLPTracesProjectsTurnsAndStepsDeterministically(t *testing.T) {
	ses := eventstore.SessionSummary{SessionID: "ses_otel"}
	events := []eventstore.Event{
		{Seq: 0, Time: 1000, Type: "turn/start", Data: json.RawMessage(`{"turn":1}`)},
		{Seq: 1, Time: 1010, Type: "step/start", Data: json.RawMessage(`{"turn":1,"step":1}`)},
		{Seq: 2, Time: 1020, Type: "tool/call", Data: json.RawMessage(`{"turn":1,"step":1,"name":"read"}`)},
		{Seq: 3, Time: 1030, Type: "tool/call", Data: json.RawMessage(`{"name":"edit"}`)},
		{Seq: 4, Time: 1050, Type: "step/end", Data: json.RawMessage(`{"turn":1,"step":1}`)},
		{Seq: 5, Time: 1100, Type: "turn/end", Data: json.RawMessage(`{"turn":1,"reason":"completed"}`)},
		{Seq: 6, Time: 2000, Type: "turn/start", Data: json.RawMessage(`{"turn":2}`)},
		{Seq: 7, Time: 2020, Type: "step/start", Data: json.RawMessage(`{"turn":2,"step":1}`)},
		{Seq: 8, Time: 2050, Type: "turn/end", Data: json.RawMessage(`{"turn":2,"reason":"interrupted"}`)},
	}

	exp1 := buildOTLPTraces(ses, events)
	exp2 := buildOTLPTraces(ses, events)
	b1, _ := json.Marshal(exp1)
	b2, _ := json.Marshal(exp2)
	if string(b1) != string(b2) {
		t.Fatalf("OTLP trace export must be deterministic")
	}

	if len(exp1.ResourceSpans) != 1 || len(exp1.ResourceSpans[0].ScopeSpans) != 1 {
		t.Fatalf("unexpected resource/scope span count: %+v", exp1)
	}
	spans := exp1.ResourceSpans[0].ScopeSpans[0].Spans
	if len(spans) != 4 {
		t.Fatalf("expected 4 spans (2 turns + 2 steps), got %d", len(spans))
	}

	t1, s1, t2, s2 := spans[0], spans[1], spans[2], spans[3]
	if t1.TraceID != t2.TraceID || len(t1.TraceID) != 32 || len(t1.SpanID) != 16 {
		t.Fatalf("unexpected trace/span id shapes: trace=%q span=%q", t1.TraceID, t1.SpanID)
	}
	if t1.Name != "turn.1" || t1.Status.Code != 1 || t1.StartTimeUnixNano != "1000000000" || t1.EndTimeUnixNano != "1100000000" {
		t.Fatalf("unexpected turn 1 span: %+v", t1)
	}
	if s1.ParentSpanID != t1.SpanID || s1.Status.Code != 1 {
		t.Fatalf("unexpected step 1 span: %+v", s1)
	}
	toolCalls := ""
	for _, kv := range s1.Attributes {
		if kv.Key == "ruyi.tool_calls" {
			toolCalls = kv.Value.IntValue
		}
	}
	if toolCalls != "2" {
		t.Fatalf("expected 2 tool calls on step 1, got %q", toolCalls)
	}
	if t2.Status.Code != 2 || t2.Status.Message != "interrupted" {
		t.Fatalf("expected interrupted turn 2 status=2, got %+v", t2.Status)
	}
	if s2.Status.Code != 2 || s2.Status.Message != "step interrupted" {
		t.Fatalf("expected unended step 2 status=2, got %+v", s2.Status)
	}
	if unixNano(-5) != "0" {
		t.Fatalf("expected negative timestamp clamped to 0, got %q", unixNano(-5))
	}
}
