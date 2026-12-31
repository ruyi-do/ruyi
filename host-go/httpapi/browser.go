package httpapi

import (
	"encoding/json"
	"errors"
	"net/http"
	"time"

	"ruyi.local/host/browser"
	"ruyi.local/host/ehabi"
	"ruyi.local/host/eventstore"
)

func (s *Server) browserController() *browser.Controller {
	if s.browser != nil {
		return s.browser
	}
	return browser.NewController(nil, false)
}

func (s *Server) handleBrowserStatus(w http.ResponseWriter, r *http.Request) {
	if _, ok := s.requireSession(w, r.PathValue("id")); !ok {
		return
	}
	writeJSON(w, http.StatusOK, s.browserController().Status())
}

func (s *Server) handleBrowserAction(w http.ResponseWriter, r *http.Request) {
	ses, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return
	}
	var action browser.Action
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<20)).Decode(&action); err != nil {
		writeError(w, http.StatusBadRequest, "INVALID_BODY", "body must be a JSON object")
		return
	}
	if browser.IsMutatingAction(action.Op) && s.store != nil {
		_, preset, _, _ := ehabi.FoldPolicy(s.store, ses.SessionID, ses.WorkspaceRoots)
		if preset == "plan" {
			writeError(w, http.StatusForbidden, "CAPABILITY_DENIED", "mutating browser actions are denied while session preset is plan")
			return
		}
	}
	res, err := s.browserController().Execute(r.Context(), action)
	if s.store != nil {
		auditData := map[string]any{
			"op":       action.Op,
			"url":      action.URL,
			"selector": action.Selector,
			"ok":       err == nil && res.OK,
		}
		if err != nil {
			auditData["error"] = err.Error()
		}
		_, _ = s.store.Append(ses.SessionID, []eventstore.EventInput{
			{Type: "browser/action", Data: auditData, Time: time.Now().UnixMilli()},
		})
	}
	if err != nil {
		switch {
		case errors.Is(err, browser.ErrURLBlocked):
			writeError(w, http.StatusForbidden, "URL_BLOCKED", err.Error())
		case errors.Is(err, browser.ErrInvalidAction):
			writeError(w, http.StatusBadRequest, "INVALID_BROWSER_ACTION", err.Error())
		case errors.Is(err, browser.ErrBrowserUnavailable):
			writeError(w, http.StatusServiceUnavailable, "BROWSER_UNAVAILABLE", err.Error())
		default:
			writeError(w, http.StatusBadGateway, "BROWSER_ERROR", err.Error())
		}
		return
	}
	writeJSON(w, http.StatusOK, res)
}
