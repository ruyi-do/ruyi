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
	"ruyi.local/host/browser"
	"ruyi.local/host/ehabi"
	"ruyi.local/host/eventstore"
	"ruyi.local/host/extensions"
	"ruyi.local/host/jobs"
	"ruyi.local/host/mcpclient"
	"ruyi.local/host/provider"
	"ruyi.local/host/scheduler"
	"ruyi.local/host/teams"
)

// SnapshotService is the revert snapshot port used by the HTTP transport layer.
type SnapshotService interface {
	CreateSnapshot(sessionID, worktree, label string) (string, error)
	DiffPaths(sessionID, worktree, fromOid, toOid string) ([]string, error)
	DiffUnified(sessionID, worktree, fromOid, toOid string, maxBytes int) (string, bool, error)
	RestorePaths(sessionID, worktree, repoOid string, paths []string) ([]string, []string, error)
	RevertHunk(sessionID, worktree, relPath, patch string, simulate bool) (applied, simulated bool, beforeHash, afterHash string, err error)
}

const HostVersion = "0.9.1"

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
	Worktrees    WorktreeService
	Git          GitService
	MCP          *mcpclient.Manager
	Schedules    *scheduler.Store
	Browser      *browser.Controller
	DefaultRoots []string
	OTelHeaders       map[string]string
	OTelWatermarkPath string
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
	worktrees    WorktreeService
	git          GitService
	mcp          *mcpclient.Manager
	schedules    *scheduler.Store
	teams        *teams.Manager
	browser      *browser.Controller
	defaultRoots []string
	mux          *http.ServeMux

	schedMu sync.Mutex
	fireMu  sync.Mutex

	otelMu            sync.Mutex
	otelLastExported  map[string]int
	otelHeaders       map[string]string
	otelWatermarkPath string

	summaryCacheMu sync.Mutex
	summaryCache   map[string]cachedSessionSummary

	termMu    sync.Mutex
	terminals *terminalManager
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
	var teamMgr *teams.Manager
	if opts.Store != nil {
		teamMgr = teams.NewManager(opts.Store)
	}
	s := &Server{
		token:            opts.ClientToken,
		providers:        p,
		blobs:            opts.Blobs,
		store:            opts.Store,
		jobs:             opts.Jobs,
		sessions:         opts.Sessions,
		fixtures:         fixtures,
		extensions:       opts.Extensions,
		snapshots:        opts.Snapshots,
		worktrees:        opts.Worktrees,
		git:              opts.Git,
		mcp:              opts.MCP,
		schedules:        opts.Schedules,
		teams:            teamMgr,
		browser:          opts.Browser,
		defaultRoots:     append([]string(nil), opts.DefaultRoots...),
		otelHeaders:       cloneStringMap(opts.OTelHeaders),
		otelWatermarkPath: opts.OTelWatermarkPath,
		otelLastExported:  loadOTelWatermarks(opts.OTelWatermarkPath),
		mux:              http.NewServeMux(),
		summaryCache:     map[string]cachedSessionSummary{},
	}
	if s.store != nil && s.jobs != nil {
		ehabi.AttachJobHooks(s.store, s.jobs, s.blobs)
	}
	s.mux.HandleFunc("GET /health", s.handleHealth)
	s.mux.HandleFunc("GET /openapi.json", s.handleOpenAPI)
	s.mux.HandleFunc("GET /providers", s.handleProviders)
	s.mux.HandleFunc("GET /providers/health", s.handleProvidersHealth)
	s.mux.HandleFunc("POST /providers/reload", s.handleReloadProviders)
	s.mux.HandleFunc("POST /providers/test", s.handleProviderTest)
	s.mux.HandleFunc("PUT /providers/{id}", s.handleProviderPut)
	s.mux.HandleFunc("DELETE /providers/{id}", s.handleProviderDelete)
	s.mux.HandleFunc("GET /models", s.handleModels)
	s.mux.HandleFunc("GET /fixtures", s.handleExportFixtures)
	s.mux.HandleFunc("POST /fixtures/import", s.handleImportFixtures)
	s.mux.HandleFunc("GET /blobs", s.handleListBlobs)
	s.mux.HandleFunc("POST /blobs/gc", s.handleBlobsGC)
	s.mux.HandleFunc("GET /blobs/{hash}", s.handleGetBlob)
	s.mux.HandleFunc("GET /sessions", s.handleListSessions)
	s.mux.HandleFunc("GET /sessions/summary", s.handleSessionsSummary)
	s.mux.HandleFunc("GET /sessions/summary/stream", s.handleSessionsSummaryStream)
	s.mux.HandleFunc("GET /sessions/search", s.handleSearchSessions)
	s.mux.HandleFunc("GET /workspace/files", s.handleWorkspaceFiles)
	s.mux.HandleFunc("POST /workspace/files/create", s.handleWorkspaceFileCreate)
	s.mux.HandleFunc("PUT /workspace/files/write", s.handleWorkspaceFileWrite)
	s.mux.HandleFunc("POST /workspace/files/rename", s.handleWorkspaceFileRename)
	s.mux.HandleFunc("POST /workspace/files/delete", s.handleWorkspaceFileDelete)
	s.mux.HandleFunc("GET /workspace/git/status", s.handleWorkspaceGitStatus)
	s.mux.HandleFunc("GET /mcp/servers", s.handleMcpServers)
	s.mux.HandleFunc("POST /mcp/reload", s.handleMcpReload)
	s.mux.HandleFunc("PUT /mcp/servers/{name}", s.handleMcpServerPut)
	s.mux.HandleFunc("DELETE /mcp/servers/{name}", s.handleMcpServerDelete)
	s.mux.HandleFunc("POST /mcp/servers/{name}/test", s.handleMcpServerTest)
	s.mux.HandleFunc("GET /skills", s.handleListSkills)
	s.mux.HandleFunc("GET /extensions", s.handleListExtensions)
	s.mux.HandleFunc("PUT /extensions/{id}", s.handleExtensionPut)
	s.mux.HandleFunc("POST /extensions/{id}/enabled", s.handleExtensionSetEnabled)
	s.mux.HandleFunc("DELETE /extensions/{id}", s.handleExtensionDelete)
	s.mux.HandleFunc("GET /subagents", s.handleListSubagents)
	s.mux.HandleFunc("POST /sessions/{id}/subagents/run", s.handleSubagentsRun)
	s.mux.HandleFunc("GET /teams", s.handleListTeams)
	s.mux.HandleFunc("POST /teams", s.handleCreateTeam)
	s.mux.HandleFunc("GET /teams/{teamId}", s.handleGetTeam)
	s.mux.HandleFunc("POST /teams/{teamId}/members", s.handleTeamAddMember)
	s.mux.HandleFunc("GET /teams/{teamId}/messages", s.handleTeamListMessages)
	s.mux.HandleFunc("POST /teams/{teamId}/messages", s.handleTeamSendMessage)
	s.mux.HandleFunc("GET /teams/{teamId}/tasks", s.handleTeamListTasks)
	s.mux.HandleFunc("POST /teams/{teamId}/tasks", s.handleTeamCreateTask)
	s.mux.HandleFunc("POST /teams/{teamId}/tasks/{taskId}/claim", s.handleTeamClaimTask)
	s.mux.HandleFunc("POST /teams/{teamId}/tasks/{taskId}/complete", s.handleTeamCompleteTask)
	s.mux.HandleFunc("POST /teams/{teamId}/tasks/{taskId}/fail", s.handleTeamFailTask)
	s.mux.HandleFunc("GET /sessions/{id}/browser/status", s.handleBrowserStatus)
	s.mux.HandleFunc("POST /sessions/{id}/browser/action", s.handleBrowserAction)
	s.mux.HandleFunc("POST /attachments/validate", s.handleValidateAttachment)
	s.mux.HandleFunc("PUT /skills/{name}", s.handleSkillPut)
	s.mux.HandleFunc("DELETE /skills/{name}", s.handleSkillDelete)
	s.mux.HandleFunc("POST /skills/enabled", s.handleSkillSetEnabled)
	s.mux.HandleFunc("POST /sessions", s.handleCreateSession)
	s.mux.HandleFunc("GET /sessions/{id}", s.handleGetSession)
	s.mux.HandleFunc("DELETE /sessions/{id}", s.handleDeleteSession)
	s.mux.HandleFunc("POST /sessions/{id}/archive", s.handleArchiveSession)
	s.mux.HandleFunc("GET /worktrees", s.handleListWorktrees)
	s.mux.HandleFunc("GET /sessions/{id}/worktree", s.handleGetWorktree)
	s.mux.HandleFunc("POST /sessions/{id}/worktree/remove", s.handleRemoveWorktree)
	s.mux.HandleFunc("POST /sessions/{id}/worktree/merge", s.handleWorktreeMerge)
	s.mux.HandleFunc("POST /sessions/{id}/git/commit", s.handleGitCommit)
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
	s.mux.HandleFunc("POST /sessions/{id}/diff/revert-hunk", s.handleRevertHunk)
	s.mux.HandleFunc("POST /sessions/{id}/control", s.handleSessionControl)
	s.mux.HandleFunc("POST /sessions/{id}/controls/drain", s.handleControlsDrain)
	s.mux.HandleFunc("GET /sessions/{id}/jobs", s.handleListJobs)
	s.mux.HandleFunc("GET /sessions/{id}/jobs/{jobId}/output", s.handleJobOutput)
	s.mux.HandleFunc("GET /sessions/{id}/jobs/{jobId}/output/stream", s.handleJobOutputStream)
	s.mux.HandleFunc("POST /sessions/{id}/jobs/{jobId}/input", s.handleJobInput)
	s.mux.HandleFunc("POST /sessions/{id}/jobs/{jobId}/kill", s.handleJobKill)
	s.mux.HandleFunc("POST /sessions/{id}/terminal", s.handleTerminalCreate)
	s.mux.HandleFunc("GET /sessions/{id}/terminal/{tid}/stream", s.handleTerminalStream)
	s.mux.HandleFunc("POST /sessions/{id}/terminal/{tid}/input", s.handleTerminalInput)
	s.mux.HandleFunc("POST /sessions/{id}/terminal/{tid}/resize", s.handleTerminalResize)
	s.mux.HandleFunc("POST /sessions/{id}/terminal/{tid}/kill", s.handleTerminalKill)
	s.mux.HandleFunc("GET /sessions/{id}/stream", s.handleStream)
	s.mux.HandleFunc("GET /schedules", s.handleListSchedules)
	s.mux.HandleFunc("POST /schedules", s.handleCreateSchedule)
	s.mux.HandleFunc("PUT /schedules/{id}", s.handleUpdateSchedule)
	s.mux.HandleFunc("PATCH /schedules/{id}", s.handleUpdateSchedule)
	s.mux.HandleFunc("DELETE /schedules/{id}", s.handleDeleteSchedule)
	s.mux.HandleFunc("POST /schedules/{id}/run-now", s.handleRunScheduleNow)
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
			"/providers/health":                    map[string]any{"get": map[string]string{"summary": "Get model routing config and circuit health"}},
			"/providers/reload":                    map[string]any{"post": map[string]string{"summary": "Reload provider keys from auth.json"}},
			"/providers/test":                      map[string]any{"post": map[string]string{"summary": "Test a configured provider credential and model"}},
			"/providers/{id}": map[string]any{
				"put":    map[string]string{"summary": "Create or update a custom provider definition"},
				"delete": map[string]string{"summary": "Delete a custom provider definition"},
			},
			"/models":                              map[string]any{"get": map[string]string{"summary": "List provider/model entries"}},
			"/blobs":                               map[string]any{"get": map[string]string{"summary": "List stored blobs"}},
			"/blobs/gc":                            map[string]any{"post": map[string]string{"summary": "Garbage-collect unreferenced blobs"}},
			"/blobs/{hash}":                        map[string]any{"get": map[string]string{"summary": "Fetch blob bytes"}},
			"/fixtures":                            map[string]any{"get": map[string]string{"summary": "Export recorded fixtures"}},
			"/fixtures/import":                     map[string]any{"post": map[string]string{"summary": "Import recorded fixtures"}},
			"/extensions":                          map[string]any{"get": map[string]string{"summary": "List validated extension manifests (hook/skill runtime; tool/agent preview only)"}},
			"/extensions/{id}":                     map[string]any{"put": map[string]string{"summary": "Create or update a user extension manifest"}, "delete": map[string]string{"summary": "Delete a user extension manifest"}},
			"/extensions/{id}/enabled":             map[string]any{"post": map[string]string{"summary": "Enable or disable a user extension manifest"}},
			"/subagents":                           map[string]any{"get": map[string]string{"summary": "List subagent manifests (config-validation preview only; runtime not enabled)"}},
			"/sessions/{id}/subagents/run":         map[string]any{"post": map[string]string{"summary": "Run parallel subagents with isolated git worktrees"}},
			"/teams": map[string]any{
				"get":  map[string]string{"summary": "List agent teams"},
				"post": map[string]string{"summary": "Create an agent team"},
			},
			"/teams/{teamId}":                       map[string]any{"get": map[string]string{"summary": "Get team state, members, messages, and tasks"}},
			"/teams/{teamId}/members":               map[string]any{"post": map[string]string{"summary": "Add a session member to a team"}},
			"/teams/{teamId}/messages": map[string]any{
				"get":  map[string]string{"summary": "List cross-session team messages"},
				"post": map[string]string{"summary": "Send a cross-session team message"},
			},
			"/teams/{teamId}/tasks": map[string]any{
				"get":  map[string]string{"summary": "List shared team tasks"},
				"post": map[string]string{"summary": "Create a shared team task"},
			},
			"/teams/{teamId}/tasks/{taskId}/claim":    map[string]any{"post": map[string]string{"summary": "Atomically claim a shared team task"}},
			"/teams/{teamId}/tasks/{taskId}/complete": map[string]any{"post": map[string]string{"summary": "Complete an owned team task"}},
			"/teams/{teamId}/tasks/{taskId}/fail":     map[string]any{"post": map[string]string{"summary": "Mark an owned team task failed"}},
			"/sessions/{id}/browser/status":           map[string]any{"get": map[string]string{"summary": "Get headless browser availability and URL"}},
			"/sessions/{id}/browser/action":           map[string]any{"post": map[string]string{"summary": "Execute a controlled headless browser action"}},
			"/workspace/files":                     map[string]any{"get": map[string]string{"summary": "List workspace files (gitignore-aware)"}},
			"/workspace/files/create":              map[string]any{"post": map[string]string{"summary": "Create a file or directory inside the workspace"}},
			"/workspace/files/write":               map[string]any{"put": map[string]string{"summary": "Overwrite an existing file inside the workspace"}},
			"/workspace/files/rename":              map[string]any{"post": map[string]string{"summary": "Rename or move a path inside the workspace"}},
			"/workspace/files/delete":              map[string]any{"post": map[string]string{"summary": "Delete a file or directory inside the workspace"}},
			"/workspace/git/status":                map[string]any{"get": map[string]string{"summary": "Get workspace git status"}},
			"/mcp/servers":                         map[string]any{"get": map[string]string{"summary": "List configured MCP servers"}},
			"/mcp/reload":                          map[string]any{"post": map[string]string{"summary": "Reload MCP server configuration"}},
			"/mcp/servers/{name}":                  map[string]any{"put": map[string]string{"summary": "Create or update an MCP server"}, "delete": map[string]string{"summary": "Delete an MCP server"}},
			"/mcp/servers/{name}/test":             map[string]any{"post": map[string]string{"summary": "Test an MCP server connection"}},
			"/skills":                              map[string]any{"get": map[string]string{"summary": "List skills"}},
			"/skills/{name}":                       map[string]any{"put": map[string]string{"summary": "Create or update a skill"}, "delete": map[string]string{"summary": "Delete a skill"}},
			"/skills/enabled":                      map[string]any{"post": map[string]string{"summary": "Enable or disable a skill"}},
			"/attachments/validate":                map[string]any{"post": map[string]string{"summary": "Validate an attachment descriptor"}},
			"/sessions":                            map[string]any{"get": map[string]string{"summary": "List sessions"}, "post": map[string]string{"summary": "Create session"}},
			"/sessions/summary":                    map[string]any{"get": map[string]string{"summary": "List lightweight session summaries"}},
			"/sessions/summary/stream":             map[string]any{"get": map[string]string{"summary": "SSE stream of session summary updates"}},
			"/sessions/search":                     map[string]any{"get": map[string]string{"summary": "Full-text search across session messages and titles"}},
			"/sessions/{id}":                       map[string]any{"get": map[string]string{"summary": "Get session summary"}, "delete": map[string]string{"summary": "Delete session safely"}},
			"/sessions/{id}/archive":               map[string]any{"post": map[string]string{"summary": "Archive or unarchive session"}},
			"/worktrees":                           map[string]any{"get": map[string]string{"summary": "List managed session worktrees"}},
			"/sessions/{id}/worktree":              map[string]any{"get": map[string]string{"summary": "Get session worktree branch, dirty and ahead/behind status"}},
			"/sessions/{id}/worktree/remove":       map[string]any{"post": map[string]string{"summary": "Safely remove a session worktree"}},
			"/sessions/{id}/worktree/merge":        map[string]any{"post": map[string]string{"summary": "Merge a committed session worktree branch back into its base branch"}},
			"/sessions/{id}/git/commit":            map[string]any{"post": map[string]string{"summary": "Stage and commit selected workspace changes through the host"}},
			"/sessions/{id}/resume":                map[string]any{"post": map[string]string{"summary": "Recover interrupted state and restart kernel"}},
			"/sessions/{id}/fork":                  map[string]any{"post": map[string]string{"summary": "Fork session history into a new session"}},
			"/sessions/{id}/interrupt":             map[string]any{"post": map[string]string{"summary": "Cancel pending admitted inputs and active effects"}},
			"/sessions/{id}/rename":                map[string]any{"post": map[string]string{"summary": "Rename a session"}},
			"/sessions/{id}/mode":                  map[string]any{"post": map[string]string{"summary": "Set session preset, approval policy, or model route"}},
			"/sessions/{id}/export":                map[string]any{"get": map[string]string{"summary": "Export session log (jsonl, json, or otlp)"}},
			"/sessions/{id}/metrics":               map[string]any{"get": map[string]string{"summary": "Aggregate session metrics from event log"}},
			"/sessions/{id}/events":                map[string]any{"get": map[string]string{"summary": "Read events with optional after, before, and limit pagination"}},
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
			"/sessions/{id}/diff/revert-hunk":               map[string]any{"post": map[string]string{"summary": "Revert a single diff hunk through the host"}},
			"/sessions/{id}/control":                        map[string]any{"post": map[string]string{"summary": "Apply control input (mode.set, compact, revert)"}},
			"/sessions/{id}/controls/drain":                 map[string]any{"post": map[string]string{"summary": "Drain pending control inputs"}},
			"/sessions/{id}/jobs":                           map[string]any{"get": map[string]string{"summary": "List session background jobs"}},
			"/sessions/{id}/jobs/{jobId}/output":            map[string]any{"get": map[string]string{"summary": "Read background job output slice"}},
			"/sessions/{id}/jobs/{jobId}/output/stream":     map[string]any{"get": map[string]string{"summary": "SSE stream of background job output"}},
			"/sessions/{id}/jobs/{jobId}/input":             map[string]any{"post": map[string]string{"summary": "Write stdin data to background job"}},
			"/sessions/{id}/jobs/{jobId}/kill":              map[string]any{"post": map[string]string{"summary": "Kill background job"}},
			"/sessions/{id}/terminal":                       map[string]any{"post": map[string]string{"summary": "Create or reuse interactive PTY terminal for session"}},
			"/sessions/{id}/terminal/{tid}/stream":          map[string]any{"get": map[string]string{"summary": "SSE stream of interactive PTY terminal output"}},
			"/sessions/{id}/terminal/{tid}/input":           map[string]any{"post": map[string]string{"summary": "Write input bytes to interactive PTY terminal"}},
			"/sessions/{id}/terminal/{tid}/resize":          map[string]any{"post": map[string]string{"summary": "Resize interactive PTY terminal window"}},
			"/sessions/{id}/terminal/{tid}/kill":            map[string]any{"post": map[string]string{"summary": "Kill interactive PTY terminal"}},
			"/sessions/{id}/stream":                         map[string]any{"get": map[string]string{"summary": "SSE event stream"}},
			"/schedules":                                    map[string]any{"get": map[string]string{"summary": "List scheduled tasks"}, "post": map[string]string{"summary": "Create a scheduled task"}},
			"/schedules/{id}":                               map[string]any{"put": map[string]string{"summary": "Update a scheduled task"}, "patch": map[string]string{"summary": "Update a scheduled task"}, "delete": map[string]string{"summary": "Delete a scheduled task"}},
			"/schedules/{id}/run-now":                       map[string]any{"post": map[string]string{"summary": "Fire a scheduled task immediately"}},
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
		Worktree       bool     `json:"worktree"`
		WorktreeBase   string   `json:"worktreeBase"`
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
	var wt *WorktreeStatus
	if body.Worktree {
		if s.worktrees == nil {
			writeError(w, http.StatusServiceUnavailable, "WORKTREES_UNAVAILABLE", "worktree service is not configured")
			return
		}
		if len(roots) != 1 {
			writeError(w, http.StatusBadRequest, "INVALID_WORKTREE_ROOT", "worktree mode requires exactly one workspace root")
			return
		}
		if body.SessionID == "" {
			body.SessionID = newSessionID()
		}
		if _, exists, _ := s.store.GetSession(body.SessionID); exists {
			writeError(w, http.StatusConflict, "SESSION_EXISTS", "session already exists")
			return
		}
		st, err := s.worktrees.AddWorktree(body.SessionID, roots[0], body.WorktreeBase)
		if err != nil {
			writeWorktreeError(w, err)
			return
		}
		wt = &st
		roots = []string{st.Path}
	}
	ses, err := s.store.OpenSession(body.SessionID, roots, ehabi.NormalizeMode(body.Mode))
	if err != nil {
		if wt != nil {
			_ = s.worktrees.RemoveWorktree(body.SessionID, true)
		}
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
			if wt != nil {
				_ = s.worktrees.RemoveWorktree(ses.SessionID, true)
			}
			writeError(w, http.StatusInternalServerError, "KERNEL_START_FAILED", err.Error())
			return
		}
	}
	if wt != nil {
		writeJSON(w, http.StatusCreated, createSessionWorktreeResponse{SessionSummary: ses, Worktree: wt})
		return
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
		Archived        *bool `json:"archived"`
		CleanupWorktree bool  `json:"cleanupWorktree"`
		ForceWorktree   bool  `json:"forceWorktree"`
	}
	if !decodeJSONBody(w, r, 1<<20, &body, true) {
		return
	}
	archived := true
	if body.Archived != nil {
		archived = *body.Archived
	}
	if archived && body.CleanupWorktree && s.worktrees != nil {
		if err := s.worktrees.RemoveWorktree(r.PathValue("id"), body.ForceWorktree); err != nil && !isWorktreeNotFound(err) {
			writeWorktreeError(w, err)
			return
		}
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
	s.termMgr().CloseSession(sid)
	if q := r.URL.Query().Get("cleanupWorktree"); (q == "true" || q == "1") && s.worktrees != nil {
		force := r.URL.Query().Get("force") == "true" || r.URL.Query().Get("force") == "1"
		if err := s.worktrees.RemoveWorktree(sid, force); err != nil && !isWorktreeNotFound(err) {
			writeWorktreeError(w, err)
			return
		}
	}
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
	// upToSeq is a prefix cut of the parent's event log: the child replays the
	// parent's projection as of that seq. Truncation policy:
	//   - compaction/summary + replace surfaceOp + sourceEventSeqs are copied
	//     verbatim so the kernel's projection sees the same append/replace ops.
	//   - a summary is always logged after the events it replaces; a prefix cut
	//     therefore keeps either the whole replace range or none of it.
	//   - a cut between revert/staged and revert/committed keeps a lone staged
	//     event; that is harmless because only revert/committed hides events.
	//   - if a (crafted/foreign) summary's replace range starts inside the
	//     window but ends past it, the kernel would degrade Replace to Append
	//     and re-expose hidden messages; reject that cut with 409.
	// upToSeq == -1 is allowed and yields an empty copy (same as before).
	hasCut := body.UpToSeq != nil
	cut := 0
	if hasCut {
		cut = *body.UpToSeq
	}
	copied := make([]eventstore.EventInput, 0, len(events)+1)
	for _, ev := range events {
		if hasCut && ev.Seq > cut {
			break
		}
		copied = append(copied, eventstore.EventInput{
			Type:            ev.Type,
			Data:            json.RawMessage(ev.Data),
			Time:            ev.Time,
			Ignorable:       ev.Ignorable,
			SurfaceOp:       ev.SurfaceOp,
			SourceEventSeqs: ev.SourceEventSeqs,
		})
	}
	if hasCut {
		if seq, ok := forkCutSplitsReplaceRange(copied, cut); ok {
			writeError(w, http.StatusConflict, "FORK_CUT_CONFLICT",
				fmt.Sprintf("upToSeq %d splits compaction/summary replace range at seq %d; choose a cut before startSeq or at/after endSeq", cut, seq))
			return
		}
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

// forkCutSplitsReplaceRange reports whether truncating the event log at cut
// would leave a compaction/summary replace surfaceOp with a startSeq inside the
// copied window but an endSeq beyond it. The kernel's project_log falls back to
// SurfaceOp.Append when it cannot resolve the replace range, which would
// re-expose messages the compaction had hidden. Such a cut is ambiguous, so the
// fork is rejected instead of silently degrading the projection.
func forkCutSplitsReplaceRange(copied []eventstore.EventInput, cut int) (int, bool) {
	for _, in := range copied {
		if in.Type != "compaction/summary" || len(in.SurfaceOp) == 0 {
			continue
		}
		var op struct {
			Op       string `json:"op"`
			StartSeq *int   `json:"startSeq"`
			EndSeq   *int   `json:"endSeq"`
		}
		if err := json.Unmarshal(in.SurfaceOp, &op); err != nil || op.Op != "replace" {
			continue
		}
		if op.StartSeq == nil || op.EndSeq == nil {
			continue
		}
		if *op.StartSeq <= cut && cut < *op.EndSeq {
			return *op.EndSeq, true
		}
	}
	return 0, false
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
	if body.Thinking != "" && !provider.ValidThinkingMode(body.Thinking) {
		writeError(w, http.StatusBadRequest, "INVALID_THINKING", "thinking must be one of "+strings.Join(provider.ThinkingLevels(), ", "))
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
	redactedEvents := redactEventsForExport(events, s.token)
	format := strings.ToLower(strings.TrimSpace(r.URL.Query().Get("format")))
	if format == "otel" || format == "otlp" {
		writeJSON(w, http.StatusOK, buildOTLPTraces(ses, redactedEvents))
		return
	}
	if format == "" || format == "jsonl" {
		w.Header().Set("Content-Type", "application/x-ndjson; charset=utf-8")
		w.WriteHeader(http.StatusOK)
		enc := json.NewEncoder(w)
		_ = enc.Encode(map[string]any{"recordType": "session", "session": ses, "snapshots": snaps})
		for _, ev := range redactedEvents {
			_ = enc.Encode(ev)
		}
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"session": ses, "events": redactedEvents, "snapshots": snaps})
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
	var totalCost float64
	llmStartByEffect := map[string]int64{}
	// recordUsage aggregates tokens for the session while pricing this record
	// with the model that produced it. An empty modelRef uses the default model.
	recordUsage := func(u map[string]any, modelRef string) {
		var recInput, recOutput, recCache int64
		if v, ok := u["inputTokens"].(float64); ok {
			iv := int64(v)
			inputTokens += iv
			recInput = iv
			if iv > 0 {
				contextTokens = iv
			}
		}
		if v, ok := u["outputTokens"].(float64); ok {
			ov := int64(v)
			outputTokens += ov
			recOutput = ov
		}
		if v, ok := u["cacheReadTokens"].(float64); ok {
			cv := int64(v)
			cacheReadTokens += cv
			recCache = cv
		}
		if v, ok := u["durationMs"].(float64); ok && v > 0 {
			llmDurationMs += int64(v)
		}
		totalCost += s.estimateCostUSD(modelRef, recInput, recOutput, recCache)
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
				recordUsage(u, "")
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
				recordUsage(u, assistantMessageModelRef(data))
			}
		case "compaction/summary":
			usedModel, _ := data["usedModel"].(string)
			usage, _ := data["usage"].(map[string]any)
			if usage != nil {
				recordUsage(usage, usedModel)
			}
			llmDurationMs += compactionExtraDurationMs(data, usage)
		case "subagent/completed":
			usedModel, _ := data["usedModel"].(string)
			if u, ok := data["usage"].(map[string]any); ok {
				recordUsage(u, usedModel)
			}
			if d, ok := data["durationMs"].(float64); ok && d > 0 {
				llmDurationMs += int64(d)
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

// compactionExtraDurationMs returns top-level durationMs only when usage.durationMs
// is absent or non-positive, avoiding double counting across compaction/summary events.
func compactionExtraDurationMs(data, usage map[string]any) int64 {
	if usage != nil {
		if d, ok := usage["durationMs"].(float64); ok && d > 0 {
			return 0
		}
	}
	if d, ok := data["durationMs"].(float64); ok && d > 0 {
		return int64(d)
	}
	return 0
}

// assistantMessageModelRef resolves the model ref carried by an assistant/message
// event. It returns an empty string when the message records no model, so the
// caller falls back to the default model.
func assistantMessageModelRef(data map[string]any) string {
	message, _ := data["message"].(map[string]any)
	if message == nil {
		return ""
	}
	providerID, _ := message["provider"].(string)
	model, _ := message["model"].(string)
	providerID = strings.TrimSpace(providerID)
	model = strings.TrimSpace(model)
	if model == "" {
		return ""
	}
	// A model already qualified as provider/model is used as-is; otherwise the
	// message provider qualifies a bare model id.
	if strings.Contains(model, "/") {
		return model
	}
	if providerID != "" {
		return providerID + "/" + model
	}
	return model
}

// estimateCostUSD prices token usage with the pinned price table of the given
// model ref. An empty ref or unqualified model id resolves against the default
// model/provider; unknown models or missing pricing contribute zero.
func (s *Server) estimateCostUSD(modelRef string, inputTokens, outputTokens, cacheReadTokens int64) float64 {
	if s.providers == nil {
		return 0
	}
	raw := strings.TrimSpace(modelRef)
	if raw == "" {
		raw = s.providers.DefaultModel()
	}
	defaultProvider := "deepseek"
	if defModel := strings.TrimSpace(s.providers.DefaultModel()); defModel != "" {
		defaultProvider = provider.ParseModelRef(defModel, defaultProvider).ProviderID
	}
	parsed := provider.ParseModelRef(raw, defaultProvider)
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
	return (float64(uncached)*model.Pricing.InputPerMillion +
		float64(cacheReadTokens)*cacheRate +
		float64(outputTokens)*model.Pricing.OutputPerMillion) / 1_000_000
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
	q := r.URL.Query()
	after := -1
	if raw := q.Get("after"); raw != "" {
		n, err := strconv.Atoi(raw)
		if err != nil || n < -1 {
			writeError(w, http.StatusBadRequest, "INVALID_AFTER", "after must be integer >= -1")
			return
		}
		after = n
	}
	before := -1
	if raw := q.Get("before"); raw != "" {
		n, err := strconv.Atoi(raw)
		if err != nil || n < 0 {
			writeError(w, http.StatusBadRequest, "INVALID_BEFORE", "before must be integer >= 0")
			return
		}
		before = n
	}
	limit := 0
	if raw := q.Get("limit"); raw != "" {
		n, err := strconv.Atoi(raw)
		if err != nil || n < 1 || n > 1000 {
			writeError(w, http.StatusBadRequest, "INVALID_LIMIT", "limit must be an integer between 1 and 1000")
			return
		}
		limit = n
	}
	var events []eventstore.Event
	var hasMore bool
	var err error
	if before < 0 && limit == 0 {
		events, err = s.store.ReadAfter(sid, after)
	} else {
		events, hasMore, err = s.store.ReadPage(sid, after, before, limit)
	}
	if err != nil {
		writeError(w, http.StatusInternalServerError, "STORE_ERROR", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"events": events, "hasMore": hasMore})
}

func (s *Server) handleAdmitPrompt(w http.ResponseWriter, r *http.Request) {
	if !s.requireStore(w) {
		return
	}
	sid := r.PathValue("id")
	var body struct {
		Text           string                         `json:"text"`
		Delivery       string                         `json:"delivery"`
		IdempotencyKey string                         `json:"idempotencyKey"`
		Attachments    []extensions.AttachmentPayload `json:"attachments"`
	}
	limit := int64(4 << 20)
	if strings.Contains(r.Header.Get("Content-Type"), "json") {
		limit = maxAttachmentRequestBytes
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, limit)).Decode(&body); err != nil || strings.TrimSpace(body.Text) == "" {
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
	// Validate and store attachments BEFORE starting the kernel or admitting the
	// input so an invalid MIME/oversize payload fails closed with 400 and leaves
	// no state behind.
	attachmentRoots := ses.WorkspaceRoots
	if len(attachmentRoots) == 0 {
		attachmentRoots = s.defaultRoots
	}
	blocks, attachStatus, attachErr := s.prepareAttachments(body.Attachments, attachmentRoots)
	if attachErr != nil {
		code := "INVALID_ATTACHMENT"
		if attachStatus >= 500 {
			code = "ATTACHMENT_ERROR"
		}
		writeError(w, attachStatus, code, attachErr.Error())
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
	if len(blocks) > 0 {
		content["attachments"] = blocks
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
	if len(blocks) > 0 && in.AdmittedSeq != nil {
		for _, b := range blocks {
			if ab, ok := b.(attachmentBlock); ok {
				_ = s.store.RecordBlobRef(sid, *in.AdmittedSeq, ab.BlobHash, ab.SizeBytes, "attachment")
			}
		}
	}
	writeJSON(w, http.StatusAccepted, map[string]any{
		"inputId":     in.InputID,
		"delivery":    in.Delivery,
		"status":      in.Status,
		"admittedSeq": in.AdmittedSeq,
		"admittedAt":  in.AdmittedAt,
		"duplicate":   dup,
		"attachments": len(blocks),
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
	const deltaFlushWindow = 16 * time.Millisecond
	var pendingDelta streamDelta
	var deltaBuf strings.Builder
	hasPendingDelta := false
	deltaTimerActive := false
	deltaTimer := time.NewTimer(time.Hour)
	if !deltaTimer.Stop() {
		select {
		case <-deltaTimer.C:
		default:
		}
	}
	defer deltaTimer.Stop()
	stopDeltaTimer := func() {
		if !deltaTimerActive {
			return
		}
		if !deltaTimer.Stop() {
			select {
			case <-deltaTimer.C:
			default:
			}
		}
		deltaTimerActive = false
	}
	flushDelta := func() {
		stopDeltaTimer()
		if !hasPendingDelta {
			return
		}
		pendingDelta.Text = deltaBuf.String()
		deltaBuf.Reset()
		hasPendingDelta = false
		sendDelta(pendingDelta)
	}

	bufferDelta := func(d streamDelta) {
		if hasPendingDelta && (pendingDelta.Type != d.Type || pendingDelta.EffectID != d.EffectID) {
			flushDelta()
		}
		if !hasPendingDelta {
			pendingDelta = streamDelta{Type: d.Type, EffectID: d.EffectID}
			hasPendingDelta = true
			deltaTimer.Reset(deltaFlushWindow)
			deltaTimerActive = true
		}
		deltaBuf.WriteString(d.Text)
	}
	drainDeltas := func() {
		for {
			select {
			case d := <-deltaCh:
				bufferDelta(d)
			default:
				return
			}
		}
	}

	heartbeat := time.NewTicker(15 * time.Second)
	defer heartbeat.Stop()
	for {
		select {
		case <-r.Context().Done():
			drainDeltas()
			flushDelta()
			return
		case <-overflowed:
			drainDeltas()
			flushDelta()
			return
		case ev := <-liveCh:
			if ev.Seq > lastSeq {
				drainDeltas()
				flushDelta()
				lastSeq = ev.Seq
				send(ev)
			}
		case d := <-deltaCh:
			bufferDelta(d)
		case <-deltaTimer.C:
			deltaTimerActive = false
			flushDelta()
		case <-heartbeat.C:
			_, _ = fmt.Fprint(w, ": heartbeat\n\n")
			flusher.Flush()
		}
	}
}
