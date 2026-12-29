package httpapi

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"math"
	"strconv"

	"ruyi.local/host/eventstore"
)

type otelValue struct {
	StringValue string `json:"stringValue,omitempty"`
	IntValue    string `json:"intValue,omitempty"`
}

type otelKeyValue struct {
	Key   string    `json:"key"`
	Value otelValue `json:"value"`
}

type otelStatus struct {
	Code    int    `json:"code"`
	Message string `json:"message,omitempty"`
}

type otelSpan struct {
	TraceID           string         `json:"traceId"`
	SpanID            string         `json:"spanId"`
	ParentSpanID      string         `json:"parentSpanId,omitempty"`
	Name              string         `json:"name"`
	Kind              int            `json:"kind"`
	StartTimeUnixNano string         `json:"startTimeUnixNano"`
	EndTimeUnixNano   string         `json:"endTimeUnixNano"`
	Attributes        []otelKeyValue `json:"attributes,omitempty"`
	Status            otelStatus     `json:"status"`
}

type otelTraceExport struct {
	ResourceSpans []otelResourceSpans `json:"resourceSpans"`
}

type otelResourceSpans struct {
	Resource   otelResource     `json:"resource"`
	ScopeSpans []otelScopeSpans `json:"scopeSpans"`
}

type otelResource struct {
	Attributes []otelKeyValue `json:"attributes"`
}

type otelScopeSpans struct {
	Scope otelScope  `json:"scope"`
	Spans []otelSpan `json:"spans"`
}

type otelScope struct {
	Name    string `json:"name"`
	Version string `json:"version"`
}

func otelHexID(prefix string) string {
	sum := sha256.Sum256([]byte(prefix))
	return hex.EncodeToString(sum[:8])
}

func otelTraceID(sessionID string) string {
	sum := sha256.Sum256([]byte("ruyi-trace:" + sessionID))
	return hex.EncodeToString(sum[:16])
}

func unixNano(ms int64) string {
	if ms < 0 {
		ms = 0
	}
	if ms > math.MaxInt64/1_000_000 {
		ms = math.MaxInt64 / 1_000_000
	}
	return strconv.FormatInt(ms*1_000_000, 10)
}

func otelStatusFor(ok bool, message string) otelStatus {
	if ok {
		return otelStatus{Code: 1}
	}
	return otelStatus{Code: 2, Message: message}
}

// buildOTLPTraces projects the append-only event log into OTLP/JSON spans: one span per turn
// and child spans per step, preserving deterministic trace/span ids for the same session log.
func buildOTLPTraces(ses eventstore.SessionSummary, events []eventstore.Event) otelTraceExport {
	type stepAgg struct {
		turn, step     int
		startSeq       int
		startMs, endMs int64
		ended          bool
		toolCalls      int
	}
	type turnAgg struct {
		turn           int
		startSeq       int
		startMs, endMs int64
		reason         string
		ended          bool
		steps          []*stepAgg
		stepByKey      map[[2]int]*stepAgg
	}
	turns := map[int]*turnAgg{}
	var order []int
	lastTurn := 0
	lastStepKey := [2]int{}
	ensureTurn := func(n int, seq int, ms int64) *turnAgg {
		t, ok := turns[n]
		if !ok {
			t = &turnAgg{turn: n, startSeq: seq, startMs: ms, endMs: ms, stepByKey: map[[2]int]*stepAgg{}}
			turns[n] = t
			order = append(order, n)
		}
		return t
	}
	ensureStep := func(turn, step, seq int, ms int64) (*turnAgg, *stepAgg) {
		t := ensureTurn(turn, seq, ms)
		key := [2]int{turn, step}
		st, ok := t.stepByKey[key]
		if !ok {
			st = &stepAgg{turn: turn, step: step, startSeq: seq, startMs: ms, endMs: ms}
			t.stepByKey[key] = st
			t.steps = append(t.steps, st)
		}
		return t, st
	}
	var evData struct {
		Turn   *int   `json:"turn"`
		Step   *int   `json:"step"`
		Reason string `json:"reason"`
	}
	for _, ev := range events {
		switch ev.Type {
		case "turn/start":
			evData.Turn, evData.Step, evData.Reason = nil, nil, ""
			if json.Unmarshal(ev.Data, &evData) == nil && evData.Turn != nil {
				n := *evData.Turn
				t := ensureTurn(n, ev.Seq, ev.Time)
				lastTurn = n
				if ev.Time > t.endMs {
					t.endMs = ev.Time
				}
			}
		case "turn/end":
			evData.Turn, evData.Step, evData.Reason = nil, nil, ""
			if json.Unmarshal(ev.Data, &evData) == nil && evData.Turn != nil {
				t := ensureTurn(*evData.Turn, ev.Seq, ev.Time)
				t.ended = true
				if evData.Reason != "" {
					t.reason = evData.Reason
				}
				if ev.Time > t.endMs {
					t.endMs = ev.Time
				}
			}
		case "step/start":
			evData.Turn, evData.Step, evData.Reason = nil, nil, ""
			if json.Unmarshal(ev.Data, &evData) == nil && evData.Turn != nil && evData.Step != nil {
				turnN, stepN := *evData.Turn, *evData.Step
				_, st := ensureStep(turnN, stepN, ev.Seq, ev.Time)
				lastTurn = turnN
				lastStepKey = [2]int{turnN, stepN}
				if ev.Time > st.endMs {
					st.endMs = ev.Time
				}
			}
		case "step/end":
			evData.Turn, evData.Step, evData.Reason = nil, nil, ""
			if json.Unmarshal(ev.Data, &evData) == nil && evData.Turn != nil && evData.Step != nil {
				_, st := ensureStep(*evData.Turn, *evData.Step, ev.Seq, ev.Time)
				st.ended = true
				if ev.Time > st.endMs {
					st.endMs = ev.Time
				}
			}
		case "tool/call":
			evData.Turn, evData.Step, evData.Reason = nil, nil, ""
			key := lastStepKey
			if json.Unmarshal(ev.Data, &evData) == nil && evData.Turn != nil && evData.Step != nil {
				key = [2]int{*evData.Turn, *evData.Step}
			}
			if t, ok := turns[key[0]]; ok {
				if st, ok := t.stepByKey[key]; ok {
					st.toolCalls++
					if ev.Time > st.endMs {
						st.endMs = ev.Time
					}
				}
			}
		}
		if lastTurn != 0 {
			if t, ok := turns[lastTurn]; ok && ev.Time > t.endMs {
				t.endMs = ev.Time
			}
		}
	}

	traceID := otelTraceID(ses.SessionID)
	spans := []otelSpan{}
	for _, n := range order {
		t := turns[n]
		turnSpanID := otelHexID("turn:" + strconv.Itoa(t.turn) + ":" + strconv.Itoa(t.startSeq))
		turnAttrs := []otelKeyValue{
			{Key: "ruyi.session_id", Value: otelValue{StringValue: ses.SessionID}},
			{Key: "ruyi.turn", Value: otelValue{IntValue: strconv.Itoa(t.turn)}},
		}
		if t.reason != "" {
			turnAttrs = append(turnAttrs, otelKeyValue{Key: "ruyi.end_reason", Value: otelValue{StringValue: t.reason}})
		}
		turnAttrs = append(turnAttrs, otelKeyValue{Key: "ruyi.step_count", Value: otelValue{IntValue: strconv.Itoa(len(t.steps))}})
		spans = append(spans, otelSpan{
			TraceID:           traceID,
			SpanID:            turnSpanID,
			Name:              "turn." + strconv.Itoa(t.turn),
			Kind:              1,
			StartTimeUnixNano: unixNano(t.startMs),
			EndTimeUnixNano:   unixNano(t.endMs),
			Attributes:        turnAttrs,
			Status:            otelStatusFor(t.ended && t.reason == "completed", t.reason),
		})
		for _, st := range t.steps {
			stepSpanID := otelHexID("step:" + strconv.Itoa(st.turn) + ":" + strconv.Itoa(st.step) + ":" + strconv.Itoa(st.startSeq))
			spans = append(spans, otelSpan{
				TraceID:           traceID,
				SpanID:            stepSpanID,
				ParentSpanID:      turnSpanID,
				Name:              "turn." + strconv.Itoa(st.turn) + ".step." + strconv.Itoa(st.step),
				Kind:              1,
				StartTimeUnixNano: unixNano(st.startMs),
				EndTimeUnixNano:   unixNano(st.endMs),
				Attributes: []otelKeyValue{
					{Key: "ruyi.session_id", Value: otelValue{StringValue: ses.SessionID}},
					{Key: "ruyi.turn", Value: otelValue{IntValue: strconv.Itoa(st.turn)}},
					{Key: "ruyi.step", Value: otelValue{IntValue: strconv.Itoa(st.step)}},
					{Key: "ruyi.tool_calls", Value: otelValue{IntValue: strconv.Itoa(st.toolCalls)}},
				},
				Status: otelStatusFor(st.ended, "step interrupted"),
			})
		}
	}

	return otelTraceExport{ResourceSpans: []otelResourceSpans{{
		Resource: otelResource{Attributes: []otelKeyValue{
			{Key: "service.name", Value: otelValue{StringValue: "ruyi-host"}},
			{Key: "service.version", Value: otelValue{StringValue: HostVersion}},
			{Key: "ruyi.session_id", Value: otelValue{StringValue: ses.SessionID}},
		}},
		ScopeSpans: []otelScopeSpans{{
			Scope: otelScope{Name: "ruyi.host", Version: HostVersion},
			Spans: spans,
		}},
	}}}
}
