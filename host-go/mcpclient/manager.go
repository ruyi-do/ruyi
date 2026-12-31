package mcpclient

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"

	"ruyi.local/host/ehabi"
	"ruyi.local/host/provider"
)

const (
	StatusConnected            = "connected"
	StatusError                = "error"
	StatusConnecting           = "connecting"
	StatusDisabled             = "disabled"
	StatusConfiguredUnattached = "configured_unattached"
)

var ErrUnknownServer = errors.New("unknown MCP server")

type ServerStatusInfo struct {
	Status    string   `json:"status"`
	ToolCount int      `json:"toolCount"`
	ToolNames []string `json:"toolNames"`
	Error     string   `json:"error,omitempty"`
}

type toolRoute struct {
	entry     *serverEntry
	rawName   string
	synthetic string
}

type serverEntry struct {
	name      string
	cfg       map[string]any
	transport transport
	status    string
	err       string
	toolNames []string
	rawTools  []mcpToolDef
	tools     []ehabi.McpTool
	caps      mcpCapabilities
	done      chan struct{}
}

type Manager struct {
	mu             sync.RWMutex
	configPath     string
	connectTimeout time.Duration
	states         map[string]*serverEntry
	routes         map[string]toolRoute
	closed         bool
}

func DefaultConfigPath() string {
	return filepath.Join(provider.RuyiHome(os.Getenv), "mcp.json")
}

func NewManager(configPath ...string) *Manager {
	m := &Manager{
		connectTimeout: 10 * time.Second,
		states:         make(map[string]*serverEntry),
		routes:         make(map[string]toolRoute),
	}
	if len(configPath) > 0 {
		m.configPath = configPath[0]
	}
	_ = m.loadInitial()
	return m
}

func (m *Manager) ConfigFilePath() string {
	m.mu.RLock()
	p := m.configPath
	m.mu.RUnlock()
	if p != "" {
		return p
	}
	return DefaultConfigPath()
}

func (m *Manager) loadInitial() error {
	cfgs, err := readServerConfigs(m.ConfigFilePath())
	if err != nil {
		return err
	}
	states := make(map[string]*serverEntry, len(cfgs))
	for name, cfg := range cfgs {
		st := &serverEntry{name: name, cfg: cloneMap(cfg), toolNames: []string{}, tools: []ehabi.McpTool{}, status: StatusConfiguredUnattached}
		if isDisabledEntry(cfg) {
			st.status = StatusDisabled
		}
		states[name] = st
	}
	m.mu.Lock()
	m.states = states
	m.rebuildRoutesLocked()
	m.mu.Unlock()
	return nil
}

func (m *Manager) StartBackground() {
	go func() {
		_ = m.Reload(context.Background())
	}()
}

func (m *Manager) Reload(ctx context.Context) error {
	cfgs, err := readServerConfigs(m.ConfigFilePath())
	if err != nil {
		return err
	}
	newStates := make(map[string]*serverEntry, len(cfgs))
	var connecting []*serverEntry
	for name, cfg := range cfgs {
		st := &serverEntry{name: name, cfg: cloneMap(cfg), toolNames: []string{}, tools: []ehabi.McpTool{}, status: StatusConfiguredUnattached}
		if isDisabledEntry(cfg) {
			st.status = StatusDisabled
		} else {
			st.status = StatusConnecting
			st.done = make(chan struct{})
			connecting = append(connecting, st)
		}
		newStates[name] = st
	}

	m.mu.Lock()
	if m.closed {
		m.mu.Unlock()
		return errors.New("MCP manager is closed")
	}
	oldClients := m.collectClientsLocked()
	m.states = newStates
	m.rebuildRoutesLocked()
	m.mu.Unlock()
	closeTransports(oldClients)

	for _, st := range connecting {
		go m.connectEntry(st)
	}
	for _, st := range connecting {
		select {
		case <-st.done:
		case <-ctx.Done():
			return ctx.Err()
		}
	}
	return nil
}

func (m *Manager) ReconnectServer(ctx context.Context, name string) error {
	cfgs, err := readServerConfigs(m.ConfigFilePath())
	if err != nil {
		return err
	}
	cfg, ok := cfgs[name]
	if !ok {
		m.RemoveServer(name)
		return fmt.Errorf("%w: %s", ErrUnknownServer, name)
	}
	st := &serverEntry{name: name, cfg: cloneMap(cfg), toolNames: []string{}, tools: []ehabi.McpTool{}, status: StatusConfiguredUnattached}
	if isDisabledEntry(cfg) {
		st.status = StatusDisabled
	} else {
		st.status = StatusConnecting
		st.done = make(chan struct{})
	}

	m.mu.Lock()
	if m.closed {
		m.mu.Unlock()
		if st.done != nil {
			close(st.done)
		}
		return errors.New("MCP manager is closed")
	}
	var old []transport
	if prev, exists := m.states[name]; exists && prev.transport != nil {
		old = append(old, prev.transport)
	}
	m.states[name] = st
	m.rebuildRoutesLocked()
	m.mu.Unlock()
	closeTransports(old)

	if st.done == nil {
		return nil
	}
	go m.connectEntry(st)
	select {
	case <-st.done:
		return nil
	case <-ctx.Done():
		return ctx.Err()
	}
}

func (m *Manager) connectEntry(st *serverEntry) {
	defer close(st.done)
	ctx, cancel := context.WithTimeout(context.Background(), m.connectTimeout)
	defer cancel()

	t, caps, err := connectTransport(ctx, st.cfg)
	var defs []mcpToolDef
	if err == nil {
		defs, err = listTools(ctx, t)
	}

	m.mu.Lock()
	if m.states[st.name] != st || m.closed {
		m.mu.Unlock()
		if t != nil {
			_ = t.close()
		}
		return
	}
	if err != nil {
		st.status = StatusError
		st.err = err.Error()
		st.transport = nil
		st.rawTools = nil
		st.caps = mcpCapabilities{}
		m.rebuildRoutesLocked()
		m.mu.Unlock()
		if t != nil {
			_ = t.close()
		}
		return
	}
	st.transport = t
	st.status = StatusConnected
	st.err = ""
	st.rawTools = defs
	st.caps = caps
	m.rebuildRoutesLocked()
	m.mu.Unlock()
}

func (m *Manager) RemoveServer(name string) {
	m.mu.Lock()
	st, ok := m.states[name]
	delete(m.states, name)
	m.rebuildRoutesLocked()
	m.mu.Unlock()
	if ok && st.transport != nil {
		_ = st.transport.close()
	}
}

func (m *Manager) UpsertServerConfig(name string, cfg map[string]any) error {
	return UpsertServerAt(m.ConfigFilePath(), name, cfg)
}

func (m *Manager) DeleteServerConfig(name string) error {
	return DeleteServerAt(m.ConfigFilePath(), name)
}

func (m *Manager) Close() {
	m.mu.Lock()
	if m.closed {
		m.mu.Unlock()
		return
	}
	m.closed = true
	clients := m.collectClientsLocked()
	for name, st := range m.states {
		st.transport = nil
		if st.status == StatusConnected {
			st.status = StatusConfiguredUnattached
			st.toolNames = []string{}
			st.rawTools = nil
		}
		m.states[name] = st
	}
	m.rebuildRoutesLocked()
	m.mu.Unlock()
	closeTransports(clients)
}

func (m *Manager) collectClientsLocked() []transport {
	out := make([]transport, 0, len(m.states))
	for _, st := range m.states {
		if st.transport != nil {
			out = append(out, st.transport)
		}
	}
	return out
}

func closeTransports(ts []transport) {
	for _, t := range ts {
		_ = t.close()
	}
}

func (m *Manager) rebuildRoutesLocked() {
	m.routes = make(map[string]toolRoute)
	names := make([]string, 0, len(m.states))
	for name := range m.states {
		names = append(names, name)
	}
	sort.Strings(names)
	for _, name := range names {
		st := m.states[name]
		if st.status != StatusConnected {
			st.tools = []ehabi.McpTool{}
			st.toolNames = []string{}
			continue
		}
		tools := make([]ehabi.McpTool, 0, len(st.rawTools)+len(syntheticToolDefs))
		for _, td := range st.rawTools {
			candidate := namespacedToolName(name, td.Name)
			if _, exists := m.routes[candidate]; exists {
				candidate = withHashSuffix(candidate, name+"\x00"+td.Name)
			}
			tools = append(tools, ehabi.McpTool{
				Name:           candidate,
				Description:    td.Description,
				ParametersJSON: schemaString(td.InputSchema),
			})
			m.routes[candidate] = toolRoute{entry: st, rawName: td.Name}
		}
		for _, sd := range syntheticToolDefs {
			if !st.caps.supportsSynthetic(sd.kind) {
				continue
			}
			candidate := namespacedToolName(name, sd.kind)
			if _, exists := m.routes[candidate]; exists {
				candidate = withHashSuffix(candidate, name+"\x00synthetic\x00"+sd.kind)
			}
			tools = append(tools, ehabi.McpTool{
				Name:           candidate,
				Description:    sd.description,
				ParametersJSON: schemaString(sd.inputSchema),
			})
			m.routes[candidate] = toolRoute{entry: st, rawName: sd.kind, synthetic: sd.kind}
		}
		sort.SliceStable(tools, func(i, j int) bool {
			return tools[i].Name < tools[j].Name
		})
		st.tools = tools
		st.toolNames = make([]string, 0, len(tools))
		for _, tool := range tools {
			st.toolNames = append(st.toolNames, tool.Name)
		}
	}
}

func (m *Manager) ListTools() []ehabi.McpTool {
	m.mu.RLock()
	defer m.mu.RUnlock()
	names := make([]string, 0, len(m.states))
	for name := range m.states {
		names = append(names, name)
	}
	sort.Strings(names)
	out := []ehabi.McpTool{}
	for _, name := range names {
		st := m.states[name]
		if st.status == StatusConnected {
			out = append(out, st.tools...)
		}
	}
	return out
}

func (m *Manager) CallTool(ctx context.Context, name string, arguments json.RawMessage) (string, bool, error) {
	m.mu.RLock()
	var target *serverEntry
	var rawName string
	var synthetic string
	if rt, ok := m.routes[name]; ok {
		target = rt.entry
		rawName = rt.rawName
		synthetic = rt.synthetic
	} else {
		for _, st := range m.states {
			if st.status != StatusConnected {
				continue
			}
			if hasRawTool(st, name) {
				if target != nil {
					m.mu.RUnlock()
					return "", false, fmt.Errorf("MCP tool name %q is ambiguous across servers; use namespaced tool name", name)
				}
				target = st
				rawName = name
			}
		}
	}
	if target == nil || target.status != StatusConnected || target.transport == nil {
		m.mu.RUnlock()
		return "", false, fmt.Errorf("MCP tool %q not found or server is not connected", name)
	}
	t := target.transport
	m.mu.RUnlock()

	if len(strings.TrimSpace(string(arguments))) == 0 {
		arguments = json.RawMessage("{}")
	}
	if _, ok := ctx.Deadline(); !ok {
		var cancel context.CancelFunc
		ctx, cancel = context.WithTimeout(ctx, 60*time.Second)
		defer cancel()
	}
	if synthetic != "" {
		return callSyntheticTool(ctx, t, synthetic, arguments)
	}
	return callRemoteTool(ctx, t, rawName, arguments)
}

func hasRawTool(st *serverEntry, rawName string) bool {
	for _, td := range st.rawTools {
		if td.Name == rawName {
			return true
		}
	}
	return false
}

func (m *Manager) ServerStatus(name string) (ServerStatusInfo, bool) {
	m.mu.RLock()
	defer m.mu.RUnlock()
	st, ok := m.states[name]
	if !ok {
		return ServerStatusInfo{}, false
	}
	return st.info(), true
}

func (m *Manager) Statuses() map[string]ServerStatusInfo {
	m.mu.RLock()
	defer m.mu.RUnlock()
	out := make(map[string]ServerStatusInfo, len(m.states))
	for name, st := range m.states {
		out[name] = st.info()
	}
	return out
}

func (st *serverEntry) info() ServerStatusInfo {
	names := append([]string(nil), st.toolNames...)
	if names == nil {
		names = []string{}
	}
	sort.Strings(names)
	count := len(names)
	if st.status != StatusConnected {
		count = 0
		names = []string{}
	}
	return ServerStatusInfo{
		Status:    st.status,
		ToolCount: count,
		ToolNames: names,
		Error:     st.err,
	}
}

func (m *Manager) TestServer(ctx context.Context, name string) (int, []string, error) {
	cfgs, err := readServerConfigs(m.ConfigFilePath())
	if err != nil {
		return 0, nil, err
	}
	cfg, ok := cfgs[name]
	if !ok {
		return 0, nil, fmt.Errorf("%w: %s", ErrUnknownServer, name)
	}
	return TestConfig(ctx, cfg)
}

func TestConfig(ctx context.Context, cfg map[string]any) (int, []string, error) {
	if _, hasDeadline := ctx.Deadline(); !hasDeadline {
		var cancel context.CancelFunc
		ctx, cancel = context.WithTimeout(ctx, 10*time.Second)
		defer cancel()
	}
	t, _, err := connectTransport(ctx, cfg)
	if err != nil {
		return 0, nil, err
	}
	defer t.close()
	defs, err := listTools(ctx, t)
	if err != nil {
		return 0, nil, err
	}
	names := make([]string, 0, len(defs))
	for _, d := range defs {
		names = append(names, d.Name)
	}
	sort.Strings(names)
	return len(names), names, nil
}

func namespacedToolName(serverName, toolName string) string {
	base := sanitizeToolPart(serverName) + "__" + sanitizeToolPart(toolName)
	if len(base) <= 64 {
		return base
	}
	return withHashSuffix(base, serverName+"\x00"+toolName)
}

func withHashSuffix(base, seed string) string {
	sum := sha256.Sum256([]byte(seed))
	suffix := "_" + hex.EncodeToString(sum[:4])
	prefix := strings.TrimRight(base[:min(len(base), 64-len(suffix))], "_")
	return prefix + suffix
}

func sanitizeToolPart(s string) string {
	var b strings.Builder
	for _, r := range s {
		if (r >= 'a' && r <= 'z') || (r >= 'A' && r <= 'Z') || (r >= '0' && r <= '9') || r == '_' {
			b.WriteRune(r)
		} else {
			b.WriteByte('_')
		}
	}
	out := strings.Trim(b.String(), "_")
	if out == "" {
		return "mcp"
	}
	return out
}

func schemaString(raw json.RawMessage) string {
	trimmed := strings.TrimSpace(string(raw))
	if trimmed == "" || trimmed == "null" {
		return "{}"
	}
	return trimmed
}

func cloneMap(in map[string]any) map[string]any {
	out := make(map[string]any, len(in))
	for k, v := range in {
		out[k] = v
	}
	return out
}

func ReadServers() (map[string]map[string]any, error) {
	return readServerConfigs(DefaultConfigPath())
}

func readServerConfigs(path string) (map[string]map[string]any, error) {
	doc, err := readRawDoc(path)
	if err != nil {
		return nil, err
	}
	out := make(map[string]map[string]any)
	rawServers, _ := doc["mcpServers"].(map[string]any)
	for name, v := range rawServers {
		if m, ok := v.(map[string]any); ok {
			out[name] = cloneMap(m)
		}
	}
	return out, nil
}

func readRawDoc(path string) (map[string]any, error) {
	raw, err := os.ReadFile(path)
	if err != nil {
		if os.IsNotExist(err) {
			return map[string]any{"mcpServers": map[string]any{}}, nil
		}
		return nil, err
	}
	var doc map[string]any
	if err := json.Unmarshal(raw, &doc); err != nil {
		return nil, fmt.Errorf("parse %s: %w", path, err)
	}
	if doc == nil {
		doc = map[string]any{}
	}
	return doc, nil
}

func UpsertServer(name string, cfg map[string]any) error {
	return updateServerDoc("", func(servers map[string]any) {
		servers[name] = cloneMap(cfg)
	})
}

func UpsertServerAt(path, name string, cfg map[string]any) error {
	return updateServerDoc(path, func(servers map[string]any) {
		servers[name] = cloneMap(cfg)
	})
}

func DeleteServer(name string) error {
	return updateServerDoc("", func(servers map[string]any) {
		delete(servers, name)
	})
}

func DeleteServerAt(path, name string) error {
	return updateServerDoc(path, func(servers map[string]any) {
		delete(servers, name)
	})
}

var serverDocMu sync.Mutex

func updateServerDoc(path string, fn func(map[string]any)) error {
	serverDocMu.Lock()
	defer serverDocMu.Unlock()
	if path == "" {
		path = DefaultConfigPath()
	}
	doc, err := readRawDoc(path)
	if err != nil {
		return err
	}
	servers, _ := doc["mcpServers"].(map[string]any)
	if servers == nil {
		servers = map[string]any{}
	}
	doc["mcpServers"] = servers
	fn(servers)
	data, err := json.MarshalIndent(doc, "", "  ")
	if err != nil {
		return err
	}
	data = append(data, '\n')
	dir := filepath.Dir(path)
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return err
	}
	tmp, err := os.CreateTemp(dir, ".mcp.json-*")
	if err != nil {
		return err
	}
	tmpName := tmp.Name()
	defer os.Remove(tmpName)
	if err := tmp.Chmod(0o600); err != nil {
		_ = tmp.Close()
		return err
	}
	if _, err := tmp.Write(data); err != nil {
		_ = tmp.Close()
		return err
	}
	if err := tmp.Close(); err != nil {
		return err
	}
	return os.Rename(tmpName, path)
}
