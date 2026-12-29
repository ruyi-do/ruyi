package lsp

import (
	"context"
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
)

var (
	ErrUnavailable = errors.New("LSP_UNAVAILABLE")
	ErrUnsupported = errors.New("LSP_UNSUPPORTED_OP")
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

type Manager struct {
	configs []ServerConfig
}

func NewManager(configs []ServerConfig) *Manager {
	return &Manager{configs: append([]ServerConfig(nil), configs...)}
}

func (m *Manager) HasServers() bool {
	return m != nil && len(m.configs) > 0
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
	case ".py":
		return "python"
	case ".rs":
		return "rust"
	default:
		return "plaintext"
	}
}

// Query spawns the configured LSP server for a single request using Content-Length framing.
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
	default:
		return nil, fmt.Errorf("%w: %s", ErrUnsupported, q.Op)
	}
	src, err := os.ReadFile(q.Path)
	if err != nil {
		return nil, err
	}

	cmd := exec.CommandContext(ctx, cfg.Command[0], cfg.Command[1:]...)
	if len(roots) > 0 {
		cmd.Dir = roots[0]
	}
	stdin, err := cmd.StdinPipe()
	if err != nil {
		return nil, err
	}
	stdout, err := cmd.StdoutPipe()
	if err != nil {
		return nil, err
	}
	if err := cmd.Start(); err != nil {
		return nil, err
	}
	defer func() {
		_ = stdin.Close()
		_ = cmd.Wait()
	}()

	var writeMu sync.Mutex
	send := func(msg any) error {
		frame, err := EncodeFrame(msg)
		if err != nil {
			return err
		}
		writeMu.Lock()
		defer writeMu.Unlock()
		_, err = stdin.Write(frame)
		return err
	}
	dec := &FrameDecoder{}
	buf := make([]byte, 32*1024)
	readResp := func(targetID int) (json.RawMessage, error) {
		for {
			n, rErr := stdout.Read(buf)
			if n > 0 {
				msgs, dErr := dec.Push(buf[:n])
				if dErr != nil {
					return nil, dErr
				}
				for _, raw := range msgs {
					var env struct {
						ID     *int            `json:"id"`
						Result json.RawMessage `json:"result"`
						Error  json.RawMessage `json:"error"`
					}
					if json.Unmarshal(raw, &env) != nil || env.ID == nil || *env.ID != targetID {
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
			if rErr != nil {
				if rErr == io.EOF {
					return nil, io.EOF
				}
				return nil, rErr
			}
		}
	}

	rootURI := ""
	if len(roots) > 0 {
		rootURI = fileURI(roots[0])
	}
	if err := send(map[string]any{
		"jsonrpc": "2.0",
		"id":      1,
		"method":  "initialize",
		"params": map[string]any{
			"processId":    os.Getpid(),
			"rootUri":      rootURI,
			"capabilities": map[string]any{},
		},
	}); err != nil {
		return nil, err
	}
	if _, err := readResp(1); err != nil {
		return nil, err
	}
	if err := send(map[string]any{"jsonrpc": "2.0", "method": "initialized", "params": map[string]any{}}); err != nil {
		return nil, fmt.Errorf("send initialized: %w", err)
	}
	uri := fileURI(q.Path)
	if err := send(map[string]any{
		"jsonrpc": "2.0",
		"method":  "textDocument/didOpen",
		"params": map[string]any{
			"textDocument": map[string]any{
				"uri":        uri,
				"languageId": languageIDFor(q.Path),
				"version":    1,
				"text":       string(src),
			},
		},
	}); err != nil {
		return nil, fmt.Errorf("send didOpen: %w", err)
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
	if err := send(map[string]any{"jsonrpc": "2.0", "id": 2, "method": method, "params": reqParams}); err != nil {
		return nil, err
	}
	result, qErr := readResp(2)
	_ = send(map[string]any{"jsonrpc": "2.0", "id": 3, "method": "shutdown", "params": nil})
	_ = send(map[string]any{"jsonrpc": "2.0", "method": "exit"})
	return result, qErr
}
