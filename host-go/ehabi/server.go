package ehabi

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"ruyi.local/host/blob"
	"ruyi.local/host/capability"
	"ruyi.local/host/eventstore"
	"ruyi.local/host/jobs"
	"ruyi.local/host/lsp"
	"ruyi.local/host/provider"
	"ruyi.local/host/snapshot"
)

const (
	ProtocolVersion      = "1"
	HostVersion          = "0.10.0"
	DefaultContextWindow = 128000
)

// NotifyFn sends an unsolicited JSON-RPC notification (e.g. $/stream) to the kernel.
type NotifyFn func(method string, params any)

// StreamDeltaFn broadcasts ephemeral LLM text/reasoning deltas to external UI observers.
type StreamDeltaFn func(sessionID, effectID, deltaType, text string)

type Options struct {
	Store                 *eventstore.Store
	Blobs                 *blob.Store
	Providers             *provider.Registry
	Snapshots             *snapshot.ShadowGit
	Jobs                  *jobs.Manager
	LSP                   *lsp.Manager
	MCP                   McpClient
	Mode                  string
	Fixtures              *FixtureStore
	PatchEnabled          bool
	WebfetchEnabled       bool
	WriteApprovalEnabled  bool
	WebSearchEndpoint     string
	VerifyCommand         string
	VerifyCommandResolver func() string
	AutoRestoreSnapshots  bool
	WorkspaceRoots        []string
	ContextWindow         int
	InitialModel          string
	TurnTokenBudget       uint64
	TurnTimeBudgetMs      uint64
	Notify                NotifyFn
	OnStream              StreamDeltaFn
}

type Server struct {
	store                 *eventstore.Store
	blobs                 *blob.Store
	providers             *provider.Registry
	snapshots             *snapshot.ShadowGit
	jobs                  *jobs.Manager
	lsp                   *lsp.Manager
	mcp                   McpClient
	mode                  string
	fixtures              *FixtureStore
	patchEnabled          bool
	webfetchEnabled       bool
	writeApprovalEnabled  bool
	webSearchEndpoint     string
	verifyCommand         string
	verifyCommandResolver func() string
	verifyTimeout         time.Duration
	verifyMaxOutput       int
	webFetchResolver      webFetchResolver
	webFetchDial          webFetchDialFunc
	autoRestoreSnapshots  bool
	verifier              *capability.Verifier
	roots                 []string
	contextWindow         int
	contextWindowOverride int
	initialModel          string
	turnTokenBudget       uint64
	turnTimeBudgetMs      uint64
	notify                NotifyFn
	onStream              StreamDeltaFn

	mu                sync.Mutex
	initialized       bool
	sessionID         string
	grantID           string
	activeCtx         map[string]context.CancelFunc
	pendingApprovals  map[string]*pendingApproval
	resolvedApprovals map[string]bool
	pendingQuestions  map[string]*pendingQuestion
	resolvedQuestions map[string]bool
	policyCache       policyFoldCache
	shellHome         string
	snapState         stepSnapshotState
	subagentMergeMu   sync.Mutex
	hookTimeout       time.Duration
	turnSourceKind    string
	stopHookStreak    int
	kernelPID         int
}

func (s *Server) setKernelPID(pid int) {
	s.mu.Lock()
	s.kernelPID = pid
	s.mu.Unlock()
}

// KernelPID returns the OS process id of the Blood kernel connected to this
// host server, or 0 when no kernel process is attached.
func (s *Server) KernelPID() int {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.kernelPID
}

type stepSnapshotState struct {
	turn         int
	step         int
	preOID       string
	uncontrolled bool
	dirtyPaths   map[string]struct{}
}

func (s *Server) resetStepSnapshot(turn, step int, preOID string) {
	s.mu.Lock()
	s.snapState = stepSnapshotState{
		turn:   turn,
		step:   step,
		preOID: preOID,
	}
	s.mu.Unlock()
}

func (s *Server) markStepDirtyPath(absPath string) {
	if len(s.roots) == 0 {
		return
	}
	rel, err := filepath.Rel(s.roots[0], absPath)
	s.mu.Lock()
	defer s.mu.Unlock()
	if err != nil || strings.HasPrefix(rel, "..") || filepath.IsAbs(rel) {
		s.snapState.uncontrolled = true
		return
	}
	if s.snapState.dirtyPaths == nil {
		s.snapState.dirtyPaths = map[string]struct{}{}
	}
	s.snapState.dirtyPaths[filepath.ToSlash(rel)] = struct{}{}
}

func (s *Server) markStepUncontrolled() {
	s.mu.Lock()
	s.snapState.uncontrolled = true
	s.mu.Unlock()
}

// sessionShellHome returns a lazily created ephemeral HOME/TMPDIR scoped to
// this server session so build caches stay warm across tool calls while
// remaining isolated from real host state and other sessions.
func (s *Server) sessionShellHome() (string, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.shellHome != "" {
		return s.shellHome, nil
	}
	dir, err := os.MkdirTemp("", "ruyi-go-session-home-*")
	if err != nil {
		return "", err
	}
	s.shellHome = dir
	return dir, nil
}

func NewServer(opts Options) *Server {
	roots := make([]string, 0, len(opts.WorkspaceRoots))
	for _, r := range opts.WorkspaceRoots {
		if real, err := filepath.EvalSymlinks(r); err == nil {
			roots = append(roots, real)
		} else if abs, err := filepath.Abs(r); err == nil {
			roots = append(roots, abs)
		} else {
			roots = append(roots, r)
		}
	}
	cw := opts.ContextWindow
	if cw <= 0 {
		cw = DefaultContextWindow
	}
	override := opts.ContextWindow
	if override < 0 {
		override = 0
	}
	return &Server{
		store:                 opts.Store,
		blobs:                 opts.Blobs,
		providers:             opts.Providers,
		snapshots:             opts.Snapshots,
		jobs:                  opts.Jobs,
		lsp:                   opts.LSP,
		mcp:                   opts.MCP,
		mode:                  NormalizeMode(opts.Mode),
		fixtures:              opts.Fixtures,
		patchEnabled:          opts.PatchEnabled,
		webfetchEnabled:       opts.WebfetchEnabled,
		writeApprovalEnabled:  opts.WriteApprovalEnabled,
		webSearchEndpoint:     opts.WebSearchEndpoint,
		verifyCommand:         strings.TrimSpace(opts.VerifyCommand),
		verifyCommandResolver: opts.VerifyCommandResolver,
		verifyTimeout:         verifyDefaultTimeout,
		verifyMaxOutput:       verifyDefaultMaxOutput,
		autoRestoreSnapshots:  opts.AutoRestoreSnapshots,
		verifier:              capability.NewVerifier(),
		roots:                 roots,
		contextWindow:         cw,
		contextWindowOverride: override,
		initialModel:          strings.TrimSpace(opts.InitialModel),
		turnTokenBudget:       opts.TurnTokenBudget,
		turnTimeBudgetMs:      opts.TurnTimeBudgetMs,
		notify:                opts.Notify,
		onStream:              opts.OnStream,
		activeCtx:             map[string]context.CancelFunc{},
		pendingApprovals:      map[string]*pendingApproval{},
		resolvedApprovals:     map[string]bool{},
		pendingQuestions:      map[string]*pendingQuestion{},
		resolvedQuestions:     map[string]bool{},
		hookTimeout:           defaultHookTimeout,
	}
}

// contextWindowForRoute resolves the active model's declared window. An
// explicit server override wins; otherwise the routed provider/model metadata
// is authoritative, with DefaultContextWindow only as the final fallback.
func (s *Server) contextWindowForRoute(route string) int {
	if s.contextWindowOverride > 0 {
		return s.contextWindowOverride
	}
	if s.providers != nil {
		ref := strings.TrimSpace(route)
		if ref == "" {
			ref = s.initialModel
		}
		if limit := s.providers.ContextLimit(ref); limit > 0 {
			return limit
		}
	}
	return s.contextWindow
}

func (s *Server) trackActive(parent context.Context, reqID json.RawMessage, effectID string) (context.Context, func()) {
	ctx, cancel := context.WithCancel(parent)
	keys := make([]string, 0, 2)
	if trimmed := strings.TrimSpace(string(reqID)); trimmed != "" && trimmed != "null" {
		keys = append(keys, "request:"+trimmed)
	}
	if effectID != "" {
		keys = append(keys, "effect:"+effectID, effectID)
	}
	s.mu.Lock()
	for _, k := range keys {
		s.activeCtx[k] = cancel
	}
	s.mu.Unlock()
	return ctx, func() {
		cancel()
		s.mu.Lock()
		for _, k := range keys {
			delete(s.activeCtx, k)
		}
		s.mu.Unlock()
	}
}

// CancelActive cancels all currently tracked in-flight requests/effects and returns how many unique entries were signalled.
func (s *Server) CancelActive() int {
	s.mu.Lock()
	if len(s.activeCtx) == 0 {
		s.mu.Unlock()
		return 0
	}
	toCancel := make([]context.CancelFunc, 0, len(s.activeCtx))
	for k, c := range s.activeCtx {
		toCancel = append(toCancel, c)
		delete(s.activeCtx, k)
	}
	s.mu.Unlock()
	for _, c := range toCancel {
		c()
	}
	return len(toCancel)
}

func (s *Server) SetNotify(fn NotifyFn) {
	s.mu.Lock()
	s.notify = fn
	s.mu.Unlock()
}

func (s *Server) emitStreamDelta(sessionID, effectID, deltaType, text string) {
	s.mu.Lock()
	fn := s.onStream
	s.mu.Unlock()
	if fn != nil && text != "" {
		fn(sessionID, effectID, deltaType, text)
	}
}

type rpcRequest struct {
	JSONRPC string          `json:"jsonrpc"`
	ID      json.RawMessage `json:"id"`
	Method  string          `json:"method"`
	Params  json.RawMessage `json:"params"`
}

type rpcError struct {
	Code    int    `json:"code"`
	Message string `json:"message"`
	Data    any    `json:"data,omitempty"`
}

type rpcResponse struct {
	JSONRPC string          `json:"jsonrpc"`
	ID      json.RawMessage `json:"id"`
	Result  any             `json:"result,omitempty"`
	Error   *rpcError       `json:"error,omitempty"`
}

func okResp(id json.RawMessage, result any) *rpcResponse {
	return &rpcResponse{JSONRPC: "2.0", ID: id, Result: result}
}

// toolError builds the standard tool result envelope for a failed tool call.
func toolError(id json.RawMessage, code, message string) *rpcResponse {
	return okResp(id, map[string]any{
		"ok":    false,
		"error": map[string]string{"code": code, "message": message},
	})
}

// toolFailure carries a tool error until the handler can attach the request id.
type toolFailure struct {
	code    string
	message string
}

func (f *toolFailure) response(id json.RawMessage) *rpcResponse {
	return toolError(id, f.code, f.message)
}

func errResp(id json.RawMessage, code int, msg string, data any) *rpcResponse {
	return &rpcResponse{JSONRPC: "2.0", ID: id, Error: &rpcError{Code: code, Message: msg, Data: data}}
}

func randomGrantID() string {
	var b [8]byte
	_, _ = rand.Read(b[:])
	return "grant_" + hex.EncodeToString(b[:])
}

// Handle processes a single raw JSON-RPC 2.0 frame and returns a response (nil for notifications).
func (s *Server) Handle(ctx context.Context, raw []byte) *rpcResponse {
	var req rpcRequest
	if err := json.Unmarshal(raw, &req); err != nil {
		return errResp(json.RawMessage("null"), -32700, "parse error", nil)
	}
	isNotif := len(req.ID) == 0
	if req.JSONRPC != "2.0" || req.Method == "" {
		if isNotif {
			return nil
		}
		return errResp(req.ID, -32600, "invalid JSON-RPC 2.0 request", nil)
	}

	if req.Method == "$/cancelRequest" {
		var p struct {
			EffectID  string          `json:"effectId"`
			ID        json.RawMessage `json:"id"`
			RequestID json.RawMessage `json:"requestId"`
		}
		_ = json.Unmarshal(req.Params, &p)
		s.mu.Lock()
		var toCancel []context.CancelFunc
		addKey := func(k string) {
			if c, ok := s.activeCtx[k]; ok {
				toCancel = append(toCancel, c)
				delete(s.activeCtx, k)
			}
		}
		if p.EffectID != "" {
			addKey("effect:" + p.EffectID)
			addKey(p.EffectID)
		}
		if trimmed := strings.TrimSpace(string(p.ID)); trimmed != "" && trimmed != "null" {
			addKey("request:" + trimmed)
		}
		if trimmed := strings.TrimSpace(string(p.RequestID)); trimmed != "" && trimmed != "null" {
			addKey("request:" + trimmed)
		}
		s.mu.Unlock()
		for _, c := range toCancel {
			c()
		}
		return nil
	}

	if req.Method == "ehabi.initialize" {
		resp := s.handleInitialize(req.ID, req.Params)
		if isNotif {
			return nil
		}
		return resp
	}

	s.mu.Lock()
	initDone := s.initialized
	sid := s.sessionID
	s.mu.Unlock()
	if !initDone {
		if isNotif {
			return nil
		}
		return errResp(req.ID, -32600, "ehabi.initialize must be the first request", map[string]string{"code": "NOT_INITIALIZED"})
	}

	var resp *rpcResponse
	switch req.Method {
	case "log.append":
		resp = s.handleLogAppend(req.ID, req.Params, sid)
	case "log.read":
		resp = s.handleLogRead(req.ID, req.Params, sid)
	case "clock.now":
		// Include the request id so repeated clock.now calls in one session do
		// not overwrite each other's fixture. Replay reproduces the same id
		// sequence, so each recorded timestamp stays addressable.
		key := effectFixtureKey("clock.now#"+string(req.ID), req.Params)
		if s.mode == ModeReplay {
			if rec, ok := s.fixtures.GetEffect(key); ok {
				resp = okResp(req.ID, rec)
			} else {
				resp = okResp(req.ID, map[string]any{"ok": false, "error": map[string]string{"code": "REPLAY_MISMATCH", "message": "no recorded clock.now outcome"}})
			}
		} else {
			res := map[string]any{"nowMs": time.Now().UnixMilli()}
			s.fixtures.RecordEffect(key, res)
			resp = okResp(req.ID, res)
		}
	case "policy.get":
		digest, preset, approval, rules := s.foldedPolicy(sid)
		route := s.policyRoute(sid)
		resp = okResp(req.ID, map[string]any{
			"policyDigest":  digest,
			"preset":        preset,
			"approval":      approval,
			"savedRules":    rules,
			"route":         route,
			"thinking":      s.policyThinking(sid),
			"contextWindow": s.contextWindowForRoute(route),
			"verifyEnabled": s.currentVerifyCommand() != "",
		})
	case "inbox.claim":
		resp = s.handleInboxClaim(ctx, req.ID, req.Params, sid)
	case "permission.ask":
		resp = s.handlePermissionAsk(ctx, req.ID, req.Params, sid)
	case "question.ask":
		resp = s.handleQuestionAsk(ctx, req.ID, req.Params, sid)
	case "snapshot.create":
		resp = s.handleSnapshotCreate(req.ID, req.Params, sid)
	case "snapshot.restore":
		resp = s.handleSnapshotRestore(req.ID, req.Params, sid)
	case "compact.summarize":
		resp = s.handleCompactSummarize(ctx, req.ID, req.Params)
	case "fs.read":
		resp = s.handleFsRead(req.ID, req.Params, sid)
	case "fs.write":
		resp = s.handleFsWrite(req.ID, req.Params, sid)
	case "fs.edit":
		resp = s.handleFsEdit(req.ID, req.Params, sid)
	case "fs.patch":
		resp = s.handleFsPatch(req.ID, req.Params, sid)
	case "lsp.query":
		resp = s.handleLspQuery(ctx, req.ID, req.Params, sid)
	case "mcp.list":
		resp = s.handleMcpList(req.ID)
	case "mcp.call":
		resp = s.handleMcpCall(ctx, req.ID, req.Params, sid)
	case "shell.exec":
		resp = s.handleShellExec(ctx, req.ID, req.Params, sid)
	case "llm.call":
		resp = s.handleLlmCall(ctx, req.ID, req.Params, sid)
	case "subagent.parallel":
		resp = s.handleSubagentParallel(ctx, req.ID, req.Params, sid)
	default:
		resp = errResp(req.ID, -32601, "unknown method: "+req.Method, nil)
	}
	if isNotif {
		return nil
	}
	return resp
}

func (s *Server) handleInitialize(id, rawParams json.RawMessage) *rpcResponse {
	var p struct {
		ProtocolVersion string   `json:"protocolVersion"`
		SessionID       string   `json:"sessionId"`
		Capabilities    []string `json:"capabilities"`
	}
	if err := json.Unmarshal(rawParams, &p); err != nil || p.SessionID == "" {
		return errResp(id, -32602, "ehabi.initialize requires sessionId", nil)
	}
	if p.ProtocolVersion != "" && p.ProtocolVersion != ProtocolVersion {
		return errResp(id, -32602, fmt.Sprintf("unsupported protocolVersion %q (host supports %s)", p.ProtocolVersion, ProtocolVersion), map[string]string{"code": "PROTOCOL_VERSION_MISMATCH"})
	}
	s.mu.Lock()
	if s.initialized {
		s.mu.Unlock()
		return errResp(id, -32600, "ehabi.initialize was already called", nil)
	}
	if s.store != nil {
		_, exists, err := s.store.GetSession(p.SessionID)
		if err != nil {
			s.mu.Unlock()
			return errResp(id, -32603, "failed to load session: "+err.Error(), map[string]string{"code": "STORE_ERROR"})
		}
		if !exists {
			if _, err := s.store.OpenSession(p.SessionID, s.roots, s.mode); err != nil {
				s.mu.Unlock()
				return errResp(id, -32603, "failed to open session: "+err.Error(), map[string]string{"code": "STORE_ERROR"})
			}
		} else if _, err := RecoverSessionWithOptions(s.store, p.SessionID, s.snapshots, RecoveryOptions{AutoRestoreSnapshots: s.autoRestoreSnapshots}); err != nil {
			s.mu.Unlock()
			return errResp(id, -32603, "session recovery failed: "+err.Error(), map[string]string{"code": "RECOVERY_ERROR"})
		}
	}
	s.initialized = true
	s.sessionID = p.SessionID
	s.grantID = randomGrantID()
	grant := s.grantID
	s.mu.Unlock()

	digest, preset, _, rules := s.foldedPolicy(p.SessionID)
	saved := make([]map[string]string, 0, len(rules))
	for _, r := range rules {
		saved = append(saved, map[string]string{"action": r.Action, "resource": r.Resource})
	}
	res := map[string]any{
		"ok":                   true,
		"protocolVersion":      ProtocolVersion,
		"hostVersion":          HostVersion,
		"sessionGrantId":       grant,
		"workspaceRoots":       s.roots,
		"policyDigest":         digest,
		"savedRules":           saved,
		"preset":               preset,
		"route":                s.policyRoute(p.SessionID),
		"contextWindow":        s.contextWindowForRoute(s.policyRoute(p.SessionID)),
		"patchEnabled":         s.patchEnabled,
		"webfetchEnabled":      s.webfetchEnabled,
		"verifyEnabled":        s.currentVerifyCommand() != "",
		"writeApprovalEnabled": s.writeApprovalEnabled,
		"lspEnabled":           s.lsp.HasServers(),
		"systemContext":        BuildSystemContext(firstRoot(s.roots)),
	}
	if mcpTools := s.listMcpTools(); len(mcpTools) > 0 {
		res["mcpTools"] = mcpTools
	}
	if s.turnTokenBudget > 0 {
		res["turnTokenBudget"] = s.turnTokenBudget
	}
	if s.turnTimeBudgetMs > 0 {
		res["turnTimeBudgetMs"] = s.turnTimeBudgetMs
	}
	return okResp(id, res)
}

func firstRoot(roots []string) string {
	if len(roots) == 0 {
		return ""
	}
	return roots[0]
}

func (s *Server) handleLogAppend(id, rawParams json.RawMessage, sessionID string) *rpcResponse {
	if s.store == nil {
		return errResp(id, -32603, "event store unavailable", map[string]string{"code": "EVENT_STORE_UNAVAILABLE"})
	}
	var p struct {
		SessionID string `json:"sessionId"`
		Events    []struct {
			Type            string          `json:"type"`
			Data            json.RawMessage `json:"data"`
			Time            int64           `json:"time"`
			Ignorable       bool            `json:"ignorable"`
			SurfaceOp       json.RawMessage `json:"surfaceOp"`
			SourceEventSeqs json.RawMessage `json:"sourceEventSeqs"`
		} `json:"events"`
	}
	if err := json.Unmarshal(rawParams, &p); err != nil || len(p.Events) == 0 {
		return errResp(id, -32602, "log.append requires non-empty events", nil)
	}
	if p.SessionID != "" && p.SessionID != sessionID {
		return errResp(id, -32602, "log.append sessionId does not match the initialized session", map[string]string{"code": "SESSION_MISMATCH"})
	}
	inputs := make([]eventstore.EventInput, 0, len(p.Events))
	for _, ev := range p.Events {
		if strings.TrimSpace(ev.Type) == "" {
			return errResp(id, -32602, "log.append event type must be non-empty", map[string]string{"code": "INVALID_EVENT"})
		}
		data := map[string]any{}
		if len(ev.Data) > 0 && string(ev.Data) != "null" {
			if err := json.Unmarshal(ev.Data, &data); err != nil || data == nil {
				return errResp(id, -32602, "log.append event data must be a JSON object", map[string]string{"code": "INVALID_EVENT"})
			}
		}
		if ev.Type == "user/message" {
			inputID, _ := data["inputId"].(string)
			if inputID == "" {
				if src, ok := data["source"].(map[string]any); ok {
					inputID, _ = src["inputId"].(string)
				}
			}
			if inputID != "" {
				if rec, found, err := s.store.GetInput(sessionID, inputID); err == nil && found {
					var content map[string]any
					if json.Unmarshal(rec.Content, &content) == nil {
						if dt, ok := content["displayText"].(string); ok && dt != "" {
							data["displayText"] = dt
						}
						if sk, ok := content["skill"].(string); ok && sk != "" {
							data["skill"] = sk
						}
					}
				}
			}
		}
		inputs = append(inputs, eventstore.EventInput{
			Type:            ev.Type,
			Data:            data,
			Time:            ev.Time,
			Ignorable:       ev.Ignorable,
			SurfaceOp:       ev.SurfaceOp,
			SourceEventSeqs: ev.SourceEventSeqs,
		})
	}
	appended, err := s.store.Append(sessionID, inputs)
	if err != nil {
		if errors.Is(err, eventstore.ErrSessionNotFound) {
			return errResp(id, -32602, "unknown session", map[string]string{"code": "SESSION_NOT_FOUND"})
		}
		return errResp(id, -32603, err.Error(), nil)
	}
	seqs := make([]int, len(appended))
	for i, ev := range appended {
		seqs[i] = ev.Seq
	}
	if s.mode != ModeDryRun && s.mode != ModeReplay {
		for i, ev := range appended {
			if ev.Type != "turn/end" {
				continue
			}
			data, ok := inputs[i].Data.(map[string]any)
			if !ok {
				continue
			}
			reason, _ := data["reason"].(string)
			if reason != "completed" {
				continue
			}
			stopHookActive := s.currentTurnSourceKind() == "stop-hook"
			blocked, out := s.runStopHooks(sessionID, turnUint64(data["turn"]), reason, stopHookActive)
			if !blocked {
				if stopHookActive {
					s.resetStopContinuation()
				}
				continue
			}
			if !s.allowStopContinuation(stopHookActive) {
				continue
			}
			text := strings.TrimSpace(out)
			if text == "" {
				text = "Stop hook requested continuation."
			}
			_, _, _ = s.store.AdmitInputWithSource(sessionID, "queue", "system", "", map[string]any{"text": text}, map[string]any{"kind": "stop-hook"})
		}
	}
	return okResp(id, map[string]any{"seqs": seqs})
}

func (s *Server) handleLogRead(id, rawParams json.RawMessage, sessionID string) *rpcResponse {
	if s.store == nil {
		return errResp(id, -32603, "event store unavailable", map[string]string{"code": "EVENT_STORE_UNAVAILABLE"})
	}
	var p struct {
		AfterSeq *int `json:"afterSeq"`
	}
	if len(rawParams) > 0 && string(rawParams) != "null" {
		if err := json.Unmarshal(rawParams, &p); err != nil {
			return errResp(id, -32602, "invalid log.read params", nil)
		}
	}
	after := -1
	if p.AfterSeq != nil {
		after = *p.AfterSeq
	}
	events, err := s.store.ReadAfter(sessionID, after)
	if err != nil {
		return errResp(id, -32603, err.Error(), nil)
	}
	return okResp(id, map[string]any{"events": events})
}

func (s *Server) handleInboxClaim(ctx context.Context, id, rawParams json.RawMessage, sessionID string) *rpcResponse {
	if s.store == nil {
		return errResp(id, -32603, "event store unavailable", nil)
	}
	var p struct {
		Boundary string `json:"boundary"`
		WaitMs   int    `json:"waitMs"`
		EffectID string `json:"effectId"`
	}
	_ = json.Unmarshal(rawParams, &p)
	if p.Boundary != "" && p.Boundary != "step" && p.Boundary != "idle" {
		return errResp(id, -32602, `boundary must be "step" or "idle"`, nil)
	}
	if p.WaitMs < 0 {
		p.WaitMs = 0
	}
	if p.WaitMs > 30000 {
		p.WaitMs = 30000
	}
	callCtx, cleanup := s.trackActive(ctx, id, p.EffectID)
	defer cleanup()

	peek := func() (map[string]any, bool) {
		items, err := s.store.ListInputs(sessionID, "admitted")
		if err != nil || len(items) == 0 {
			return nil, false
		}
		for _, item := range items {
			if p.Boundary == "step" && item.Delivery != "steer" {
				continue
			}
			var content map[string]any
			_ = json.Unmarshal(item.Content, &content)
			text, _ := content["text"].(string)
			inMap := map[string]any{
				"inputId":     item.InputID,
				"delivery":    item.Delivery,
				"kind":        item.Kind,
				"text":        text,
				"admittedSeq": item.AdmittedSeq,
			}
			if control, ok := content["control"].(string); ok && control != "" {
				inMap["control"] = control
			}
			if atts, ok := content["attachments"].([]any); ok && len(atts) > 0 {
				inMap["attachments"] = atts
			}
			if len(item.Source) > 0 {
				var src map[string]any
				if json.Unmarshal(item.Source, &src) == nil {
					if sk, ok := src["kind"].(string); ok && sk != "" {
						inMap["sourceKind"] = sk
					}
				}
			}
			return map[string]any{"input": inMap}, true
		}
		return nil, false
	}
	respond := func(res map[string]any) *rpcResponse {
		if p.Boundary != "step" {
			if input, ok := res["input"].(map[string]any); ok {
				kind, _ := input["sourceKind"].(string)
				s.noteClaimedInput(kind)
			}
		}
		return okResp(id, res)
	}

	if res, ok := peek(); ok {
		return respond(res)
	}
	if p.WaitMs == 0 {
		return okResp(id, map[string]any{})
	}
	deadline := time.NewTimer(time.Duration(p.WaitMs) * time.Millisecond)
	defer deadline.Stop()
	wake := make(chan struct{}, 1)
	unsub := s.store.OnEvent(func(evSID string, ev eventstore.Event) {
		if evSID == sessionID && ev.Type == "input/admitted" {
			select {
			case wake <- struct{}{}:
			default:
			}
		}
	})
	defer unsub()

	for {
		select {
		case <-callCtx.Done():
			return okResp(id, map[string]any{})
		case <-deadline.C:
			return okResp(id, map[string]any{})
		case <-wake:
			if res, ok := peek(); ok {
				return respond(res)
			}
		}
	}
}
