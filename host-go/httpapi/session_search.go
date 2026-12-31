package httpapi

import (
	"errors"
	"net/http"
	"strconv"
	"strings"
	"unicode/utf8"

	"ruyi.local/host/eventstore"
)

// handleSearchSessions implements GET /sessions/search?q=<query>&limit=<n>.
// q is required (400 INVALID_QUERY when missing, blank, invalid UTF-8 or over
// 200 bytes). limit defaults to 20 and is clamped into 1..50; a non-integer
// limit is rejected with 400 INVALID_LIMIT. Results are newest-first message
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
	results, err := s.store.SearchSessionMessages(q, limit)
	if err != nil {
		if errors.Is(err, eventstore.ErrQueryTooLong) {
			writeError(w, http.StatusBadRequest, "INVALID_QUERY", "q must be at most 200 bytes")
			return
		}
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	if results == nil {
		results = []eventstore.SessionSearchHit{}
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"results": results,
		"query":   q,
		"count":   len(results),
	})
}
