package httpapi

import (
	"crypto/rand"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"syscall"
	"time"
)

const (
	maxTerminalsPerSession = 4
	maxTerminalScrollback  = 256 * 1024
	defaultTermCols        = 80
	defaultTermRows        = 24
)

type terminalManager struct {
	mu    sync.Mutex
	terms map[string]*ptyTerminal
}

func newTerminalManager() *terminalManager {
	return &terminalManager{terms: map[string]*ptyTerminal{}}
}

func clampTermSize(cols, rows int) (int, int) {
	if cols < 10 {
		cols = 10
	} else if cols > 500 {
		cols = 500
	}
	if rows < 4 {
		rows = 4
	} else if rows > 200 {
		rows = 200
	}
	return cols, rows
}

func (m *terminalManager) CloseSession(sessionID string) {
	m.mu.Lock()
	var toKill []*ptyTerminal
	for id, t := range m.terms {
		if t.sessionID == sessionID {
			toKill = append(toKill, t)
			delete(m.terms, id)
		}
	}
	m.mu.Unlock()
	for _, t := range toKill {
		t.kill()
	}
}

type ptyTerminal struct {
	id        string
	sessionID string
	shell     string
	cwd       string
	startedAt int64

	master *os.File
	cmd    *exec.Cmd

	mu         sync.Mutex
	writeMu    sync.Mutex
	cols       int
	rows       int
	scrollback []byte
	running    bool
	exitCode   int
	subs       map[chan []byte]struct{}
	done       chan struct{}
}

func (t *ptyTerminal) summary() map[string]any {
	t.mu.Lock()
	defer t.mu.Unlock()
	return map[string]any{
		"terminalId": t.id,
		"sessionId":  t.sessionID,
		"shell":      t.shell,
		"cwd":        t.cwd,
		"cols":       t.cols,
		"rows":       t.rows,
		"running":    t.running,
		"exitCode":   t.exitCode,
		"startedAt":  t.startedAt,
	}
}

func (t *ptyTerminal) broadcast(chunk []byte) {
	t.mu.Lock()
	if len(chunk) > 0 {
		t.scrollback = append(t.scrollback, chunk...)
		if len(t.scrollback) > maxTerminalScrollback {
			t.scrollback = append([]byte(nil), t.scrollback[len(t.scrollback)-maxTerminalScrollback:]...)
		}
	}
	for ch := range t.subs {
		cp := make([]byte, len(chunk))
		copy(cp, chunk)
		select {
		case ch <- cp:
		default:
			// Drop slow subscriber chunk rather than stalling PTY reads.
		}
	}
	t.mu.Unlock()
}

func (t *ptyTerminal) subscribe() (initial []byte, ch chan []byte, done <-chan struct{}) {
	ch = make(chan []byte, 64)
	t.mu.Lock()
	if len(t.scrollback) > 0 {
		initial = make([]byte, len(t.scrollback))
		copy(initial, t.scrollback)
	}
	if t.running {
		t.subs[ch] = struct{}{}
	} else {
		close(ch)
	}
	done = t.done
	t.mu.Unlock()
	return initial, ch, done
}

func (t *ptyTerminal) unsubscribe(ch chan []byte) {
	t.mu.Lock()
	if _, ok := t.subs[ch]; ok {
		delete(t.subs, ch)
		close(ch)
	}
	t.mu.Unlock()
}

func (t *ptyTerminal) readLoop() {
	buf := make([]byte, 16*1024)
	for {
		n, err := t.master.Read(buf)
		if n > 0 {
			t.broadcast(buf[:n])
		}
		if err != nil {
			break
		}
	}
	exitCode := 0
	if t.cmd != nil {
		if waitErr := t.cmd.Wait(); waitErr != nil {
			if ee, ok := waitErr.(*exec.ExitError); ok {
				exitCode = ee.ExitCode()
			} else {
				exitCode = -1
			}
		}
	}
	_ = t.master.Close()
	t.mu.Lock()
	t.running = false
	t.exitCode = exitCode
	for ch := range t.subs {
		delete(t.subs, ch)
		close(ch)
	}
	close(t.done)
	t.mu.Unlock()
}

func (t *ptyTerminal) write(data []byte) error {
	t.writeMu.Lock()
	defer t.writeMu.Unlock()
	t.mu.Lock()
	running := t.running
	master := t.master
	t.mu.Unlock()
	if !running || master == nil {
		return io.EOF
	}
	_, err := master.Write(data)
	return err
}

func (t *ptyTerminal) resize(cols, rows int) (int, int, error) {
	cols, rows = clampTermSize(cols, rows)
	t.writeMu.Lock()
	defer t.writeMu.Unlock()
	t.mu.Lock()
	running := t.running
	master := t.master
	t.cols = cols
	t.rows = rows
	t.mu.Unlock()
	if !running || master == nil {
		return cols, rows, nil
	}
	return cols, rows, setPTYWindowSize(master.Fd(), cols, rows)
}

func (t *ptyTerminal) kill() {
	t.mu.Lock()
	running := t.running
	master := t.master
	t.mu.Unlock()
	if !running {
		return
	}
	if t.cmd != nil && t.cmd.Process != nil {
		pid := t.cmd.Process.Pid
		_ = syscall.Kill(-pid, syscall.SIGTERM)
		time.AfterFunc(800*time.Millisecond, func() {
			t.mu.Lock()
			stillRunning := t.running
			t.mu.Unlock()
			if stillRunning {
				_ = syscall.Kill(-pid, syscall.SIGKILL)
			}
		})
	}
	t.writeMu.Lock()
	if master != nil {
		_ = master.Close()
	}
	t.writeMu.Unlock()
}

func newTerminalID() string {
	var b [8]byte
	_, _ = rand.Read(b[:])
	return "term_" + hex.EncodeToString(b[:])
}

func (s *Server) termMgr() *terminalManager {
	s.termMu.Lock()
	defer s.termMu.Unlock()
	if s.terminals == nil {
		s.terminals = newTerminalManager()
	}
	return s.terminals
}

func (s *Server) resolveSessionWorkdir(sessionID, requested string) string {
	var allowed []string
	if s.store != nil {
		if ses, ok, err := s.store.GetSession(sessionID); err == nil && ok {
			allowed = append(allowed, ses.WorkspaceRoots...)
		}
	}
	allowed = append(allowed, s.defaultRoots...)
	if trimmed := strings.TrimSpace(requested); trimmed != "" && len(allowed) > 0 {
		if resolved, err := resolveConfinedPath(allowed, trimmed, false); err == nil {
			if info, statErr := os.Stat(resolved); statErr == nil && info.IsDir() {
				return resolved
			}
		}
	}
	if len(allowed) > 0 {
		return filepath.Clean(allowed[0])
	}
	home, _ := os.UserHomeDir()
	return home
}

func (s *Server) handleTerminalCreate(w http.ResponseWriter, r *http.Request) {
	ses, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return
	}
	var req struct {
		Cwd  string `json:"cwd"`
		Cols int    `json:"cols"`
		Rows int    `json:"rows"`
		New  bool   `json:"new"`
	}
	if !decodeJSONBody(w, r, 16*1024, &req, true) {
		return
	}
	if req.Cols <= 0 {
		req.Cols = defaultTermCols
	}
	if req.Rows <= 0 {
		req.Rows = defaultTermRows
	}
	req.Cols, req.Rows = clampTermSize(req.Cols, req.Rows)
	mgr := s.termMgr()
	if !req.New {
		mgr.mu.Lock()
		for _, t := range mgr.terms {
			if t.sessionID == ses.SessionID {
				t.mu.Lock()
				running := t.running
				t.mu.Unlock()
				if running {
					mgr.mu.Unlock()
					writeJSON(w, http.StatusOK, t.summary())
					return
				}
			}
		}
		mgr.mu.Unlock()
	}

	// Enforce per-session terminal cap.
	mgr.mu.Lock()
	runningCount := 0
	for id, t := range mgr.terms {
		if t.sessionID != ses.SessionID {
			continue
		}
		t.mu.Lock()
		r := t.running
		t.mu.Unlock()
		if r {
			runningCount++
		} else {
			delete(mgr.terms, id)
		}
	}
	mgr.mu.Unlock()
	if runningCount >= maxTerminalsPerSession {
		writeError(w, http.StatusConflict, "TERMINAL_LIMIT", "maximum concurrent terminals reached for this session")
		return
	}

	cwd := s.resolveSessionWorkdir(ses.SessionID, req.Cwd)
	if info, err := os.Stat(cwd); err != nil || !info.IsDir() {
		cwd = s.resolveSessionWorkdir(ses.SessionID, "")
	}
	shell := strings.TrimSpace(os.Getenv("SHELL"))
	if shell == "" {
		shell = "/bin/zsh"
	}
	master, slave, err := openPTYPair()
	if err != nil {
		writeError(w, http.StatusNotImplemented, "PTY_UNAVAILABLE", err.Error())
		return
	}
	_ = setPTYWindowSize(master.Fd(), req.Cols, req.Rows)

	cmd := exec.Command(shell, "-l")
	cmd.Dir = cwd
	cmd.Stdin = slave
	cmd.Stdout = slave
	cmd.Stderr = slave
	cmd.Env = append(os.Environ(),
		"TERM=xterm-256color",
		"COLORTERM=truecolor",
		"RUYI_SESSION_ID="+ses.SessionID,
	)
	cmd.SysProcAttr = &syscall.SysProcAttr{
		Setsid:  true,
		Setctty: true,
		Ctty:    0,
	}
	if err := cmd.Start(); err != nil {
		_ = slave.Close()
		_ = master.Close()
		writeError(w, http.StatusInternalServerError, "PTY_START_FAILED", err.Error())
		return
	}
	_ = slave.Close()

	term := &ptyTerminal{
		id:        newTerminalID(),
		sessionID: ses.SessionID,
		shell:     shell,
		cwd:       cwd,
		startedAt: time.Now().UnixMilli(),
		master:    master,
		cmd:       cmd,
		cols:      req.Cols,
		rows:      req.Rows,
		running:   true,
		subs:      map[chan []byte]struct{}{},
		done:      make(chan struct{}),
	}
	mgr.mu.Lock()
	runningCount = 0
	for id, t := range mgr.terms {
		if t.sessionID != ses.SessionID {
			continue
		}
		t.mu.Lock()
		r := t.running
		t.mu.Unlock()
		if r {
			runningCount++
		} else {
			delete(mgr.terms, id)
		}
	}
	if runningCount >= maxTerminalsPerSession {
		mgr.mu.Unlock()
		term.kill()
		writeError(w, http.StatusConflict, "TERMINAL_LIMIT", "maximum concurrent terminals reached for this session")
		return
	}
	mgr.terms[term.id] = term
	mgr.mu.Unlock()
	go term.readLoop()
	writeJSON(w, http.StatusOK, term.summary())
}

func (s *Server) lookupTerminal(w http.ResponseWriter, r *http.Request) (*ptyTerminal, bool) {
	ses, ok := s.requireSession(w, r.PathValue("id"))
	if !ok {
		return nil, false
	}
	tid := r.PathValue("tid")
	mgr := s.termMgr()
	mgr.mu.Lock()
	t, exists := mgr.terms[tid]
	mgr.mu.Unlock()
	if !exists || t.sessionID != ses.SessionID {
		writeError(w, http.StatusNotFound, "TERMINAL_NOT_FOUND", "unknown terminal")
		return nil, false
	}
	return t, true
}

func (s *Server) handleTerminalStream(w http.ResponseWriter, r *http.Request) {
	term, ok := s.lookupTerminal(w, r)
	if !ok {
		return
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
	flusher.Flush()

	send := func(event string, payload any) bool {
		b, err := json.Marshal(payload)
		if err != nil {
			return true
		}
		if _, err := fmt.Fprintf(w, "event: %s\ndata: %s\n\n", event, string(b)); err != nil {
			return false
		}
		flusher.Flush()
		return true
	}

	initial, ch, done := term.subscribe()
	defer term.unsubscribe(ch)

	if len(initial) > 0 {
		if !send("output", map[string]any{
			"dataBase64": base64.StdEncoding.EncodeToString(initial),
			"replay":     true,
		}) {
			return
		}
	}

	heartbeat := time.NewTicker(15 * time.Second)
	defer heartbeat.Stop()
	for {
		select {
		case <-r.Context().Done():
			return
		case chunk, open := <-ch:
			if !open {
				term.mu.Lock()
				code := term.exitCode
				term.mu.Unlock()
				send("exit", map[string]any{"exitCode": code})
				return
			}
			if len(chunk) > 0 {
				if !send("output", map[string]any{
					"dataBase64": base64.StdEncoding.EncodeToString(chunk),
				}) {
					return
				}
			}
		case <-done:
			// Drain any buffered output chunks before emitting exit.
			for {
				select {
				case chunk, open := <-ch:
					if !open {
						goto emitExit
					}
					if len(chunk) > 0 {
						if !send("output", map[string]any{
							"dataBase64": base64.StdEncoding.EncodeToString(chunk),
						}) {
							return
						}
					}
				default:
					goto emitExit
				}
			}
		emitExit:
			term.mu.Lock()
			code := term.exitCode
			term.mu.Unlock()
			send("exit", map[string]any{"exitCode": code})
			return
		case <-heartbeat.C:
			if _, err := fmt.Fprint(w, ": heartbeat\n\n"); err != nil {
				return
			}
			flusher.Flush()
		}
	}
}

func (s *Server) handleTerminalInput(w http.ResponseWriter, r *http.Request) {
	term, ok := s.lookupTerminal(w, r)
	if !ok {
		return
	}
	var req struct {
		Data       string `json:"data"`
		DataBase64 string `json:"dataBase64"`
	}
	if !decodeJSONBody(w, r, 128*1024, &req, false) {
		return
	}
	var payload []byte
	if req.DataBase64 != "" {
		b, err := base64.StdEncoding.DecodeString(req.DataBase64)
		if err != nil {
			writeError(w, http.StatusBadRequest, "INVALID_BASE64", err.Error())
			return
		}
		payload = b
	} else {
		payload = []byte(req.Data)
	}
	if err := term.write(payload); err != nil {
		writeError(w, http.StatusConflict, "TERMINAL_CLOSED", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"ok": true})
}

func (s *Server) handleTerminalResize(w http.ResponseWriter, r *http.Request) {
	term, ok := s.lookupTerminal(w, r)
	if !ok {
		return
	}
	var req struct {
		Cols int `json:"cols"`
		Rows int `json:"rows"`
	}
	if !decodeJSONBody(w, r, 4*1024, &req, false) {
		return
	}
	cols, rows, err := term.resize(req.Cols, req.Rows)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "RESIZE_FAILED", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"ok": true, "cols": cols, "rows": rows})
}

func (s *Server) handleTerminalKill(w http.ResponseWriter, r *http.Request) {
	term, ok := s.lookupTerminal(w, r)
	if !ok {
		return
	}
	term.kill()
	writeJSON(w, http.StatusOK, map[string]any{"ok": true})
}
