package httpapi

import (
	"crypto/subtle"
	"encoding/json"
	"net/http"
	"net/url"
	"strings"

	"ruyi.local/host/blob"
	"ruyi.local/host/provider"
)

const HostVersion = "0.1.1"

type Options struct {
	ClientToken string
	Providers   *provider.Registry
	Blobs       *blob.Store
}

type Server struct {
	token     string
	providers *provider.Registry
	blobs     *blob.Store
	mux       *http.ServeMux
}

func New(opts Options) *Server {
	p := opts.Providers
	if p == nil {
		p = provider.NewRegistry(provider.RegistryOptions{})
	}
	s := &Server{
		token:     opts.ClientToken,
		providers: p,
		blobs:     opts.Blobs,
		mux:       http.NewServeMux(),
	}
	s.mux.HandleFunc("GET /health", s.handleHealth)
	s.mux.HandleFunc("GET /openapi.json", s.handleOpenAPI)
	s.mux.HandleFunc("GET /providers", s.handleProviders)
	s.mux.HandleFunc("GET /models", s.handleModels)
	s.mux.HandleFunc("GET /blobs", s.handleListBlobs)
	s.mux.HandleFunc("GET /blobs/{hash}", s.handleGetBlob)
	return s
}

func writeJSON(w http.ResponseWriter, status int, payload any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(payload)
}

func writeError(w http.ResponseWriter, status int, code, message string) {
	writeJSON(w, status, map[string]any{"error": map[string]string{"code": code, "message": message}})
}

func (s *Server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	if r.URL.Path == "/health" && r.Method == http.MethodGet {
		s.handleHealth(w, r)
		return
	}
	if origin := r.Header.Get("Origin"); origin != "" {
		u, err := url.Parse(origin)
		host := ""
		if err == nil {
			host = u.Hostname()
		}
		if host != "127.0.0.1" && host != "localhost" && host != "::1" {
			writeError(w, http.StatusForbidden, "ORIGIN_DENIED", "cross-origin request rejected")
			return
		}
	}
	if s.token != "" {
		expected := []byte("Bearer " + s.token)
		actual := []byte(r.Header.Get("Authorization"))
		if len(expected) != len(actual) || subtle.ConstantTimeCompare(expected, actual) != 1 {
			writeError(w, http.StatusUnauthorized, "UNAUTHORIZED", "valid Bearer client token required")
			return
		}
	}
	s.mux.ServeHTTP(w, r)
}

func (s *Server) handleHealth(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, map[string]any{
		"ok":      true,
		"service": "ruyi-host-go",
		"version": HostVersion,
	})
}

func (s *Server) handleOpenAPI(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, map[string]any{
		"openapi": "3.1.0",
		"info": map[string]string{
			"title":   "Ruyi Go Host API",
			"version": HostVersion,
		},
		"paths": map[string]any{
			"/health":       map[string]any{"get": map[string]string{"summary": "Health check"}},
			"/openapi.json": map[string]any{"get": map[string]string{"summary": "OpenAPI 3.1 spec"}},
			"/providers":    map[string]any{"get": map[string]string{"summary": "List configured providers"}},
			"/models":       map[string]any{"get": map[string]string{"summary": "List provider/model entries"}},
			"/blobs":        map[string]any{"get": map[string]string{"summary": "List stored blobs"}},
			"/blobs/{hash}": map[string]any{"get": map[string]string{"summary": "Fetch blob bytes"}},
		},
	})
}

func (s *Server) handleProviders(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, map[string]any{
		"defaultModel": s.providers.DefaultModel(),
		"providers":    s.providers.ListProviders(),
	})
}

func (s *Server) handleModels(w http.ResponseWriter, r *http.Request) {
	providerID := strings.TrimSpace(r.URL.Query().Get("provider"))
	writeJSON(w, http.StatusOK, map[string]any{
		"defaultModel": s.providers.DefaultModel(),
		"models":       s.providers.ListModels(providerID),
	})
}

func (s *Server) handleListBlobs(w http.ResponseWriter, _ *http.Request) {
	if s.blobs == nil {
		writeJSON(w, http.StatusOK, map[string]any{"blobs": []string{}, "totalBytes": 0})
		return
	}
	files, err := s.blobs.ListFiles()
	if err != nil {
		writeError(w, http.StatusInternalServerError, "BLOB_ERROR", err.Error())
		return
	}
	total, _ := s.blobs.TotalBytes()
	writeJSON(w, http.StatusOK, map[string]any{"blobs": files, "totalBytes": total})
}

func (s *Server) handleGetBlob(w http.ResponseWriter, r *http.Request) {
	if s.blobs == nil {
		writeError(w, http.StatusNotFound, "BLOB_NOT_FOUND", "blob store not configured")
		return
	}
	hash := r.PathValue("hash")
	if !blob.IsValidHash(hash) {
		writeError(w, http.StatusBadRequest, "INVALID_HASH", "expected 64-char sha256 hex")
		return
	}
	data, err := s.blobs.Get(hash)
	if err != nil {
		writeError(w, http.StatusNotFound, "BLOB_NOT_FOUND", "unknown blob hash")
		return
	}
	w.Header().Set("Content-Type", "application/octet-stream")
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write(data)
}
