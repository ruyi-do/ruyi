package httpapi

import (
	"encoding/json"
	"errors"
	"net/http"
	"strconv"
	"strings"

	"ruyi.local/host/teams"
)

func (s *Server) requireTeams(w http.ResponseWriter) (*teams.Manager, bool) {
	if s.teams == nil {
		writeError(w, http.StatusServiceUnavailable, "TEAMS_UNAVAILABLE", "team coordinator not configured")
		return nil, false
	}
	return s.teams, true
}

func writeTeamError(w http.ResponseWriter, err error) {
	switch {
	case errors.Is(err, teams.ErrInvalidTeamID):
		writeError(w, http.StatusBadRequest, "INVALID_TEAM_ID", err.Error())
	case errors.Is(err, teams.ErrTeamNotFound), errors.Is(err, teams.ErrTaskNotFound):
		writeError(w, http.StatusNotFound, "NOT_FOUND", err.Error())
	case errors.Is(err, teams.ErrNotTeamMember), errors.Is(err, teams.ErrTaskNotOwned):
		writeError(w, http.StatusForbidden, "FORBIDDEN", err.Error())
	case errors.Is(err, teams.ErrTaskAlreadyClaimed), errors.Is(err, teams.ErrTaskInvalidState):
		writeError(w, http.StatusConflict, "CONFLICT", err.Error())
	default:
		writeError(w, http.StatusBadRequest, "TEAM_ERROR", err.Error())
	}
}

func (s *Server) handleListTeams(w http.ResponseWriter, _ *http.Request) {
	mgr, ok := s.requireTeams(w)
	if !ok {
		return
	}
	list, err := mgr.ListTeams()
	if err != nil {
		writeTeamError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"teams": list})
}

func (s *Server) handleCreateTeam(w http.ResponseWriter, r *http.Request) {
	mgr, ok := s.requireTeams(w)
	if !ok {
		return
	}
	var body struct {
		TeamID         string `json:"teamId"`
		Name           string `json:"name"`
		Description    string `json:"description"`
		OwnerSessionID string `json:"ownerSessionId"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<20)).Decode(&body); err != nil {
		writeError(w, http.StatusBadRequest, "INVALID_BODY", "body must be a JSON object")
		return
	}
	st, err := mgr.CreateTeam(body.TeamID, body.Name, body.Description, body.OwnerSessionID)
	if err != nil {
		writeTeamError(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, st)
}

func (s *Server) handleGetTeam(w http.ResponseWriter, r *http.Request) {
	mgr, ok := s.requireTeams(w)
	if !ok {
		return
	}
	st, err := mgr.GetTeam(r.PathValue("teamId"))
	if err != nil {
		writeTeamError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, st)
}

func (s *Server) handleTeamAddMember(w http.ResponseWriter, r *http.Request) {
	mgr, ok := s.requireTeams(w)
	if !ok {
		return
	}
	var body struct {
		SessionID string `json:"sessionId"`
		Role      string `json:"role"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<20)).Decode(&body); err != nil {
		writeError(w, http.StatusBadRequest, "INVALID_BODY", "body must be a JSON object")
		return
	}
	mem, err := mgr.AddMember(r.PathValue("teamId"), body.SessionID, body.Role)
	if err != nil {
		writeTeamError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, mem)
}

func (s *Server) handleTeamListMessages(w http.ResponseWriter, r *http.Request) {
	mgr, ok := s.requireTeams(w)
	if !ok {
		return
	}
	recipient := strings.TrimSpace(r.URL.Query().Get("sessionId"))
	afterSeq := -1
	if raw := strings.TrimSpace(r.URL.Query().Get("after")); raw != "" {
		if v, err := strconv.Atoi(raw); err == nil {
			afterSeq = v
		}
	}
	msgs, err := mgr.ListMessages(r.PathValue("teamId"), recipient, afterSeq)
	if err != nil {
		writeTeamError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"messages": msgs})
}

func (s *Server) handleTeamSendMessage(w http.ResponseWriter, r *http.Request) {
	mgr, ok := s.requireTeams(w)
	if !ok {
		return
	}
	var body struct {
		FromSessionID string `json:"fromSessionId"`
		ToSessionID   string `json:"toSessionId"`
		Body          string `json:"body"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<20)).Decode(&body); err != nil {
		writeError(w, http.StatusBadRequest, "INVALID_BODY", "body must be a JSON object")
		return
	}
	msg, err := mgr.SendMessage(r.PathValue("teamId"), body.FromSessionID, body.ToSessionID, body.Body)
	if err != nil {
		writeTeamError(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, msg)
}

func (s *Server) handleTeamListTasks(w http.ResponseWriter, r *http.Request) {
	mgr, ok := s.requireTeams(w)
	if !ok {
		return
	}
	st, err := mgr.GetTeam(r.PathValue("teamId"))
	if err != nil {
		writeTeamError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"tasks": st.Tasks})
}

func (s *Server) handleTeamCreateTask(w http.ResponseWriter, r *http.Request) {
	mgr, ok := s.requireTeams(w)
	if !ok {
		return
	}
	var body struct {
		CreatorSessionID string `json:"creatorSessionId"`
		Title            string `json:"title"`
		Description      string `json:"description"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<20)).Decode(&body); err != nil {
		writeError(w, http.StatusBadRequest, "INVALID_BODY", "body must be a JSON object")
		return
	}
	task, err := mgr.CreateTask(r.PathValue("teamId"), body.CreatorSessionID, body.Title, body.Description)
	if err != nil {
		writeTeamError(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, task)
}

func (s *Server) handleTeamClaimTask(w http.ResponseWriter, r *http.Request) {
	mgr, ok := s.requireTeams(w)
	if !ok {
		return
	}
	var body struct {
		SessionID string `json:"sessionId"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<20)).Decode(&body); err != nil {
		writeError(w, http.StatusBadRequest, "INVALID_BODY", "body must be a JSON object")
		return
	}
	task, err := mgr.ClaimTask(r.PathValue("teamId"), r.PathValue("taskId"), body.SessionID)
	if err != nil {
		writeTeamError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, task)
}

func (s *Server) handleTeamCompleteTask(w http.ResponseWriter, r *http.Request) {
	s.handleTeamFinishTask(w, r, "completed")
}

func (s *Server) handleTeamFailTask(w http.ResponseWriter, r *http.Request) {
	s.handleTeamFinishTask(w, r, "failed")
}

func (s *Server) handleTeamFinishTask(w http.ResponseWriter, r *http.Request, status string) {
	mgr, ok := s.requireTeams(w)
	if !ok {
		return
	}
	var body struct {
		SessionID string `json:"sessionId"`
		Summary   string `json:"summary"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<20)).Decode(&body); err != nil {
		writeError(w, http.StatusBadRequest, "INVALID_BODY", "body must be a JSON object")
		return
	}
	task, err := mgr.FinishTask(r.PathValue("teamId"), r.PathValue("taskId"), body.SessionID, status, body.Summary)
	if err != nil {
		writeTeamError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, task)
}
