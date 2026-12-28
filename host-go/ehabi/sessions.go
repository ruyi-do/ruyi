package ehabi

import (
	"context"
	"sync"

	"ruyi.local/host/eventstore"
	"ruyi.local/host/provider"
)

// SessionManager spawns one Blood kernel subprocess (`serve <sessionId> [model]`) per session.
type SessionManager struct {
	Store        *eventstore.Store
	Providers    *provider.Registry
	KernelBinary string
	DefaultModel string

	mu       sync.Mutex
	sessions map[string]context.CancelFunc
	wg       sync.WaitGroup
}

func NewSessionManager(store *eventstore.Store, providers *provider.Registry, kernelBinary, defaultModel string) *SessionManager {
	return &SessionManager{
		Store:        store,
		Providers:    providers,
		KernelBinary: kernelBinary,
		DefaultModel: defaultModel,
		sessions:     map[string]context.CancelFunc{},
	}
}

func (m *SessionManager) StartSession(parentCtx context.Context, sessionID string, roots []string, model string) error {
	if m.KernelBinary == "" {
		return nil
	}
	m.mu.Lock()
	if _, exists := m.sessions[sessionID]; exists {
		m.mu.Unlock()
		return nil
	}
	ctx, cancel := context.WithCancel(parentCtx)
	m.sessions[sessionID] = cancel
	m.mu.Unlock()

	if model == "" {
		model = m.DefaultModel
	}
	srv := NewServer(Options{
		Store:          m.Store,
		Providers:      m.Providers,
		WorkspaceRoots: roots,
	})
	args := []string{"serve", sessionID}
	if model != "" {
		args = append(args, model)
	}
	m.wg.Add(1)
	go func() {
		defer m.wg.Done()
		defer func() {
			m.mu.Lock()
			delete(m.sessions, sessionID)
			m.mu.Unlock()
		}()
		_, _ = RunKernel(ctx, m.KernelBinary, args, srv)
	}()
	return nil
}

func (m *SessionManager) IsLive(sessionID string) bool {
	m.mu.Lock()
	defer m.mu.Unlock()
	_, ok := m.sessions[sessionID]
	return ok
}

func (m *SessionManager) StopSession(sessionID string) {
	m.mu.Lock()
	cancel, ok := m.sessions[sessionID]
	if ok {
		delete(m.sessions, sessionID)
	}
	m.mu.Unlock()
	if ok {
		cancel()
	}
}

func (m *SessionManager) StopAll() {
	m.mu.Lock()
	cancels := make([]context.CancelFunc, 0, len(m.sessions))
	for id, c := range m.sessions {
		cancels = append(cancels, c)
		delete(m.sessions, id)
	}
	m.mu.Unlock()
	for _, c := range cancels {
		c()
	}
	m.wg.Wait()
}
