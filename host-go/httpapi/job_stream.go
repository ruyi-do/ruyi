package httpapi

import (
	"encoding/json"
	"fmt"
	"net/http"
	"strconv"
	"strings"
	"time"
)

// handleJobOutputStream streams incremental job output over SSE so the desktop
// terminal does not need to poll the snapshot endpoint.
func (s *Server) handleJobOutputStream(w http.ResponseWriter, r *http.Request) {
	ses, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return
	}
	if s.jobs == nil {
		writeError(w, http.StatusConflict, "JOBS_UNAVAILABLE", "jobs manager is not configured")
		return
	}
	jobID := r.PathValue("jobId")
	if _, found := s.jobs.Get(ses.SessionID, jobID); !found {
		writeError(w, http.StatusNotFound, "JOB_NOT_FOUND", "unknown job")
		return
	}
	flusher, ok := w.(http.Flusher)
	if !ok {
		writeError(w, http.StatusInternalServerError, "STREAM_UNSUPPORTED", "streaming unsupported")
		return
	}
	offset := 0
	if raw := strings.TrimSpace(r.URL.Query().Get("offset")); raw != "" {
		if n, err := strconv.Atoi(raw); err == nil && n >= 0 {
			offset = n
		}
	}
	w.Header().Set("Content-Type", "text/event-stream; charset=utf-8")
	w.Header().Set("Cache-Control", "no-cache, no-transform")
	w.Header().Set("Connection", "keep-alive")
	w.WriteHeader(http.StatusOK)
	flusher.Flush()

	send := func(event string, payload any) bool {
		b, err := json.Marshal(payload)
		if err != nil {
			return true
		}
		if _, err := fmt.Fprintf(w, "event: %s\ndata: %s\n\n", event, string(b)); err != nil {
			return false
		}
		flusher.Flush()
		return true
	}

	ticker := time.NewTicker(120 * time.Millisecond)
	defer ticker.Stop()
	heartbeat := time.NewTicker(10 * time.Second)
	defer heartbeat.Stop()

	for {
		if r.Context().Err() != nil {
			return
		}
		slice, exists := s.jobs.PeekOutput(jobID, offset, 65536)
		if !exists {
			send("done", map[string]any{"offset": offset, "eof": true, "missing": true})
			return
		}
		if slice.Content != "" || slice.TotalBytes != offset {
			offset = slice.NextOffset
			if !send("output", map[string]any{
				"content":    slice.Content,
				"offset":     slice.Offset,
				"nextOffset": slice.NextOffset,
				"totalBytes": slice.TotalBytes,
				"truncated":  slice.Truncated,
				"eof":        slice.EOF,
			}) {
				return
			}
		}
		if slice.EOF {
			send("done", map[string]any{
				"nextOffset": slice.NextOffset,
				"totalBytes": slice.TotalBytes,
				"truncated":  slice.Truncated,
				"eof":        true,
			})
			return
		}
		if offset < slice.TotalBytes {
			continue
		}
		select {
		case <-r.Context().Done():
			return
		case <-ticker.C:
		case <-heartbeat.C:
			if _, err := fmt.Fprint(w, ": heartbeat\n\n"); err != nil {
				return
			}
			flusher.Flush()
		}
	}
}
