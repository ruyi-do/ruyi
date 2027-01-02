package httpapi

import (
	"crypto/subtle"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/url"
	"os"
	"strings"
	"sync"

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

const HostVersion = "0.12.0"

type Options struct {
	ClientToken       string
	Providers         *provider.Registry
	Blobs             *blob.Store
	Store             *eventstore.Store
	Jobs              *jobs.Manager
	Sessions          *ehabi.SessionManager
	Fixtures          *ehabi.FixtureStore
	Extensions        *extensions.Registry
	Snapshots         SnapshotService
	Worktrees         WorktreeService
	Git               GitService
	MCP               *mcpclient.Manager
	Schedules         *scheduler.Store
	Browser           *browser.Controller
	DefaultRoots      []string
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

	schedMu       sync.Mutex
	fireMu        sync.Mutex
	planApproveMu sync.Mutex

	otelMu            sync.Mutex
	otelLastExported  map[string]int
	otelHeaders       map[string]string
	otelWatermarkPath string

	summaryCacheMu sync.Mutex
	summaryCache   map[string]cachedSessionSummary

	metricsMu    sync.Mutex
	metricsCache map[string]*sessionMetricsState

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
		token:             opts.ClientToken,
		providers:         p,
		blobs:             opts.Blobs,
		store:             opts.Store,
		jobs:              opts.Jobs,
		sessions:          opts.Sessions,
		fixtures:          fixtures,
		extensions:        opts.Extensions,
		snapshots:         opts.Snapshots,
		worktrees:         opts.Worktrees,
		git:               opts.Git,
		mcp:               opts.MCP,
		schedules:         opts.Schedules,
		teams:             teamMgr,
		browser:           opts.Browser,
		defaultRoots:      append([]string(nil), opts.DefaultRoots...),
		otelHeaders:       cloneStringMap(opts.OTelHeaders),
		otelWatermarkPath: opts.OTelWatermarkPath,
		otelLastExported:  loadOTelWatermarks(opts.OTelWatermarkPath),
		mux:               http.NewServeMux(),
		summaryCache:      map[string]cachedSessionSummary{},
		metricsCache:      map[string]*sessionMetricsState{},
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
	s.mux.HandleFunc("GET /metrics", s.handleGlobalMetrics)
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
	s.mux.HandleFunc("GET /workspace/files/read", s.handleWorkspaceFileRead)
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
	s.mux.HandleFunc("GET /hooks", s.handleGetHooks)
	s.mux.HandleFunc("PUT /hooks", s.handlePutHooks)
	s.mux.HandleFunc("GET /subagents", s.handleListSubagents)
	s.mux.HandleFunc("PUT /subagents/{id}", s.handleSubagentPut)
	s.mux.HandleFunc("DELETE /subagents/{id}", s.handleSubagentDelete)
	s.mux.HandleFunc("GET /sessions/{id}/subagents", s.handleListSessionSubagents)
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
		"capabilities":    s.healthCapabilities(),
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
			"/health":           map[string]any{"get": map[string]string{"summary": "Health check"}},
			"/openapi.json":     map[string]any{"get": map[string]string{"summary": "OpenAPI 3.1 spec"}},
			"/providers":        map[string]any{"get": map[string]string{"summary": "List configured providers"}},
			"/providers/health": map[string]any{"get": map[string]string{"summary": "Get model routing config and circuit health"}},
			"/providers/reload": map[string]any{"post": map[string]string{"summary": "Reload provider keys from auth.json"}},
			"/providers/test":   map[string]any{"post": map[string]string{"summary": "Test a configured provider credential and model"}},
			"/providers/{id}": map[string]any{
				"put":    map[string]string{"summary": "Create or update a custom provider definition"},
				"delete": map[string]string{"summary": "Delete a custom provider definition"},
			},
			"/models":                      map[string]any{"get": map[string]string{"summary": "List provider/model entries"}},
			"/metrics":                     map[string]any{"get": map[string]string{"summary": "Aggregate metrics across all sessions"}},
			"/blobs":                       map[string]any{"get": map[string]string{"summary": "List stored blobs"}},
			"/blobs/gc":                    map[string]any{"post": map[string]string{"summary": "Garbage-collect unreferenced blobs"}},
			"/blobs/{hash}":                map[string]any{"get": map[string]string{"summary": "Fetch blob bytes"}},
			"/fixtures":                    map[string]any{"get": map[string]string{"summary": "Export recorded fixtures"}},
			"/fixtures/import":             map[string]any{"post": map[string]string{"summary": "Import recorded fixtures"}},
			"/extensions":                  map[string]any{"get": map[string]string{"summary": "List validated extension manifests (hook/skill runtime; tool/agent preview only)"}},
			"/extensions/{id}":             map[string]any{"put": map[string]string{"summary": "Create or update a user extension manifest"}, "delete": map[string]string{"summary": "Delete a user extension manifest"}},
			"/extensions/{id}/enabled":     map[string]any{"post": map[string]string{"summary": "Enable or disable a user extension manifest"}},
			"/hooks":                       map[string]any{"get": map[string]string{"summary": "List user lifecycle hook entries from hooks.json"}, "put": map[string]string{"summary": "Validate and replace user lifecycle hook entries in hooks.json"}},
			"/subagents":                   map[string]any{"get": map[string]string{"summary": "List subagent manifests with editable flag (host parallel runtime; built-in kernel subagent uses fixed template)"}},
			"/subagents/{id}":              map[string]any{"put": map[string]string{"summary": "Create or update a user subagent manifest"}, "delete": map[string]string{"summary": "Delete a user subagent manifest"}},
			"/sessions/{id}/subagents":     map[string]any{"get": map[string]string{"summary": "List session subagent runs projected from the event log"}},
			"/sessions/{id}/subagents/run": map[string]any{"post": map[string]string{"summary": "Run parallel subagents with isolated git worktrees"}},
			"/teams": map[string]any{
				"get":  map[string]string{"summary": "List agent teams"},
				"post": map[string]string{"summary": "Create an agent team"},
			},
			"/teams/{teamId}":         map[string]any{"get": map[string]string{"summary": "Get team state, members, messages, and tasks"}},
			"/teams/{teamId}/members": map[string]any{"post": map[string]string{"summary": "Add a session member to a team"}},
			"/teams/{teamId}/messages": map[string]any{
				"get":  map[string]string{"summary": "List cross-session team messages"},
				"post": map[string]string{"summary": "Send a cross-session team message"},
			},
			"/teams/{teamId}/tasks": map[string]any{
				"get":  map[string]string{"summary": "List shared team tasks"},
				"post": map[string]string{"summary": "Create a shared team task"},
			},
			"/teams/{teamId}/tasks/{taskId}/claim":          map[string]any{"post": map[string]string{"summary": "Atomically claim a shared team task"}},
			"/teams/{teamId}/tasks/{taskId}/complete":       map[string]any{"post": map[string]string{"summary": "Complete an owned team task"}},
			"/teams/{teamId}/tasks/{taskId}/fail":           map[string]any{"post": map[string]string{"summary": "Mark an owned team task failed"}},
			"/sessions/{id}/browser/status":                 map[string]any{"get": map[string]string{"summary": "Get headless browser availability and URL"}},
			"/sessions/{id}/browser/action":                 map[string]any{"post": map[string]string{"summary": "Execute a controlled headless browser action"}},
			"/workspace/files":                              map[string]any{"get": map[string]string{"summary": "List workspace files (gitignore-aware)"}},
			"/workspace/files/read":                         map[string]any{"get": map[string]string{"summary": "Read a text file inside the workspace (bounded)"}},
			"/workspace/files/create":                       map[string]any{"post": map[string]string{"summary": "Create a file or directory inside the workspace"}},
			"/workspace/files/write":                        map[string]any{"put": map[string]string{"summary": "Overwrite an existing file inside the workspace"}},
			"/workspace/files/rename":                       map[string]any{"post": map[string]string{"summary": "Rename or move a path inside the workspace"}},
			"/workspace/files/delete":                       map[string]any{"post": map[string]string{"summary": "Delete a file or directory inside the workspace"}},
			"/workspace/git/status":                         map[string]any{"get": map[string]string{"summary": "Get workspace git status"}},
			"/mcp/servers":                                  map[string]any{"get": map[string]string{"summary": "List configured MCP servers"}},
			"/mcp/reload":                                   map[string]any{"post": map[string]string{"summary": "Reload MCP server configuration"}},
			"/mcp/servers/{name}":                           map[string]any{"put": map[string]string{"summary": "Create or update an MCP server"}, "delete": map[string]string{"summary": "Delete an MCP server"}},
			"/mcp/servers/{name}/test":                      map[string]any{"post": map[string]string{"summary": "Test an MCP server connection"}},
			"/skills":                                       map[string]any{"get": map[string]string{"summary": "List skills"}},
			"/skills/{name}":                                map[string]any{"put": map[string]string{"summary": "Create or update a skill"}, "delete": map[string]string{"summary": "Delete a skill"}},
			"/skills/enabled":                               map[string]any{"post": map[string]string{"summary": "Enable or disable a skill"}},
			"/attachments/validate":                         map[string]any{"post": map[string]string{"summary": "Validate an attachment descriptor"}},
			"/sessions":                                     map[string]any{"get": map[string]string{"summary": "List sessions"}, "post": map[string]string{"summary": "Create session"}},
			"/sessions/summary":                             map[string]any{"get": map[string]string{"summary": "List lightweight session summaries"}},
			"/sessions/summary/stream":                      map[string]any{"get": map[string]string{"summary": "SSE stream of session summary updates"}},
			"/sessions/search":                              map[string]any{"get": map[string]string{"summary": "Paginated full-text search across session messages and titles with user/assistant/tool/title filters"}},
			"/sessions/{id}":                                map[string]any{"get": map[string]string{"summary": "Get session summary"}, "delete": map[string]string{"summary": "Delete session safely"}},
			"/sessions/{id}/archive":                        map[string]any{"post": map[string]string{"summary": "Archive or unarchive session"}},
			"/worktrees":                                    map[string]any{"get": map[string]string{"summary": "List managed session worktrees"}},
			"/sessions/{id}/worktree":                       map[string]any{"get": map[string]string{"summary": "Get session worktree branch, dirty and ahead/behind status"}},
			"/sessions/{id}/worktree/remove":                map[string]any{"post": map[string]string{"summary": "Safely remove a session worktree"}},
			"/sessions/{id}/worktree/merge":                 map[string]any{"post": map[string]string{"summary": "Merge a committed session worktree branch back into its base branch"}},
			"/sessions/{id}/git/commit":                     map[string]any{"post": map[string]string{"summary": "Stage and commit selected workspace changes through the host"}},
			"/sessions/{id}/resume":                         map[string]any{"post": map[string]string{"summary": "Recover interrupted state and restart kernel"}},
			"/sessions/{id}/fork":                           map[string]any{"post": map[string]string{"summary": "Fork session history into a new session"}},
			"/sessions/{id}/interrupt":                      map[string]any{"post": map[string]string{"summary": "Cancel pending admitted inputs and active effects"}},
			"/sessions/{id}/rename":                         map[string]any{"post": map[string]string{"summary": "Rename a session"}},
			"/sessions/{id}/mode":                           map[string]any{"post": map[string]string{"summary": "Set session preset, approval policy, or model route"}},
			"/sessions/{id}/export":                         map[string]any{"get": map[string]string{"summary": "Export session log (jsonl, json, or otlp)"}},
			"/sessions/{id}/metrics":                        map[string]any{"get": map[string]string{"summary": "Aggregate session metrics from event log"}},
			"/sessions/{id}/events":                         map[string]any{"get": map[string]string{"summary": "Read events with optional after, before, and limit pagination"}},
			"/sessions/{id}/prompt":                         map[string]any{"post": map[string]string{"summary": "Admit prompt into durable inbox"}},
			"/sessions/{id}/inputs":                         map[string]any{"get": map[string]string{"summary": "List inbox inputs"}},
			"/sessions/{id}/policy":                         map[string]any{"get": map[string]string{"summary": "Get folded policy snapshot and digest"}},
			"/sessions/{id}/rules/{ruleId}/remove":          map[string]any{"post": map[string]string{"summary": "Remove a saved permission rule"}},
			"/sessions/{id}/approvals":                      map[string]any{"get": map[string]string{"summary": "List pending approvals"}},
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
			"/sessions/{id}/control":                        map[string]any{"post": map[string]string{"summary": "Apply control input (mode.set, compact, revert, goal.clear, goal.pause, goal.resume, plan.approve)"}},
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

func (s *Server) requireStore(w http.ResponseWriter) bool {
	if s.store == nil {
		writeError(w, http.StatusServiceUnavailable, "STORE_UNAVAILABLE", "event store not configured")
		return false
	}
	return true
}

func (s *Server) requireSession(w http.ResponseWriter, sid string) (eventstore.SessionSummary, bool) {
	if !s.requireStore(w) {
		return eventstore.SessionSummary{}, false
	}
	if strings.HasPrefix(sid, teams.TeamSessionPrefix) {
		writeError(w, http.StatusNotFound, "SESSION_NOT_FOUND", "unknown session")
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
