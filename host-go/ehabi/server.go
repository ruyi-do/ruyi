package ehabi

import (
	"bytes"
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"syscall"
	"time"

	"ruyi.local/host/adapter"
	"ruyi.local/host/capability"
	"ruyi.local/host/eventstore"
	"ruyi.local/host/executil"
	"ruyi.local/host/jobs"
	"ruyi.local/host/lsp"
	"ruyi.local/host/provider"
	"ruyi.local/host/snapshot"
	"ruyi.local/host/workspace"
)

const (
	ProtocolVersion      = "1"
	HostVersion          = "0.1.1"
	DefaultContextWindow = 128000
)

// NotifyFn sends an unsolicited JSON-RPC notification (e.g. $/stream) to the kernel.
type NotifyFn func(method string, params any)

type Options struct {
	Store          *eventstore.Store
	Providers      *provider.Registry
	Snapshots      *snapshot.ShadowGit
	Jobs           *jobs.Manager
	LSP            *lsp.Manager
	PatchEnabled   bool
	WorkspaceRoots []string
	ContextWindow  int
	Notify         NotifyFn
}

type Server struct {
	store         *eventstore.Store
	providers     *provider.Registry
	snapshots     *snapshot.ShadowGit
	jobs          *jobs.Manager
	lsp           *lsp.Manager
	patchEnabled  bool
	verifier      *capability.Verifier
	roots         []string
	contextWindow int
	notify        NotifyFn

	mu                sync.Mutex
	initialized       bool
	sessionID         string
	grantID           string
	activeCtx         map[string]context.CancelFunc
	pendingApprovals  map[string]*pendingApproval
	resolvedApprovals map[string]bool
	pendingQuestions  map[string]*pendingQuestion
	resolvedQuestions map[string]bool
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
	return &Server{
		store:             opts.Store,
		providers:         opts.Providers,
		snapshots:         opts.Snapshots,
		jobs:              opts.Jobs,
		lsp:               opts.LSP,
		patchEnabled:      opts.PatchEnabled,
		verifier:          capability.NewVerifier(),
		roots:             roots,
		contextWindow:     cw,
		notify:            opts.Notify,
		activeCtx:         map[string]context.CancelFunc{},
		pendingApprovals:  map[string]*pendingApproval{},
		resolvedApprovals: map[string]bool{},
		pendingQuestions:  map[string]*pendingQuestion{},
		resolvedQuestions: map[string]bool{},
	}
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

func (s *Server) SetNotify(fn NotifyFn) {
	s.mu.Lock()
	s.notify = fn
	s.mu.Unlock()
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

func errResp(id json.RawMessage, code int, msg string, data any) *rpcResponse {
	return &rpcResponse{JSONRPC: "2.0", ID: id, Error: &rpcError{Code: code, Message: msg, Data: data}}
}

func randomGrantID() string {
	var b [8]byte
	_, _ = rand.Read(b[:])
	return "grant_" + hex.EncodeToString(b[:])
}

// PolicyRule field order MUST stay alphabetically sorted (action, resource, ruleId)
// to match RFC 8785 canonical JSON in protocol/src/policy.ts.
type PolicyRule struct {
	Action   string `json:"action"`
	Resource string `json:"resource"`
	RuleID   string `json:"ruleId,omitempty"`
}

func FoldPolicy(store *eventstore.Store, sessionID string, workspaceRoots []string) (digest, preset, approval string, rules []PolicyRule) {
	approval = "ask"
	preset = "build"
	rulesMap := map[string]PolicyRule{}
	roots := append([]string(nil), workspaceRoots...)
	sort.Strings(roots)

	if store != nil && sessionID != "" {
		events, err := store.ReadAfter(sessionID, -1)
		if err == nil {
			for _, ev := range events {
				var data map[string]any
				if err := json.Unmarshal(ev.Data, &data); err != nil {
					continue
				}
				switch ev.Type {
				case "policy/set":
					k, _ := data["key"].(string)
					if k == "preset" {
						if v, ok := data["value"].(string); ok && v != "" {
							preset = v
						}
					} else if k == "approval" {
						if v, ok := data["value"].(string); ok && (v == "ask" || v == "never") {
							approval = v
						}
					} else if k == "workspace-roots" {
						if rawList, ok := data["value"].([]any); ok {
							next := make([]string, 0, len(rawList))
							allValid := true
							for _, item := range rawList {
								s, ok := item.(string)
								if !ok || s == "" {
									allValid = false
									break
								}
								next = append(next, s)
							}
							if allValid {
								sort.Strings(next)
								roots = next
							}
						}
					}
				case "permission/rule-added":
					rid, _ := data["ruleId"].(string)
					act, _ := data["action"].(string)
					res, _ := data["resource"].(string)
					if rid != "" && act != "" && res != "" {
						rulesMap[rid] = PolicyRule{Action: act, Resource: res, RuleID: rid}
					}
				case "permission/rule-removed":
					if rid, ok := data["ruleId"].(string); ok {
						delete(rulesMap, rid)
					}
				}
			}
		}
	}

	keys := make([]string, 0, len(rulesMap))
	for k := range rulesMap {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	rules = make([]PolicyRule, 0, len(keys))
	for _, k := range keys {
		rules = append(rules, rulesMap[k])
	}
	// Deterministic SHA-256 digest matching RFC 8785 canonical JSON (no HTML escaping).
	snap := map[string]any{
		"approval":       approval,
		"preset":         preset,
		"rules":          []any{},
		"savedRules":     rules,
		"workspaceRoots": roots,
	}
	raw, _ := marshalNoEscapeHTML(snap)
	sum := sha256.Sum256(raw)
	digest = hex.EncodeToString(sum[:])
	return
}

// marshalNoEscapeHTML matches JS JSON.stringify behavior for <, >, & characters.
func marshalNoEscapeHTML(v any) ([]byte, error) {
	var buf bytes.Buffer
	enc := json.NewEncoder(&buf)
	enc.SetEscapeHTML(false)
	if err := enc.Encode(v); err != nil {
		return nil, err
	}
	return bytes.TrimSuffix(buf.Bytes(), []byte("\n")), nil
}

func (s *Server) foldedPolicy(sessionID string) (digest, preset, approval string, rules []PolicyRule) {
	return FoldPolicy(s.store, sessionID, s.roots)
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
	case "clock.now":
		resp = okResp(req.ID, map[string]any{"nowMs": time.Now().UnixMilli()})
	case "policy.get":
		digest, preset, approval, rules := s.foldedPolicy(sid)
		resp = okResp(req.ID, map[string]any{
			"policyDigest": digest,
			"preset":       preset,
			"approval":     approval,
			"savedRules":   rules,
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
	case "shell.exec":
		resp = s.handleShellExec(ctx, req.ID, req.Params, sid)
	case "llm.call":
		resp = s.handleLlmCall(ctx, req.ID, req.Params, sid)
	default:
		resp = errResp(req.ID, -32601, "unknown method: "+req.Method, nil)
	}
	if isNotif {
		return nil
	}
	return resp
}

func (s *Server) handleInitialize(id, rawParams json.RawMessage) *rpcResponse {
	s.mu.Lock()
	if s.initialized {
		s.mu.Unlock()
		return errResp(id, -32600, "ehabi.initialize was already called", nil)
	}
	var p struct {
		ProtocolVersion string   `json:"protocolVersion"`
		SessionID       string   `json:"sessionId"`
		Capabilities    []string `json:"capabilities"`
	}
	if err := json.Unmarshal(rawParams, &p); err != nil || p.SessionID == "" {
		s.mu.Unlock()
		return errResp(id, -32602, "ehabi.initialize requires sessionId", nil)
	}
	if s.store != nil {
		if _, exists, _ := s.store.GetSession(p.SessionID); !exists {
			_, _ = s.store.OpenSession(p.SessionID, s.roots, "real")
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
	return okResp(id, map[string]any{
		"ok":              true,
		"protocolVersion": ProtocolVersion,
		"hostVersion":     HostVersion,
		"sessionGrantId":  grant,
		"workspaceRoots":  s.roots,
		"policyDigest":    digest,
		"savedRules":      saved,
		"preset":          preset,
		"contextWindow":   s.contextWindow,
		"patchEnabled":    s.patchEnabled,
		"lspEnabled":      s.lsp.HasServers(),
	})
}

func (s *Server) handleLogAppend(id, rawParams json.RawMessage, sessionID string) *rpcResponse {
	if s.store == nil {
		return errResp(id, -32603, "event store unavailable", map[string]string{"code": "EVENT_STORE_UNAVAILABLE"})
	}
	var p struct {
		SessionID string `json:"sessionId"`
		Events    []struct {
			Type string          `json:"type"`
			Data json.RawMessage `json:"data"`
			Time int64           `json:"time"`
		} `json:"events"`
	}
	if err := json.Unmarshal(rawParams, &p); err != nil || len(p.Events) == 0 {
		return errResp(id, -32602, "log.append requires non-empty events", nil)
	}
	target := sessionID
	if p.SessionID != "" {
		target = p.SessionID
	}
	inputs := make([]eventstore.EventInput, 0, len(p.Events))
	for _, ev := range p.Events {
		var data any = map[string]any{}
		if len(ev.Data) > 0 {
			_ = json.Unmarshal(ev.Data, &data)
		}
		inputs = append(inputs, eventstore.EventInput{Type: ev.Type, Data: data, Time: ev.Time})
	}
	appended, err := s.store.Append(target, inputs)
	if err != nil {
		return errResp(id, -32603, err.Error(), nil)
	}
	seqs := make([]int, len(appended))
	for i, ev := range appended {
		seqs[i] = ev.Seq
	}
	return okResp(id, map[string]any{"seqs": seqs})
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

	if res, ok := peek(); ok {
		return okResp(id, res)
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
				return okResp(id, res)
			}
		}
	}
}

func (s *Server) handleFsRead(id, rawParams json.RawMessage, sessionID string) *rpcResponse {
	var p struct {
		Path  string            `json:"path"`
		Token *capability.Token `json:"token"`
	}
	if err := json.Unmarshal(rawParams, &p); err != nil || p.Path == "" {
		return errResp(id, -32602, "fs.read requires path", nil)
	}
	resolved, err := workspace.ResolvePath(s.roots, p.Path, false)
	if err != nil {
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": "PATH_DENIED", "message": err.Error()}})
	}
	digest, _, _, _ := s.foldedPolicy(sessionID)
	if err := s.verifier.VerifyAndConsume(capability.Expectation{
		SessionID: sessionID, EffectKind: "FsRead", Op: "read", Resource: resolved, Write: false, PolicyDigest: digest,
	}, p.Token); err != nil {
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": "CAPABILITY_DENIED", "message": err.Error()}})
	}
	data, err := os.ReadFile(resolved)
	if err != nil {
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": "NOT_FOUND", "message": err.Error()}})
	}
	return okResp(id, map[string]any{"ok": true, "path": resolved, "content": string(data), "size": len(data)})
}

func (s *Server) handleFsWrite(id, rawParams json.RawMessage, sessionID string) *rpcResponse {
	var p struct {
		Path    string            `json:"path"`
		Content string            `json:"content"`
		Token   *capability.Token `json:"token"`
	}
	if err := json.Unmarshal(rawParams, &p); err != nil || p.Path == "" {
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": "INVALID_ARGS", "message": "fs.write requires path and content"}})
	}
	resolved, err := workspace.ResolvePath(s.roots, p.Path, true)
	if err != nil {
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": "PATH_DENIED", "message": err.Error()}})
	}
	digest, _, _, _ := s.foldedPolicy(sessionID)
	if err := s.verifier.VerifyAndConsume(capability.Expectation{
		SessionID: sessionID, EffectKind: "FsWrite", Op: "write", Resource: resolved, Write: true, PolicyDigest: digest,
	}, p.Token); err != nil {
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": "CAPABILITY_DENIED", "message": err.Error()}})
	}
	if err := workspace.AtomicWrite(resolved, []byte(p.Content), 0o644); err != nil {
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": "IO_ERROR", "message": err.Error()}})
	}
	return okResp(id, map[string]any{
		"ok":          true,
		"path":        resolved,
		"size":        len(p.Content),
		"contentHash": workspace.SHA256Text(p.Content),
	})
}

func (s *Server) handleFsEdit(id, rawParams json.RawMessage, sessionID string) *rpcResponse {
	var p struct {
		Path       string            `json:"path"`
		OldString  string            `json:"oldString"`
		NewString  string            `json:"newString"`
		ReplaceAll bool              `json:"replaceAll"`
		Token      *capability.Token `json:"token"`
	}
	if err := json.Unmarshal(rawParams, &p); err != nil || p.Path == "" || p.OldString == "" {
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": "INVALID_ARGS", "message": "fs.edit requires path and oldString"}})
	}
	resolved, err := workspace.ResolvePath(s.roots, p.Path, false)
	if err != nil {
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": "PATH_DENIED", "message": err.Error()}})
	}
	digest, _, _, _ := s.foldedPolicy(sessionID)
	if err := s.verifier.VerifyAndConsume(capability.Expectation{
		SessionID: sessionID, EffectKind: "FsWrite", Op: "edit", Resource: resolved, Write: true, PolicyDigest: digest,
	}, p.Token); err != nil {
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": "CAPABILITY_DENIED", "message": err.Error()}})
	}
	origBytes, err := os.ReadFile(resolved)
	if err != nil {
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": "NOT_FOUND", "message": err.Error()}})
	}
	orig := string(origBytes)
	count := strings.Count(orig, p.OldString)
	if count == 0 {
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": "EDIT_NOT_FOUND", "message": "oldString not found in file"}})
	}
	if count > 1 && !p.ReplaceAll {
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": "EDIT_AMBIGUOUS", "message": "oldString matched multiple locations"}})
	}
	next := strings.Replace(orig, p.OldString, p.NewString, 1)
	replacements := 1
	if p.ReplaceAll {
		next = strings.ReplaceAll(orig, p.OldString, p.NewString)
		replacements = count
	}
	if err := workspace.AtomicWrite(resolved, []byte(next), 0o644); err != nil {
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": "IO_ERROR", "message": err.Error()}})
	}
	return okResp(id, map[string]any{
		"ok":           true,
		"path":         resolved,
		"size":         len(next),
		"replacements": replacements,
		"contentHash":  workspace.SHA256Text(next),
	})
}

func (s *Server) handleShellExec(ctx context.Context, id, rawParams json.RawMessage, sessionID string) *rpcResponse {
	var p struct {
		Command    string            `json:"command"`
		Workdir    string            `json:"workdir"`
		TimeoutMs  int               `json:"timeoutMs"`
		Background bool              `json:"background"`
		CallID     string            `json:"callId"`
		EffectID   string            `json:"effectId"`
		Token      *capability.Token `json:"token"`
	}
	if err := json.Unmarshal(rawParams, &p); err != nil || p.Command == "" {
		return okResp(id, map[string]any{"ok": false, "exitCode": -1, "timedOut": false, "stdout": "", "stderr": "", "truncated": false})
	}
	digest, _, _, _ := s.foldedPolicy(sessionID)
	if err := s.verifier.VerifyAndConsume(capability.Expectation{
		SessionID: sessionID, EffectKind: "ShellExec", Op: "exec", Resource: p.Command, Write: true, PolicyDigest: digest,
	}, p.Token); err != nil {
		return okResp(id, map[string]any{
			"ok": false, "exitCode": -1, "timedOut": false, "stdout": "", "stderr": err.Error(), "truncated": false,
			"error": map[string]string{"code": "CAPABILITY_DENIED", "message": err.Error()},
		})
	}
	workdir := s.roots[0]
	if p.Workdir != "" {
		if resolved, err := workspace.ResolvePath(s.roots, p.Workdir, false); err == nil {
			workdir = resolved
		}
	}
	if p.Background {
		if s.jobs == nil || sessionID == "" {
			return okResp(id, map[string]any{
				"ok": false, "exitCode": -1, "timedOut": false, "stdout": "", "stderr": "background jobs unavailable", "truncated": false,
				"error": map[string]string{"code": "BACKGROUND_UNAVAILABLE", "message": "background jobs manager is not configured"},
			})
		}
		if s.jobs.ActiveCount(sessionID) >= jobs.MaxJobsPerSession {
			return okResp(id, map[string]any{
				"ok": false, "exitCode": -1, "timedOut": false, "stdout": "", "stderr": "job limit exceeded", "truncated": false,
				"error": map[string]string{"code": "JOB_LIMIT", "message": fmt.Sprintf("session already has %d active background jobs", jobs.MaxJobsPerSession)},
			})
		}
		shellHome, err := os.MkdirTemp("", "ruyi-go-job-home-*")
		if err != nil {
			return okResp(id, map[string]any{
				"ok": false, "exitCode": -1, "timedOut": false, "stdout": "", "stderr": err.Error(), "truncated": false,
				"error": map[string]string{"code": "SANDBOX_UNAVAILABLE", "message": err.Error()},
			})
		}
		timeout := time.Duration(p.TimeoutMs) * time.Millisecond
		if timeout <= 0 {
			timeout = 30 * time.Minute
		}
		jobCtx, cancelJob := context.WithTimeout(context.Background(), timeout)
		cmd, err := executil.BuildSandboxCmd(jobCtx, s.roots, workdir, p.Command, shellHome)
		if err != nil {
			cancelJob()
			_ = os.RemoveAll(shellHome)
			return okResp(id, map[string]any{
				"ok": false, "exitCode": -1, "timedOut": false, "stdout": "", "stderr": err.Error(), "truncated": false,
				"error": map[string]string{"code": "SANDBOX_UNAVAILABLE", "message": err.Error()},
			})
		}
		stdinPipe, _ := cmd.StdinPipe()
		stdoutPipe, _ := cmd.StdoutPipe()
		stderrPipe, _ := cmd.StderrPipe()
		if err := cmd.Start(); err != nil {
			cancelJob()
			_ = os.RemoveAll(shellHome)
			return okResp(id, map[string]any{
				"ok": false, "exitCode": -1, "timedOut": false, "stdout": "", "stderr": err.Error(), "truncated": false,
				"error": map[string]string{"code": "SPAWN_FAILED", "message": err.Error()},
			})
		}
		jobID := randomBrokerID("job")
		job, err := s.jobs.Register(jobID, sessionID, "shell", cmd.Process.Pid, stdinPipe)
		if err != nil {
			executil.KillGroup(cmd.Process.Pid, syscall.SIGKILL)
			_ = cmd.Wait()
			cancelJob()
			_ = os.RemoveAll(shellHome)
			return okResp(id, map[string]any{
				"ok": false, "exitCode": -1, "timedOut": false, "stdout": "", "stderr": err.Error(), "truncated": false,
				"error": map[string]string{"code": "JOB_LIMIT", "message": err.Error()},
			})
		}
		if p.CallID != "" {
			job.SetCallID(p.CallID)
		}
		go func() {
			defer cancelJob()
			defer os.RemoveAll(shellHome)
			var pipeWg sync.WaitGroup
			drain := func(r io.Reader) {
				defer pipeWg.Done()
				if r == nil {
					return
				}
				buf := make([]byte, 8192)
				for {
					n, rErr := r.Read(buf)
					if n > 0 {
						job.AppendOutput(buf[:n], jobs.MaxOutputBytes)
					}
					if rErr != nil {
						return
					}
				}
			}
			pipeWg.Add(2)
			go drain(stdoutPipe)
			go drain(stderrPipe)
			waitErr := cmd.Wait()
			if jobCtx.Err() == context.DeadlineExceeded && cmd.Process != nil {
				executil.KillGroup(cmd.Process.Pid, syscall.SIGKILL)
			}
			pipeWg.Wait()
			exitCode := 0
			if waitErr != nil {
				if ee, ok := waitErr.(*exec.ExitError); ok {
					exitCode = ee.ExitCode()
				} else {
					exitCode = -1
				}
			}
			if jobCtx.Err() == context.DeadlineExceeded {
				s.jobs.MarkTimedOut(jobID, exitCode)
			} else {
				s.jobs.MarkDone(jobID, exitCode)
			}
		}()
		return okResp(id, map[string]any{
			"ok":        true,
			"exitCode":  0,
			"timedOut":  false,
			"stdout":    "started background job " + jobID,
			"stderr":    "",
			"truncated": false,
			"jobId":     jobID,
		})
	}
	callCtx, cleanup := s.trackActive(ctx, id, p.EffectID)
	defer cleanup()

	timeout := time.Duration(p.TimeoutMs) * time.Millisecond
	if timeout <= 0 {
		timeout = 120 * time.Second
	}
	res, err := executil.RunSandboxed(callCtx, s.roots, workdir, p.Command, timeout, executil.DefaultMaxOutput)
	if err != nil {
		return okResp(id, map[string]any{
			"ok": false, "exitCode": -1, "timedOut": false, "stdout": "", "stderr": err.Error(), "truncated": false,
			"error": map[string]string{"code": "SANDBOX_UNAVAILABLE", "message": err.Error()},
		})
	}
	return okResp(id, res)
}

func (s *Server) handleLlmCall(ctx context.Context, id, rawParams json.RawMessage, sessionID string) *rpcResponse {
	var p struct {
		EffectID string            `json:"effectId"`
		Token    *capability.Token `json:"token"`
		Request  struct {
			Config struct {
				Model        string `json:"model"`
				ThinkingMode string `json:"thinkingMode"`
			} `json:"config"`
			Messages []adapter.Message `json:"messages"`
			Tools    []struct {
				Name        string `json:"name"`
				Description string `json:"description"`
				Parameters  any    `json:"parameters"`
			} `json:"tools"`
		} `json:"request"`
	}
	if err := json.Unmarshal(rawParams, &p); err != nil {
		return errResp(id, -32602, "invalid llm.call params", nil)
	}
	if s.providers == nil {
		return okResp(id, map[string]any{
			"finishReason": "error",
			"failure":      map[string]string{"code": "PROVIDER_UNAVAILABLE", "message": "provider registry not configured"},
			"blocksJson":   "[]",
			"toolCalls":    []any{},
		})
	}
	parsed := provider.ParseModelRef(p.Request.Config.Model, "deepseek")
	def, ok := s.providers.GetProvider(parsed.ProviderID)
	if !ok {
		return okResp(id, map[string]any{
			"finishReason": "error",
			"failure":      map[string]string{"code": "INVALID_REQUEST", "message": fmt.Sprintf("unknown provider: %s", parsed.ProviderID)},
			"blocksJson":   "[]",
			"toolCalls":    []any{},
		})
	}
	key, _, _ := s.providers.ResolveAuth(def.ID)
	if p.Token != nil {
		digest, _, _, _ := s.foldedPolicy(sessionID)
		if err := s.verifier.VerifyAndConsume(capability.Expectation{
			SessionID: sessionID, EffectKind: "LLMCall", Op: "call", Resource: def.ID + "/" + parsed.ModelID, Write: false, PolicyDigest: digest,
		}, p.Token); err != nil {
			return okResp(id, map[string]any{
				"finishReason": "error",
				"failure":      map[string]string{"code": "CAPABILITY_DENIED", "message": err.Error()},
				"blocksJson":   "[]",
				"toolCalls":    []any{},
			})
		}
	}
	callCtx, cleanup := s.trackActive(ctx, id, p.EffectID)
	defer cleanup()

	tools := make([]adapter.ToolSchema, 0, len(p.Request.Tools))
	for _, t := range p.Request.Tools {
		var schema adapter.ToolSchema
		schema.Type = "function"
		schema.Function.Name = t.Name
		schema.Function.Description = t.Description
		schema.Function.Parameters = t.Parameters
		tools = append(tools, schema)
	}

	client := &adapter.Client{
		ProviderName:   def.Name,
		BaseURL:        def.BaseURL,
		APIKey:         key,
		AuthOptional:   def.AuthOptional,
		Headers:        s.providers.ResolveHeaders(def.ID),
		ThinkingFormat: def.ThinkingFormat,
	}
	var textBuf, reasonBuf strings.Builder
	var assembledCalls []adapter.AssembledToolCall
	var promptTok, outTok, cacheRead int
	finish := "stop"
	err := client.Stream(callCtx, parsed.ModelID, p.Request.Messages, p.Request.Config.ThinkingMode, func(ch adapter.StreamChunk) {
		if ch.Reasoning != "" {
			reasonBuf.WriteString(ch.Reasoning)
		}
		if ch.Text != "" {
			textBuf.WriteString(ch.Text)
			s.mu.Lock()
			notify := s.notify
			s.mu.Unlock()
			if notify != nil {
				notify("$/stream", map[string]any{
					"effectId": p.EffectID,
					"chunk":    map[string]any{"type": "text-delta", "text": ch.Text},
				})
			}
		}
		if ch.FinishReason != "" {
			finish = ch.FinishReason
		}
		if ch.PromptTokens > 0 {
			promptTok = ch.PromptTokens
		}
		if ch.OutputTokens > 0 {
			outTok = ch.OutputTokens
		}
		if ch.CacheRead > 0 {
			cacheRead = ch.CacheRead
		}
		if ch.Done && len(ch.ToolCalls) > 0 {
			assembledCalls = ch.ToolCalls
		}
	}, tools...)
	if err != nil {
		return okResp(id, map[string]any{
			"finishReason": "error",
			"failure":      map[string]string{"code": "PROVIDER_ERROR", "message": err.Error()},
			"blocksJson":   "[]",
			"toolCalls":    []any{},
		})
	}
	if len(assembledCalls) > 0 && finish == "stop" {
		finish = "tool_calls"
	}
	blocks := []map[string]any{}
	if reasonBuf.Len() > 0 {
		blocks = append(blocks, map[string]any{"type": "reasoning", "thinking": reasonBuf.String()})
	}
	if textBuf.Len() > 0 {
		blocks = append(blocks, map[string]any{"type": "text", "text": textBuf.String()})
	}
	toolCalls := make([]adapter.AssembledToolCall, 0, len(assembledCalls))
	for _, tc := range assembledCalls {
		toolCalls = append(toolCalls, tc)
		blocks = append(blocks, map[string]any{
			"type":         "tool-call",
			"id":           tc.ID,
			"name":         tc.Name,
			"argumentsRaw": tc.ArgumentsRaw,
		})
	}
	blocksBytes, _ := marshalNoEscapeHTML(blocks)
	return okResp(id, map[string]any{
		"finishReason": finish,
		"blocksJson":   string(blocksBytes),
		"toolCalls":    toolCalls,
		"usage": map[string]any{
			"inputTokens":      promptTok,
			"cacheReadTokens":  cacheRead,
			"cacheWriteTokens": 0,
			"outputTokens":     outTok,
		},
	})
}
