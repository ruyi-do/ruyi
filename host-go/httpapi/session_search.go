package httpapi

import (
	"errors"
	"net/http"
	"strconv"
	"strings"
	"unicode/utf8"

	"ruyi.local/host/eventstore"
	"ruyi.local/host/teams"
)

// handleSearchSessions implements GET /sessions/search?q=<query>&limit=<n>&offset=<n>&type=<kind>.
// q is required (400 INVALID_QUERY when missing, blank, invalid UTF-8 or over
// 200 bytes). limit defaults to 20 and is clamped into 1..50; a non-integer
// limit is rejected with 400 INVALID_LIMIT. offset defaults to 0 and is clamped
// into 0..1000; a non-integer offset is rejected with 400 INVALID_OFFSET.
// type is optional: all (default), user, assistant, tool, or title; other
// values are rejected with 400 INVALID_TYPE. Results are newest-first message
// hits whose text or session title contains q (case-insensitive).
func (s *Server) handleSearchSessions(w http.ResponseWriter, r *http.Request) {
	if !s.requireStore(w) {
		return
	}
	q := strings.TrimSpace(r.URL.Query().Get("q"))
	if q == "" {
		writeError(w, http.StatusBadRequest, "INVALID_QUERY", "q is required and must not be blank")
		return
	}
	if len(q) > eventstore.SearchMaxQueryBytes {
		writeError(w, http.StatusBadRequest, "INVALID_QUERY", "q must be at most 200 bytes")
		return
	}
	if !utf8.ValidString(q) {
		writeError(w, http.StatusBadRequest, "INVALID_QUERY", "q must be valid UTF-8")
		return
	}
	limit := eventstore.SearchDefaultLimit
	if raw := strings.TrimSpace(r.URL.Query().Get("limit")); raw != "" {
		n, err := strconv.Atoi(raw)
		if err != nil {
			writeError(w, http.StatusBadRequest, "INVALID_LIMIT", "limit must be an integer")
			return
		}
		if n < 1 {
			n = 1
		}
		if n > eventstore.SearchMaxLimit {
			n = eventstore.SearchMaxLimit
		}
		limit = n
	}
	offset := 0
	if raw := strings.TrimSpace(r.URL.Query().Get("offset")); raw != "" {
		n, err := strconv.Atoi(raw)
		if err != nil {
			writeError(w, http.StatusBadRequest, "INVALID_OFFSET", "offset must be an integer")
			return
		}
		if n < 0 {
			n = 0
		}
		if n > eventstore.SearchMaxOffset {
			n = eventstore.SearchMaxOffset
		}
		offset = n
	}
	kind := strings.ToLower(strings.TrimSpace(r.URL.Query().Get("type")))
	if kind == "" {
		kind = "all"
	}
	switch kind {
	case "all", "user", "assistant", "tool", "title":
	default:
		writeError(w, http.StatusBadRequest, "INVALID_TYPE", "type must be all, user, assistant, tool, or title")
		return
	}
	page, err := s.store.SearchSessionMessagesPage(q, eventstore.SearchSessionOptions{
		Limit:                  limit,
		Offset:                 offset,
		Type:                   kind,
		ExcludeSessionPrefixes: []string{teams.TeamSessionPrefix},
	})
	if err != nil {
		if errors.Is(err, eventstore.ErrQueryTooLong) {
			writeError(w, http.StatusBadRequest, "INVALID_QUERY", "q must be at most 200 bytes")
			return
		}
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	results := page.Hits
	if results == nil {
		results = []eventstore.SessionSearchHit{}
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"results":    results,
		"query":      q,
		"count":      len(results),
		"limit":      limit,
		"offset":     offset,
		"nextOffset": page.NextOffset,
		"hasMore":    page.HasMore,
		"type":       kind,
	})
}
