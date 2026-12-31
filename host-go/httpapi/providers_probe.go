package httpapi

import (
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"
)

var probeTransport = &http.Transport{
	Proxy:                 http.ProxyFromEnvironment,
	MaxIdleConns:          16,
	MaxIdleConnsPerHost:   4,
	IdleConnTimeout:       60 * time.Second,
	ResponseHeaderTimeout: 8 * time.Second,
}

type providerTestRequest struct {
	Provider string `json:"provider"`
	BaseURL  string `json:"baseUrl"`
	APIKey   string `json:"apiKey"`
	Protocol string `json:"protocol"`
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
	protocol := strings.ToLower(strings.TrimSpace(body.Protocol))
	headers := map[string]string{}
	if def, ok := s.providers.GetProvider(providerID); ok {
		if protocol == "" {
			protocol = strings.ToLower(strings.TrimSpace(def.Protocol))
		}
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
		Transport: probeTransport,
		Timeout:   8 * time.Second,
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
	var candidates []string
	switch protocol {
	case "anthropic":
		if strings.HasSuffix(baseURL, "/v1") {
			candidates = []string{baseURL + "/models"}
		} else {
			candidates = []string{baseURL + "/v1/models", baseURL + "/models"}
		}
	case "gemini":
		if strings.Contains(baseURL, "/v1beta") {
			candidates = []string{baseURL + "/models"}
		} else {
			candidates = []string{baseURL + "/v1beta/models", baseURL + "/models"}
		}
	default:
		candidates = []string{baseURL + "/models"}
		if !strings.HasSuffix(baseURL, "/v1") {
			candidates = append(candidates, baseURL+"/v1/models")
		}
	}
	start := time.Now()
	var lastStatus int
	var lastDetail string
	for i, urlStr := range candidates {
		if protocol == "gemini" && apiKey != "" {
			if parsedCand, pErr := url.Parse(urlStr); pErr == nil {
				q := parsedCand.Query()
				q.Set("key", apiKey)
				parsedCand.RawQuery = q.Encode()
				urlStr = parsedCand.String()
			}
		}
		req, err := http.NewRequestWithContext(ctx, http.MethodGet, urlStr, nil)
		if err != nil {
			writeJSON(w, http.StatusOK, map[string]any{"ok": false, "message": err.Error()})
			return
		}
		if apiKey != "" {
			switch protocol {
			case "anthropic":
				req.Header.Set("x-api-key", apiKey)
				req.Header.Set("anthropic-version", "2023-06-01")
			case "gemini":
				// Key passed via query string above.
			default:
				req.Header.Set("Authorization", "Bearer "+apiKey)
			}
		}
		for k, v := range headers {
			if strings.EqualFold(k, "authorization") && apiKey != "" && protocol != "anthropic" && protocol != "gemini" {
				continue
			}
			if strings.EqualFold(k, "x-api-key") && apiKey != "" && protocol == "anthropic" {
				continue
			}
			req.Header.Set(k, v)
		}
		resp, err := client.Do(req)
		if err != nil {
			msg := redactProbeKey(sanitizeProbeError(err.Error()), apiKey)
			writeJSON(w, http.StatusOK, map[string]any{
				"ok":        false,
				"message":   msg,
				"latencyMs": time.Since(start).Milliseconds(),
			})
			return
		}
		rawBody, readErr := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
		_ = resp.Body.Close()
		if readErr != nil && len(rawBody) == 0 {
			rawBody = []byte(readErr.Error())
		}
		if resp.StatusCode >= 200 && resp.StatusCode < 300 {
			count := 0
			var doc struct {
				Data   []json.RawMessage `json:"data"`
				Models []json.RawMessage `json:"models"`
			}
			if json.Unmarshal(rawBody, &doc) == nil {
				count = len(doc.Data)
				if count == 0 {
					count = len(doc.Models)
				}
			}
			msg := "Connected (HTTP " + http.StatusText(resp.StatusCode) + ")"
			if count > 0 {
				msg = "Connected · " + strconv.Itoa(count) + " models"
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
		snippet := redactProbeKey(strings.TrimSpace(string(rawBody)), apiKey)
		lastDetail = sanitizeProbeError(truncateUTF8(snippet, 200))
		if resp.StatusCode != http.StatusNotFound || i == len(candidates)-1 {
			break
		}
	}
	if lastStatus == 0 {
		lastStatus = http.StatusBadGateway
	}
	msg := redactProbeKey("HTTP "+strconv.Itoa(lastStatus)+": "+lastDetail, apiKey)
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

func redactProbeKey(msg, apiKey string) string {
	if apiKey == "" {
		return msg
	}
	if escaped := url.QueryEscape(apiKey); escaped != apiKey {
		msg = strings.ReplaceAll(msg, escaped, "***")
	}
	return strings.ReplaceAll(msg, apiKey, "***")
}

func truncateUTF8(s string, maxBytes int) string {
	if len(s) <= maxBytes {
		return s
	}
	cut := maxBytes
	for cut > 0 && !utf8.RuneStart(s[cut]) {
		cut--
	}
	return s[:cut]
}

func sanitizeProbeError(s string) string {
	s = strings.ReplaceAll(s, "\r", " ")
	s = strings.ReplaceAll(s, "\n", " ")
	s = strings.TrimSpace(s)
	return truncateUTF8(s, 240)
}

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
	if _, err := s.store.RenameSession(ses.SessionID, title); err != nil {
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
