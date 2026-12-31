package httpapi

import (
	"net/http"
	"strconv"
	"strings"

	"ruyi.local/host/blob"
)

func (s *Server) handleProviders(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, map[string]any{
		"defaultModel": s.providers.DefaultModel(),
		"providers":    s.providers.ListProviders(),
	})
}

func (s *Server) handleReloadProviders(w http.ResponseWriter, r *http.Request) {
	s.providers.ReloadConfig()
	magpieCount, magpieErr := s.providers.DiscoverOpenAIModels(r.Context(), "magpie")
	resp := map[string]any{
		"ok":           true,
		"defaultModel": s.providers.DefaultModel(),
		"providers":    s.providers.ListProviders(),
		"magpieModels": magpieCount,
	}
	if magpieErr != nil {
		resp["magpieError"] = magpieErr.Error()
	}
	writeJSON(w, http.StatusOK, resp)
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
	if q := r.URL.Query(); q.Get("offset") != "" || q.Get("limit") != "" {
		offset, err1 := strconv.ParseInt(q.Get("offset"), 10, 64)
		if q.Get("offset") == "" {
			err1 = nil
			offset = 0
		}
		limit, err2 := strconv.ParseInt(q.Get("limit"), 10, 64)
		if q.Get("limit") == "" {
			err2 = nil
			limit = 0
		}
		if err1 != nil || err2 != nil || offset < 0 || limit < 0 {
			writeError(w, http.StatusBadRequest, "INVALID_RANGE", "offset and limit must be non-negative integers")
			return
		}
		chunk, total, truncated, rErr := s.blobs.ReadRange(hash, offset, limit)
		if rErr != nil {
			writeError(w, http.StatusNotFound, "BLOB_NOT_FOUND", "unknown blob hash")
			return
		}
		w.Header().Set("Content-Type", "application/octet-stream")
		w.Header().Set("X-Blob-Total-Size", strconv.FormatInt(total, 10))
		w.Header().Set("X-Blob-Truncated", strconv.FormatBool(truncated))
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write(chunk)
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
