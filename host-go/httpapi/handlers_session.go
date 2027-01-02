package httpapi

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"strconv"
	"strings"

	"ruyi.local/host/ehabi"
	"ruyi.local/host/eventstore"
	"ruyi.local/host/extensions"
	"ruyi.local/host/provider"
	"ruyi.local/host/teams"
)

func (s *Server) handleListSessions(w http.ResponseWriter, r *http.Request) {
	if !s.requireStore(w) {
		return
	}
	includeArchived := r.URL.Query().Get("includeArchived") == "true"
	sessions, err := s.store.ListSessions(includeArchived)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	filtered := make([]eventstore.SessionSummary, 0, len(sessions))
	for _, ses := range sessions {
		if strings.HasPrefix(ses.SessionID, teams.TeamSessionPrefix) {
			continue
		}
		filtered = append(filtered, ses)
	}
	writeJSON(w, http.StatusOK, map[string]any{"sessions": filtered})
}

func (s *Server) handleCreateSession(w http.ResponseWriter, r *http.Request) {
	if !s.requireStore(w) {
		return
	}
	var body struct {
		SessionID      string   `json:"sessionId"`
		WorkspaceRoots []string `json:"workspaceRoots"`
		Mode           string   `json:"mode"`
		Worktree       bool     `json:"worktree"`
		WorktreeBase   string   `json:"worktreeBase"`
	}
	if !decodeJSONBody(w, r, 1<<20, &body, true) {
		return
	}
	if strings.HasPrefix(body.SessionID, teams.TeamSessionPrefix) {
		writeError(w, http.StatusBadRequest, "INVALID_SESSION_ID", "sessionId cannot use reserved team_ prefix")
		return
	}
	if body.Mode != "" && body.Mode != ehabi.ModeReal && body.Mode != ehabi.ModeDryRun && body.Mode != ehabi.ModeReplay {
		writeError(w, http.StatusBadRequest, "INVALID_MODE", "mode must be real, dry-run, or replay")
		return
	}
	roots := body.WorkspaceRoots
	if len(roots) == 0 {
		roots = s.defaultRoots
	}
	var wt *WorktreeStatus
	if body.Worktree {
		if s.worktrees == nil {
			writeError(w, http.StatusServiceUnavailable, "WORKTREES_UNAVAILABLE", "worktree service is not configured")
			return
		}
		if len(roots) != 1 {
			writeError(w, http.StatusBadRequest, "INVALID_WORKTREE_ROOT", "worktree mode requires exactly one workspace root")
			return
		}
		if body.SessionID == "" {
			body.SessionID = newSessionID()
		}
		if _, exists, _ := s.store.GetSession(body.SessionID); exists {
			writeError(w, http.StatusConflict, "SESSION_EXISTS", "session already exists")
			return
		}
		st, err := s.worktrees.AddWorktree(body.SessionID, roots[0], body.WorktreeBase)
		if err != nil {
			writeWorktreeError(w, err)
			return
		}
		wt = &st
		roots = []string{st.Path}
	}
	ses, err := s.store.OpenSession(body.SessionID, roots, ehabi.NormalizeMode(body.Mode))
	if err != nil {
		if wt != nil {
			_ = s.worktrees.RemoveWorktree(body.SessionID, true)
		}
		if errors.Is(err, eventstore.ErrSessionExists) {
			writeError(w, http.StatusConflict, "SESSION_EXISTS", err.Error())
			return
		}
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	if s.sessions != nil {
		// Tie kernel lifetime to the host lifecycle rather than the HTTP create request.
		if err := s.sessions.StartSession(context.Background(), ses.SessionID, roots, ""); err != nil {
			_ = s.store.DeleteSession(ses.SessionID)
			s.invalidateMetricsCache(ses.SessionID)
			if wt != nil {
				_ = s.worktrees.RemoveWorktree(ses.SessionID, true)
			}
			writeError(w, http.StatusInternalServerError, "KERNEL_START_FAILED", err.Error())
			return
		}
	}
	if wt != nil {
		writeJSON(w, http.StatusCreated, createSessionWorktreeResponse{SessionSummary: ses, Worktree: wt})
		return
	}
	writeJSON(w, http.StatusCreated, ses)
}

func (s *Server) handleGetSession(w http.ResponseWriter, r *http.Request) {
	if !s.requireStore(w) {
		return
	}
	sid := r.PathValue("id")
	if strings.HasPrefix(sid, teams.TeamSessionPrefix) {
		writeError(w, http.StatusNotFound, "SESSION_NOT_FOUND", "unknown session")
		return
	}
	ses, ok, err := s.store.GetSession(sid)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	if !ok {
		writeError(w, http.StatusNotFound, "SESSION_NOT_FOUND", "unknown session")
		return
	}
	writeJSON(w, http.StatusOK, ses)
}

func (s *Server) handleArchiveSession(w http.ResponseWriter, r *http.Request) {
	if !s.requireStore(w) {
		return
	}
	sid := r.PathValue("id")
	if strings.HasPrefix(sid, teams.TeamSessionPrefix) {
		writeError(w, http.StatusNotFound, "SESSION_NOT_FOUND", "unknown session")
		return
	}
	var body struct {
		Archived        *bool `json:"archived"`
		CleanupWorktree bool  `json:"cleanupWorktree"`
		ForceWorktree   bool  `json:"forceWorktree"`
	}
	if !decodeJSONBody(w, r, 1<<20, &body, true) {
		return
	}
	archived := true
	if body.Archived != nil {
		archived = *body.Archived
	}
	if archived && body.CleanupWorktree && s.worktrees != nil {
		if err := s.worktrees.RemoveWorktree(r.PathValue("id"), body.ForceWorktree); err != nil && !isWorktreeNotFound(err) {
			writeWorktreeError(w, err)
			return
		}
	}
	if err := s.store.ArchiveSession(r.PathValue("id"), archived); err != nil {
		if errors.Is(err, eventstore.ErrSessionNotFound) {
			writeError(w, http.StatusNotFound, "SESSION_NOT_FOUND", "unknown session")
			return
		}
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"ok": true, "archived": archived})
}

func (s *Server) handleDeleteSession(w http.ResponseWriter, r *http.Request) {
	if !s.requireStore(w) {
		return
	}
	sid := r.PathValue("id")
	if strings.HasPrefix(sid, teams.TeamSessionPrefix) {
		writeError(w, http.StatusNotFound, "SESSION_NOT_FOUND", "unknown session")
		return
	}
	s.termMgr().CloseSession(sid)
	if q := r.URL.Query().Get("cleanupWorktree"); (q == "true" || q == "1") && s.worktrees != nil {
		force := r.URL.Query().Get("force") == "true" || r.URL.Query().Get("force") == "1"
		if err := s.worktrees.RemoveWorktree(sid, force); err != nil && !isWorktreeNotFound(err) {
			writeWorktreeError(w, err)
			return
		}
	}
	if s.sessions != nil {
		s.sessions.StopSession(sid)
	}
	if s.jobs != nil {
		s.jobs.KillSession(sid)
	}
	if err := s.store.DeleteSession(sid); err != nil {
		if errors.Is(err, eventstore.ErrSessionNotFound) {
			writeError(w, http.StatusNotFound, "SESSION_NOT_FOUND", "unknown session")
			return
		}
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	s.invalidateMetricsCache(sid)
	writeJSON(w, http.StatusOK, map[string]any{"ok": true, "deleted": sid})
}

func (s *Server) handleResumeSession(w http.ResponseWriter, r *http.Request) {
	ses, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return
	}
	if s.sessions != nil && s.sessions.IsLive(ses.SessionID) {
		writeJSON(w, http.StatusOK, map[string]any{
			"ok":          true,
			"alreadyLive": true,
			"session":     ses,
		})
		return
	}
	report, err := ehabi.RecoverSession(s.store, ses.SessionID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "RECOVERY_ERROR", err.Error())
		return
	}
	if s.sessions != nil {
		roots := ses.WorkspaceRoots
		if len(roots) == 0 {
			roots = s.defaultRoots
		}
		if err := s.sessions.StartSession(context.Background(), ses.SessionID, roots, ""); err != nil {
			writeJSON(w, http.StatusInternalServerError, map[string]any{
				"error":    map[string]string{"code": "KERNEL_START_FAILED", "message": err.Error()},
				"session":  ses,
				"recovery": report,
			})
			return
		}
	}
	writeJSON(w, http.StatusOK, map[string]any{"ok": true, "session": ses, "recovery": report})
}

func (s *Server) handleForkSession(w http.ResponseWriter, r *http.Request) {
	src, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return
	}
	var body struct {
		SessionID      string `json:"sessionId"`
		ChildSessionID string `json:"childSessionId"`
		UpToSeq        *int   `json:"upToSeq"`
	}
	if !decodeJSONBody(w, r, 1<<20, &body, true) {
		return
	}
	childID := body.SessionID
	if childID == "" {
		childID = body.ChildSessionID
	} else if body.ChildSessionID != "" && body.ChildSessionID != childID {
		writeError(w, http.StatusBadRequest, "INVALID_BODY", "sessionId and childSessionId must match when both are provided")
		return
	}
	if body.UpToSeq != nil && *body.UpToSeq < -1 {
		writeError(w, http.StatusBadRequest, "INVALID_UP_TO_SEQ", "upToSeq must be >= -1")
		return
	}
	events, err := s.store.ReadAfter(src.SessionID, -1)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	// upToSeq is a prefix cut of the parent's event log: the child replays the
	// parent's projection as of that seq. Truncation policy:
	//   - compaction/summary + replace surfaceOp + sourceEventSeqs are copied
	//     verbatim so the kernel's projection sees the same append/replace ops.
	//   - a summary is always logged after the events it replaces; a prefix cut
	//     therefore keeps either the whole replace range or none of it.
	//   - a cut between revert/staged and revert/committed keeps a lone staged
	//     event; that is harmless because only revert/committed hides events.
	//   - if a (crafted/foreign) summary's replace range starts inside the
	//     window but ends past it, the kernel would degrade Replace to Append
	//     and re-expose hidden messages; reject that cut with 409.
	// upToSeq == -1 is allowed and yields an empty copy (same as before).
	hasCut := body.UpToSeq != nil
	cut := 0
	if hasCut {
		cut = *body.UpToSeq
	}
	copied := make([]eventstore.EventInput, 0, len(events)+1)
	for _, ev := range events {
		if hasCut && ev.Seq > cut {
			break
		}
		copied = append(copied, eventstore.EventInput{
			Type:            ev.Type,
			Data:            json.RawMessage(ev.Data),
			Time:            ev.Time,
			Ignorable:       ev.Ignorable,
			SurfaceOp:       ev.SurfaceOp,
			SourceEventSeqs: ev.SourceEventSeqs,
		})
	}
	if hasCut {
		if seq, ok := forkCutSplitsReplaceRange(copied, cut); ok {
			writeError(w, http.StatusConflict, "FORK_CUT_CONFLICT",
				fmt.Sprintf("upToSeq %d splits compaction/summary replace range at seq %d; choose a cut before startSeq or at/after endSeq", cut, seq))
			return
		}
	}
	mode := s.store.SessionMode(src.SessionID)
	child, err := s.store.OpenSession(childID, src.WorkspaceRoots, mode)
	if err != nil {
		if errors.Is(err, eventstore.ErrSessionExists) {
			writeError(w, http.StatusConflict, "SESSION_EXISTS", err.Error())
			return
		}
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	cleanup := func() {
		_ = s.store.DeleteSession(child.SessionID)
		s.invalidateMetricsCache(child.SessionID)
	}
	if err := s.store.SetSessionParent(child.SessionID, src.SessionID); err != nil {
		cleanup()
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	parent := src.SessionID
	child.ParentID = &parent
	if _, err := s.store.Append(child.SessionID, append(copied, eventstore.EventInput{
		Type: "session/end-seed",
		Data: map[string]any{"inherited": true},
	})); err != nil {
		cleanup()
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	endSeedSeq := len(copied)
	writeJSON(w, http.StatusCreated, map[string]any{
		"session":         child,
		"childId":         child.SessionID,
		"parentId":        src.SessionID,
		"parentSessionId": src.SessionID,
		"mode":            mode,
		"copiedEvents":    len(copied),
		"endSeedSeq":      endSeedSeq,
	})
}

// forkCutSplitsReplaceRange reports whether truncating the event log at cut
// would leave a compaction/summary replace surfaceOp with a startSeq inside the
// copied window but an endSeq beyond it. The kernel's project_log falls back to
// SurfaceOp.Append when it cannot resolve the replace range, which would
// re-expose messages the compaction had hidden. Such a cut is ambiguous, so the
// fork is rejected instead of silently degrading the projection.
func forkCutSplitsReplaceRange(copied []eventstore.EventInput, cut int) (int, bool) {
	for _, in := range copied {
		if in.Type != "compaction/summary" || len(in.SurfaceOp) == 0 {
			continue
		}
		var op struct {
			Op       string `json:"op"`
			StartSeq *int   `json:"startSeq"`
			EndSeq   *int   `json:"endSeq"`
		}
		if err := json.Unmarshal(in.SurfaceOp, &op); err != nil || op.Op != "replace" {
			continue
		}
		if op.StartSeq == nil || op.EndSeq == nil {
			continue
		}
		if *op.StartSeq <= cut && cut < *op.EndSeq {
			return *op.EndSeq, true
		}
	}
	return 0, false
}

func (s *Server) handleInterruptSession(w http.ResponseWriter, r *http.Request) {
	ses, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return
	}
	items, err := s.store.ListInputs(ses.SessionID, "admitted")
	if err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	cancelled := []string{}
	for _, it := range items {
		if ok, _ := s.store.CancelInput(ses.SessionID, it.InputID, "interrupted"); ok {
			cancelled = append(cancelled, it.InputID)
		}
	}
	cancelledEffects := 0
	if s.sessions != nil {
		cancelledEffects = s.sessions.CancelActive(ses.SessionID)
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"ok":               true,
		"cancelledInputs":  cancelled,
		"cancelledEffects": cancelledEffects,
	})
}

func (s *Server) handleSetMode(w http.ResponseWriter, r *http.Request) {
	ses, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return
	}
	var body struct {
		Preset   string `json:"preset"`
		Approval string `json:"approval"`
		Route    string `json:"route"`
		Thinking string `json:"thinking"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<20)).Decode(&body); err != nil {
		writeError(w, http.StatusBadRequest, "INVALID_BODY", "body must be valid JSON object")
		return
	}
	body.Route = strings.TrimSpace(body.Route)
	body.Thinking = strings.ToLower(strings.TrimSpace(body.Thinking))
	if body.Thinking != "" && !provider.ValidThinkingMode(body.Thinking) {
		writeError(w, http.StatusBadRequest, "INVALID_THINKING", "thinking must be one of "+strings.Join(provider.ThinkingLevels(), ", "))
		return
	}
	if body.Route != "" {
		parsed := provider.ParseModelRef(body.Route, "deepseek")
		if parsed.ProviderID == "" || parsed.ModelID == "" {
			writeError(w, http.StatusBadRequest, "INVALID_ROUTE", "route must be provider/model")
			return
		}
		if _, ok := s.providers.GetProvider(parsed.ProviderID); !ok {
			writeError(w, http.StatusBadRequest, "INVALID_ROUTE", "unknown provider in route: "+parsed.ProviderID)
			return
		}
	}
	var events []eventstore.EventInput
	if body.Route != "" {
		events = append(events, eventstore.EventInput{Type: "policy/set", Data: map[string]string{"key": "route", "value": body.Route}})
	}
	if body.Preset != "" {
		if body.Preset != "build" && body.Preset != "plan" {
			writeError(w, http.StatusBadRequest, "INVALID_PRESET", "preset must be build or plan")
			return
		}
		events = append(events, eventstore.EventInput{Type: "policy/set", Data: map[string]string{"key": "preset", "value": body.Preset}})
	}
	if body.Approval != "" {
		if body.Approval != "ask" && body.Approval != "never" {
			writeError(w, http.StatusBadRequest, "INVALID_APPROVAL", "approval must be ask or never")
			return
		}
		events = append(events, eventstore.EventInput{Type: "policy/set", Data: map[string]string{"key": "approval", "value": body.Approval}})
	}
	if body.Thinking != "" {
		events = append(events, eventstore.EventInput{Type: "policy/set", Data: map[string]string{"key": "thinking", "value": body.Thinking}})
	}
	if len(events) == 0 {
		writeError(w, http.StatusBadRequest, "INVALID_BODY", "provide route, preset, approval and/or thinking")
		return
	}
	if _, err := s.store.Append(ses.SessionID, events); err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	roots := ses.WorkspaceRoots
	if len(roots) == 0 {
		roots = s.defaultRoots
	}
	digest, preset, approval, rules := ehabi.FoldPolicy(s.store, ses.SessionID, roots)
	writeJSON(w, http.StatusOK, map[string]any{
		"ok": true,
		"policy": map[string]any{
			"policyDigest": digest,
			"preset":       preset,
			"approval":     approval,
			"savedRules":   rules,
			"route":        ehabi.PolicyRoute(s.store, ses.SessionID),
			"thinking":     ehabi.PolicyThinking(s.store, ses.SessionID),
		},
	})
}

func (s *Server) handleRemoveRule(w http.ResponseWriter, r *http.Request) {
	ses, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return
	}
	ruleID := r.PathValue("ruleId")
	if ruleID == "" {
		writeError(w, http.StatusBadRequest, "INVALID_RULE", "ruleId required")
		return
	}
	if _, err := s.store.Append(ses.SessionID, []eventstore.EventInput{
		{Type: "permission/rule-removed", Data: map[string]string{"ruleId": ruleID}},
	}); err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	roots := ses.WorkspaceRoots
	if len(roots) == 0 {
		roots = s.defaultRoots
	}
	digest, preset, approval, rules := ehabi.FoldPolicy(s.store, ses.SessionID, roots)
	writeJSON(w, http.StatusOK, map[string]any{
		"ok":     true,
		"ruleId": ruleID,
		"policy": map[string]any{
			"policyDigest": digest,
			"preset":       preset,
			"approval":     approval,
			"savedRules":   rules,
		},
	})
}

func (s *Server) handleExportSession(w http.ResponseWriter, r *http.Request) {
	ses, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return
	}
	events, err := s.store.ReadAfter(ses.SessionID, -1)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	snaps, _ := s.store.ListSnapshots(ses.SessionID)
	redactedEvents := redactEventsForExport(events, s.token)
	format := strings.ToLower(strings.TrimSpace(r.URL.Query().Get("format")))
	if format == "otel" || format == "otlp" {
		writeJSON(w, http.StatusOK, buildOTLPTraces(ses, redactedEvents))
		return
	}
	if format == "" || format == "jsonl" {
		w.Header().Set("Content-Type", "application/x-ndjson; charset=utf-8")
		w.WriteHeader(http.StatusOK)
		enc := json.NewEncoder(w)
		_ = enc.Encode(map[string]any{"recordType": "session", "session": ses, "snapshots": snaps})
		for _, ev := range redactedEvents {
			_ = enc.Encode(ev)
		}
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"session": ses, "events": redactedEvents, "snapshots": snaps})
}

func (s *Server) handleGetEvents(w http.ResponseWriter, r *http.Request) {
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
	q := r.URL.Query()
	tail := 0
	if raw := strings.TrimSpace(q.Get("tail")); raw != "" {
		if q.Get("after") != "" || q.Get("before") != "" {
			writeError(w, http.StatusBadRequest, "INVALID_TAIL", "tail cannot be combined with after or before")
			return
		}
		n, err := strconv.Atoi(raw)
		if err != nil || n < 1 || n > 1000 {
			writeError(w, http.StatusBadRequest, "INVALID_TAIL", "tail must be an integer between 1 and 1000")
			return
		}
		tail = n
	}
	after := -1
	if raw := q.Get("after"); raw != "" {
		n, err := strconv.Atoi(raw)
		if err != nil || n < -1 {
			writeError(w, http.StatusBadRequest, "INVALID_AFTER", "after must be integer >= -1")
			return
		}
		after = n
	}
	before := -1
	if raw := q.Get("before"); raw != "" {
		n, err := strconv.Atoi(raw)
		if err != nil || n < 0 {
			writeError(w, http.StatusBadRequest, "INVALID_BEFORE", "before must be integer >= 0")
			return
		}
		before = n
	}
	limit := 0
	if raw := q.Get("limit"); raw != "" {
		n, err := strconv.Atoi(raw)
		if err != nil || n < 1 || n > 1000 {
			writeError(w, http.StatusBadRequest, "INVALID_LIMIT", "limit must be an integer between 1 and 1000")
			return
		}
		limit = n
	}
	if tail == 0 && before < 0 && limit == 0 {
		buf := make([]byte, 0, 8192)
		buf = append(buf, `{"events":[`...)
		first := true
		if err := s.store.ForEachEventAfter(sid, after, func(ev eventstore.RawEvent) error {
			if !first {
				buf = append(buf, ',')
			}
			first = false
			buf = appendRawEventJSON(buf, ev.Seq, ev.Time, ev.Type, ev.Data, ev.Ignorable, ev.SurfaceOp, ev.SourceEventSeqs)
			return nil
		}); err != nil {
			writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
			return
		}
		buf = append(buf, `],"hasMore":false}`...)
		w.Header().Set("Content-Type", "application/json; charset=utf-8")
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write(buf)
		return
	}
	var events []eventstore.Event
	var hasMore bool
	var err error
	if tail > 0 {
		events, hasMore, err = s.store.ReadTail(sid, tail)
	} else {
		events, hasMore, err = s.store.ReadPage(sid, after, before, limit)
	}
	if err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"events": events, "hasMore": hasMore})
}

func (s *Server) handleAdmitPrompt(w http.ResponseWriter, r *http.Request) {
	if !s.requireStore(w) {
		return
	}
	sid := r.PathValue("id")
	if strings.HasPrefix(sid, teams.TeamSessionPrefix) {
		writeError(w, http.StatusNotFound, "SESSION_NOT_FOUND", "unknown session")
		return
	}
	var body struct {
		Text           string                         `json:"text"`
		Delivery       string                         `json:"delivery"`
		IdempotencyKey string                         `json:"idempotencyKey"`
		Attachments    []extensions.AttachmentPayload `json:"attachments"`
	}
	limit := int64(4 << 20)
	if strings.Contains(r.Header.Get("Content-Type"), "json") {
		limit = maxAttachmentRequestBytes
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, limit)).Decode(&body); err != nil || strings.TrimSpace(body.Text) == "" {
		writeError(w, http.StatusBadRequest, "INVALID_BODY", "body requires a non-empty text field")
		return
	}
	ses, found, err := s.store.GetSession(sid)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	if !found {
		writeError(w, http.StatusNotFound, "SESSION_NOT_FOUND", "unknown session")
		return
	}
	if !s.kernelAvailable() {
		writeError(w, http.StatusServiceUnavailable, "KERNEL_UNAVAILABLE", "kernel binary is not configured or unavailable; prompt was not admitted")
		return
	}
	// Validate and store attachments BEFORE starting the kernel or admitting the
	// input so an invalid MIME/oversize payload fails closed with 400 and leaves
	// no state behind.
	attachmentRoots := ses.WorkspaceRoots
	if len(attachmentRoots) == 0 {
		attachmentRoots = s.defaultRoots
	}
	blocks, attachStatus, attachErr := s.prepareAttachments(body.Attachments, attachmentRoots)
	if attachErr != nil {
		code := "INVALID_ATTACHMENT"
		if attachStatus >= 500 {
			code = "ATTACHMENT_ERROR"
		}
		writeError(w, attachStatus, code, attachErr.Error())
		return
	}
	promptRoots := ses.WorkspaceRoots
	if len(promptRoots) == 0 {
		promptRoots = s.defaultRoots
	}
	promptHookOutcome := ehabi.RunUserPromptSubmitHooks(promptRoots, sid, body.Text, 0)
	if promptHookOutcome.Blocked {
		writeError(w, http.StatusUnprocessableEntity, promptHookOutcome.Code, promptHookOutcome.Message)
		return
	}
	if s.sessions != nil && !s.sessions.IsLive(sid) {
		roots := ses.WorkspaceRoots
		if len(roots) == 0 {
			roots = s.defaultRoots
		}
		if err := s.sessions.StartSession(context.Background(), sid, roots, ""); err != nil {
			writeError(w, http.StatusServiceUnavailable, "KERNEL_UNAVAILABLE", err.Error())
			return
		}
	}
	workspaceRoot := ""
	if len(ses.WorkspaceRoots) > 0 {
		workspaceRoot = ses.WorkspaceRoots[0]
	}
	expanded, display, skillName := s.expandSkillPrompt(workspaceRoot, body.Text)
	if promptHookOutcome.Context != "" {
		expanded = expanded + "\n\n<hook-context>\n" + promptHookOutcome.Context + "\n</hook-context>"
	}
	content := map[string]any{"text": expanded}
	if skillName != "" || promptHookOutcome.Context != "" {
		if display == "" {
			display = body.Text
		}
		content["displayText"] = display
	}
	if skillName != "" {
		content["skill"] = skillName
	}
	if promptHookOutcome.Context != "" {
		content["hookContext"] = promptHookOutcome.Context
	}
	if len(blocks) > 0 {
		content["attachments"] = blocks
	}
	in, dup, err := s.store.AdmitInput(sid, body.Delivery, "prompt", body.IdempotencyKey, content)
	if err != nil {
		if errors.Is(err, eventstore.ErrSessionNotFound) {
			writeError(w, http.StatusNotFound, "SESSION_NOT_FOUND", "unknown session")
			return
		}
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	if len(blocks) > 0 && in.AdmittedSeq != nil {
		for _, b := range blocks {
			if ab, ok := b.(attachmentBlock); ok {
				_ = s.store.RecordBlobRef(sid, *in.AdmittedSeq, ab.BlobHash, ab.SizeBytes, "attachment")
			}
		}
	}
	writeJSON(w, http.StatusAccepted, map[string]any{
		"inputId":     in.InputID,
		"delivery":    in.Delivery,
		"status":      in.Status,
		"admittedSeq": in.AdmittedSeq,
		"admittedAt":  in.AdmittedAt,
		"duplicate":   dup,
		"attachments": len(blocks),
	})
}

func (s *Server) handleListInputs(w http.ResponseWriter, r *http.Request) {
	if !s.requireStore(w) {
		return
	}
	inputs, err := s.store.ListInputs(r.PathValue("id"), r.URL.Query().Get("status"))
	if err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"inputs": inputs})
}

func (s *Server) handleSessionControl(w http.ResponseWriter, r *http.Request) {
	ses, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return
	}
	var body struct {
		Control  string `json:"control"`
		Preset   string `json:"preset"`
		Approval string `json:"approval"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<20)).Decode(&body); err != nil || body.Control == "" {
		writeError(w, http.StatusBadRequest, "INVALID_BODY", "body requires control field")
		return
	}
	if body.Control != "mode.set" && body.Control != "compact" && body.Control != "revert" &&
		body.Control != "goal.clear" && body.Control != "goal.pause" && body.Control != "goal.resume" &&
		body.Control != "plan.approve" {
		writeError(w, http.StatusBadRequest, "UNKNOWN_CONTROL", "supported controls: mode.set, compact, revert, goal.clear, goal.pause, goal.resume, plan.approve")
		return
	}
	if body.Control == "plan.approve" {
		s.handlePlanApproveControl(w, r.Context(), ses)
		return
	}
	if body.Control == "mode.set" {
		if body.Preset == "" && body.Approval == "" {
			writeError(w, http.StatusBadRequest, "INVALID_BODY", "mode.set requires preset and/or approval")
			return
		}
		if body.Preset != "" && body.Preset != "build" && body.Preset != "plan" {
			writeError(w, http.StatusBadRequest, "INVALID_PRESET", "preset must be build or plan")
			return
		}
		if body.Approval != "" && body.Approval != "ask" && body.Approval != "never" {
			writeError(w, http.StatusBadRequest, "INVALID_APPROVAL", "approval must be ask or never")
			return
		}
	}
	cleared := false
	paused := false
	if body.Control == "goal.clear" || body.Control == "goal.pause" || body.Control == "goal.resume" {
		goal := ehabi.FoldGoal(s.store, ses.SessionID)
		paused = goal.Paused
		switch body.Control {
		case "goal.clear":
			if goal.Active {
				if _, err := s.store.Append(ses.SessionID, []eventstore.EventInput{{
					Type: "goal/updated",
					Data: map[string]any{
						"goal":      "",
						"active":    false,
						"paused":    false,
						"rounds":    goal.Rounds,
						"maxRounds": goal.MaxRounds,
						"turn":      goal.Turn,
					},
				}}); err != nil {
					writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
					return
				}
				cleared = true
				paused = false
			}
		case "goal.pause":
			if goal.Active && !goal.Paused {
				if _, err := s.store.Append(ses.SessionID, []eventstore.EventInput{{
					Type: "goal/updated",
					Data: map[string]any{
						"goal":      goal.Text,
						"active":    true,
						"paused":    true,
						"rounds":    goal.Rounds,
						"maxRounds": goal.MaxRounds,
						"turn":      goal.Turn,
					},
				}}); err != nil {
					writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
					return
				}
				paused = true
			}
		case "goal.resume":
			if goal.Active && goal.Paused {
				if _, err := s.store.Append(ses.SessionID, []eventstore.EventInput{{
					Type: "goal/updated",
					Data: map[string]any{
						"goal":      goal.Text,
						"active":    true,
						"paused":    false,
						"rounds":    goal.Rounds,
						"maxRounds": goal.MaxRounds,
						"turn":      goal.Turn,
					},
				}}); err != nil {
					writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
					return
				}
				paused = false
			}
		}
	}
	in, dup, err := s.store.AdmitInput(ses.SessionID, "queue", "control", "", body)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	if body.Control == "mode.set" {
		var evs []eventstore.EventInput
		if body.Preset != "" {
			evs = append(evs, eventstore.EventInput{Type: "policy/set", Data: map[string]string{"key": "preset", "value": body.Preset}})
		}
		if body.Approval != "" {
			evs = append(evs, eventstore.EventInput{Type: "policy/set", Data: map[string]string{"key": "approval", "value": body.Approval}})
		}
		if _, err := s.store.Append(ses.SessionID, evs); err != nil {
			writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
			return
		}
	}
	writeJSON(w, http.StatusAccepted, map[string]any{
		"ok":        true,
		"inputId":   in.InputID,
		"duplicate": dup,
		"control":   body.Control,
		"cleared":   cleared,
		"paused":    paused,
	})
}

const planApproveContinuationText = "Plan approved. Policy preset is now build. Implement the approved plan above now, keep plan and todo progress updated as you go, and verify the result before finishing. If you hit a blocker, report the exact blocker instead of stopping silently."

// handlePlanApproveControl atomically switches a plan-preset session to build and
// enqueues a typed internal continuation input (source.kind=plan-approve) for the
// model to execute the plan without forging a plain user prompt.
func (s *Server) handlePlanApproveControl(w http.ResponseWriter, _ context.Context, ses eventstore.SessionSummary) {
	if !s.kernelAvailable() {
		writeError(w, http.StatusServiceUnavailable, "KERNEL_UNAVAILABLE", "kernel binary is not configured or unavailable; plan was not approved")
		return
	}
	roots := ses.WorkspaceRoots
	if len(roots) == 0 {
		roots = s.defaultRoots
	}
	_, preset, _, _ := ehabi.FoldPolicy(s.store, ses.SessionID, roots)
	if preset != "plan" {
		writeError(w, http.StatusConflict, "NOT_IN_PLAN_MODE", "plan.approve requires current preset to be plan")
		return
	}
	if s.sessions != nil {
		if live := s.sessions.GetServer(ses.SessionID); live != nil {
			for _, p := range live.ListPendingApprovals() {
				if p.ToolName == "exit_plan" {
					writeError(w, http.StatusConflict, "PLAN_APPROVAL_PENDING", "exit_plan approval is already pending; respond to the pending approval card")
					return
				}
			}
		}
	}
	if s.sessions != nil && !s.sessions.IsLive(ses.SessionID) {
		if err := s.sessions.StartSession(context.Background(), ses.SessionID, roots, ""); err != nil {
			writeError(w, http.StatusServiceUnavailable, "KERNEL_UNAVAILABLE", err.Error())
			return
		}
	}
	// Serialize plan.approve check-and-commit so concurrent calls cannot both
	// observe preset=plan and enqueue duplicate continuation inputs.
	s.planApproveMu.Lock()
	defer s.planApproveMu.Unlock()
	_, preset, _, _ = ehabi.FoldPolicy(s.store, ses.SessionID, roots)
	if preset != "plan" {
		writeError(w, http.StatusConflict, "NOT_IN_PLAN_MODE", "plan.approve requires current preset to be plan")
		return
	}
	if s.sessions != nil {
		if live := s.sessions.GetServer(ses.SessionID); live != nil {
			for _, p := range live.ListPendingApprovals() {
				if p.ToolName == "exit_plan" {
					writeError(w, http.StatusConflict, "PLAN_APPROVAL_PENDING", "exit_plan approval is already pending; respond to the pending approval card")
					return
				}
			}
		}
	}
	in, dup, err := s.store.AppendAndAdmitInputWithSource(
		ses.SessionID,
		[]eventstore.EventInput{{
			Type: "policy/set", Data: map[string]string{"key": "preset", "value": "build"},
		}},
		"queue", "prompt", "",
		map[string]any{"text": planApproveContinuationText},
		map[string]any{"kind": "plan-approve"},
	)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	digest, newPreset, _, _ := ehabi.FoldPolicy(s.store, ses.SessionID, roots)
	writeJSON(w, http.StatusAccepted, map[string]any{
		"ok":           true,
		"inputId":      in.InputID,
		"duplicate":    dup,
		"control":      "plan.approve",
		"preset":       newPreset,
		"policyDigest": digest,
	})
}
