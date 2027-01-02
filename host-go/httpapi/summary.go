package httpapi

import (
	"encoding/json"
	"fmt"
	"net/http"
	"strings"
	"time"

	"ruyi.local/host/eventstore"
	"ruyi.local/host/teams"
)

type cachedSessionSummary struct {
	seq           int
	title         string
	baseUpdatedAt int64
	sum           SessionSummary
	openApprovals map[string]struct{}
	openQuestions map[string]struct{}
}

func cloneIDSet(src map[string]struct{}) map[string]struct{} {
	if len(src) == 0 {
		return map[string]struct{}{}
	}
	dst := make(map[string]struct{}, len(src))
	for k := range src {
		dst[k] = struct{}{}
	}
	return dst
}

// SessionSummary is a lightweight cross-session status snapshot for desktop sidebars and badges.
type SessionSummary struct {
	SessionID        string `json:"sessionId"`
	Title            string `json:"title,omitempty"`
	TurnRunning      bool   `json:"turnRunning"`
	PendingApprovals int    `json:"pendingApprovals"`
	PendingQuestions int    `json:"pendingQuestions"`
	LastSeq          int    `json:"lastSeq"`
	LastError        string `json:"lastError,omitempty"`
	UpdatedAt        int64  `json:"updatedAt"`
}

func (s *Server) computeSessionSummary(sessionID string, updatedAt int64) SessionSummary {
	sum := SessionSummary{
		SessionID: sessionID,
		LastSeq:   -1,
		UpdatedAt: updatedAt,
	}
	if s.store == nil {
		return sum
	}
	title := ""
	maxSeq := -1
	if t, upd, seq, ok, err := s.store.GetSessionSummaryMeta(sessionID); err == nil && ok {
		title = t
		maxSeq = seq
		if upd > sum.UpdatedAt {
			sum.UpdatedAt = upd
		}
	}
	baseUpdatedAt := sum.UpdatedAt

	startAfter := -1
	openApprovals := map[string]struct{}{}
	openQuestions := map[string]struct{}{}

	s.summaryCacheMu.Lock()
	if cached, ok := s.summaryCache[sessionID]; ok {
		if cached.seq == maxSeq && cached.title == title && cached.baseUpdatedAt == baseUpdatedAt {
			sum = cached.sum
			s.summaryCacheMu.Unlock()
			return sum
		}
		if maxSeq > cached.seq && cached.seq >= -1 {
			sum = cached.sum
			if baseUpdatedAt > sum.UpdatedAt {
				sum.UpdatedAt = baseUpdatedAt
			}
			startAfter = cached.seq
			openApprovals = cloneIDSet(cached.openApprovals)
			openQuestions = cloneIDSet(cached.openQuestions)
		}
	}
	s.summaryCacheMu.Unlock()

	sum.Title = title
	var attemptData struct {
		Failure *struct {
			Code    string `json:"code"`
			Message string `json:"message"`
		} `json:"failure"`
	}
	var approvalData struct {
		ApprovalID string `json:"approvalId"`
	}
	var questionData struct {
		QuestionID string `json:"questionId"`
	}
	err := s.store.ForEachEventAfter(sessionID, startAfter, func(ev eventstore.RawEvent) error {
		if ev.Seq > sum.LastSeq {
			sum.LastSeq = ev.Seq
		}
		if ev.Time > sum.UpdatedAt {
			sum.UpdatedAt = ev.Time
		}
		switch ev.Type {
		case "turn/start":
			sum.TurnRunning = true
			sum.LastError = ""
		case "turn/end":
			sum.TurnRunning = false
		case "assistant/attempt":
			attemptData.Failure = nil
			if err := json.Unmarshal([]byte(ev.Data), &attemptData); err == nil && attemptData.Failure != nil {
				msg := attemptData.Failure.Message
				code := attemptData.Failure.Code
				if msg != "" && code != "" {
					sum.LastError = code + ": " + msg
				} else if msg != "" {
					sum.LastError = msg
				} else if code != "" {
					sum.LastError = code
				}
			}
		case "assistant/message":
			sum.LastError = ""
		case "approval/asked":
			approvalData.ApprovalID = ""
			if err := json.Unmarshal([]byte(ev.Data), &approvalData); err == nil && approvalData.ApprovalID != "" {
				openApprovals[approvalData.ApprovalID] = struct{}{}
			}
		case "approval/decided":
			approvalData.ApprovalID = ""
			if err := json.Unmarshal([]byte(ev.Data), &approvalData); err == nil && approvalData.ApprovalID != "" {
				delete(openApprovals, approvalData.ApprovalID)
			}
		case "question/asked":
			questionData.QuestionID = ""
			if err := json.Unmarshal([]byte(ev.Data), &questionData); err == nil && questionData.QuestionID != "" {
				openQuestions[questionData.QuestionID] = struct{}{}
			}
		case "question/answered":
			questionData.QuestionID = ""
			if err := json.Unmarshal([]byte(ev.Data), &questionData); err == nil && questionData.QuestionID != "" {
				delete(openQuestions, questionData.QuestionID)
			}
		}
		return nil
	})
	if err != nil {
		return sum
	}
	if s.sessions != nil {
		if srv := s.sessions.GetServer(sessionID); srv != nil {
			sum.PendingApprovals = len(srv.ListPendingApprovals())
			sum.PendingQuestions = len(srv.ListPendingQuestions())
		} else {
			sum.PendingApprovals = len(openApprovals)
			sum.PendingQuestions = len(openQuestions)
		}
	} else {
		sum.PendingApprovals = len(openApprovals)
		sum.PendingQuestions = len(openQuestions)
	}
	s.summaryCacheMu.Lock()
	if len(s.summaryCache) > 512 {
		s.summaryCache = map[string]cachedSessionSummary{}
	}
	if cur, ok := s.summaryCache[sessionID]; !ok || startAfter == -1 || sum.LastSeq >= cur.seq {
		s.summaryCache[sessionID] = cachedSessionSummary{
			seq:           sum.LastSeq,
			title:         title,
			baseUpdatedAt: baseUpdatedAt,
			sum:           sum,
			openApprovals: openApprovals,
			openQuestions: openQuestions,
		}
	}
	s.summaryCacheMu.Unlock()
	return sum
}

func (s *Server) listSessionSummaries() []SessionSummary {
	if s.store == nil {
		return []SessionSummary{}
	}
	sessions, err := s.store.ListSessions(true)
	if err != nil {
		return []SessionSummary{}
	}
	out := make([]SessionSummary, 0, len(sessions))
	for _, ses := range sessions {
		if strings.HasPrefix(ses.SessionID, teams.TeamSessionPrefix) {
			continue
		}
		out = append(out, s.computeSessionSummary(ses.SessionID, ses.UpdatedAt))
	}
	return out
}

func (s *Server) handleSessionsSummary(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, http.StatusOK, map[string]any{
		"summaries": s.listSessionSummaries(),
	})
}

func isSummaryRelevantEvent(evType string) bool {
	switch evType {
	case "turn/start", "turn/end", "user/message",
		"assistant/message", "assistant/attempt", "loop/tripped",
		"approval/asked", "approval/decided",
		"question/asked", "question/answered",
		"session/renamed", "session/archived", "session/deleted":
		return true
	default:
		return strings.HasPrefix(evType, "job/")
	}
}

func (s *Server) handleSessionsSummaryStream(w http.ResponseWriter, r *http.Request) {
	flusher, ok := w.(http.Flusher)
	if !ok {
		writeError(w, http.StatusInternalServerError, "STREAM_UNSUPPORTED", "streaming unsupported")
		return
	}
	w.Header().Set("Content-Type", "text/event-stream; charset=utf-8")
	w.Header().Set("Cache-Control", "no-cache, no-transform")
	w.Header().Set("Connection", "keep-alive")
	w.WriteHeader(http.StatusOK)

	dirtyCh := make(chan string, 128)
	var unsub func()
	if s.store != nil {
		unsub = s.store.OnEvent(func(evSID string, ev eventstore.Event) {
			if !isSummaryRelevantEvent(ev.Type) {
				return
			}
			select {
			case dirtyCh <- evSID:
			default:
			}
		})
		defer unsub()
	}

	sendSummary := func(eventName string, payload any) bool {
		b, err := json.Marshal(payload)
		if err != nil {
			return true
		}
		if _, err := fmt.Fprintf(w, "event: %s\ndata: %s\n\n", eventName, string(b)); err != nil {
			return false
		}
		flusher.Flush()
		return true
	}

	if !sendSummary("summary.snapshot", map[string]any{
		"summaries": s.listSessionSummaries(),
	}) {
		return
	}

	heartbeat := time.NewTicker(15 * time.Second)
	defer heartbeat.Stop()
	debounce := time.NewTimer(time.Hour)
	if !debounce.Stop() {
		select {
		case <-debounce.C:
		default:
		}
	}
	defer debounce.Stop()
	dirty := map[string]bool{}
	debounceActive := false

	for {
		select {
		case <-r.Context().Done():
			return
		case sid := <-dirtyCh:
			dirty[sid] = true
			if !debounceActive {
				debounce.Reset(100 * time.Millisecond)
				debounceActive = true
			}
		case <-debounce.C:
			debounceActive = false
			for sid := range dirty {
				delete(dirty, sid)
				if strings.HasPrefix(sid, teams.TeamSessionPrefix) {
					continue
				}
				if !sendSummary("session.summary", s.computeSessionSummary(sid, 0)) {
					return
				}
			}
		case <-heartbeat.C:
			if _, err := fmt.Fprint(w, ": heartbeat\n\n"); err != nil {
				return
			}
			flusher.Flush()
		}
	}
}
