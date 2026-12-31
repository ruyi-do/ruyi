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
	after := parseStreamCursor(r)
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
	coalescer := newStreamDeltaCoalescer(deltaFlushWindow, sendDelta)
	defer coalescer.close()
	drainDeltas := func() {
		for {
			select {
			case d := <-deltaCh:
				coalescer.add(d)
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
			coalescer.flush()
			return
		case <-overflowed:
			drainDeltas()
			coalescer.flush()
			return
		case ev := <-liveCh:
			if ev.Seq > lastSeq {
				drainDeltas()
				coalescer.flush()
				lastSeq = ev.Seq
				send(ev)
			}
		case d := <-deltaCh:
			coalescer.add(d)
		case <-coalescer.timerChannel():
			coalescer.timerFired()
		case <-heartbeat.C:
			_, _ = fmt.Fprint(w, ": heartbeat\n\n")
			flusher.Flush()
		}
	}
}

// parseStreamCursor resolves the resume position for a session stream.
// EventSource reconnects carry Last-Event-ID; prefer it over the query cursor.
func parseStreamCursor(r *http.Request) int {
	after := -1
	if raw := r.URL.Query().Get("after"); raw != "" {
		if n, err := strconv.Atoi(raw); err == nil && n >= -1 {
			after = n
		}
	}
	if raw := strings.TrimSpace(r.Header.Get("Last-Event-ID")); raw != "" {
		if n, err := strconv.Atoi(raw); err == nil && n >= -1 {
			after = n
		}
	}
	return after
}
