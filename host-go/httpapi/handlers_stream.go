package httpapi

import (
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"strconv"
	"strings"
	"time"

	"ruyi.local/host/eventstore"
	"ruyi.local/host/teams"
)

// appendJSONString appends s as a JSON string literal into dst without
// allocating on the common ASCII event-type path. It falls back to
// json.Marshal when escaping or non-ASCII handling (e.g. U+2028/U+2029) applies.
func appendJSONString(dst []byte, s string) []byte {
	for i := 0; i < len(s); i++ {
		c := s[i]
		if c < 0x20 || c >= 0x80 || c == '"' || c == '\\' || c == '<' || c == '>' || c == '&' {
			if b, err := json.Marshal(s); err == nil {
				return append(dst, b...)
			}
			return append(dst, `""`...)
		}
	}
	dst = append(dst, '"')
	dst = append(dst, s...)
	return append(dst, '"')
}

func appendRawEventJSON(dst []byte, seq int, evTime int64, evType, data string, ignorable bool, surfaceOp, sourceSeqs string) []byte {
	dst = append(dst, "{\"seq\":"...)
	dst = strconv.AppendInt(dst, int64(seq), 10)
	dst = append(dst, ",\"time\":"...)
	dst = strconv.AppendInt(dst, evTime, 10)
	dst = append(dst, ",\"type\":"...)
	dst = appendJSONString(dst, evType)
	dst = append(dst, ",\"data\":"...)
	if data == "" {
		dst = append(dst, "null"...)
	} else {
		dst = append(dst, data...)
	}
	if ignorable {
		dst = append(dst, ",\"ignorable\":true"...)
	}
	if surfaceOp != "" {
		dst = append(dst, ",\"surfaceOp\":"...)
		dst = append(dst, surfaceOp...)
	}
	if sourceSeqs != "" {
		dst = append(dst, ",\"sourceEventSeqs\":"...)
		dst = append(dst, sourceSeqs...)
	}
	return append(dst, '}')
}

func appendRawSSEEventFrame(dst []byte, seq int, evTime int64, evType, data string, ignorable bool, surfaceOp, sourceSeqs string) []byte {
	dst = append(dst, "id: "...)
	dst = strconv.AppendInt(dst, int64(seq), 10)
	dst = append(dst, "\nevent: session.event\ndata: "...)
	dst = appendRawEventJSON(dst, seq, evTime, evType, data, ignorable, surfaceOp, sourceSeqs)
	return append(dst, "\n\n"...)
}

func appendSSEEventFrame(dst []byte, ev eventstore.Event) ([]byte, bool) {
	b, err := json.Marshal(ev)
	if err != nil {
		return dst, false
	}
	dst = append(dst, "id: "...)
	dst = strconv.AppendInt(dst, int64(ev.Seq), 10)
	dst = append(dst, "\nevent: session.event\ndata: "...)
	dst = append(dst, b...)
	return append(dst, "\n\n"...), true
}

func (s *Server) handleStream(w http.ResponseWriter, r *http.Request) {
	if !s.requireStore(w) {
		return
	}
	sid := r.PathValue("id")
	if strings.HasPrefix(sid, teams.TeamSessionPrefix) {
		writeError(w, http.StatusNotFound, "SESSION_NOT_FOUND", "unknown session")
		return
	}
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

	var liveBuf []byte
	send := func(ev eventstore.Event) {
		var ok bool
		liveBuf, ok = appendSSEEventFrame(liveBuf[:0], ev)
		if !ok {
			return
		}
		_, _ = w.Write(liveBuf)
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

	// Replaying a long session one event per flush costs one syscall per row,
	// and loading the whole slice before writing doubles peak memory. Read in
	// 64 KiB batches so the sole SQLite connection is released BEFORE blocking
	// on client network I/O, and abort immediately on write/cancel errors.
	const replayFlushBytes = 64 << 10
	replay := make([]byte, 0, replayFlushBytes+4096)
	errReplayFlush := errors.New("replay flush")
	lastSeq := after
	for {
		replay = replay[:0]
		hitFlush := false
		err := s.store.ForEachEventAfter(sid, lastSeq, func(ev eventstore.RawEvent) error {
			if ev.Seq <= lastSeq {
				return nil
			}
			lastSeq = ev.Seq
			replay = appendRawSSEEventFrame(replay, ev.Seq, ev.Time, ev.Type, ev.Data, ev.Ignorable, ev.SurfaceOp, ev.SourceEventSeqs)
			if len(replay) >= replayFlushBytes {
				hitFlush = true
				return errReplayFlush
			}
			return nil
		})
		if err != nil && !errors.Is(err, errReplayFlush) {
			return
		}
		if len(replay) > 0 {
			if _, wErr := w.Write(replay); wErr != nil {
				return
			}
			flusher.Flush()
		}
		if r.Context().Err() != nil {
			return
		}
		if !hitFlush {
			break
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
