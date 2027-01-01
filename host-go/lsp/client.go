package lsp

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"syscall"
	"time"
)

func killGroup(pgid int, sig syscall.Signal) {
	if pgid <= 1 || pgid == os.Getpid() || pgid == os.Getppid() {
		return
	}
	_ = syscall.Kill(-pgid, sig)
}

const maxSourceBytes = 16 * 1024 * 1024

const diagnosticsWaitTimeout = 1500 * time.Millisecond

var (
	ErrUnavailable = errors.New("LSP_UNAVAILABLE")
	ErrUnsupported = errors.New("LSP_UNSUPPORTED_OP")
	ErrFileTooBig  = errors.New("LSP_FILE_TOO_LARGE")
)

type ServerConfig struct {
	Command    []string
	Extensions []string
}

type QueryParams struct {
	Op                 string
	Path               string
	Line               int
	Character          int
	IncludeDeclaration bool
}

type openDocState struct {
	version int
	hash    [32]byte
}

type stderrRing struct {
	mu  sync.Mutex
	max int
	buf []byte
}

func (r *stderrRing) Write(p []byte) (int, error) {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.buf = append(r.buf, p...)
	if len(r.buf) > r.max {
		r.buf = append([]byte(nil), r.buf[len(r.buf)-r.max:]...)
	}
	return len(p), nil
}

func (r *stderrRing) String() string {
	r.mu.Lock()
	defer r.mu.Unlock()
	return strings.TrimSpace(string(r.buf))
}

type session struct {
	mu         sync.Mutex
	cmd        *exec.Cmd
	stdin      io.WriteCloser
	stdout     io.ReadCloser
	stderr     *stderrRing
	dec        *FrameDecoder
	inbox      chan json.RawMessage
	readErrCh  chan error
	quit       chan struct{}
	quitOnce   sync.Once
	readerDone chan struct{}
	nextID     int
	docs       map[string]openDocState
	diags      map[string]json.RawMessage
	lastUsed   time.Time
	dead       bool
	pullDiags  bool
}

func startSession(root string, cfg ServerConfig) (*session, error) {
	cmd := exec.Command(cfg.Command[0], cfg.Command[1:]...)
	cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
	if root != "" {
		cmd.Dir = root
	}
	stdin, err := cmd.StdinPipe()
	if err != nil {
		return nil, err
	}
	stdout, err := cmd.StdoutPipe()
	if err != nil {
		_ = stdin.Close()
		return nil, err
	}
	stderr := &stderrRing{max: 16 * 1024}
	cmd.Stderr = stderr
	if err := cmd.Start(); err != nil {
		_ = stdin.Close()
		_ = stdout.Close()
		return nil, err
	}
	s := &session{
		cmd:        cmd,
		stdin:      stdin,
		stdout:     stdout,
		stderr:     stderr,
		dec:        &FrameDecoder{},
		inbox:      make(chan json.RawMessage, 64),
		readErrCh:  make(chan error, 1),
		quit:       make(chan struct{}),
		readerDone: make(chan struct{}),
		nextID:     1,
		docs:       make(map[string]openDocState),
		diags:      make(map[string]json.RawMessage),
		lastUsed:   time.Now(),
	}
	go s.readLoop()
	rootURI := ""
	if root != "" {
		rootURI = fileURI(root)
	}
	initCtx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	initID := s.nextID
	s.nextID++
	if err := s.send(map[string]any{
		"jsonrpc": "2.0",
		"id":      initID,
		"method":  "initialize",
		"params": map[string]any{
			"processId":    os.Getpid(),
			"rootUri":      rootURI,
			"capabilities": map[string]any{},
		},
	}); err != nil {
		s.closeLocked()
		return nil, s.initError(err)
	}
	initRes, err := s.readResp(initCtx, initID)
	if err != nil {
		s.closeLocked()
		return nil, s.initError(err)
	}
	s.pullDiags = supportsPullDiagnostics(initRes)
	if err := s.send(map[string]any{"jsonrpc": "2.0", "method": "initialized", "params": map[string]any{}}); err != nil {
		s.closeLocked()
		return nil, s.initError(fmt.Errorf("send initialized: %w", err))
	}
	return s, nil
}

func (s *session) initError(err error) error {
	if diag := s.stderr.String(); diag != "" {
		return fmt.Errorf("LSP initialize failed: %w (%s)", err, diag)
	}
	return err
}

func (s *session) send(msg any) error {
	frame, err := EncodeFrame(msg)
	if err != nil {
		return err
	}
	_, err = s.stdin.Write(frame)
	return err
}

func (s *session) readLoop() {
	defer close(s.readerDone)
	buf := make([]byte, 32*1024)
	for {
		n, err := s.stdout.Read(buf)
		if n > 0 {
			msgs, dErr := s.dec.Push(buf[:n])
			if dErr != nil {
				s.sendReadErr(dErr)
				return
			}
			for _, raw := range msgs {
				select {
				case s.inbox <- raw:
				case <-s.quit:
					return
				}
			}
		}
		if err != nil {
			s.sendReadErr(err)
			return
		}
	}
}

func (s *session) sendReadErr(err error) {
	select {
	case s.readErrCh <- err:
	case <-s.quit:
	}
}

func (s *session) stopReader() {
	s.quitOnce.Do(func() { close(s.quit) })
}

func (s *session) nextMessage(ctx context.Context) (json.RawMessage, error) {
	select {
	case raw := <-s.inbox:
		return raw, nil
	default:
	}
	select {
	case raw := <-s.inbox:
		return raw, nil
	case err := <-s.readErrCh:
		s.dead = true
		return nil, err
	case <-ctx.Done():
		s.dead = true
		if s.cmd.Process != nil {
			killGroup(s.cmd.Process.Pid, syscall.SIGKILL)
		}
		return nil, ctx.Err()
	}
}

type rpcEnvelope struct {
	ID     *int            `json:"id"`
	Method string          `json:"method"`
	Params json.RawMessage `json:"params"`
	Result json.RawMessage `json:"result"`
	Error  json.RawMessage `json:"error"`
}

func supportsPullDiagnostics(raw json.RawMessage) bool {
	var init struct {
		Capabilities struct {
			DiagnosticProvider json.RawMessage `json:"diagnosticProvider"`
		} `json:"capabilities"`
	}
	if json.Unmarshal(raw, &init) != nil {
		return false
	}
	dp := bytes.TrimSpace(init.Capabilities.DiagnosticProvider)
	return len(dp) > 0 && string(dp) != "null" && string(dp) != "false"
}

func normalizeDiagnostics(raw json.RawMessage) json.RawMessage {
	trimmed := bytes.TrimSpace(raw)
	if len(trimmed) == 0 || trimmed[0] != '[' {
		return json.RawMessage("[]")
	}
	cp := make([]byte, len(trimmed))
	copy(cp, trimmed)
	return json.RawMessage(cp)
}

func cloneRaw(raw json.RawMessage) json.RawMessage {
	cp := make([]byte, len(raw))
	copy(cp, raw)
	return json.RawMessage(cp)
}

func (s *session) recordDiagnostics(params json.RawMessage) {
	var p struct {
		URI         string          `json:"uri"`
		Version     *int            `json:"version"`
		Diagnostics json.RawMessage `json:"diagnostics"`
	}
	if json.Unmarshal(params, &p) != nil || p.URI == "" {
		return
	}
	if p.Version != nil {
		if st, ok := s.docs[p.URI]; ok && st.version != *p.Version {
			return
		}
	}
	s.diags[p.URI] = normalizeDiagnostics(p.Diagnostics)
}

func pullDiagnosticItems(raw json.RawMessage) json.RawMessage {
	trimmed := bytes.TrimSpace(raw)
	if len(trimmed) == 0 || string(trimmed) == "null" {
		return json.RawMessage("[]")
	}
	if trimmed[0] == '[' {
		return normalizeDiagnostics(trimmed)
	}
	var report struct {
		Kind        string          `json:"kind"`
		Items       json.RawMessage `json:"items"`
		Diagnostics json.RawMessage `json:"diagnostics"`
	}
	if json.Unmarshal(trimmed, &report) != nil {
		return json.RawMessage("[]")
	}
	if items := bytes.TrimSpace(report.Items); len(items) > 0 && string(items) != "null" {
		return normalizeDiagnostics(report.Items)
	}
	if diags := bytes.TrimSpace(report.Diagnostics); len(diags) > 0 && string(diags) != "null" {
		return normalizeDiagnostics(report.Diagnostics)
	}
	return json.RawMessage("[]")
}

func (s *session) readResp(ctx context.Context, targetID int) (json.RawMessage, error) {
	for {
		if err := ctx.Err(); err != nil {
			s.dead = true
			if s.cmd.Process != nil {
				killGroup(s.cmd.Process.Pid, syscall.SIGKILL)
			}
			return nil, err
		}
		raw, err := s.nextMessage(ctx)
		if err != nil {
			return nil, err
		}
		var env rpcEnvelope
		if json.Unmarshal(raw, &env) != nil {
			continue
		}
		if env.Method == "textDocument/publishDiagnostics" {
			s.recordDiagnostics(env.Params)
		}
		if env.ID == nil || *env.ID != targetID {
			continue
		}
		if len(env.Error) > 0 && string(env.Error) != "null" {
			return nil, fmt.Errorf("LSP error: %s", string(env.Error))
		}
		if len(env.Result) == 0 {
			return json.RawMessage("null"), nil
		}
		return env.Result, nil
	}
}

func (s *session) syncDocumentLocked(uri, langID string, src []byte, force bool) (bool, error) {
	sum := sha256.Sum256(src)
	prev, opened := s.docs[uri]
	if !opened {
		if err := s.send(map[string]any{
			"jsonrpc": "2.0",
			"method":  "textDocument/didOpen",
			"params": map[string]any{
				"textDocument": map[string]any{
					"uri":        uri,
					"languageId": langID,
					"version":    1,
					"text":       string(src),
				},
			},
		}); err != nil {
			s.dead = true
			return false, fmt.Errorf("send didOpen: %w", err)
		}
		s.docs[uri] = openDocState{version: 1, hash: sum}
		delete(s.diags, uri)
		return true, nil
	}
	if !force && prev.hash == sum {
		return false, nil
	}
	nextVer := prev.version + 1
	if err := s.send(map[string]any{
		"jsonrpc": "2.0",
		"method":  "textDocument/didChange",
		"params": map[string]any{
			"textDocument": map[string]any{
				"uri":     uri,
				"version": nextVer,
			},
			"contentChanges": []map[string]any{
				{"text": string(src)},
			},
		},
	}); err != nil {
		s.dead = true
		return false, fmt.Errorf("send didChange: %w", err)
	}
	s.docs[uri] = openDocState{version: nextVer, hash: sum}
	delete(s.diags, uri)
	return true, nil
}

func (s *session) waitPublishDiagnostics(ctx context.Context, uri string) (json.RawMessage, error) {
	if d, ok := s.diags[uri]; ok {
		return cloneRaw(d), nil
	}
	timer := time.NewTimer(diagnosticsWaitTimeout)
	defer timer.Stop()
	handle := func(raw json.RawMessage) bool {
		var env rpcEnvelope
		if json.Unmarshal(raw, &env) != nil {
			return false
		}
		if env.Method != "textDocument/publishDiagnostics" {
			return false
		}
		s.recordDiagnostics(env.Params)
		_, ok := s.diags[uri]
		return ok
	}
	for {
		for {
			select {
			case raw := <-s.inbox:
				if handle(raw) {
					return cloneRaw(s.diags[uri]), nil
				}
				continue
			default:
			}
			break
		}
		select {
		case <-ctx.Done():
			s.dead = true
			if s.cmd.Process != nil {
				killGroup(s.cmd.Process.Pid, syscall.SIGKILL)
			}
			return nil, ctx.Err()
		case err := <-s.readErrCh:
			for {
				select {
				case raw := <-s.inbox:
					if handle(raw) {
						return cloneRaw(s.diags[uri]), nil
					}
					continue
				default:
				}
				break
			}
			s.dead = true
			return nil, err
		case raw := <-s.inbox:
			if handle(raw) {
				return cloneRaw(s.diags[uri]), nil
			}
		case <-timer.C:
			for {
				select {
				case raw := <-s.inbox:
					if handle(raw) {
						return cloneRaw(s.diags[uri]), nil
					}
					continue
				default:
				}
				break
			}
			if d, ok := s.diags[uri]; ok {
				return cloneRaw(d), nil
			}
			return json.RawMessage("[]"), nil
		}
	}
}

func (s *session) diagnosticsLocked(ctx context.Context, q QueryParams, src []byte) (json.RawMessage, error) {
	uri := fileURI(q.Path)
	langID := languageIDFor(q.Path)
	changed, err := s.syncDocumentLocked(uri, langID, src, false)
	if err != nil {
		return nil, err
	}
	if s.pullDiags {
		id := s.nextID
		s.nextID++
		if err := s.send(map[string]any{
			"jsonrpc": "2.0",
			"id":      id,
			"method":  "textDocument/diagnostic",
			"params":  map[string]any{"textDocument": map[string]any{"uri": uri}},
		}); err != nil {
			s.dead = true
			return nil, err
		}
		res, pErr := s.readResp(ctx, id)
		if pErr == nil {
			return pullDiagnosticItems(res), nil
		}
		if ctx.Err() != nil || s.dead {
			return nil, pErr
		}
	}
	if !changed {
		if d, ok := s.diags[uri]; ok {
			return cloneRaw(d), nil
		}
		if _, err := s.syncDocumentLocked(uri, langID, src, true); err != nil {
			return nil, err
		}
	}
	return s.waitPublishDiagnostics(ctx, uri)
}

func (s *session) query(ctx context.Context, method string, q QueryParams, src []byte) (json.RawMessage, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.dead {
		return nil, io.EOF
	}
	s.lastUsed = time.Now()
	if method == "textDocument/diagnostic" {
		return s.diagnosticsLocked(ctx, q, src)
	}
	uri := fileURI(q.Path)
	if _, err := s.syncDocumentLocked(uri, languageIDFor(q.Path), src, false); err != nil {
		return nil, err
	}
	reqParams := map[string]any{
		"textDocument": map[string]any{"uri": uri},
	}
	if method != "textDocument/documentSymbol" {
		reqParams["position"] = map[string]any{"line": q.Line, "character": q.Character}
	}
	if method == "textDocument/references" {
		reqParams["context"] = map[string]any{"includeDeclaration": q.IncludeDeclaration}
	}
	id := s.nextID
	s.nextID++
	if err := s.send(map[string]any{"jsonrpc": "2.0", "id": id, "method": method, "params": reqParams}); err != nil {
		s.dead = true
		return nil, err
	}
	return s.readResp(ctx, id)
}

func (s *session) closeLocked() {
	s.stopReader()
	if s.dead {
		_ = s.stdin.Close()
		_ = s.stdout.Close()
		if s.cmd.Process != nil {
			killGroup(s.cmd.Process.Pid, syscall.SIGKILL)
		}
		_ = s.cmd.Wait()
		return
	}
	s.dead = true
	shutID := s.nextID
	s.nextID++
	_ = s.send(map[string]any{"jsonrpc": "2.0", "id": shutID, "method": "shutdown", "params": nil})
	_ = s.send(map[string]any{"jsonrpc": "2.0", "method": "exit"})
	_ = s.stdin.Close()
	done := make(chan struct{})
	go func() {
		_ = s.cmd.Wait()
		close(done)
	}()
	select {
	case <-done:
	case <-time.After(300 * time.Millisecond):
		if s.cmd.Process != nil {
			killGroup(s.cmd.Process.Pid, syscall.SIGKILL)
		}
		<-done
	}
	_ = s.stdout.Close()
}

func (s *session) close() {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.closeLocked()
}

type Manager struct {
	configs  []ServerConfig
	mu       sync.Mutex
	sessions map[string]*session
}

func NewManager(configs []ServerConfig) *Manager {
	return &Manager{
		configs:  append([]ServerConfig(nil), configs...),
		sessions: make(map[string]*session),
	}
}

func (m *Manager) HasServers() bool {
	return m != nil && len(m.configs) > 0
}

func (m *Manager) Close() {
	if m == nil {
		return
	}
	m.mu.Lock()
	sessions := m.sessions
	m.sessions = make(map[string]*session)
	m.mu.Unlock()
	for _, s := range sessions {
		s.close()
	}
}

// EvictIdle closes and removes warm LSP sessions unused for longer than maxIdle.
func (m *Manager) EvictIdle(maxIdle time.Duration) int {
	if m == nil || maxIdle <= 0 {
		return 0
	}
	cutoff := time.Now().Add(-maxIdle)
	var stale []*session
	m.mu.Lock()
	for key, s := range m.sessions {
		s.mu.Lock()
		idle := s.dead || s.lastUsed.Before(cutoff)
		s.mu.Unlock()
		if idle {
			stale = append(stale, s)
			delete(m.sessions, key)
		}
	}
	m.mu.Unlock()
	for _, s := range stale {
		s.close()
	}
	return len(stale)
}

func (m *Manager) configFor(path string) (ServerConfig, bool) {
	if m == nil {
		return ServerConfig{}, false
	}
	ext := strings.ToLower(filepath.Ext(path))
	for _, cfg := range m.configs {
		if len(cfg.Command) == 0 {
			continue
		}
		if len(cfg.Extensions) == 0 {
			return cfg, true
		}
		for _, e := range cfg.Extensions {
			if strings.ToLower(e) == ext {
				return cfg, true
			}
		}
	}
	return ServerConfig{}, false
}

func fileURI(path string) string {
	u := url.URL{Scheme: "file", Path: filepath.ToSlash(path)}
	return u.String()
}

func languageIDFor(path string) string {
	switch strings.ToLower(filepath.Ext(path)) {
	case ".go":
		return "go"
	case ".ts", ".mts", ".cts":
		return "typescript"
	case ".tsx":
		return "typescriptreact"
	case ".js", ".mjs", ".cjs":
		return "javascript"
	case ".jsx":
		return "javascriptreact"
	case ".py":
		return "python"
	case ".rs":
		return "rust"
	case ".dart":
		return "dart"
	case ".swift":
		return "swift"
	case ".kt", ".kts":
		return "kotlin"
	case ".java":
		return "java"
	case ".c", ".h":
		return "c"
	case ".cpp", ".cc", ".cxx", ".hpp":
		return "cpp"
	case ".rb":
		return "ruby"
	case ".sh", ".bash", ".zsh":
		return "shellscript"
	case ".json":
		return "json"
	case ".yaml", ".yml":
		return "yaml"
	case ".toml":
		return "toml"
	case ".sql":
		return "sql"
	default:
		return "plaintext"
	}
}

func sessionKey(root string, cfg ServerConfig) string {
	return root + "\x00" + strings.Join(cfg.Command, "\x00")
}

func (m *Manager) getOrStartSession(root string, cfg ServerConfig) (*session, string, error) {
	key := sessionKey(root, cfg)
	m.mu.Lock()
	if m.sessions == nil {
		m.sessions = make(map[string]*session)
	}
	existing := m.sessions[key]
	m.mu.Unlock()
	if existing != nil {
		existing.mu.Lock()
		isDead := existing.dead
		existing.mu.Unlock()
		if !isDead {
			return existing, key, nil
		}
		m.mu.Lock()
		if m.sessions[key] == existing {
			delete(m.sessions, key)
		}
		m.mu.Unlock()
		existing.close()
	}
	started, err := startSession(root, cfg)
	if err != nil {
		return nil, key, err
	}
	m.mu.Lock()
	if old := m.sessions[key]; old != nil {
		m.mu.Unlock()
		started.close()
		return old, key, nil
	}
	m.sessions[key] = started
	m.mu.Unlock()
	return started, key, nil
}

func (m *Manager) evictSession(key string, s *session) {
	m.mu.Lock()
	if m.sessions[key] == s {
		delete(m.sessions, key)
	}
	m.mu.Unlock()
	s.close()
}

// Query dispatches an LSP request over a warm persistent server session per (root, command),
// syncing document changes incrementally via didOpen/didChange.
func (m *Manager) Query(ctx context.Context, roots []string, q QueryParams) (json.RawMessage, error) {
	cfg, ok := m.configFor(q.Path)
	if !ok {
		return nil, fmt.Errorf("%w: no LSP server configured for %s", ErrUnavailable, filepath.Ext(q.Path))
	}
	method := ""
	switch q.Op {
	case "definition", "goToDefinition":
		method = "textDocument/definition"
	case "references", "findReferences":
		method = "textDocument/references"
	case "hover":
		method = "textDocument/hover"
	case "documentSymbol":
		method = "textDocument/documentSymbol"
	case "diagnostics":
		method = "textDocument/diagnostic"
	default:
		return nil, fmt.Errorf("%w: %s", ErrUnsupported, q.Op)
	}
	info, err := os.Stat(q.Path)
	if err != nil {
		return nil, err
	}
	if info.Size() > maxSourceBytes {
		return nil, fmt.Errorf("%w: %s (%d bytes)", ErrFileTooBig, q.Path, info.Size())
	}
	src, err := os.ReadFile(q.Path)
	if err != nil {
		return nil, err
	}
	root := ""
	if len(roots) > 0 {
		root = roots[0]
	}

	var lastErr error
	for attempt := 0; attempt < 2; attempt++ {
		s, key, err := m.getOrStartSession(root, cfg)
		if err != nil {
			return nil, err
		}
		res, qErr := s.query(ctx, method, q, src)
		if qErr == nil {
			return res, nil
		}
		lastErr = qErr
		s.mu.Lock()
		isDead := s.dead
		s.mu.Unlock()
		if !isDead || ctx.Err() != nil {
			return nil, qErr
		}
		m.evictSession(key, s)
	}
	return nil, lastErr
}
