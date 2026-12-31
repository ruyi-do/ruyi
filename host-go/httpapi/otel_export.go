package httpapi

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"time"
)

const (
	defaultOTelExportInterval = 30 * time.Second
	otelExportTimeout         = 10 * time.Second
)

var otelHTTPClient = &http.Client{Timeout: otelExportTimeout}

func cloneStringMap(in map[string]string) map[string]string {
	if len(in) == 0 {
		return nil
	}
	out := make(map[string]string, len(in))
	for k, v := range in {
		out[k] = v
	}
	return out
}

func validOTelEndpoint(endpoint string) bool {
	u, err := url.Parse(endpoint)
	if err != nil {
		return false
	}
	return (u.Scheme == "http" || u.Scheme == "https") && u.Host != ""
}

// StartOTelExporter runs the background OTLP/HTTP JSON export loop until ctx is
// canceled. It is a no-op when endpoint is empty or invalid. Export errors are
// logged to stderr and retried on the next tick; the host never fails because
// of a collector error.
func (s *Server) StartOTelExporter(ctx context.Context, endpoint string, interval time.Duration) {
	endpoint = strings.TrimSpace(endpoint)
	if s == nil || s.store == nil || endpoint == "" {
		return
	}
	if !validOTelEndpoint(endpoint) {
		fmt.Fprintf(os.Stderr, "[ruyi-host-go] otel export disabled: invalid endpoint %q\n", endpoint)
		return
	}
	if interval <= 0 {
		interval = defaultOTelExportInterval
	}
	go func() {
		ticker := time.NewTicker(interval)
		defer ticker.Stop()
		for {
			select {
			case <-ctx.Done():
				return
			case <-ticker.C:
				s.ExportPendingOTel(ctx, endpoint)
			}
		}
	}()
}

// ExportPendingOTel performs a single export pass over all sessions and returns
// the number of sessions whose trace was posted successfully. A session is
// posted only when it has a turn/end event newer than the last successfully
// exported sequence. Each post contains the full session trace rebuilt from the
// redacted event log so turn spans keep complete context; deterministic
// trace/span ids make reposting idempotent for collectors that overwrite by id.
// The in-memory watermark advances only after a 2xx POST, so failures retry.
func (s *Server) ExportPendingOTel(ctx context.Context, endpoint string) int {
	endpoint = strings.TrimSpace(endpoint)
	if s == nil || s.store == nil || endpoint == "" {
		return 0
	}
	if !validOTelEndpoint(endpoint) {
		fmt.Fprintf(os.Stderr, "[ruyi-host-go] otel export skipped: invalid endpoint %q\n", endpoint)
		return 0
	}
	if ctx == nil {
		ctx = context.Background()
	}
	s.otelMu.Lock()
	defer s.otelMu.Unlock()
	sessions, err := s.store.ListSessions(true)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[ruyi-host-go] otel export list sessions failed: %v\n", err)
		return 0
	}
	if s.otelLastExported == nil {
		s.otelLastExported = map[string]int{}
	}
	alive := make(map[string]struct{}, len(sessions))
	for _, ses := range sessions {
		alive[ses.SessionID] = struct{}{}
	}
	for id := range s.otelLastExported {
		if _, ok := alive[id]; !ok {
			delete(s.otelLastExported, id)
		}
	}
	posted := 0
	for _, ses := range sessions {
		if ctx.Err() != nil {
			break
		}
		lastSeq, seen := s.otelLastExported[ses.SessionID]
		if !seen {
			// Event sequences start at 0; -1 means no event has been exported yet.
			lastSeq = -1
		}
		pending, err := s.store.ReadAfter(ses.SessionID, lastSeq)
		if err != nil {
			fmt.Fprintf(os.Stderr, "[ruyi-host-go] otel export read session %s failed: %v\n", ses.SessionID, err)
			continue
		}
		hasTurnEnd := false
		maxSeq := lastSeq
		for _, ev := range pending {
			if ev.Type == "turn/end" {
				hasTurnEnd = true
			}
			if ev.Seq > maxSeq {
				maxSeq = ev.Seq
			}
		}
		if !hasTurnEnd {
			continue
		}
		events, err := s.store.ReadAfter(ses.SessionID, -1)
		if err != nil {
			fmt.Fprintf(os.Stderr, "[ruyi-host-go] otel export read session %s failed: %v\n", ses.SessionID, err)
			continue
		}
		body, err := json.Marshal(buildOTLPTraces(ses, redactEventsForExport(events, s.token)))
		if err != nil {
			fmt.Fprintf(os.Stderr, "[ruyi-host-go] otel export encode session %s failed: %v\n", ses.SessionID, err)
			continue
		}
		if err := s.postOTelTrace(ctx, endpoint, body); err != nil {
			fmt.Fprintf(os.Stderr, "[ruyi-host-go] otel export session %s failed: %v\n", ses.SessionID, err)
			continue
		}
		s.otelLastExported[ses.SessionID] = maxSeq
		posted++
	}
	if posted > 0 && s.otelWatermarkPath != "" {
		saveOTelWatermarks(s.otelWatermarkPath, s.otelLastExported)
	}
	return posted
}

func loadOTelWatermarks(path string) map[string]int {
	out := map[string]int{}
	if strings.TrimSpace(path) == "" {
		return out
	}
	raw, err := os.ReadFile(path)
	if err != nil {
		return out
	}
	_ = json.Unmarshal(raw, &out)
	return out
}

func saveOTelWatermarks(path string, wm map[string]int) {
	if strings.TrimSpace(path) == "" {
		return
	}
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return
	}
	raw, err := json.Marshal(wm)
	if err != nil {
		return
	}
	tmp, err := os.CreateTemp(filepath.Dir(path), ".otel-wm-*")
	if err != nil {
		return
	}
	tmpName := tmp.Name()
	if _, err := tmp.Write(raw); err != nil {
		_ = tmp.Close()
		_ = os.Remove(tmpName)
		return
	}
	_ = tmp.Chmod(0o600)
	if err := tmp.Close(); err != nil {
		_ = os.Remove(tmpName)
		return
	}
	if err := os.Rename(tmpName, path); err != nil {
		_ = os.Remove(tmpName)
	}
}

func (s *Server) postOTelTrace(ctx context.Context, endpoint string, body []byte) error {
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, endpoint, bytes.NewReader(body))
	if err != nil {
		return err
	}
	req.Header.Set("Content-Type", "application/json")
	for key, value := range s.otelHeaders {
		if strings.TrimSpace(key) == "" {
			continue
		}
		req.Header.Set(key, value)
	}
	resp, err := otelHTTPClient.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	_, _ = io.Copy(io.Discard, io.LimitReader(resp.Body, 4096))
	if resp.StatusCode < http.StatusOK || resp.StatusCode >= http.StatusMultipleChoices {
		return fmt.Errorf("collector returned HTTP %d", resp.StatusCode)
	}
	return nil
}
