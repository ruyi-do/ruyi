package ehabi

import (
	"context"
	"fmt"
	"log"
	"os"
	"strings"
	"sync"

	"ruyi.local/host/blob"
	"ruyi.local/host/eventstore"
	"ruyi.local/host/jobs"
	"ruyi.local/host/lsp"
	"ruyi.local/host/provider"
	"ruyi.local/host/snapshot"
)

type liveEntry struct {
	cancel context.CancelFunc
	server *Server
}

// SessionManager spawns one Blood kernel subprocess (`serve <sessionId> [model]`) per session.
type SessionManager struct {
	Store                 *eventstore.Store
	Blobs                 *blob.Store
	Providers             *provider.Registry
	Snapshots             *snapshot.ShadowGit
	Jobs                  *jobs.Manager
	LSP                   *lsp.Manager
	MCP                   McpClient
	Fixtures              *FixtureStore
	PatchEnabled          bool
	WebfetchEnabled       bool
	RequireWriteApproval  bool
	WebSearchEndpoint     string
	VerifyCommand         string
	VerifyCommandResolver func() string
	AutoRestoreSnapshots  bool
	ContextWindow         int
	TurnTokenBudget       uint64
	TurnTimeBudgetMs      uint64
	KernelBinary          string
	DefaultModel          string
	webFetchResolver      webFetchResolver
	webFetchDial          webFetchDialFunc

	mu            sync.Mutex
	sessions      map[string]*liveEntry
	streamSubs    map[int]StreamDeltaFn
	nextStreamSub int
	wg            sync.WaitGroup
}

func NewSessionManager(store *eventstore.Store, providers *provider.Registry, snapshots *snapshot.ShadowGit, kernelBinary, defaultModel string) *SessionManager {
	return &SessionManager{
		Store:        store,
		Providers:    providers,
		Snapshots:    snapshots,
		Fixtures:     NewFixtureStore(),
		KernelBinary: kernelBinary,
		DefaultModel: defaultModel,
		sessions:     map[string]*liveEntry{},
		streamSubs:   map[int]StreamDeltaFn{},
	}
}

func (m *SessionManager) SubscribeStream(fn StreamDeltaFn) func() {
	m.mu.Lock()
	id := m.nextStreamSub
	m.nextStreamSub++
	m.streamSubs[id] = fn
	m.mu.Unlock()
	return func() {
		m.mu.Lock()
		delete(m.streamSubs, id)
		m.mu.Unlock()
	}
}

func (m *SessionManager) EmitStream(sessionID, effectID, deltaType, text string) {
	m.mu.Lock()
	subs := make([]StreamDeltaFn, 0, len(m.streamSubs))
	for _, fn := range m.streamSubs {
		subs = append(subs, fn)
	}
	m.mu.Unlock()
	for _, fn := range subs {
		fn(sessionID, effectID, deltaType, text)
	}
}

func (m *SessionManager) StartSession(parentCtx context.Context, sessionID string, roots []string, model string) error {
	if m.KernelBinary == "" {
		return nil
	}
	info, err := os.Stat(m.KernelBinary)
	if err != nil || info.IsDir() || info.Mode()&0o111 == 0 {
		return fmt.Errorf("kernel binary unavailable: %s", m.KernelBinary)
	}
	m.mu.Lock()
	if _, exists := m.sessions[sessionID]; exists {
		m.mu.Unlock()
		return nil
	}
	ctx, cancel := context.WithCancel(parentCtx)
	if model == "" {
		model = m.DefaultModel
	}
	mode := ModeReal
	if m.Store != nil {
		mode = m.Store.SessionMode(sessionID)
	}
	srv := NewServer(Options{
		Store:                 m.Store,
		Blobs:                 m.Blobs,
		Providers:             m.Providers,
		Snapshots:             m.Snapshots,
		Jobs:                  m.Jobs,
		LSP:                   m.LSP,
		MCP:                   m.MCP,
		Mode:                  mode,
		Fixtures:              m.Fixtures,
		PatchEnabled:          m.PatchEnabled,
		WebfetchEnabled:       m.WebfetchEnabled,
		WriteApprovalEnabled:  m.RequireWriteApproval,
		WebSearchEndpoint:     m.WebSearchEndpoint,
		VerifyCommand:         m.VerifyCommand,
		VerifyCommandResolver: m.VerifyCommandResolver,
		AutoRestoreSnapshots:  m.AutoRestoreSnapshots,
		ContextWindow:         m.ContextWindow,
		InitialModel:          model,
		TurnTokenBudget:       m.TurnTokenBudget,
		TurnTimeBudgetMs:      m.TurnTimeBudgetMs,
		WorkspaceRoots:        roots,
		OnStream:              m.EmitStream,
	})
	srv.webFetchResolver = m.webFetchResolver
	srv.webFetchDial = m.webFetchDial
	entry := &liveEntry{cancel: cancel, server: srv}
	m.sessions[sessionID] = entry
	m.mu.Unlock()

	args := []string{"serve", sessionID}
	if model != "" {
		args = append(args, model)
	}
	m.wg.Add(1)
	go func() {
		defer m.wg.Done()
		defer func() {
			srv.Close()
			m.mu.Lock()
			if m.sessions[sessionID] == entry {
				delete(m.sessions, sessionID)
			}
			m.mu.Unlock()
		}()
		res, runErr := RunKernel(ctx, m.KernelBinary, args, srv)
		if ctx.Err() == nil && (runErr != nil || res.ExitCode != 0) {
			stderr := strings.TrimSpace(res.Stderr)
			if stderr != "" {
				log.Printf("ehabi: kernel exited for session %s (exit=%d err=%v): %s", sessionID, res.ExitCode, runErr, stderr)
			} else {
				log.Printf("ehabi: kernel exited for session %s (exit=%d err=%v)", sessionID, res.ExitCode, runErr)
			}
		}
	}()
	return nil
}

func (m *SessionManager) GetServer(sessionID string) *Server {
	m.mu.Lock()
	defer m.mu.Unlock()
	if entry, ok := m.sessions[sessionID]; ok {
		return entry.server
	}
	return nil
}

// KernelPID returns the Blood kernel process id for a live session, or 0.
func (m *SessionManager) KernelPID(sessionID string) int {
	srv := m.GetServer(sessionID)
	if srv == nil {
		return 0
	}
	return srv.KernelPID()
}

func (m *SessionManager) IsLive(sessionID string) bool {
	m.mu.Lock()
	defer m.mu.Unlock()
	_, ok := m.sessions[sessionID]
	return ok
}

// CancelActive cancels all in-flight effects/requests for a live session.
func (m *SessionManager) CancelActive(sessionID string) int {
	m.mu.Lock()
	entry, ok := m.sessions[sessionID]
	m.mu.Unlock()
	if !ok || entry.server == nil {
		return 0
	}
	return entry.server.CancelActive()
}

func (m *SessionManager) StopSession(sessionID string) {
	m.mu.Lock()
	entry, ok := m.sessions[sessionID]
	if ok {
		delete(m.sessions, sessionID)
	}
	m.mu.Unlock()
	if ok {
		entry.server.Close()
		entry.cancel()
	}
}

func (m *SessionManager) StopAll() {
	m.mu.Lock()
	entries := make([]*liveEntry, 0, len(m.sessions))
	for id, e := range m.sessions {
		entries = append(entries, e)
		delete(m.sessions, id)
	}
	m.mu.Unlock()
	for _, e := range entries {
		e.server.Close()
		e.cancel()
	}
	m.wg.Wait()
}
