package lsp

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestHelperLSPServer(t *testing.T) {
	if os.Getenv("RUYI_LSP_HELPER") != "1" {
		return
	}
	dec := &FrameDecoder{}
	buf := make([]byte, 8192)
	for {
		n, err := os.Stdin.Read(buf)
		if n > 0 {
			msgs, dErr := dec.Push(buf[:n])
			if dErr != nil {
				os.Exit(2)
			}
			for _, raw := range msgs {
				var req struct {
					ID     *int            `json:"id"`
					Method string          `json:"method"`
					Params json.RawMessage `json:"params"`
				}
				if json.Unmarshal(raw, &req) != nil {
					continue
				}
				if req.Method == "exit" {
					os.Exit(0)
				}
				if req.ID == nil {
					continue
				}
				var resp map[string]any
				switch req.Method {
				case "initialize":
					resp = map[string]any{"jsonrpc": "2.0", "id": *req.ID, "result": map[string]any{"capabilities": map[string]any{}}}
				case "textDocument/hover":
					resp = map[string]any{"jsonrpc": "2.0", "id": *req.ID, "result": map[string]any{"contents": "hover-ok"}}
				case "textDocument/documentSymbol":
					resp = map[string]any{"jsonrpc": "2.0", "id": *req.ID, "result": []map[string]any{{"name": "Main"}}}
				case "textDocument/references":
					resp = map[string]any{"jsonrpc": "2.0", "id": *req.ID, "result": []map[string]any{{"uri": "file:///a.go"}}}
				case "shutdown":
					resp = map[string]any{"jsonrpc": "2.0", "id": *req.ID, "result": nil}
				default:
					resp = map[string]any{"jsonrpc": "2.0", "id": *req.ID, "error": map[string]any{"code": -32601, "message": "method not found"}}
				}
				frame, _ := EncodeFrame(resp)
				_, _ = os.Stdout.Write(frame)
			}
		}
		if err != nil {
			if err == io.EOF {
				os.Exit(0)
			}
			os.Exit(3)
		}
	}
}

func TestManagerHelpersAndQuery(t *testing.T) {
	var nilMgr *Manager
	if nilMgr.HasServers() {
		t.Fatal("nil Manager must report HasServers=false")
	}
	if _, err := nilMgr.Query(context.Background(), nil, QueryParams{Op: "hover", Path: "a.go"}); !errors.Is(err, ErrUnavailable) {
		t.Fatalf("expected ErrUnavailable, got %v", err)
	}
	if got := languageIDFor("main.go"); got != "go" {
		t.Fatalf("unexpected languageId for .go: %q", got)
	}
	if got := languageIDFor("a.tsx"); got != "typescriptreact" {
		t.Fatalf("unexpected languageId for .tsx: %q", got)
	}
	if got := languageIDFor("README.md"); got != "plaintext" {
		t.Fatalf("unexpected languageId for .md: %q", got)
	}
	if got := fileURI("/tmp/foo/bar.go"); !strings.HasPrefix(got, "file:///tmp/foo/bar.go") {
		t.Fatalf("unexpected fileURI: %q", got)
	}

	root := t.TempDir()
	sample := filepath.Join(root, "sample.go")
	if err := os.WriteFile(sample, []byte("package main\nfunc main() {}\n"), 0o600); err != nil {
		t.Fatalf("write sample failed: %v", err)
	}

	t.Setenv("RUYI_LSP_HELPER", "1")
	mgr := NewManager([]ServerConfig{{
		Command:    []string{os.Args[0], "-test.run=^TestHelperLSPServer$"},
		Extensions: []string{".go"},
	}})
	if !mgr.HasServers() {
		t.Fatal("expected HasServers=true")
	}
	if _, err := mgr.Query(context.Background(), []string{root}, QueryParams{Op: "unknownOp", Path: sample}); !errors.Is(err, ErrUnsupported) {
		t.Fatalf("expected ErrUnsupported, got %v", err)
	}
	if _, err := mgr.Query(context.Background(), []string{root}, QueryParams{Op: "hover", Path: filepath.Join(root, "note.txt")}); !errors.Is(err, ErrUnavailable) {
		t.Fatalf("expected ErrUnavailable for .txt, got %v", err)
	}

	for _, op := range []string{"hover", "documentSymbol", "references"} {
		res, err := mgr.Query(context.Background(), []string{root}, QueryParams{Op: op, Path: sample, Line: 1, Character: 5, IncludeDeclaration: true})
		if err != nil {
			t.Fatalf("Query(%s) failed: %v", op, err)
		}
		if len(res) == 0 || string(res) == "null" {
			t.Fatalf("Query(%s) returned empty result: %s", op, string(res))
		}
	}
	mgr.Close()
}

func TestWarmSessionReusesProcessAndSendsDidChange(t *testing.T) {
	if os.Getenv("RUYI_LSP_COUNTER_HELPER") == "1" {
		logFile := os.Getenv("RUYI_LSP_COUNTER_LOG")
		appendLog := func(s string) {
			f, err := os.OpenFile(logFile, os.O_CREATE|os.O_APPEND|os.O_WRONLY, 0o600)
			if err == nil {
				_, _ = f.WriteString(s + "\n")
				_ = f.Close()
			}
		}
		dec := &FrameDecoder{}
		buf := make([]byte, 8192)
		for {
			n, err := os.Stdin.Read(buf)
			if n > 0 {
				msgs, dErr := dec.Push(buf[:n])
				if dErr != nil {
					os.Exit(2)
				}
				for _, raw := range msgs {
					var req struct {
						ID     *int   `json:"id"`
						Method string `json:"method"`
					}
					if json.Unmarshal(raw, &req) != nil {
						continue
					}
					appendLog(req.Method)
					if req.Method == "exit" {
						os.Exit(0)
					}
					if req.ID == nil {
						continue
					}
					resp := map[string]any{"jsonrpc": "2.0", "id": *req.ID, "result": map[string]any{"ok": true}}
					if req.Method == "shutdown" {
						resp["result"] = nil
					}
					frame, _ := EncodeFrame(resp)
					_, _ = os.Stdout.Write(frame)
				}
			}
			if err != nil {
				os.Exit(0)
			}
		}
	}

	root := t.TempDir()
	logFile := filepath.Join(root, "methods.log")
	sample := filepath.Join(root, "main.dart")
	if err := os.WriteFile(sample, []byte("void main() {}\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if got := languageIDFor(sample); got != "dart" {
		t.Fatalf("expected dart languageId, got %q", got)
	}

	t.Setenv("RUYI_LSP_COUNTER_HELPER", "1")
	t.Setenv("RUYI_LSP_COUNTER_LOG", logFile)
	mgr := NewManager([]ServerConfig{{
		Command:    []string{os.Args[0], "-test.run=^TestWarmSessionReusesProcessAndSendsDidChange$"},
		Extensions: []string{".dart"},
	}})
	defer mgr.Close()

	for i := 0; i < 2; i++ {
		if _, err := mgr.Query(context.Background(), []string{root}, QueryParams{Op: "hover", Path: sample}); err != nil {
			t.Fatalf("query %d failed: %v", i, err)
		}
	}
	if err := os.WriteFile(sample, []byte("void main() { print(1); }\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if _, err := mgr.Query(context.Background(), []string{root}, QueryParams{Op: "hover", Path: sample}); err != nil {
		t.Fatalf("query after edit failed: %v", err)
	}
	mgr.Close()

	raw, err := os.ReadFile(logFile)
	if err != nil {
		t.Fatal(err)
	}
	log := string(raw)
	if got := strings.Count(log, "initialize\n"); got != 1 {
		t.Fatalf("expected single warm initialize, got %d in:\n%s", got, log)
	}
	if got := strings.Count(log, "textDocument/didOpen\n"); got != 1 {
		t.Fatalf("expected single didOpen, got %d in:\n%s", got, log)
	}
	if got := strings.Count(log, "textDocument/didChange\n"); got != 1 {
		t.Fatalf("expected single didChange after edit, got %d in:\n%s", got, log)
	}
}

func TestSessionRecoversFromCrashAndRejectsOversizedFile(t *testing.T) {
	if os.Getenv("RUYI_LSP_CRASH_HELPER") == "1" {
		flagFile := os.Getenv("RUYI_LSP_CRASH_FLAG")
		dec := &FrameDecoder{}
		buf := make([]byte, 8192)
		for {
			n, err := os.Stdin.Read(buf)
			if n > 0 {
				msgs, _ := dec.Push(buf[:n])
				for _, raw := range msgs {
					var req struct {
						ID     *int   `json:"id"`
						Method string `json:"method"`
					}
					if json.Unmarshal(raw, &req) != nil {
						continue
					}
					if req.Method == "exit" {
						os.Exit(0)
					}
					if req.ID == nil {
						continue
					}
					if req.Method == "textDocument/hover" {
						if _, statErr := os.Stat(flagFile); os.IsNotExist(statErr) {
							_ = os.WriteFile(flagFile, []byte("crashed"), 0o600)
							os.Exit(1)
						}
					}
					resp := map[string]any{"jsonrpc": "2.0", "id": *req.ID, "result": map[string]any{"recovered": true}}
					if req.Method == "shutdown" {
						resp["result"] = nil
					}
					frame, _ := EncodeFrame(resp)
					_, _ = os.Stdout.Write(frame)
				}
			}
			if err != nil {
				os.Exit(0)
			}
		}
	}

	root := t.TempDir()
	sample := filepath.Join(root, "a.go")
	if err := os.WriteFile(sample, []byte("package a\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	huge := filepath.Join(root, "huge.go")
	f, err := os.Create(huge)
	if err != nil {
		t.Fatal(err)
	}
	if err := f.Truncate(maxSourceBytes + 1); err != nil {
		_ = f.Close()
		t.Fatal(err)
	}
	_ = f.Close()

	flagFile := filepath.Join(root, "crashed.once")
	t.Setenv("RUYI_LSP_CRASH_HELPER", "1")
	t.Setenv("RUYI_LSP_CRASH_FLAG", flagFile)
	mgr := NewManager([]ServerConfig{{
		Command:    []string{os.Args[0], "-test.run=^TestSessionRecoversFromCrashAndRejectsOversizedFile$"},
		Extensions: []string{".go"},
	}})
	defer mgr.Close()

	if _, err := mgr.Query(context.Background(), []string{root}, QueryParams{Op: "hover", Path: huge}); !errors.Is(err, ErrFileTooBig) {
		t.Fatalf("expected ErrFileTooBig, got %v", err)
	}

	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	res, err := mgr.Query(ctx, []string{root}, QueryParams{Op: "hover", Path: sample})
	if err != nil {
		t.Fatalf("expected transparent restart recovery, got error: %v", err)
	}
	if !strings.Contains(string(res), "recovered") {
		t.Fatalf("unexpected recovery result: %s", string(res))
	}
}

func TestSessionCancelAndInitDiagnostics(t *testing.T) {
	if os.Getenv("RUYI_LSP_HANG_HELPER") == "1" {
		dec := &FrameDecoder{}
		buf := make([]byte, 8192)
		for {
			n, err := os.Stdin.Read(buf)
			if n > 0 {
				msgs, _ := dec.Push(buf[:n])
				for _, raw := range msgs {
					var req struct {
						ID     *int   `json:"id"`
						Method string `json:"method"`
					}
					if json.Unmarshal(raw, &req) != nil || req.ID == nil {
						continue
					}
					if req.Method == "initialize" {
						frame, _ := EncodeFrame(map[string]any{"jsonrpc": "2.0", "id": *req.ID, "result": map[string]any{}})
						_, _ = os.Stdout.Write(frame)
						continue
					}
					if req.Method == "textDocument/hover" {
						time.Sleep(10 * time.Second)
					}
				}
			}
			if err != nil {
				os.Exit(0)
			}
		}
	}

	root := t.TempDir()
	sample := filepath.Join(root, "a.go")
	if err := os.WriteFile(sample, []byte("package a\n"), 0o600); err != nil {
		t.Fatal(err)
	}

	t.Setenv("RUYI_LSP_HANG_HELPER", "1")
	mgr := NewManager([]ServerConfig{{
		Command:    []string{os.Args[0], "-test.run=^TestSessionCancelAndInitDiagnostics$"},
		Extensions: []string{".go"},
	}})
	defer mgr.Close()

	ctx, cancel := context.WithTimeout(context.Background(), 150*time.Millisecond)
	defer cancel()
	start := time.Now()
	if _, err := mgr.Query(ctx, []string{root}, QueryParams{Op: "hover", Path: sample}); !errors.Is(err, context.DeadlineExceeded) {
		t.Fatalf("expected DeadlineExceeded, got %v", err)
	}
	if elapsed := time.Since(start); elapsed > 3*time.Second {
		t.Fatalf("cancel took too long: %v", elapsed)
	}

	// Failing initialize surfaces stderr output.
	badMgr := NewManager([]ServerConfig{{
		Command:    []string{"/bin/sh", "-c", "echo boom-lsp-stderr >&2; exit 1"},
		Extensions: []string{".go"},
	}})
	defer badMgr.Close()
	if _, err := badMgr.Query(context.Background(), []string{root}, QueryParams{Op: "hover", Path: sample}); err == nil || !strings.Contains(err.Error(), "boom-lsp-stderr") {
		t.Fatalf("expected stderr diagnostic in error, got %v", err)
	}

	// Expanded language IDs.
	wantLangs := map[string]string{
		"a.swift": "swift", "a.kt": "kotlin", "a.java": "java", "a.c": "c",
		"a.cpp": "cpp", "a.rb": "ruby", "a.sh": "shellscript", "a.json": "json",
		"a.yaml": "yaml", "a.toml": "toml", "a.sql": "sql", "a.jsx": "javascriptreact",
	}
	for file, want := range wantLangs {
		if got := languageIDFor(file); got != want {
			t.Fatalf("languageIDFor(%s) = %q, want %q", file, got, want)
		}
	}
}

func TestHelperLSPDiagnosticsServer(t *testing.T) {
	mode := os.Getenv("RUYI_LSP_DIAG_HELPER")
	if mode == "" {
		return
	}
	send := func(payload any) {
		frame, _ := EncodeFrame(payload)
		_, _ = os.Stdout.Write(frame)
	}
	dec := &FrameDecoder{}
	buf := make([]byte, 8192)
	for {
		n, err := os.Stdin.Read(buf)
		if n > 0 {
			msgs, dErr := dec.Push(buf[:n])
			if dErr != nil {
				os.Exit(2)
			}
			for _, raw := range msgs {
				var req struct {
					ID     *int            `json:"id"`
					Method string          `json:"method"`
					Params json.RawMessage `json:"params"`
				}
				if json.Unmarshal(raw, &req) != nil {
					continue
				}
				if req.Method == "exit" {
					os.Exit(0)
				}
				switch req.Method {
				case "textDocument/didOpen", "textDocument/didChange":
					if mode == "publish" || mode == "fallback" {
						var doc struct {
							TextDocument struct {
								URI string `json:"uri"`
							} `json:"textDocument"`
						}
						_ = json.Unmarshal(req.Params, &doc)
						diags := []map[string]any{}
						if !strings.Contains(doc.TextDocument.URI, "clean") {
							diags = append(diags, map[string]any{
								"range":    map[string]any{"start": map[string]any{"line": 0, "character": 0}, "end": map[string]any{"line": 0, "character": 1}},
								"severity": 1,
								"message":  "publish-diag",
								"source":   "fake",
								"code":     "P1",
							})
						}
						send(map[string]any{
							"jsonrpc": "2.0",
							"method":  "textDocument/publishDiagnostics",
							"params":  map[string]any{"uri": doc.TextDocument.URI, "diagnostics": diags},
						})
					}
					continue
				}
				if req.ID == nil {
					continue
				}
				var resp map[string]any
				switch req.Method {
				case "initialize":
					caps := map[string]any{}
					if mode == "pull" || mode == "fallback" {
						caps["diagnosticProvider"] = map[string]any{"interFileDependencies": true, "workspaceDiagnostics": false}
					}
					resp = map[string]any{"jsonrpc": "2.0", "id": *req.ID, "result": map[string]any{"capabilities": caps}}
				case "textDocument/diagnostic":
					if mode == "fallback" {
						resp = map[string]any{"jsonrpc": "2.0", "id": *req.ID, "error": map[string]any{"code": -32601, "message": "method not found"}}
					} else {
						var p struct {
							TextDocument struct {
								URI string `json:"uri"`
							} `json:"textDocument"`
						}
						_ = json.Unmarshal(req.Params, &p)
						items := []map[string]any{}
						if !strings.Contains(p.TextDocument.URI, "clean") {
							items = append(items, map[string]any{
								"range":    map[string]any{"start": map[string]any{"line": 0, "character": 0}, "end": map[string]any{"line": 0, "character": 1}},
								"severity": 1,
								"message":  "pull-diag",
								"source":   "fake",
								"code":     "E1",
							})
						}
						resp = map[string]any{"jsonrpc": "2.0", "id": *req.ID, "result": map[string]any{"kind": "full", "items": items}}
					}
				case "textDocument/hover":
					resp = map[string]any{"jsonrpc": "2.0", "id": *req.ID, "result": map[string]any{"contents": "hover-ok"}}
				case "shutdown":
					resp = map[string]any{"jsonrpc": "2.0", "id": *req.ID, "result": nil}
				default:
					resp = map[string]any{"jsonrpc": "2.0", "id": *req.ID, "error": map[string]any{"code": -32601, "message": "method not found"}}
				}
				send(resp)
			}
		}
		if err != nil {
			os.Exit(0)
		}
	}
}

func TestDiagnosticsPullPublishFallbackAndSessionCoherence(t *testing.T) {
	for _, tc := range []struct {
		mode     string
		wantDiag string
	}{
		{"pull", "pull-diag"},
		{"publish", "publish-diag"},
		{"fallback", "publish-diag"},
		{"silent", ""},
	} {
		t.Run(tc.mode, func(t *testing.T) {
			root := t.TempDir()
			sample := filepath.Join(root, "main.go")
			if err := os.WriteFile(sample, []byte("package main\nfunc main() {}\n"), 0o600); err != nil {
				t.Fatal(err)
			}
			clean := filepath.Join(root, "clean.go")
			if err := os.WriteFile(clean, []byte("package main\n"), 0o600); err != nil {
				t.Fatal(err)
			}
			t.Setenv("RUYI_LSP_DIAG_HELPER", tc.mode)
			mgr := NewManager([]ServerConfig{{
				Command:    []string{os.Args[0], "-test.run=^TestHelperLSPDiagnosticsServer$"},
				Extensions: []string{".go"},
			}})
			defer mgr.Close()
			ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
			defer cancel()

			res, err := mgr.Query(ctx, []string{root}, QueryParams{Op: "diagnostics", Path: sample})
			if err != nil {
				t.Fatalf("diagnostics failed: %v", err)
			}
			if !json.Valid(res) || len(res) == 0 || res[0] != '[' {
				t.Fatalf("diagnostics must be a JSON array, got %s", res)
			}
			if tc.wantDiag != "" {
				if !strings.Contains(string(res), tc.wantDiag) {
					t.Fatalf("expected %q in diagnostics, got %s", tc.wantDiag, res)
				}
				for _, field := range []string{`"range"`, `"severity"`, `"message"`, `"source"`, `"code"`} {
					if !strings.Contains(string(res), field) {
						t.Fatalf("diagnostics missing %s: %s", field, res)
					}
				}
			} else if string(res) != "[]" {
				t.Fatalf("expected empty diagnostics, got %s", res)
			}

			cleanRes, err := mgr.Query(ctx, []string{root}, QueryParams{Op: "diagnostics", Path: clean})
			if err != nil {
				t.Fatalf("clean diagnostics failed: %v", err)
			}
			if string(cleanRes) != "[]" {
				t.Fatalf("expected empty array for clean file, got %s", cleanRes)
			}

			// A normal query after diagnostics must still receive its own response.
			hoverRes, err := mgr.Query(ctx, []string{root}, QueryParams{Op: "hover", Path: sample, Line: 1, Character: 2})
			if err != nil {
				t.Fatalf("hover after diagnostics failed: %v", err)
			}
			if !strings.Contains(string(hoverRes), "hover-ok") {
				t.Fatalf("unexpected hover result after diagnostics: %s", hoverRes)
			}
		})
	}
}

func TestManagerEvictIdle(t *testing.T) {
	var nilMgr *Manager
	if n := nilMgr.EvictIdle(time.Minute); n != 0 {
		t.Fatalf("expected 0 from nil manager, got %d", n)
	}
	root := t.TempDir()
	sample := filepath.Join(root, "a.go")
	if err := os.WriteFile(sample, []byte("package a\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	t.Setenv("RUYI_LSP_HELPER", "1")
	mgr := NewManager([]ServerConfig{{
		Command:    []string{os.Args[0], "-test.run=^TestHelperLSPServer$"},
		Extensions: []string{".go"},
	}})
	defer mgr.Close()
	if _, err := mgr.Query(context.Background(), []string{root}, QueryParams{Op: "hover", Path: sample}); err != nil {
		t.Fatal(err)
	}
	if evicted := mgr.EvictIdle(time.Hour); evicted != 0 {
		t.Fatalf("expected active session retained, evicted=%d", evicted)
	}
	time.Sleep(10 * time.Millisecond)
	if evicted := mgr.EvictIdle(time.Millisecond); evicted != 1 {
		t.Fatalf("expected 1 idle session evicted, got %d", evicted)
	}
}
