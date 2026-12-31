package httpapi

import (
	"encoding/json"
	"fmt"
	"net/http"
	"strconv"
	"strings"
	"time"

	"ruyi.local/host/eventstore"
)

func (s *Server) handleStream(w http.ResponseWriter, r *http.Request) {
	if !s.requireStore(w) {
		return
	}
	sid := r.PathValue("id")
	if _, ok, err := s.store.GetSession(sid); err != nil || !ok {
		writeError(w, http.StatusNotFound, "SESSION_NOT_FOUND", "unknown session")
		return
	}
	after := -1
	if raw := r.URL.Query().Get("after"); raw != "" {
		if n, err := strconv.Atoi(raw); err == nil && n >= -1 {
			after = n
		}
	}
	// EventSource reconnects carry Last-Event-ID; prefer it over the original query cursor.
	if raw := strings.TrimSpace(r.Header.Get("Last-Event-ID")); raw != "" {
		if n, err := strconv.Atoi(raw); err == nil && n >= -1 {
			after = n
		}
	}
	flusher, ok := w.(http.Flusher)
	if !ok {
		writeError(w, http.StatusInternalServerError, "STREAM_UNSUPPORTED", "streaming unsupported")
		return
	}
	w.Header().Set("Content-Type", "text/event-stream; charset=utf-8")
	w.Header().Set("Cache-Control", "no-cache, no-transform")
	w.Header().Set("Connection", "keep-alive")
	w.WriteHeader(http.StatusOK)

	liveCh := make(chan eventstore.Event, 256)
	overflowed := make(chan struct{}, 1)
	unsub := s.store.OnEvent(func(evSID string, ev eventstore.Event) {
		if evSID != sid {
			return
		}
		select {
		case liveCh <- ev:
		default:
			// Never block the SQLite writer; signal the stream to end so the client can
			// reconnect from its last seen seq and replay without silent gaps.
			select {
			case overflowed <- struct{}{}:
			default:
			}
		}
	})
	defer unsub()

	type streamDelta struct {
		Type     string `json:"type"`
		EffectID string `json:"effectId,omitempty"`
		Text     string `json:"text"`
	}
	deltaCh := make(chan streamDelta, 256)
	if s.sessions != nil {
		unsubDelta := s.sessions.SubscribeStream(func(evSID, effectID, deltaType, text string) {
			if evSID != sid || text == "" {
				return
			}
			select {
			case deltaCh <- streamDelta{Type: deltaType, EffectID: effectID, Text: text}:
			default:
			}
		})
		defer unsubDelta()
	}

	send := func(ev eventstore.Event) {
		b, err := json.Marshal(ev)
		if err != nil {
			return
		}
		_, _ = fmt.Fprintf(w, "id: %d\nevent: session.event\ndata: %s\n\n", ev.Seq, string(b))
		flusher.Flush()
	}

	sendDelta := func(d streamDelta) {
		b, err := json.Marshal(d)
		if err != nil {
			return
		}
		_, _ = fmt.Fprintf(w, "event: stream.delta\ndata: %s\n\n", string(b))
		flusher.Flush()
	}

	baseline, err := s.store.ReadAfter(sid, after)
	if err != nil {
		return
	}
	lastSeq := after
	for _, ev := range baseline {
		if ev.Seq > lastSeq {
			lastSeq = ev.Seq
			send(ev)
		}
	}
	const deltaFlushWindow = 16 * time.Millisecond
	var pendingDelta streamDelta
	var deltaBuf strings.Builder
	hasPendingDelta := false
	deltaTimerActive := false
	deltaTimer := time.NewTimer(time.Hour)
	if !deltaTimer.Stop() {
		select {
		case <-deltaTimer.C:
		default:
		}
	}
	defer deltaTimer.Stop()
	stopDeltaTimer := func() {
		if !deltaTimerActive {
			return
		}
		if !deltaTimer.Stop() {
			select {
			case <-deltaTimer.C:
			default:
			}
		}
		deltaTimerActive = false
	}
	flushDelta := func() {
		stopDeltaTimer()
		if !hasPendingDelta {
			return
		}
		pendingDelta.Text = deltaBuf.String()
		deltaBuf.Reset()
		hasPendingDelta = false
		sendDelta(pendingDelta)
	}

	bufferDelta := func(d streamDelta) {
		if hasPendingDelta && (pendingDelta.Type != d.Type || pendingDelta.EffectID != d.EffectID) {
			flushDelta()
		}
		if !hasPendingDelta {
			pendingDelta = streamDelta{Type: d.Type, EffectID: d.EffectID}
			hasPendingDelta = true
			deltaTimer.Reset(deltaFlushWindow)
			deltaTimerActive = true
		}
		deltaBuf.WriteString(d.Text)
	}
	drainDeltas := func() {
		for {
			select {
			case d := <-deltaCh:
				bufferDelta(d)
			default:
				return
			}
		}
	}

	heartbeat := time.NewTicker(15 * time.Second)
	defer heartbeat.Stop()
	for {
		select {
		case <-r.Context().Done():
			drainDeltas()
			flushDelta()
			return
		case <-overflowed:
			drainDeltas()
			flushDelta()
			return
		case ev := <-liveCh:
			if ev.Seq > lastSeq {
				drainDeltas()
				flushDelta()
				lastSeq = ev.Seq
				send(ev)
			}
		case d := <-deltaCh:
			bufferDelta(d)
		case <-deltaTimer.C:
			deltaTimerActive = false
			flushDelta()
		case <-heartbeat.C:
			_, _ = fmt.Fprint(w, ": heartbeat\n\n")
			flusher.Flush()
		}
	}
}
