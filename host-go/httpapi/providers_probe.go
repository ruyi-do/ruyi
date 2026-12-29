package httpapi

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/url"
	"strings"
	"time"

	"ruyi.local/host/eventstore"
	"ruyi.local/host/provider"
)

type providerTestRequest struct {
	Provider string `json:"provider"`
	BaseURL  string `json:"baseUrl"`
	APIKey   string `json:"apiKey"`
	Model    string `json:"model"`
}

func (s *Server) handleProviderTest(w http.ResponseWriter, r *http.Request) {
	var body providerTestRequest
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<20)).Decode(&body); err != nil {
		writeError(w, http.StatusBadRequest, "INVALID_BODY", "body must be a JSON object")
		return
	}
	providerID := strings.TrimSpace(body.Provider)
	if providerID == "" {
		providerID = "deepseek"
	}
	baseURL := strings.TrimRight(strings.TrimSpace(body.BaseURL), "/")
	apiKey := strings.TrimSpace(body.APIKey)
	headers := map[string]string{}
	if def, ok := s.providers.GetProvider(providerID); ok {
		configuredBase := strings.TrimRight(strings.TrimSpace(def.BaseURL), "/")
		if baseURL == "" {
			baseURL = configuredBase
		}
		// Only inject stored credentials and auth headers when probing the
		// provider's own configured baseUrl. A caller-supplied custom baseUrl
		// must explicitly provide its own apiKey to prevent credential exfiltration.
		if configuredBase != "" && sameBaseURL(baseURL, configuredBase) {
			for k, v := range s.providers.ResolveHeaders(providerID) {
				headers[k] = v
			}
			if apiKey == "" {
				if key, _, configured := s.providers.ResolveAuth(providerID); configured {
					apiKey = key
				}
			}
		}
	}
	if baseURL == "" {
		writeJSON(w, http.StatusOK, map[string]any{
			"ok":      false,
			"message": "provider baseUrl is not configured",
		})
		return
	}
	parsedBase, err := url.Parse(baseURL)
	if err != nil || (parsedBase.Scheme != "http" && parsedBase.Scheme != "https") || parsedBase.Host == "" {
		writeError(w, http.StatusBadRequest, "INVALID_BASE_URL", "baseUrl must be an http or https URL")
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 8*time.Second)
	defer cancel()
	client := &http.Client{
		Timeout: 8 * time.Second,
		CheckRedirect: func(req *http.Request, via []*http.Request) error {
			if len(via) >= 5 {
				return http.ErrUseLastResponse
			}
			if !strings.EqualFold(req.URL.Scheme, parsedBase.Scheme) || !strings.EqualFold(req.URL.Host, parsedBase.Host) {
				return http.ErrUseLastResponse
			}
			return nil
		},
	}
	candidates := []string{baseURL + "/models"}
	if !strings.HasSuffix(baseURL, "/v1") {
		candidates = append(candidates, baseURL+"/v1/models")
	}
	start := time.Now()
	var lastStatus int
	var lastDetail string
	for i, urlStr := range candidates {
		req, err := http.NewRequestWithContext(ctx, http.MethodGet, urlStr, nil)
		if err != nil {
			writeJSON(w, http.StatusOK, map[string]any{"ok": false, "message": err.Error()})
			return
		}
		if apiKey != "" {
			req.Header.Set("Authorization", "Bearer "+apiKey)
		}
		for k, v := range headers {
			if strings.EqualFold(k, "authorization") && apiKey != "" {
				continue
			}
			req.Header.Set(k, v)
		}
		resp, err := client.Do(req)
		if err != nil {
			writeJSON(w, http.StatusOK, map[string]any{
				"ok":        false,
				"message":   sanitizeProbeError(err.Error()),
				"latencyMs": time.Since(start).Milliseconds(),
			})
			return
		}
		buf := new(bytes.Buffer)
		_, _ = buf.ReadFrom(http.MaxBytesReader(w, resp.Body, 1<<20))
		_ = resp.Body.Close()
		if resp.StatusCode >= 200 && resp.StatusCode < 300 {
			count := 0
			var doc struct {
				Data []json.RawMessage `json:"data"`
			}
			if json.Unmarshal(buf.Bytes(), &doc) == nil {
				count = len(doc.Data)
			}
			msg := "Connected (HTTP " + http.StatusText(resp.StatusCode) + ")"
			if count > 0 {
				msg = "Connected · " + itoa(count) + " models"
			}
			writeJSON(w, http.StatusOK, map[string]any{
				"ok":         true,
				"message":    msg,
				"modelCount": count,
				"latencyMs":  time.Since(start).Milliseconds(),
			})
			return
		}
		lastStatus = resp.StatusCode
		snippet := strings.TrimSpace(string(buf.Bytes()))
		if len(snippet) > 200 {
			snippet = snippet[:200]
		}
		lastDetail = sanitizeProbeError(snippet)
		if resp.StatusCode != http.StatusNotFound || i == len(candidates)-1 {
			break
		}
	}
	if lastStatus == 0 {
		lastStatus = http.StatusBadGateway
	}
	key := apiKey
	msg := "HTTP " + itoa(lastStatus) + ": " + lastDetail
	if key != "" {
		msg = strings.ReplaceAll(msg, key, "***")
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"ok":        false,
		"message":   msg,
		"latencyMs": time.Since(start).Milliseconds(),
	})
}

func sameBaseURL(candidate, configured string) bool {
	cu, err1 := url.Parse(strings.TrimRight(strings.TrimSpace(candidate), "/"))
	fu, err2 := url.Parse(strings.TrimRight(strings.TrimSpace(configured), "/"))
	if err1 != nil || err2 != nil {
		return false
	}
	return strings.EqualFold(cu.Scheme, fu.Scheme) &&
		strings.EqualFold(cu.Host, fu.Host) &&
		strings.TrimRight(cu.Path, "/") == strings.TrimRight(fu.Path, "/") &&
		cu.RawQuery == fu.RawQuery &&
		cu.Fragment == ""
}

func sanitizeProbeError(s string) string {
	s = strings.ReplaceAll(s, "\r", " ")
	s = strings.ReplaceAll(s, "\n", " ")
	s = strings.TrimSpace(s)
	if len(s) > 240 {
		s = s[:240]
	}
	return s
}

func itoa(n int) string {
	b, _ := json.Marshal(n)
	return string(b)
}

// keep provider import referenced if registry helpers change in future
var _ = provider.ProviderSummary{}

func (s *Server) handleRenameSession(w http.ResponseWriter, r *http.Request) {
	ses, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return
	}
	var body struct {
		Title string `json:"title"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<20)).Decode(&body); err != nil {
		writeError(w, http.StatusBadRequest, "INVALID_BODY", "body must be a JSON object with title")
		return
	}
	title := strings.TrimSpace(body.Title)
	if title == "" {
		writeError(w, http.StatusBadRequest, "INVALID_TITLE", "title must not be empty")
		return
	}
	runes := []rune(title)
	if len(runes) > 120 {
		title = string(runes[:120])
	}
	if err := s.store.SetSessionTitle(ses.SessionID, title); err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	if _, err := s.store.Append(ses.SessionID, []eventstore.EventInput{{Type: "session/renamed", Data: map[string]any{"title": title}}}); err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	updated, _, err := s.store.GetSession(ses.SessionID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, updated)
}
