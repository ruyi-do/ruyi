package httpapi

import (
	"encoding/json"
	"fmt"
	"net/http"
	"sort"

	"ruyi.local/host/ehabi"
)

type sessionSubagentProjection struct {
	ID          string `json:"id"`
	Agent       string `json:"agent,omitempty"`
	Mode        string `json:"mode,omitempty"`
	Status      string `json:"status"`
	OK          *bool  `json:"ok,omitempty"`
	Code        string `json:"code,omitempty"`
	Steps       int    `json:"steps"`
	Wrote       bool   `json:"wrote"`
	Merged      bool   `json:"merged"`
	MergeCommit string `json:"mergeCommit,omitempty"`
	UsedModel   string `json:"usedModel,omitempty"`
	DurationMs  int64  `json:"durationMs,omitempty"`
	Summary     string `json:"summary,omitempty"`
	StartedAt   int64  `json:"startedAt,omitempty"`
	UpdatedAt   int64  `json:"updatedAt,omitempty"`
	LastSeq     int    `json:"lastSeq"`
}

func (s *Server) handleListSessionSubagents(w http.ResponseWriter, r *http.Request) {
	ses, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return
	}
	if s.store == nil {
		writeJSON(w, http.StatusOK, map[string]any{"subagents": []sessionSubagentProjection{}})
		return
	}
	events, err := s.store.ReadAfter(ses.SessionID, -1)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "SUBAGENT_LIST_FAILED", err.Error())
		return
	}
	byID := make(map[string]*sessionSubagentProjection)
	for _, ev := range events {
		switch ev.Type {
		case "subagent/started", "subagent/step", "subagent/completed":
		default:
			continue
		}
		var data map[string]any
		if len(ev.Data) > 0 {
			_ = json.Unmarshal(ev.Data, &data)
		}
		id, _ := data["taskId"].(string)
		if id == "" {
			id, _ = data["callId"].(string)
		}
		if id == "" {
			id = fmt.Sprintf("subagent-%d", ev.Seq)
		}
		item, exists := byID[id]
		if !exists {
			item = &sessionSubagentProjection{
				ID:        id,
				Status:    "running",
				StartedAt: ev.Time,
			}
			byID[id] = item
		}
		item.UpdatedAt = ev.Time
		item.LastSeq = ev.Seq
		if v, ok := data["agent"].(string); ok && v != "" {
			item.Agent = v
		}
		if v, ok := data["mode"].(string); ok && v != "" {
			item.Mode = v
		}
		if v, ok := data["usedModel"].(string); ok && v != "" {
			item.UsedModel = v
		}
		if v, ok := data["steps"].(float64); ok && int(v) > item.Steps {
			item.Steps = int(v)
		} else if ev.Type == "subagent/step" {
			item.Steps++
		}
		if ev.Type == "subagent/completed" {
			if okVal, hasOK := data["ok"].(bool); hasOK {
				v := okVal
				item.OK = &v
				if okVal {
					item.Status = "completed"
				} else {
					item.Status = "failed"
				}
			} else {
				item.Status = "completed"
			}
			if v, ok := data["code"].(string); ok {
				item.Code = v
			}
			if v, ok := data["wrote"].(bool); ok {
				item.Wrote = v
			}
			if v, ok := data["merged"].(bool); ok {
				item.Merged = v
			}
			if v, ok := data["mergeCommit"].(string); ok {
				item.MergeCommit = v
			}
			if v, ok := data["durationMs"].(float64); ok {
				item.DurationMs = int64(v)
			}
			if v, ok := data["summary"].(string); ok {
				item.Summary = v
			}
		}
	}
	out := make([]sessionSubagentProjection, 0, len(byID))
	for _, item := range byID {
		out = append(out, *item)
	}
	sort.Slice(out, func(i, j int) bool {
		if out[i].LastSeq != out[j].LastSeq {
			return out[i].LastSeq > out[j].LastSeq
		}
		return out[i].ID < out[j].ID
	})
	writeJSON(w, http.StatusOK, map[string]any{"subagents": out})
}

func (s *Server) handleSubagentsRun(w http.ResponseWriter, r *http.Request) {
	ses, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return
	}
	var req ehabi.ParallelSubagentsRequest
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<20)).Decode(&req); err != nil {
		writeError(w, http.StatusBadRequest, "INVALID_BODY", "body must be a JSON object with tasks")
		return
	}
	if len(req.Tasks) == 0 {
		writeError(w, http.StatusBadRequest, "INVALID_TASKS", "tasks must not be empty")
		return
	}
	if len(req.Tasks) > 16 {
		writeError(w, http.StatusBadRequest, "INVALID_TASKS", "at most 16 tasks per batch")
		return
	}
	wtManager, _ := s.snapshots.(ehabi.SubagentWorktreeManager)
	resp, err := ehabi.RunParallelSubagentsWithWorktrees(
		r.Context(),
		s.store,
		s.providers,
		wtManager,
		ses.WorkspaceRoots,
		ses.SessionID,
		req,
	)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "SUBAGENT_RUN_FAILED", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, resp)
}
