package httpapi

import (
	"context"
	"crypto/subtle"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"

	"ruyi.local/host/blob"
	"ruyi.local/host/ehabi"
	"ruyi.local/host/eventstore"
	"ruyi.local/host/extensions"
	"ruyi.local/host/jobs"
	"ruyi.local/host/mcpclient"
	"ruyi.local/host/provider"
)

// SnapshotService is the revert snapshot port used by the HTTP transport layer.
type SnapshotService interface {
	CreateSnapshot(sessionID, worktree, label string) (string, error)
	DiffPaths(sessionID, worktree, fromOid, toOid string) ([]string, error)
	DiffUnified(sessionID, worktree, fromOid, toOid string, maxBytes int) (string, bool, error)
	RestorePaths(sessionID, worktree, repoOid string, paths []string) ([]string, []string, error)
}

const HostVersion = "0.6.4"

type Options struct {
	ClientToken  string
	Providers    *provider.Registry
	Blobs        *blob.Store
	Store        *eventstore.Store
	Jobs         *jobs.Manager
	Sessions     *ehabi.SessionManager
	Fixtures     *ehabi.FixtureStore
	Extensions   *extensions.Registry
	Snapshots    SnapshotService
	MCP          *mcpclient.Manager
	DefaultRoots []string
}

type Server struct {
	token        string
	providers    *provider.Registry
	blobs        *blob.Store
	store        *eventstore.Store
	jobs         *jobs.Manager
	sessions     *ehabi.SessionManager
	fixtures     *ehabi.FixtureStore
	extensions   *extensions.Registry
	snapshots    SnapshotService
	mcp          *mcpclient.Manager
	defaultRoots []string
	mux          *http.ServeMux

	summaryCacheMu sync.Mutex
	summaryCache   map[string]cachedSessionSummary
}

func New(opts Options) *Server {
	p := opts.Providers
	if p == nil {
		p = provider.NewRegistry(provider.RegistryOptions{})
	}
	fixtures := opts.Fixtures
	if fixtures == nil && opts.Sessions != nil && opts.Sessions.Fixtures != nil {
		fixtures = opts.Sessions.Fixtures
	}
	if fixtures == nil {
		fixtures = ehabi.NewFixtureStore()
	}
	s := &Server{
		token:        opts.ClientToken,
		providers:    p,
		blobs:        opts.Blobs,
		store:        opts.Store,
		jobs:         opts.Jobs,
		sessions:     opts.Sessions,
		fixtures:     fixtures,
		extensions:   opts.Extensions,
		snapshots:    opts.Snapshots,
		mcp:          opts.MCP,
		defaultRoots: append([]string(nil), opts.DefaultRoots...),
		mux:          http.NewServeMux(),
		summaryCache: map[string]cachedSessionSummary{},
	}
	if s.store != nil && s.jobs != nil {
		ehabi.AttachJobHooks(s.store, s.jobs, s.blobs)
	}
	s.mux.HandleFunc("GET /health", s.handleHealth)
	s.mux.HandleFunc("GET /openapi.json", s.handleOpenAPI)
	s.mux.HandleFunc("GET /providers", s.handleProviders)
	s.mux.HandleFunc("POST /providers/reload", s.handleReloadProviders)
	s.mux.HandleFunc("POST /providers/test", s.handleProviderTest)
	s.mux.HandleFunc("GET /models", s.handleModels)
	s.mux.HandleFunc("GET /fixtures", s.handleExportFixtures)
	s.mux.HandleFunc("POST /fixtures/import", s.handleImportFixtures)
	s.mux.HandleFunc("GET /blobs", s.handleListBlobs)
	s.mux.HandleFunc("POST /blobs/gc", s.handleBlobsGC)
	s.mux.HandleFunc("GET /blobs/{hash}", s.handleGetBlob)
	s.mux.HandleFunc("GET /sessions", s.handleListSessions)
	s.mux.HandleFunc("GET /sessions/summary", s.handleSessionsSummary)
	s.mux.HandleFunc("GET /sessions/summary/stream", s.handleSessionsSummaryStream)
	s.mux.HandleFunc("GET /workspace/files", s.handleWorkspaceFiles)
	s.mux.HandleFunc("GET /workspace/git/status", s.handleWorkspaceGitStatus)
	s.mux.HandleFunc("GET /mcp/servers", s.handleMcpServers)
	s.mux.HandleFunc("POST /mcp/reload", s.handleMcpReload)
	s.mux.HandleFunc("PUT /mcp/servers/{name}", s.handleMcpServerPut)
	s.mux.HandleFunc("DELETE /mcp/servers/{name}", s.handleMcpServerDelete)
	s.mux.HandleFunc("POST /mcp/servers/{name}/test", s.handleMcpServerTest)
	s.mux.HandleFunc("GET /skills", s.handleListSkills)
	s.mux.HandleFunc("GET /extensions", s.handleListExtensions)
	s.mux.HandleFunc("GET /subagents", s.handleListSubagents)
	s.mux.HandleFunc("POST /attachments/validate", s.handleValidateAttachment)
	s.mux.HandleFunc("PUT /skills/{name}", s.handleSkillPut)
	s.mux.HandleFunc("DELETE /skills/{name}", s.handleSkillDelete)
	s.mux.HandleFunc("POST /skills/enabled", s.handleSkillSetEnabled)
	s.mux.HandleFunc("POST /sessions", s.handleCreateSession)
	s.mux.HandleFunc("GET /sessions/{id}", s.handleGetSession)
	s.mux.HandleFunc("DELETE /sessions/{id}", s.handleDeleteSession)
	s.mux.HandleFunc("POST /sessions/{id}/archive", s.handleArchiveSession)
	s.mux.HandleFunc("POST /sessions/{id}/resume", s.handleResumeSession)
	s.mux.HandleFunc("POST /sessions/{id}/fork", s.handleForkSession)
	s.mux.HandleFunc("POST /sessions/{id}/interrupt", s.handleInterruptSession)
	s.mux.HandleFunc("POST /sessions/{id}/mode", s.handleSetMode)
	s.mux.HandleFunc("POST /sessions/{id}/rename", s.handleRenameSession)
	s.mux.HandleFunc("GET /sessions/{id}/export", s.handleExportSession)
	s.mux.HandleFunc("GET /sessions/{id}/metrics", s.handleSessionMetrics)
	s.mux.HandleFunc("GET /sessions/{id}/events", s.handleGetEvents)
	s.mux.HandleFunc("POST /sessions/{id}/prompt", s.handleAdmitPrompt)
	s.mux.HandleFunc("GET /sessions/{id}/inputs", s.handleListInputs)
	s.mux.HandleFunc("GET /sessions/{id}/policy", s.handleGetPolicy)
	s.mux.HandleFunc("POST /sessions/{id}/rules/{ruleId}/remove", s.handleRemoveRule)
	s.mux.HandleFunc("GET /sessions/{id}/approvals", s.handleListApprovals)
	s.mux.HandleFunc("POST /sessions/{id}/approvals/{approvalId}/respond", s.handleRespondApproval)
	s.mux.HandleFunc("GET /sessions/{id}/questions", s.handleListQuestions)
	s.mux.HandleFunc("POST /sessions/{id}/questions/{questionId}/answer", s.handleAnswerQuestion)
	s.mux.HandleFunc("GET /sessions/{id}/snapshots", s.handleListSnapshots)
	s.mux.HandleFunc("GET /sessions/{id}/snapshots/diff", s.handleSnapshotDiff)
	s.mux.HandleFunc("POST /sessions/{id}/snapshots/gc", s.handleSnapshotsGC)
	s.mux.HandleFunc("GET /sessions/{id}/reverts", s.handleListReverts)
	s.mux.HandleFunc("POST /sessions/{id}/revert/stage", s.handleStageRevert)
	s.mux.HandleFunc("POST /sessions/{id}/revert/commit", s.handleCommitRevert)
	s.mux.HandleFunc("POST /sessions/{id}/revert/cancel", s.handleCancelRevert)
	s.mux.HandleFunc("POST /sessions/{id}/control", s.handleSessionControl)
	s.mux.HandleFunc("POST /sessions/{id}/controls/drain", s.handleControlsDrain)
	s.mux.HandleFunc("GET /sessions/{id}/jobs", s.handleListJobs)
	s.mux.HandleFunc("GET /sessions/{id}/jobs/{jobId}/output", s.handleJobOutput)
	s.mux.HandleFunc("GET /sessions/{id}/jobs/{jobId}/output/stream", s.handleJobOutputStream)
	s.mux.HandleFunc("POST /sessions/{id}/jobs/{jobId}/input", s.handleJobInput)
	s.mux.HandleFunc("POST /sessions/{id}/jobs/{jobId}/kill", s.handleJobKill)
	s.mux.HandleFunc("GET /sessions/{id}/stream", s.handleStream)
	return s
}

// decodeJSONBody decodes one JSON document, rejecting malformed/trailing input.
// When allowEmpty is true an empty body is accepted and leaves dst untouched.
func decodeJSONBody(w http.ResponseWriter, r *http.Request, limit int64, dst any, allowEmpty bool) bool {
	dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, limit))
	err := dec.Decode(dst)
	if errors.Is(err, io.EOF) {
		if allowEmpty {
			return true
		}
		writeError(w, http.StatusBadRequest, "INVALID_BODY", "request body must be valid JSON")
		return false
	}
	if err != nil {
		writeError(w, http.StatusBadRequest, "INVALID_BODY", "body must be valid JSON object")
		return false
	}
	var extra any
	if err := dec.Decode(&extra); !errors.Is(err, io.EOF) {
		writeError(w, http.StatusBadRequest, "INVALID_BODY", "body must contain a single JSON object")
		return false
	}
	return true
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

func (s *Server) kernelAvailable() bool {
	if s.sessions == nil || s.sessions.KernelBinary == "" {
		return false
	}
	info, err := os.Stat(s.sessions.KernelBinary)
	return err == nil && !info.IsDir() && info.Mode()&0o111 != 0
}

func (s *Server) handleHealth(w http.ResponseWriter, _ *http.Request) {
	mcpTools := 0
	if s.mcp != nil {
		mcpTools = len(s.mcp.ListTools())
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"ok":              true,
		"service":         "ruyi-host-go",
		"version":         HostVersion,
		"kernelAvailable": s.kernelAvailable(),
		"mcpAttached":     s.mcp != nil,
		"mcpToolCount":    mcpTools,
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
			"/health":                              map[string]any{"get": map[string]string{"summary": "Health check"}},
			"/openapi.json":                        map[string]any{"get": map[string]string{"summary": "OpenAPI 3.1 spec"}},
			"/providers":                           map[string]any{"get": map[string]string{"summary": "List configured providers"}},
			"/providers/reload":                    map[string]any{"post": map[string]string{"summary": "Reload provider keys from auth.json"}},
			"/models":                              map[string]any{"get": map[string]string{"summary": "List provider/model entries"}},
			"/blobs":                               map[string]any{"get": map[string]string{"summary": "List stored blobs"}},
			"/blobs/gc":                            map[string]any{"post": map[string]string{"summary": "Garbage-collect unreferenced blobs"}},
			"/blobs/{hash}":                        map[string]any{"get": map[string]string{"summary": "Fetch blob bytes"}},
			"/sessions":                            map[string]any{"get": map[string]string{"summary": "List sessions"}, "post": map[string]string{"summary": "Create session"}},
			"/sessions/{id}":                       map[string]any{"get": map[string]string{"summary": "Get session summary"}, "delete": map[string]string{"summary": "Delete session safely"}},
			"/sessions/{id}/archive":               map[string]any{"post": map[string]string{"summary": "Archive or unarchive session"}},
			"/sessions/{id}/resume":                map[string]any{"post": map[string]string{"summary": "Recover interrupted state and restart kernel"}},
			"/sessions/{id}/fork":                  map[string]any{"post": map[string]string{"summary": "Fork session history into a new session"}},
			"/sessions/{id}/interrupt":             map[string]any{"post": map[string]string{"summary": "Cancel pending admitted inputs and active effects"}},
			"/sessions/{id}/mode":                  map[string]any{"post": map[string]string{"summary": "Set session preset, approval policy, or model route"}},
			"/sessions/{id}/export":                map[string]any{"get": map[string]string{"summary": "Export session log (jsonl, json, or otlp)"}},
			"/sessions/{id}/metrics":               map[string]any{"get": map[string]string{"summary": "Aggregate session metrics from event log"}},
			"/sessions/{id}/events":                map[string]any{"get": map[string]string{"summary": "Read events after cursor"}},
			"/sessions/{id}/prompt":                map[string]any{"post": map[string]string{"summary": "Admit prompt into durable inbox"}},
			"/sessions/{id}/inputs":                map[string]any{"get": map[string]string{"summary": "List inbox inputs"}},
			"/sessions/{id}/policy":                map[string]any{"get": map[string]string{"summary": "Get folded policy snapshot and digest"}},
			"/sessions/{id}/rules/{ruleId}/remove": map[string]any{"post": map[string]string{"summary": "Remove a saved permission rule"}},
			"/sessions/{id}/approvals":             map[string]any{"get": map[string]string{"summary": "List pending approvals"}},
			"/sessions/{id}/approvals/{approvalId}/respond": map[string]any{"post": map[string]string{"summary": "Respond to a pending approval"}},
			"/sessions/{id}/questions":                      map[string]any{"get": map[string]string{"summary": "List pending questions"}},
			"/sessions/{id}/questions/{questionId}/answer":  map[string]any{"post": map[string]string{"summary": "Answer a pending question"}},
			"/sessions/{id}/snapshots":                      map[string]any{"get": map[string]string{"summary": "List session snapshots"}},
			"/sessions/{id}/snapshots/diff":                 map[string]any{"get": map[string]string{"summary": "Get unified diff between two snapshots"}},
			"/sessions/{id}/snapshots/gc":                   map[string]any{"post": map[string]string{"summary": "Prune old snapshot records"}},
			"/sessions/{id}/reverts":                        map[string]any{"get": map[string]string{"summary": "List session revert records"}},
			"/sessions/{id}/revert/stage":                   map[string]any{"post": map[string]string{"summary": "Stage a snapshot revert"}},
			"/sessions/{id}/revert/commit":                  map[string]any{"post": map[string]string{"summary": "Commit a staged revert"}},
			"/sessions/{id}/revert/cancel":                  map[string]any{"post": map[string]string{"summary": "Cancel a staged revert"}},
			"/sessions/{id}/control":                        map[string]any{"post": map[string]string{"summary": "Apply control input (mode.set, compact, revert)"}},
			"/sessions/{id}/jobs":                           map[string]any{"get": map[string]string{"summary": "List session background jobs"}},
			"/sessions/{id}/jobs/{jobId}/output":            map[string]any{"get": map[string]string{"summary": "Read background job output slice"}},
			"/sessions/{id}/jobs/{jobId}/input":             map[string]any{"post": map[string]string{"summary": "Write stdin data to background job"}},
			"/sessions/{id}/jobs/{jobId}/kill":              map[string]any{"post": map[string]string{"summary": "Kill background job"}},
			"/sessions/{id}/stream":                         map[string]any{"get": map[string]string{"summary": "SSE event stream"}},
		},
	})
}

func (s *Server) handleProviders(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, map[string]any{
		"defaultModel": s.providers.DefaultModel(),
		"providers":    s.providers.ListProviders(),
	})
}

func (s *Server) handleReloadProviders(w http.ResponseWriter, r *http.Request) {
	s.providers.ReloadAuth()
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

func (s *Server) requireStore(w http.ResponseWriter) bool {
	if s.store == nil {
		writeError(w, http.StatusServiceUnavailable, "STORE_UNAVAILABLE", "event store not configured")
		return false
	}
	return true
}

func (s *Server) handleListSessions(w http.ResponseWriter, r *http.Request) {
	if !s.requireStore(w) {
		return
	}
	includeArchived := r.URL.Query().Get("includeArchived") == "true"
	sessions, err := s.store.ListSessions(includeArchived)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"sessions": sessions})
}

func (s *Server) handleCreateSession(w http.ResponseWriter, r *http.Request) {
	if !s.requireStore(w) {
		return
	}
	var body struct {
		SessionID      string   `json:"sessionId"`
		WorkspaceRoots []string `json:"workspaceRoots"`
		Mode           string   `json:"mode"`
	}
	if !decodeJSONBody(w, r, 1<<20, &body, true) {
		return
	}
	if body.Mode != "" && body.Mode != ehabi.ModeReal && body.Mode != ehabi.ModeDryRun && body.Mode != ehabi.ModeReplay {
		writeError(w, http.StatusBadRequest, "INVALID_MODE", "mode must be real, dry-run, or replay")
		return
	}
	roots := body.WorkspaceRoots
	if len(roots) == 0 {
		roots = s.defaultRoots
	}
	ses, err := s.store.OpenSession(body.SessionID, roots, ehabi.NormalizeMode(body.Mode))
	if err != nil {
		if errors.Is(err, eventstore.ErrSessionExists) {
			writeError(w, http.StatusConflict, "SESSION_EXISTS", err.Error())
			return
		}
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	if s.sessions != nil {
		// Tie kernel lifetime to the host lifecycle rather than the HTTP create request.
		if err := s.sessions.StartSession(context.Background(), ses.SessionID, roots, ""); err != nil {
			_ = s.store.DeleteSession(ses.SessionID)
			writeError(w, http.StatusInternalServerError, "KERNEL_START_FAILED", err.Error())
			return
		}
	}
	writeJSON(w, http.StatusCreated, ses)
}

func (s *Server) handleGetSession(w http.ResponseWriter, r *http.Request) {
	if !s.requireStore(w) {
		return
	}
	ses, ok, err := s.store.GetSession(r.PathValue("id"))
	if err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	if !ok {
		writeError(w, http.StatusNotFound, "SESSION_NOT_FOUND", "unknown session")
		return
	}
	writeJSON(w, http.StatusOK, ses)
}

func (s *Server) handleArchiveSession(w http.ResponseWriter, r *http.Request) {
	if !s.requireStore(w) {
		return
	}
	var body struct {
		Archived *bool `json:"archived"`
	}
	if !decodeJSONBody(w, r, 1<<20, &body, true) {
		return
	}
	archived := true
	if body.Archived != nil {
		archived = *body.Archived
	}
	if err := s.store.ArchiveSession(r.PathValue("id"), archived); err != nil {
		if errors.Is(err, eventstore.ErrSessionNotFound) {
			writeError(w, http.StatusNotFound, "SESSION_NOT_FOUND", "unknown session")
			return
		}
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"ok": true, "archived": archived})
}

func (s *Server) handleDeleteSession(w http.ResponseWriter, r *http.Request) {
	if !s.requireStore(w) {
		return
	}
	sid := r.PathValue("id")
	if s.sessions != nil {
		s.sessions.StopSession(sid)
	}
	if s.jobs != nil {
		s.jobs.KillSession(sid)
	}
	if err := s.store.DeleteSession(sid); err != nil {
		if errors.Is(err, eventstore.ErrSessionNotFound) {
			writeError(w, http.StatusNotFound, "SESSION_NOT_FOUND", "unknown session")
			return
		}
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"ok": true, "deleted": sid})
}

func (s *Server) handleResumeSession(w http.ResponseWriter, r *http.Request) {
	ses, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return
	}
	if s.sessions != nil && s.sessions.IsLive(ses.SessionID) {
		writeJSON(w, http.StatusOK, map[string]any{
			"ok":          true,
			"alreadyLive": true,
			"session":     ses,
		})
		return
	}
	report, err := ehabi.RecoverSession(s.store, ses.SessionID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "RECOVERY_ERROR", err.Error())
		return
	}
	if s.sessions != nil {
		roots := ses.WorkspaceRoots
		if len(roots) == 0 {
			roots = s.defaultRoots
		}
		if err := s.sessions.StartSession(context.Background(), ses.SessionID, roots, ""); err != nil {
			writeJSON(w, http.StatusInternalServerError, map[string]any{
				"error":    map[string]string{"code": "KERNEL_START_FAILED", "message": err.Error()},
				"session":  ses,
				"recovery": report,
			})
			return
		}
	}
	writeJSON(w, http.StatusOK, map[string]any{"ok": true, "session": ses, "recovery": report})
}

func (s *Server) handleForkSession(w http.ResponseWriter, r *http.Request) {
	src, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return
	}
	var body struct {
		SessionID      string `json:"sessionId"`
		ChildSessionID string `json:"childSessionId"`
		UpToSeq        *int   `json:"upToSeq"`
	}
	if !decodeJSONBody(w, r, 1<<20, &body, true) {
		return
	}
	childID := body.SessionID
	if childID == "" {
		childID = body.ChildSessionID
	} else if body.ChildSessionID != "" && body.ChildSessionID != childID {
		writeError(w, http.StatusBadRequest, "INVALID_BODY", "sessionId and childSessionId must match when both are provided")
		return
	}
	if body.UpToSeq != nil && *body.UpToSeq < -1 {
		writeError(w, http.StatusBadRequest, "INVALID_UP_TO_SEQ", "upToSeq must be >= -1")
		return
	}
	events, err := s.store.ReadAfter(src.SessionID, -1)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	copied := make([]eventstore.EventInput, 0, len(events)+1)
	for _, ev := range events {
		if body.UpToSeq != nil && ev.Seq > *body.UpToSeq {
			break
		}
		copied = append(copied, eventstore.EventInput{Type: ev.Type, Data: json.RawMessage(ev.Data), Time: ev.Time})
	}
	mode := s.store.SessionMode(src.SessionID)
	child, err := s.store.OpenSession(childID, src.WorkspaceRoots, mode)
	if err != nil {
		if errors.Is(err, eventstore.ErrSessionExists) {
			writeError(w, http.StatusConflict, "SESSION_EXISTS", err.Error())
			return
		}
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	cleanup := func() {
		_ = s.store.DeleteSession(child.SessionID)
	}
	if err := s.store.SetSessionParent(child.SessionID, src.SessionID); err != nil {
		cleanup()
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	parent := src.SessionID
	child.ParentID = &parent
	if _, err := s.store.Append(child.SessionID, append(copied, eventstore.EventInput{
		Type: "session/end-seed",
		Data: map[string]any{"inherited": true},
	})); err != nil {
		cleanup()
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	endSeedSeq := len(copied)
	writeJSON(w, http.StatusCreated, map[string]any{
		"session":         child,
		"childId":         child.SessionID,
		"parentId":        src.SessionID,
		"parentSessionId": src.SessionID,
		"mode":            mode,
		"copiedEvents":    len(copied),
		"endSeedSeq":      endSeedSeq,
	})
}

func (s *Server) handleInterruptSession(w http.ResponseWriter, r *http.Request) {
	ses, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return
	}
	items, err := s.store.ListInputs(ses.SessionID, "admitted")
	if err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	cancelled := []string{}
	for _, it := range items {
		if ok, _ := s.store.CancelInput(ses.SessionID, it.InputID, "interrupted"); ok {
			cancelled = append(cancelled, it.InputID)
		}
	}
	cancelledEffects := 0
	if s.sessions != nil {
		cancelledEffects = s.sessions.CancelActive(ses.SessionID)
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"ok":               true,
		"cancelledInputs":  cancelled,
		"cancelledEffects": cancelledEffects,
	})
}

func (s *Server) handleSetMode(w http.ResponseWriter, r *http.Request) {
	ses, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return
	}
	var body struct {
		Preset   string `json:"preset"`
		Approval string `json:"approval"`
		Route    string `json:"route"`
		Thinking string `json:"thinking"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<20)).Decode(&body); err != nil {
		writeError(w, http.StatusBadRequest, "INVALID_BODY", "body must be valid JSON object")
		return
	}
	body.Route = strings.TrimSpace(body.Route)
	body.Thinking = strings.ToLower(strings.TrimSpace(body.Thinking))
	if body.Thinking != "" && body.Thinking != "off" && body.Thinking != "low" && body.Thinking != "medium" && body.Thinking != "high" && body.Thinking != "max" && body.Thinking != "auto" {
		writeError(w, http.StatusBadRequest, "INVALID_THINKING", "thinking must be off, low, medium, high, max, or auto")
		return
	}
	if body.Route != "" {
		parsed := provider.ParseModelRef(body.Route, "deepseek")
		if parsed.ProviderID == "" || parsed.ModelID == "" {
			writeError(w, http.StatusBadRequest, "INVALID_ROUTE", "route must be provider/model")
			return
		}
		if _, ok := s.providers.GetProvider(parsed.ProviderID); !ok {
			writeError(w, http.StatusBadRequest, "INVALID_ROUTE", "unknown provider in route: "+parsed.ProviderID)
			return
		}
	}
	var events []eventstore.EventInput
	if body.Route != "" {
		events = append(events, eventstore.EventInput{Type: "policy/set", Data: map[string]string{"key": "route", "value": body.Route}})
	}
	if body.Preset != "" {
		if body.Preset != "build" && body.Preset != "plan" {
			writeError(w, http.StatusBadRequest, "INVALID_PRESET", "preset must be build or plan")
			return
		}
		events = append(events, eventstore.EventInput{Type: "policy/set", Data: map[string]string{"key": "preset", "value": body.Preset}})
	}
	if body.Approval != "" {
		if body.Approval != "ask" && body.Approval != "never" {
			writeError(w, http.StatusBadRequest, "INVALID_APPROVAL", "approval must be ask or never")
			return
		}
		events = append(events, eventstore.EventInput{Type: "policy/set", Data: map[string]string{"key": "approval", "value": body.Approval}})
	}
	if body.Thinking != "" {
		events = append(events, eventstore.EventInput{Type: "policy/set", Data: map[string]string{"key": "thinking", "value": body.Thinking}})
	}
	if len(events) == 0 {
		writeError(w, http.StatusBadRequest, "INVALID_BODY", "provide route, preset, approval and/or thinking")
		return
	}
	if _, err := s.store.Append(ses.SessionID, events); err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	roots := ses.WorkspaceRoots
	if len(roots) == 0 {
		roots = s.defaultRoots
	}
	digest, preset, approval, rules := ehabi.FoldPolicy(s.store, ses.SessionID, roots)
	writeJSON(w, http.StatusOK, map[string]any{
		"ok": true,
		"policy": map[string]any{
			"policyDigest": digest,
			"preset":       preset,
			"approval":     approval,
			"savedRules":   rules,
			"route":        ehabi.PolicyRoute(s.store, ses.SessionID),
			"thinking":     ehabi.PolicyThinking(s.store, ses.SessionID),
		},
	})
}

func (s *Server) handleRemoveRule(w http.ResponseWriter, r *http.Request) {
	ses, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return
	}
	ruleID := r.PathValue("ruleId")
	if ruleID == "" {
		writeError(w, http.StatusBadRequest, "INVALID_RULE", "ruleId required")
		return
	}
	if _, err := s.store.Append(ses.SessionID, []eventstore.EventInput{
		{Type: "permission/rule-removed", Data: map[string]string{"ruleId": ruleID}},
	}); err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	roots := ses.WorkspaceRoots
	if len(roots) == 0 {
		roots = s.defaultRoots
	}
	digest, preset, approval, rules := ehabi.FoldPolicy(s.store, ses.SessionID, roots)
	writeJSON(w, http.StatusOK, map[string]any{
		"ok":     true,
		"ruleId": ruleID,
		"policy": map[string]any{
			"policyDigest": digest,
			"preset":       preset,
			"approval":     approval,
			"savedRules":   rules,
		},
	})
}

func (s *Server) handleExportSession(w http.ResponseWriter, r *http.Request) {
	ses, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return
	}
	events, err := s.store.ReadAfter(ses.SessionID, -1)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	snaps, _ := s.store.ListSnapshots(ses.SessionID)
	format := strings.ToLower(strings.TrimSpace(r.URL.Query().Get("format")))
	if format == "otel" || format == "otlp" {
		writeJSON(w, http.StatusOK, buildOTLPTraces(ses, events))
		return
	}
	if format == "" || format == "jsonl" {
		w.Header().Set("Content-Type", "application/x-ndjson; charset=utf-8")
		w.WriteHeader(http.StatusOK)
		enc := json.NewEncoder(w)
		_ = enc.Encode(map[string]any{"recordType": "session", "session": ses, "snapshots": snaps})
		for _, ev := range events {
			_ = enc.Encode(ev)
		}
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"session": ses, "events": events, "snapshots": snaps})
}

func (s *Server) handleSessionMetrics(w http.ResponseWriter, r *http.Request) {
	ses, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return
	}
	events, err := s.store.ReadAfter(ses.SessionID, -1)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	var turns, steps, toolResults, approvalsAsked, approvalsDecided, errorsCount int
	var inputTokens, outputTokens, cacheReadTokens, contextTokens, llmDurationMs int64
	llmStartByEffect := map[string]int64{}
	recordUsage := func(u map[string]any) {
		if v, ok := u["inputTokens"].(float64); ok {
			iv := int64(v)
			inputTokens += iv
			if iv > 0 {
				contextTokens = iv
			}
		}
		if v, ok := u["outputTokens"].(float64); ok {
			outputTokens += int64(v)
		}
		if v, ok := u["cacheReadTokens"].(float64); ok {
			cacheReadTokens += int64(v)
		}
		if v, ok := u["durationMs"].(float64); ok && v > 0 {
			llmDurationMs += int64(v)
		}
	}
	for _, ev := range events {
		var data map[string]any
		_ = json.Unmarshal(ev.Data, &data)
		switch ev.Type {
		case "turn/start":
			turns++
		case "step/start":
			steps++
		case "tool/result":
			toolResults++
		case "approval/asked":
			approvalsAsked++
		case "approval/decided":
			approvalsDecided++
		case "effect/intent":
			if kind, _ := data["kind"].(string); kind == "LLMCall" {
				if effID, _ := data["effectId"].(string); effID != "" {
					llmStartByEffect[effID] = ev.Time
				}
			}
		case "effect/outcome":
			st, _ := data["status"].(string)
			if st == "error" {
				errorsCount++
			}
			if u, ok := data["usage"].(map[string]any); ok {
				recordUsage(u)
			}
			if effID, _ := data["effectId"].(string); effID != "" {
				if startMs, ok := llmStartByEffect[effID]; ok {
					delete(llmStartByEffect, effID)
					if d, ok := data["durationMs"].(float64); ok && d > 0 {
						llmDurationMs += int64(d)
					} else if st == "ok" && ev.Time > startMs {
						llmDurationMs += ev.Time - startMs
					}
				}
			}
		case "assistant/message":
			if u, ok := data["usage"].(map[string]any); ok {
				recordUsage(u)
			}
		}
	}
	hitRate := 0.0
	if inputTokens > 0 {
		hitRate = float64(cacheReadTokens) / float64(inputTokens)
		if hitRate > 1 {
			hitRate = 1
		}
	}
	tps := 0.0
	if llmDurationMs > 0 && outputTokens > 0 {
		tps = float64(outputTokens) / (float64(llmDurationMs) / 1000.0)
	}
	totalCost := s.estimateCostUSD(inputTokens, outputTokens, cacheReadTokens)
	writeJSON(w, http.StatusOK, map[string]any{
		"sessionId":        ses.SessionID,
		"eventCount":       len(events),
		"turns":            turns,
		"steps":            steps,
		"toolResults":      toolResults,
		"approvalsAsked":   approvalsAsked,
		"approvalsDecided": approvalsDecided,
		"errors":           errorsCount,
		"contextTokens":    contextTokens,
		"llmDurationMs":    llmDurationMs,
		"tps":              tps,
		"tokens": map[string]int64{
			"input":     inputTokens,
			"output":    outputTokens,
			"cacheRead": cacheReadTokens,
			"context":   contextTokens,
			"total":     inputTokens + outputTokens,
		},
		"cache": map[string]any{
			"inputTokens":     inputTokens,
			"cacheReadTokens": cacheReadTokens,
			"hitRate":         hitRate,
		},
		"throughput": map[string]any{
			"llmDurationMs": llmDurationMs,
			"tps":           tps,
		},
		"cost": map[string]any{
			"totalUsd": totalCost,
		},
		"quality": map[string]any{
			"turns": turns,
			"steps": steps,
		},
	})
}

// estimateCostUSD prices token usage with the default model's pinned price table when available.
func (s *Server) estimateCostUSD(inputTokens, outputTokens, cacheReadTokens int64) float64 {
	if s.providers == nil {
		return 0
	}
	parsed := provider.ParseModelRef(s.providers.DefaultModel(), "deepseek")
	def, ok := s.providers.GetProvider(parsed.ProviderID)
	if !ok {
		return 0
	}
	model, ok := def.Models[parsed.ModelID]
	if !ok || model.Pricing == nil {
		return 0
	}
	uncached := inputTokens - cacheReadTokens
	if uncached < 0 {
		uncached = 0
	}
	cacheRate := model.Pricing.CacheReadPerMillion
	if cacheRate <= 0 {
		cacheRate = model.Pricing.InputPerMillion
	}
	cost := (float64(uncached)*model.Pricing.InputPerMillion +
		float64(cacheReadTokens)*cacheRate +
		float64(outputTokens)*model.Pricing.OutputPerMillion) / 1_000_000
	return cost
}

func (s *Server) handleGetEvents(w http.ResponseWriter, r *http.Request) {
	if !s.requireStore(w) {
		return
	}
	sid := r.PathValue("id")
	if _, ok, err := s.store.GetSession(sid); err != nil || !ok {
		writeError(w, http.StatusNotFound, "SESSION_NOT_FOUND", "unknown session")
		return
	}
	after := -1
	if raw := r.URL.Query().Get("after"); raw != "" {
		n, err := strconv.Atoi(raw)
		if err != nil || n < -1 {
			writeError(w, http.StatusBadRequest, "INVALID_AFTER", "after must be integer >= -1")
			return
		}
		after = n
	}
	events, err := s.store.ReadAfter(sid, after)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"events": events})
}

func (s *Server) handleAdmitPrompt(w http.ResponseWriter, r *http.Request) {
	if !s.requireStore(w) {
		return
	}
	sid := r.PathValue("id")
	var body struct {
		Text           string `json:"text"`
		Delivery       string `json:"delivery"`
		IdempotencyKey string `json:"idempotencyKey"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4<<20)).Decode(&body); err != nil || strings.TrimSpace(body.Text) == "" {
		writeError(w, http.StatusBadRequest, "INVALID_BODY", "body requires a non-empty text field")
		return
	}
	ses, found, err := s.store.GetSession(sid)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	if !found {
		writeError(w, http.StatusNotFound, "SESSION_NOT_FOUND", "unknown session")
		return
	}
	if !s.kernelAvailable() {
		writeError(w, http.StatusServiceUnavailable, "KERNEL_UNAVAILABLE", "kernel binary is not configured or unavailable; prompt was not admitted")
		return
	}
	if s.sessions != nil && !s.sessions.IsLive(sid) {
		roots := ses.WorkspaceRoots
		if len(roots) == 0 {
			roots = s.defaultRoots
		}
		if err := s.sessions.StartSession(context.Background(), sid, roots, ""); err != nil {
			writeError(w, http.StatusServiceUnavailable, "KERNEL_UNAVAILABLE", err.Error())
			return
		}
	}
	workspaceRoot := ""
	if len(ses.WorkspaceRoots) > 0 {
		workspaceRoot = ses.WorkspaceRoots[0]
	}
	expanded, display, skillName := s.expandSkillPrompt(workspaceRoot, body.Text)
	content := map[string]any{"text": expanded}
	if skillName != "" {
		content["displayText"] = display
		content["skill"] = skillName
	}
	in, dup, err := s.store.AdmitInput(sid, body.Delivery, "prompt", body.IdempotencyKey, content)
	if err != nil {
		if errors.Is(err, eventstore.ErrSessionNotFound) {
			writeError(w, http.StatusNotFound, "SESSION_NOT_FOUND", "unknown session")
			return
		}
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	writeJSON(w, http.StatusAccepted, map[string]any{
		"inputId":     in.InputID,
		"delivery":    in.Delivery,
		"status":      in.Status,
		"admittedSeq": in.AdmittedSeq,
		"admittedAt":  in.AdmittedAt,
		"duplicate":   dup,
	})
}

func (s *Server) handleListInputs(w http.ResponseWriter, r *http.Request) {
	if !s.requireStore(w) {
		return
	}
	inputs, err := s.store.ListInputs(r.PathValue("id"), r.URL.Query().Get("status"))
	if err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"inputs": inputs})
}

func (s *Server) requireSession(w http.ResponseWriter, sid string) (eventstore.SessionSummary, bool) {
	if !s.requireStore(w) {
		return eventstore.SessionSummary{}, false
	}
	ses, ok, err := s.store.GetSession(sid)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return eventstore.SessionSummary{}, false
	}
	if !ok {
		writeError(w, http.StatusNotFound, "SESSION_NOT_FOUND", "unknown session")
		return eventstore.SessionSummary{}, false
	}
	return ses, true
}

func (s *Server) liveServer(sid string) *ehabi.Server {
	if s.sessions == nil {
		return nil
	}
	return s.sessions.GetServer(sid)
}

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

func (s *Server) handleListSnapshots(w http.ResponseWriter, r *http.Request) {
	ses, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return
	}
	snaps, err := s.store.ListSnapshots(ses.SessionID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"snapshots": snaps})
}

func (s *Server) handleSnapshotDiff(w http.ResponseWriter, r *http.Request) {
	ses, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return
	}
	fromID := strings.TrimSpace(r.URL.Query().Get("from"))
	toID := strings.TrimSpace(r.URL.Query().Get("to"))
	scope := strings.TrimSpace(r.URL.Query().Get("scope"))
	if scope == "worktree" || toID == "worktree" {
		worktree := s.revertWorktree(ses)
		if worktree == "" {
			writeError(w, http.StatusConflict, "WORKSPACE_UNAVAILABLE", "session has no workspace root for worktree diff")
			return
		}
		ctx, cancel := context.WithTimeout(r.Context(), 20*time.Second)
		defer cancel()
		diffCmd := exec.CommandContext(ctx, "git", "-C", worktree, "diff", "--no-color", "--no-ext-diff", "--unified=3", "HEAD")
		rawDiff, err := diffCmd.Output()
		if err != nil {
			if ctx.Err() != nil {
				writeError(w, http.StatusGatewayTimeout, "DIFF_TIMEOUT", "git diff timed out")
				return
			}
			writeError(w, http.StatusConflict, "NOT_A_GIT_REPO", "workspace is not a git repository with a HEAD commit")
			return
		}
		nameCmd := exec.CommandContext(ctx, "git", "-C", worktree, "diff", "--name-only", "HEAD")
		nameOut, _ := nameCmd.Output()
		paths := []string{}
		for _, line := range strings.Split(strings.TrimSpace(string(nameOut)), "\n") {
			if t := strings.TrimSpace(line); t != "" {
				paths = append(paths, t)
			}
		}
		untrackedCmd := exec.CommandContext(ctx, "git", "-C", worktree, "ls-files", "--others", "--exclude-standard")
		untrackedOut, _ := untrackedCmd.Output()
		for _, line := range strings.Split(strings.TrimSpace(string(untrackedOut)), "\n") {
			if t := strings.TrimSpace(line); t != "" {
				paths = append(paths, t)
			}
		}
		diffText := string(rawDiff)
		truncated := false
		if len(diffText) > 1<<20 {
			diffText = diffText[:1<<20]
			truncated = true
		}
		sort.Strings(paths)
		writeJSON(w, http.StatusOK, map[string]any{
			"fromSnapshotId": "HEAD",
			"toSnapshotId":   "WORKTREE",
			"scope":          "worktree",
			"paths":          paths,
			"diff":           diffText,
			"truncated":      truncated,
		})
		return
	}
	if s.snapshots == nil {
		writeError(w, http.StatusConflict, "SNAPSHOTS_UNAVAILABLE", "snapshot service is not configured")
		return
	}
	if fromID == "" {
		writeError(w, http.StatusBadRequest, "INVALID_QUERY", "from snapshotId is required")
		return
	}
	fromRec, found, err := s.store.GetSnapshot(ses.SessionID, fromID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	if !found {
		writeError(w, http.StatusNotFound, "SNAPSHOT_NOT_FOUND", "unknown from snapshot")
		return
	}
	var toRec eventstore.SnapshotRecord
	if toID != "" {
		rec, found, err := s.store.GetSnapshot(ses.SessionID, toID)
		if err != nil {
			writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
			return
		}
		if !found {
			writeError(w, http.StatusNotFound, "SNAPSHOT_NOT_FOUND", "unknown to snapshot")
			return
		}
		toRec = rec
	} else {
		snaps, err := s.store.ListSnapshots(ses.SessionID)
		if err != nil {
			writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
			return
		}
		if len(snaps) == 0 {
			writeError(w, http.StatusNotFound, "SNAPSHOT_NOT_FOUND", "no snapshots recorded")
			return
		}
		toRec = snaps[len(snaps)-1]
	}
	worktree := s.revertWorktree(ses)
	if worktree == "" {
		writeError(w, http.StatusConflict, "WORKSPACE_UNAVAILABLE", "session has no workspace root for snapshot diff")
		return
	}
	paths, err := s.snapshots.DiffPaths(ses.SessionID, worktree, fromRec.RepoOID, toRec.RepoOID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "DIFF_FAILED", "diff snapshots: "+err.Error())
		return
	}
	diffText, truncated, err := s.snapshots.DiffUnified(ses.SessionID, worktree, fromRec.RepoOID, toRec.RepoOID, 1<<20)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "DIFF_FAILED", "unified diff: "+err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"fromSnapshotId": fromRec.SnapshotID,
		"toSnapshotId":   toRec.SnapshotID,
		"paths":          paths,
		"diff":           diffText,
		"truncated":      truncated,
	})
}

func (s *Server) handleBlobsGC(w http.ResponseWriter, r *http.Request) {
	if s.blobs == nil {
		writeJSON(w, http.StatusOK, blob.GCReport{Deleted: []string{}})
		return
	}
	var body struct {
		DryRun bool `json:"dryRun"`
	}
	if !decodeJSONBody(w, r, 1<<20, &body, true) {
		return
	}
	referenced := map[string]bool{}
	if s.store != nil {
		if ref, err := s.store.ReferencedBlobHashes(); err == nil {
			referenced = ref
		}
	}
	report, err := s.blobs.CollectGarbage(referenced, body.DryRun)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "BLOB_GC_ERROR", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, report)
}

func (s *Server) handleSnapshotsGC(w http.ResponseWriter, r *http.Request) {
	ses, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return
	}
	var body struct {
		RetainSteps int `json:"retainSteps"`
	}
	if !decodeJSONBody(w, r, 1<<20, &body, true) {
		return
	}
	retain := body.RetainSteps
	if retain <= 0 {
		retain = 10
	}
	snaps, err := s.store.ListSnapshots(ses.SessionID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	reverts, _ := s.store.ListReverts(ses.SessionID)
	pinned := map[string]bool{}
	for _, rv := range reverts {
		pinned[rv.SnapshotID] = true
		if rv.RedoSnapshotID != nil {
			pinned[*rv.RedoSnapshotID] = true
		}
	}
	deleted := []string{}
	if len(snaps) > retain {
		for _, sn := range snaps[:len(snaps)-retain] {
			if pinned[sn.SnapshotID] {
				continue
			}
			if s.store.DeleteSnapshot(ses.SessionID, sn.SnapshotID) == nil {
				deleted = append(deleted, sn.SnapshotID)
			}
		}
	}
	writeJSON(w, http.StatusOK, map[string]any{"ok": true, "scanned": len(snaps), "deleted": deleted, "retainSteps": retain})
}

func (s *Server) handleListReverts(w http.ResponseWriter, r *http.Request) {
	ses, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return
	}
	reverts, err := s.store.ListReverts(ses.SessionID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"reverts": reverts})
}

func (s *Server) snapshotForTarget(sid string, targetSeq int) (eventstore.SnapshotRecord, bool, error) {
	events, err := s.store.ReadAfter(sid, -1)
	if err != nil {
		return eventstore.SnapshotRecord{}, false, err
	}
	var snapID string
	for _, ev := range events {
		if ev.Seq > targetSeq {
			break
		}
		if ev.Type != "snapshot/created" {
			continue
		}
		var data struct {
			SnapshotID string `json:"snapshotId"`
		}
		if json.Unmarshal(ev.Data, &data) == nil && data.SnapshotID != "" {
			snapID = data.SnapshotID
		}
	}
	if snapID == "" {
		return eventstore.SnapshotRecord{}, false, nil
	}
	return s.store.GetSnapshot(sid, snapID)
}

func (s *Server) revertWorktree(ses eventstore.SessionSummary) string {
	if len(ses.WorkspaceRoots) > 0 {
		return ses.WorkspaceRoots[0]
	}
	if len(s.defaultRoots) > 0 {
		return s.defaultRoots[0]
	}
	return ""
}

func (s *Server) handleStageRevert(w http.ResponseWriter, r *http.Request) {
	ses, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return
	}
	var body struct {
		TargetSeq  int      `json:"targetSeq"`
		SnapshotID string   `json:"snapshotId"`
		Paths      []string `json:"paths"`
	}
	if !decodeJSONBody(w, r, 1<<20, &body, false) {
		return
	}
	if body.SnapshotID == "" && body.TargetSeq < 0 {
		writeError(w, http.StatusBadRequest, "INVALID_BODY", "stage revert requires snapshotId or targetSeq >= 0")
		return
	}
	var snap eventstore.SnapshotRecord
	if body.SnapshotID != "" {
		rec, found, err := s.store.GetSnapshot(ses.SessionID, body.SnapshotID)
		if err != nil {
			writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
			return
		}
		if !found {
			writeError(w, http.StatusNotFound, "SNAPSHOT_NOT_FOUND", "unknown snapshot")
			return
		}
		snap = rec
	} else {
		rec, found, err := s.snapshotForTarget(ses.SessionID, body.TargetSeq)
		if err != nil {
			writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
			return
		}
		if !found {
			writeError(w, http.StatusNotFound, "SNAPSHOT_NOT_FOUND", "no snapshot recorded at or before targetSeq")
			return
		}
		snap = rec
	}
	rec := eventstore.RevertRecord{SessionID: ses.SessionID, TargetSeq: body.TargetSeq, SnapshotID: snap.SnapshotID, Status: "staged"}
	restored, deleted := []string{}, []string{}
	if s.snapshots != nil && s.store != nil {
		worktree := s.revertWorktree(ses)
		if worktree == "" {
			writeError(w, http.StatusConflict, "WORKSPACE_UNAVAILABLE", "session has no workspace root for file revert")
			return
		}
		redoOid, err := s.snapshots.CreateSnapshot(ses.SessionID, worktree, fmt.Sprintf("revert redo before target %d", body.TargetSeq))
		if err != nil {
			writeError(w, http.StatusInternalServerError, "REVERT_FAILED", "capture redo snapshot: "+err.Error())
			return
		}
		redoID := fmt.Sprintf("snap_redo_%d", time.Now().UnixNano())
		if err := s.store.InsertSnapshot(eventstore.SnapshotRecord{SnapshotID: redoID, SessionID: ses.SessionID, Turn: 0, Step: 0, Phase: "redo", RepoOID: redoOid}); err != nil {
			writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
			return
		}
		rec.RedoSnapshotID = &redoID
		paths, err := s.snapshots.DiffPaths(ses.SessionID, worktree, snap.RepoOID, redoOid)
		if err != nil {
			writeError(w, http.StatusInternalServerError, "REVERT_FAILED", "diff snapshots: "+err.Error())
			return
		}
		if len(body.Paths) > 0 {
			changed := make(map[string]bool, len(paths))
			for _, pth := range paths {
				changed[strings.TrimPrefix(filepath.Clean(pth), "./")] = true
			}
			filtered := make([]string, 0, len(body.Paths))
			seen := map[string]bool{}
			for _, rawPath := range body.Paths {
				clean := strings.TrimPrefix(filepath.ToSlash(filepath.Clean(strings.TrimSpace(rawPath))), "./")
				if clean == "" || clean == "." || strings.HasPrefix(clean, "../") || strings.HasPrefix(clean, "/") {
					writeError(w, http.StatusBadRequest, "INVALID_PATH", "paths must be workspace-relative without traversal")
					return
				}
				if changed[clean] && !seen[clean] {
					seen[clean] = true
					filtered = append(filtered, clean)
				}
			}
			if len(filtered) == 0 {
				writeError(w, http.StatusBadRequest, "NO_MATCHING_PATHS", "none of the requested paths differ from the target snapshot")
				return
			}
			paths = filtered
		}
		if len(paths) > 0 {
			restored, deleted, err = s.snapshots.RestorePaths(ses.SessionID, worktree, snap.RepoOID, paths)
			if err != nil {
				writeError(w, http.StatusInternalServerError, "REVERT_FAILED", "restore snapshot: "+err.Error())
				return
			}
		}
	}
	if err := s.store.UpsertRevert(rec); err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	stagedData := map[string]any{"targetSeq": body.TargetSeq, "snapshotId": snap.SnapshotID}
	if len(body.Paths) > 0 {
		stagedData["paths"] = body.Paths
	}
	if _, err := s.store.Append(ses.SessionID, []eventstore.EventInput{
		{Type: "revert/staged", Data: stagedData},
	}); err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"ok": true, "revert": rec, "restored": restored, "deleted": deleted})
}

func (s *Server) handleCommitRevert(w http.ResponseWriter, r *http.Request) {
	s.transitionRevert(w, r, "committed", "revert/committed")
}

func (s *Server) handleCancelRevert(w http.ResponseWriter, r *http.Request) {
	s.transitionRevert(w, r, "cancelled", "revert/cancelled")
}

func (s *Server) transitionRevert(w http.ResponseWriter, r *http.Request, nextStatus, eventType string) {
	ses, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return
	}
	var body struct {
		TargetSeq *int `json:"targetSeq"`
	}
	if !decodeJSONBody(w, r, 1<<20, &body, true) {
		return
	}
	reverts, err := s.store.ListReverts(ses.SessionID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	var chosen *eventstore.RevertRecord
	for i := len(reverts) - 1; i >= 0; i-- {
		if reverts[i].Status != "staged" {
			continue
		}
		if body.TargetSeq != nil && reverts[i].TargetSeq != *body.TargetSeq {
			continue
		}
		cp := reverts[i]
		chosen = &cp
		break
	}
	if chosen == nil {
		writeError(w, http.StatusNotFound, "REVERT_NOT_FOUND", "no matching staged revert")
		return
	}
	restored, deleted := []string{}, []string{}
	if nextStatus == "cancelled" && s.snapshots != nil && s.store != nil && chosen.RedoSnapshotID != nil {
		worktree := s.revertWorktree(ses)
		if worktree != "" {
			redoRec, found, gErr := s.store.GetSnapshot(ses.SessionID, *chosen.RedoSnapshotID)
			if gErr == nil && found {
				curOid, cErr := s.snapshots.CreateSnapshot(ses.SessionID, worktree, "revert cancel current")
				if cErr == nil {
					paths, dErr := s.snapshots.DiffPaths(ses.SessionID, worktree, redoRec.RepoOID, curOid)
					if dErr == nil && len(paths) > 0 {
						restored, deleted, err = s.snapshots.RestorePaths(ses.SessionID, worktree, redoRec.RepoOID, paths)
						if err != nil {
							writeError(w, http.StatusInternalServerError, "REVERT_FAILED", "restore redo snapshot: "+err.Error())
							return
						}
					}
				}
			}
		}
	}
	chosen.Status = nextStatus
	if err := s.store.UpsertRevert(*chosen); err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	if _, err := s.store.Append(ses.SessionID, []eventstore.EventInput{
		{Type: eventType, Data: map[string]any{"targetSeq": chosen.TargetSeq, "snapshotId": chosen.SnapshotID}},
	}); err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"ok": true, "revert": chosen, "restored": restored, "deleted": deleted})
}

func (s *Server) handleSessionControl(w http.ResponseWriter, r *http.Request) {
	ses, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return
	}
	var body struct {
		Control  string `json:"control"`
		Preset   string `json:"preset"`
		Approval string `json:"approval"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<20)).Decode(&body); err != nil || body.Control == "" {
		writeError(w, http.StatusBadRequest, "INVALID_BODY", "body requires control field")
		return
	}
	if body.Control != "mode.set" && body.Control != "compact" && body.Control != "revert" {
		writeError(w, http.StatusBadRequest, "UNKNOWN_CONTROL", "supported controls: mode.set, compact, revert")
		return
	}
	if body.Control == "mode.set" {
		if body.Preset == "" && body.Approval == "" {
			writeError(w, http.StatusBadRequest, "INVALID_BODY", "mode.set requires preset and/or approval")
			return
		}
		if body.Preset != "" && body.Preset != "build" && body.Preset != "plan" {
			writeError(w, http.StatusBadRequest, "INVALID_PRESET", "preset must be build or plan")
			return
		}
		if body.Approval != "" && body.Approval != "ask" && body.Approval != "never" {
			writeError(w, http.StatusBadRequest, "INVALID_APPROVAL", "approval must be ask or never")
			return
		}
	}
	in, dup, err := s.store.AdmitInput(ses.SessionID, "queue", "control", "", body)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	if body.Control == "mode.set" {
		var evs []eventstore.EventInput
		if body.Preset != "" {
			evs = append(evs, eventstore.EventInput{Type: "policy/set", Data: map[string]string{"key": "preset", "value": body.Preset}})
		}
		if body.Approval != "" {
			evs = append(evs, eventstore.EventInput{Type: "policy/set", Data: map[string]string{"key": "approval", "value": body.Approval}})
		}
		if _, err := s.store.Append(ses.SessionID, evs); err != nil {
			writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
			return
		}
	}
	writeJSON(w, http.StatusAccepted, map[string]any{"ok": true, "inputId": in.InputID, "duplicate": dup, "control": body.Control})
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

func (s *Server) handleStream(w http.ResponseWriter, r *http.Request) {
	if !s.requireStore(w) {
		return
	}
	sid := r.PathValue("id")
	if _, ok, err := s.store.GetSession(sid); err != nil || !ok {
		writeError(w, http.StatusNotFound, "SESSION_NOT_FOUND", "unknown session")
		return
	}
	after := -1
	if raw := r.URL.Query().Get("after"); raw != "" {
		if n, err := strconv.Atoi(raw); err == nil && n >= -1 {
			after = n
		}
	}
	// EventSource reconnects carry Last-Event-ID; prefer it over the original query cursor.
	if raw := strings.TrimSpace(r.Header.Get("Last-Event-ID")); raw != "" {
		if n, err := strconv.Atoi(raw); err == nil && n >= -1 {
			after = n
		}
	}
	flusher, ok := w.(http.Flusher)
	if !ok {
		writeError(w, http.StatusInternalServerError, "STREAM_UNSUPPORTED", "streaming unsupported")
		return
	}
	w.Header().Set("Content-Type", "text/event-stream; charset=utf-8")
	w.Header().Set("Cache-Control", "no-cache, no-transform")
	w.Header().Set("Connection", "keep-alive")
	w.WriteHeader(http.StatusOK)

	liveCh := make(chan eventstore.Event, 256)
	overflowed := make(chan struct{}, 1)
	unsub := s.store.OnEvent(func(evSID string, ev eventstore.Event) {
		if evSID != sid {
			return
		}
		select {
		case liveCh <- ev:
		default:
			// Never block the SQLite writer; signal the stream to end so the client can
			// reconnect from its last seen seq and replay without silent gaps.
			select {
			case overflowed <- struct{}{}:
			default:
			}
		}
	})
	defer unsub()

	type streamDelta struct {
		Type     string `json:"type"`
		EffectID string `json:"effectId,omitempty"`
		Text     string `json:"text"`
	}
	deltaCh := make(chan streamDelta, 256)
	if s.sessions != nil {
		unsubDelta := s.sessions.SubscribeStream(func(evSID, effectID, deltaType, text string) {
			if evSID != sid || text == "" {
				return
			}
			select {
			case deltaCh <- streamDelta{Type: deltaType, EffectID: effectID, Text: text}:
			default:
			}
		})
		defer unsubDelta()
	}

	send := func(ev eventstore.Event) {
		b, err := json.Marshal(ev)
		if err != nil {
			return
		}
		_, _ = fmt.Fprintf(w, "id: %d\nevent: session.event\ndata: %s\n\n", ev.Seq, string(b))
		flusher.Flush()
	}

	sendDelta := func(d streamDelta) {
		b, err := json.Marshal(d)
		if err != nil {
			return
		}
		_, _ = fmt.Fprintf(w, "event: stream.delta\ndata: %s\n\n", string(b))
		flusher.Flush()
	}

	baseline, err := s.store.ReadAfter(sid, after)
	if err != nil {
		return
	}
	lastSeq := after
	for _, ev := range baseline {
		if ev.Seq > lastSeq {
			lastSeq = ev.Seq
			send(ev)
		}
	}
	heartbeat := time.NewTicker(15 * time.Second)
	defer heartbeat.Stop()
	for {
		select {
		case <-r.Context().Done():
			return
		case <-overflowed:
			return
		case ev := <-liveCh:
			if ev.Seq > lastSeq {
				lastSeq = ev.Seq
				send(ev)
			}
		case d := <-deltaCh:
			sendDelta(d)
		case <-heartbeat.C:
			_, _ = fmt.Fprint(w, ": heartbeat\n\n")
			flusher.Flush()
		}
	}
}
