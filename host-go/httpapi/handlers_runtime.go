package httpapi

import (
	"encoding/json"
	"errors"
	"net/http"
	"strconv"

	"ruyi.local/host/ehabi"
	"ruyi.local/host/eventstore"
	"ruyi.local/host/jobs"
)

func (s *Server) handleGetPolicy(w http.ResponseWriter, r *http.Request) {
	ses, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return
	}
	roots := ses.WorkspaceRoots
	if len(roots) == 0 {
		roots = s.defaultRoots
	}
	digest, preset, approval, rules := ehabi.FoldPolicy(s.store, ses.SessionID, roots)
	writeJSON(w, http.StatusOK, map[string]any{
		"policyDigest": digest,
		"preset":       preset,
		"approval":     approval,
		"savedRules":   rules,
		"route":        ehabi.PolicyRoute(s.store, ses.SessionID),
	})
}

func (s *Server) handleListApprovals(w http.ResponseWriter, r *http.Request) {
	ses, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return
	}
	live := s.liveServer(ses.SessionID)
	approvals := []ehabi.PendingApprovalInfo{}
	if live != nil {
		approvals = live.ListPendingApprovals()
	}
	writeJSON(w, http.StatusOK, map[string]any{"approvals": approvals})
}

func (s *Server) handleRespondApproval(w http.ResponseWriter, r *http.Request) {
	ses, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return
	}
	live := s.liveServer(ses.SessionID)
	if live == nil {
		writeError(w, http.StatusConflict, "SESSION_NOT_LIVE", "session has no live kernel process")
		return
	}
	var body struct {
		Decision  string           `json:"decision"`
		SavedRule *ehabi.SavedRule `json:"savedRule"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<20)).Decode(&body); err != nil {
		writeError(w, http.StatusBadRequest, "INVALID_BODY", "body must be valid JSON object")
		return
	}
	res, err := live.RespondApproval(r.PathValue("approvalId"), body.Decision, body.SavedRule)
	if err != nil {
		switch {
		case errors.Is(err, ehabi.ErrApprovalNotFound):
			writeError(w, http.StatusNotFound, "APPROVAL_NOT_FOUND", err.Error())
		case errors.Is(err, ehabi.ErrApprovalResolved):
			writeError(w, http.StatusConflict, "APPROVAL_ALREADY_RESOLVED", err.Error())
		case errors.Is(err, ehabi.ErrInvalidDecision):
			writeError(w, http.StatusBadRequest, "INVALID_DECISION", err.Error())
		case errors.Is(err, ehabi.ErrInvalidRule):
			writeError(w, http.StatusBadRequest, "INVALID_SAVED_RULE", err.Error())
		default:
			writeError(w, http.StatusInternalServerError, "APPROVAL_ERROR", err.Error())
		}
		return
	}
	writeJSON(w, http.StatusOK, res)
}

func (s *Server) handleListQuestions(w http.ResponseWriter, r *http.Request) {
	ses, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return
	}
	live := s.liveServer(ses.SessionID)
	questions := []ehabi.PendingQuestionInfo{}
	if live != nil {
		questions = live.ListPendingQuestions()
	}
	writeJSON(w, http.StatusOK, map[string]any{"questions": questions})
}

func (s *Server) handleAnswerQuestion(w http.ResponseWriter, r *http.Request) {
	ses, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return
	}
	live := s.liveServer(ses.SessionID)
	if live == nil {
		writeError(w, http.StatusConflict, "SESSION_NOT_LIVE", "session has no live kernel process")
		return
	}
	var body map[string]json.RawMessage
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<20)).Decode(&body); err != nil {
		writeError(w, http.StatusBadRequest, "INVALID_BODY", "body must be valid JSON object")
		return
	}
	rawAnswer, hasAnswer := body["answer"]
	if !hasAnswer {
		writeError(w, http.StatusBadRequest, "INVALID_ANSWER", "body requires an answer field")
		return
	}
	var answer any
	if err := json.Unmarshal(rawAnswer, &answer); err != nil {
		writeError(w, http.StatusBadRequest, "INVALID_ANSWER", "answer must be valid JSON")
		return
	}
	res, err := live.AnswerQuestion(r.PathValue("questionId"), answer)
	if err != nil {
		switch {
		case errors.Is(err, ehabi.ErrQuestionNotFound):
			writeError(w, http.StatusNotFound, "QUESTION_NOT_FOUND", err.Error())
		case errors.Is(err, ehabi.ErrQuestionAnswered):
			writeError(w, http.StatusConflict, "QUESTION_ALREADY_ANSWERED", err.Error())
		default:
			writeError(w, http.StatusInternalServerError, "QUESTION_ERROR", err.Error())
		}
		return
	}
	writeJSON(w, http.StatusOK, res)
}

func (s *Server) handleExportFixtures(w http.ResponseWriter, _ *http.Request) {
	effects := s.fixtures.Export()
	writeJSON(w, http.StatusOK, map[string]any{
		"count":   len(effects),
		"effects": effects,
	})
}

func (s *Server) handleImportFixtures(w http.ResponseWriter, r *http.Request) {
	var body struct {
		Effects map[string]json.RawMessage `json:"effects"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 16<<20)).Decode(&body); err != nil || body.Effects == nil {
		writeError(w, http.StatusBadRequest, "INVALID_BODY", "body must be JSON with an effects map")
		return
	}
	imported := s.fixtures.Import(body.Effects)
	writeJSON(w, http.StatusOK, map[string]any{
		"ok":       true,
		"imported": imported,
		"count":    len(s.fixtures.Export()),
	})
}

func (s *Server) handleControlsDrain(w http.ResponseWriter, r *http.Request) {
	ses, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return
	}
	inputs, err := s.store.ListInputs(ses.SessionID, "admitted")
	if err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	drained := make([]map[string]any, 0)
	for _, in := range inputs {
		if in.Kind != "control" {
			continue
		}
		var payload map[string]any
		_ = json.Unmarshal(in.Content, &payload)
		controlName, _ := payload["control"].(string)
		if _, err := s.store.Append(ses.SessionID, []eventstore.EventInput{
			{Type: "control/applied", Data: map[string]any{
				"inputId": in.InputID,
				"control": controlName,
				"outcome": "drained",
			}},
		}); err != nil {
			writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
			return
		}
		drained = append(drained, map[string]any{
			"inputId": in.InputID,
			"control": controlName,
		})
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"ok":      true,
		"drained": drained,
	})
}

func (s *Server) handleListJobs(w http.ResponseWriter, r *http.Request) {
	ses, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return
	}
	items := []jobs.JobSummary{}
	if s.jobs != nil {
		items = s.jobs.List(ses.SessionID)
	}
	writeJSON(w, http.StatusOK, map[string]any{"jobs": items})
}

func (s *Server) handleJobOutput(w http.ResponseWriter, r *http.Request) {
	ses, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return
	}
	jobID := r.PathValue("jobId")
	offset := 0
	if raw := r.URL.Query().Get("offset"); raw != "" {
		n, err := strconv.Atoi(raw)
		if err != nil || n < 0 {
			writeError(w, http.StatusBadRequest, "INVALID_OFFSET", "offset must be an integer >= 0")
			return
		}
		offset = n
	}
	limit := 65536
	if raw := r.URL.Query().Get("limit"); raw != "" {
		n, err := strconv.Atoi(raw)
		if err != nil || n < 1 || n > 1048576 {
			writeError(w, http.StatusBadRequest, "INVALID_LIMIT", "limit must be an integer between 1 and 1048576")
			return
		}
		limit = n
	}
	if s.jobs != nil {
		if slice, found := s.jobs.PeekOutput(jobID, offset, limit); found {
			writeJSON(w, http.StatusOK, slice)
			return
		}
	}
	// Fallback to persisted job output blob (evicted in-memory job or host restart).
	if s.store != nil && s.blobs != nil {
		rec, exists, err := s.store.GetJob(ses.SessionID, jobID)
		if err != nil {
			writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
			return
		}
		if exists && rec.OutputBlob != nil && *rec.OutputBlob != "" {
			data, bErr := s.blobs.Get(*rec.OutputBlob)
			if bErr != nil {
				writeError(w, http.StatusNotFound, "BLOB_NOT_FOUND", "persisted job output unavailable")
				return
			}
			total := len(data)
			if offset > total {
				offset = total
			}
			end := offset + limit
			if end > total {
				end = total
			}
			writeJSON(w, http.StatusOK, jobs.OutputSlice{
				Content:    string(data[offset:end]),
				Offset:     offset,
				NextOffset: end,
				TotalBytes: total,
				EOF:        end >= total,
			})
			return
		}
	}
	writeError(w, http.StatusNotFound, "JOB_NOT_FOUND", "unknown job")
}

func (s *Server) handleJobInput(w http.ResponseWriter, r *http.Request) {
	ses, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return
	}
	if s.jobs == nil {
		writeError(w, http.StatusNotFound, "JOB_NOT_FOUND", "background jobs not configured")
		return
	}
	jobID := r.PathValue("jobId")
	if _, exists := s.jobs.Get(ses.SessionID, jobID); !exists {
		writeError(w, http.StatusNotFound, "JOB_NOT_FOUND", "unknown job")
		return
	}
	var body struct {
		Data string `json:"data"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<20)).Decode(&body); err != nil {
		writeError(w, http.StatusBadRequest, "INVALID_BODY", "body requires data string")
		return
	}
	n, err := s.jobs.WriteInput(jobID, body.Data)
	if err != nil {
		if errors.Is(err, jobs.ErrInputTooLarge) {
			writeError(w, http.StatusBadRequest, "INPUT_TOO_LARGE", err.Error())
			return
		}
		writeError(w, http.StatusConflict, "JOB_NOT_RUNNING", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"ok": true, "writtenBytes": n})
}

func (s *Server) handleJobKill(w http.ResponseWriter, r *http.Request) {
	ses, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return
	}
	if s.jobs == nil {
		writeError(w, http.StatusNotFound, "JOB_NOT_FOUND", "background jobs not configured")
		return
	}
	jobID := r.PathValue("jobId")
	if _, exists := s.jobs.Get(ses.SessionID, jobID); !exists {
		writeError(w, http.StatusNotFound, "JOB_NOT_FOUND", "unknown job")
		return
	}
	killed := s.jobs.Kill(jobID)
	writeJSON(w, http.StatusOK, map[string]any{"ok": killed, "jobId": jobID})
}
