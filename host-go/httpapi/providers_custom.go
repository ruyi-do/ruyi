package httpapi

import (
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"os"
	"strings"

	"ruyi.local/host/provider"
)

func (s *Server) handleProvidersHealth(w http.ResponseWriter, _ *http.Request) {
	health := s.providers.Health().Snapshot()
	if health == nil {
		health = []provider.ModelHealth{}
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"routing": s.providers.Routing(),
		"health":  health,
	})
}

type upsertProviderRequest struct {
	Name           string                              `json:"name"`
	BaseURL        string                              `json:"baseUrl"`
	Env            []string                            `json:"env,omitempty"`
	APIKey         string                              `json:"apiKey,omitempty"`
	Headers        map[string]string                   `json:"headers,omitempty"`
	AuthOptional   bool                                `json:"authOptional,omitempty"`
	Protocol       string                              `json:"protocol,omitempty"`
	ThinkingFormat provider.ThinkingFormat             `json:"thinkingFormat,omitempty"`
	Enabled        *bool                               `json:"enabled,omitempty"`
	Models         map[string]provider.ModelDefinition `json:"models,omitempty"`
}

func (s *Server) handleProviderPut(w http.ResponseWriter, r *http.Request) {
	id := strings.TrimSpace(r.PathValue("id"))
	var body upsertProviderRequest
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<20)).Decode(&body); err != nil {
		writeError(w, http.StatusBadRequest, "INVALID_BODY", "body must be a JSON object")
		return
	}
	def := provider.ProviderDefinition{
		ID:             id,
		Name:           body.Name,
		BaseURL:        body.BaseURL,
		Env:            body.Env,
		APIKey:         body.APIKey,
		Headers:        body.Headers,
		AuthOptional:   body.AuthOptional,
		Protocol:       body.Protocol,
		ThinkingFormat: body.ThinkingFormat,
		Enabled:        body.Enabled,
		Models:         body.Models,
	}
	summary, err := s.providers.UpsertCustomProvider(def)
	if err != nil {
		writeError(w, http.StatusBadRequest, "INVALID_PROVIDER", err.Error())
		return
	}
	if summary.ModelCount == 0 {
		if n, discErr := s.providers.DiscoverModels(r.Context(), summary.ID); discErr == nil && n > 0 {
			summary.ModelCount = n
			if persistErr := s.providers.PersistDiscoveredModels(summary.ID); persistErr != nil {
				fmt.Fprintf(os.Stderr, "[ruyi-host-go] persist discovered models for %s failed: %v\n", summary.ID, persistErr)
			}
		}
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"provider": summary,
		"models":   s.providers.ListModels(summary.ID),
	})
}

func (s *Server) handleProviderDelete(w http.ResponseWriter, r *http.Request) {
	id := strings.TrimSpace(r.PathValue("id"))
	err := s.providers.DeleteCustomProvider(id)
	if err != nil {
		switch {
		case errors.Is(err, provider.ErrInvalidProviderID), errors.Is(err, provider.ErrBuiltinProvider):
			writeError(w, http.StatusBadRequest, "INVALID_PROVIDER", err.Error())
		case errors.Is(err, provider.ErrProviderNotFound):
			writeError(w, http.StatusNotFound, "PROVIDER_NOT_FOUND", err.Error())
		default:
			writeError(w, http.StatusInternalServerError, "PROVIDER_DELETE_FAILED", err.Error())
		}
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"deleted": id})
}
