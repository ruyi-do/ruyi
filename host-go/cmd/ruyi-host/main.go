package main

import (
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"os/signal"
	"path/filepath"
	"strings"
	"syscall"
	"time"

	"ruyi.local/host/blob"
	"ruyi.local/host/browser"
	"ruyi.local/host/ehabi"
	"ruyi.local/host/eventstore"
	"ruyi.local/host/extensions"
	"ruyi.local/host/httpapi"
	"ruyi.local/host/jobs"
	"ruyi.local/host/lsp"
	"ruyi.local/host/mcpclient"
	"ruyi.local/host/provider"
	"ruyi.local/host/snapshot"
)

// defaultOTelWatermarkPath persists the per-session OTLP export watermark under
// the active RUYI_HOME so host restarts do not re-post unchanged traces.
func defaultOTelWatermarkPath() string {
	return filepath.Join(provider.RuyiHome(os.Getenv), "otel_export_watermarks.json")
}

func defaultStatePath(explicit, fallback string, rel ...string) string {
	if explicit != "" {
		return explicit
	}
	if ruyiHome := provider.RuyiHome(os.Getenv); ruyiHome != "" {
		parts := append([]string{ruyiHome}, rel...)
		return filepath.Join(parts...)
	}
	return fallback
}

type hostRuntimeConfig struct {
	EnablePatch          bool
	EnableWebfetch       bool
	RequireWriteApproval bool
	WebSearchEndpoint    string
	VerifyCommand        string
	LSPServers           []lsp.ServerConfig
	OtelEndpoint         string
	OtelIntervalSeconds  int
	OtelHeaders          map[string]string
	TurnTokenBudget      int64
	TurnTimeBudgetMs     int64
}

func loadHostRuntimeConfig(paths []string) hostRuntimeConfig {
	cfg := hostRuntimeConfig{OtelIntervalSeconds: 30}
	for _, p := range paths {
		raw, err := os.ReadFile(p)
		if err != nil {
			continue
		}
		var doc struct {
			EnablePatch          *bool             `json:"enablePatch"`
			EnableWebfetch       *bool             `json:"enableWebfetch"`
			RequireWriteApproval *bool             `json:"requireWriteApproval"`
			WebSearchEndpoint    string            `json:"webSearchEndpoint"`
			VerifyCommand        string            `json:"verifyCommand"`
			OtelEndpoint         string            `json:"otelEndpoint"`
			OtelIntervalSeconds  *int              `json:"otelIntervalSeconds"`
			OtelHeaders          map[string]string `json:"otelHeaders"`
			TurnTokenBudget      *int64            `json:"turnTokenBudget"`
			TurnTimeBudgetMs     *int64            `json:"turnTimeBudgetMs"`
			LSP                  []struct {
				Command    []string `json:"command"`
				Extensions []string `json:"extensions"`
			} `json:"lsp"`
		}
		if json.Unmarshal(raw, &doc) != nil {
			continue
		}
		if doc.EnablePatch != nil {
			cfg.EnablePatch = *doc.EnablePatch
		}
		if doc.EnableWebfetch != nil {
			cfg.EnableWebfetch = *doc.EnableWebfetch
		}
		if doc.RequireWriteApproval != nil {
			cfg.RequireWriteApproval = *doc.RequireWriteApproval
		}
		if strings.TrimSpace(doc.WebSearchEndpoint) != "" {
			cfg.WebSearchEndpoint = strings.TrimSpace(doc.WebSearchEndpoint)
		}
		if strings.TrimSpace(doc.VerifyCommand) != "" {
			cfg.VerifyCommand = strings.TrimSpace(doc.VerifyCommand)
		}
		if ep := strings.TrimSpace(doc.OtelEndpoint); ep != "" {
			cfg.OtelEndpoint = ep
		}
		if doc.OtelIntervalSeconds != nil && *doc.OtelIntervalSeconds > 0 {
			cfg.OtelIntervalSeconds = *doc.OtelIntervalSeconds
		}
		if doc.TurnTokenBudget != nil && *doc.TurnTokenBudget > 0 {
			cfg.TurnTokenBudget = *doc.TurnTokenBudget
		}
		if doc.TurnTimeBudgetMs != nil && *doc.TurnTimeBudgetMs > 0 {
			cfg.TurnTimeBudgetMs = *doc.TurnTimeBudgetMs
		}
		for k, v := range doc.OtelHeaders {
			if strings.TrimSpace(k) == "" {
				continue
			}
			if cfg.OtelHeaders == nil {
				cfg.OtelHeaders = map[string]string{}
			}
			cfg.OtelHeaders[k] = v
		}
		for _, srv := range doc.LSP {
			if len(srv.Command) == 0 || srv.Command[0] == "" {
				continue
			}
			cfg.LSPServers = append(cfg.LSPServers, lsp.ServerConfig{
				Command:    srv.Command,
				Extensions: srv.Extensions,
			})
		}
	}
	return cfg
}

// loadVerifyCommandSetting re-reads the config files and reports the current
// verifyCommand. configured is true when any readable config file carries a
// verifyCommand key (an empty string explicitly disables verification).
func loadVerifyCommandSetting(paths []string) (command string, configured bool) {
	for _, p := range paths {
		raw, err := os.ReadFile(p)
		if err != nil {
			continue
		}
		var doc struct {
			VerifyCommand *string `json:"verifyCommand"`
		}
		if json.Unmarshal(raw, &doc) != nil || doc.VerifyCommand == nil {
			continue
		}
		command = strings.TrimSpace(*doc.VerifyCommand)
		configured = true
	}
	return command, configured
}

func main() {
	host := flag.String("host", "127.0.0.1", "Bind address")
	port := flag.Int("port", 8788, "Listen port")
	token := flag.String("token", os.Getenv("RUYI_CLIENT_TOKEN"), "Optional Bearer client token")
	defaultModel := flag.String("model", os.Getenv("RUYI_MODEL"), "Default provider/model")
	blobRoot := flag.String("blobs", "", "Blob store directory (default: ~/.ruyi/blobs)")
	snapRoot := flag.String("snapshots", "", "Shadow-git snapshot directory (default: ~/.ruyi/snapshots)")
	dbPath := flag.String("db", "", "SQLite session database path (default: ~/.ruyi/sessions.db, or :memory:)")
	workspaceRoot := flag.String("workspace", "", "Default workspace root (default: cwd)")
	kernelBin := flag.String("kernel", os.Getenv("RUYI_KERNEL_BIN"), "Optional path to ruyi_kernel binary")
	enablePatch := flag.Bool("enable-patch", false, "Enable fs.patch EHABI tool")
	enableWebfetch := flag.Bool("enable-webfetch", false, "Enable webfetch network tool (approval required)")
	contextWindow := flag.Int("context-window", 0, "Override context window token limit (0 = default 128000)")
	autoRestoreRecovery := flag.Bool("auto-restore-on-recovery", false, "Automatically restore conflicted FsWrite files from pre-step shadow-git snapshots on crash recovery")
	watchParentStdin := flag.Bool("watch-parent-stdin", false, "Shut down cleanly when stdin reaches EOF (for desktop sidecar supervision)")
	flag.Parse()

	bRoot := defaultStatePath(*blobRoot, ".ruyi-blobs", "blobs")
	sRoot := defaultStatePath(*snapRoot, ".ruyi-snapshots", "snapshots")
	dbFile := defaultStatePath(*dbPath, ":memory:", "sessions.db")
	if dbFile != ":memory:" {
		if err := os.MkdirAll(filepath.Dir(dbFile), 0o700); err != nil {
			fmt.Fprintf(os.Stderr, "[ruyi-host-go] failed to create database directory %s: %v\n", filepath.Dir(dbFile), err)
			os.Exit(1)
		}
	}
	ws := *workspaceRoot
	if ws == "" {
		var err error
		ws, err = os.Getwd()
		if err != nil {
			fmt.Fprintf(os.Stderr, "[ruyi-host-go] failed to determine working directory: %v\n", err)
			os.Exit(1)
		}
	}

	store, err := eventstore.Open(dbFile)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[ruyi-host-go] failed to open sqlite store %s: %v\n", dbFile, err)
		os.Exit(1)
	}
	defer store.Close()

	var configPaths []string
	defaultCfg := defaultStatePath("", "", "ruyi.json")
	if defaultCfg != "" {
		// Always register the default ruyi.json path so ReloadConfig picks it up
		// even if it is created after startup (e.g. via PUT /providers/{id}).
		configPaths = append(configPaths, defaultCfg)
	}
	reg := provider.NewRegistry(provider.RegistryOptions{
		DefaultModel: *defaultModel,
		ConfigPaths:  configPaths,
	})
	// Best-effort non-blocking discovery of local Magpie gateway models at startup.
	go func() {
		discoverCtx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
		defer cancel()
		if n, err := reg.DiscoverOpenAIModels(discoverCtx, "magpie"); err != nil {
			fmt.Fprintf(os.Stderr, "[ruyi-host-go] magpie model discovery skipped: %v\n", err)
		} else if n > 0 {
			fmt.Fprintf(os.Stderr, "[ruyi-host-go] discovered %d magpie models\n", n)
		}
	}()
	snaps := snapshot.New(sRoot)
	blobs := blob.New(bRoot)
	jobMgr := jobs.NewManager()
	mcpMgr := mcpclient.NewManager()
	mcpMgr.StartBackground()
	defer mcpMgr.Close()
	extReg := extensions.NewRegistry()
	if ruyiHome := provider.RuyiHome(os.Getenv); ruyiHome != "" {
		_, _ = extReg.LoadFromDir(filepath.Join(ruyiHome, "extensions"))
	}
	_, _ = extReg.LoadFromDir(filepath.Join(ws, ".ruyi", "extensions"))
	rtCfg := loadHostRuntimeConfig(configPaths)
	var lspMgr *lsp.Manager
	if len(rtCfg.LSPServers) > 0 {
		lspMgr = lsp.NewManager(rtCfg.LSPServers)
		defer lspMgr.Close()
	}
	patchEnabled := *enablePatch || rtCfg.EnablePatch
	webfetchEnabled := *enableWebfetch || rtCfg.EnableWebfetch
	var sessions *ehabi.SessionManager
	if *kernelBin != "" {
		sessions = ehabi.NewSessionManager(store, reg, snaps, *kernelBin, reg.DefaultModel())
		sessions.Blobs = blobs
		sessions.Jobs = jobMgr
		sessions.LSP = lspMgr
		sessions.PatchEnabled = patchEnabled
		sessions.WebfetchEnabled = webfetchEnabled
		sessions.RequireWriteApproval = rtCfg.RequireWriteApproval
		sessions.WebSearchEndpoint = rtCfg.WebSearchEndpoint
		sessions.VerifyCommand = rtCfg.VerifyCommand
		sessions.VerifyCommandResolver = func() string {
			if cmd, ok := loadVerifyCommandSetting(configPaths); ok {
				return cmd
			}
			return rtCfg.VerifyCommand
		}
		sessions.AutoRestoreSnapshots = *autoRestoreRecovery
		sessions.ContextWindow = *contextWindow
		if rtCfg.TurnTokenBudget > 0 {
			sessions.TurnTokenBudget = uint64(rtCfg.TurnTokenBudget)
		}
		if rtCfg.TurnTimeBudgetMs > 0 {
			sessions.TurnTimeBudgetMs = uint64(rtCfg.TurnTimeBudgetMs)
		}
		sessions.MCP = mcpMgr
	}
	var browserController *browser.Controller
	if cdpBackend, err := browser.NewCDPBackend(""); err == nil {
		defer cdpBackend.Close()
		browserController = browser.NewController(cdpBackend, false)
	}
	handler := httpapi.New(httpapi.Options{
		ClientToken:  *token,
		Providers:    reg,
		Blobs:        blobs,
		Store:        store,
		Jobs:         jobMgr,
		Sessions:     sessions,
		Extensions:   extReg,
		Snapshots:    snaps,
		Worktrees:    shadowWorktreeService{snaps: snaps},
		Git:          shadowWorktreeService{snaps: snaps},
		MCP:          mcpMgr,
		Browser:      browserController,
		OTelHeaders:  rtCfg.OtelHeaders,
		DefaultRoots:      []string{ws},
		OTelWatermarkPath: defaultOTelWatermarkPath(),
	})

	addr := fmt.Sprintf("%s:%d", *host, *port)
	srv := &http.Server{
		Addr:              addr,
		Handler:           handler,
		ReadHeaderTimeout: 10 * time.Second,
	}

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	// Start the persistent schedule loop; it stops when the host context is
	// canceled during shutdown.
	handler.StartScheduler(ctx)
	// Start continuous OTLP/HTTP trace export when configured; it stops when
	// the host context is canceled and never blocks startup.
	if rtCfg.OtelEndpoint != "" {
		handler.StartOTelExporter(ctx, rtCfg.OtelEndpoint, time.Duration(rtCfg.OtelIntervalSeconds)*time.Second)
	}
	if *watchParentStdin {
		go func() {
			buf := make([]byte, 64)
			for {
				_, err := os.Stdin.Read(buf)
				if err != nil {
					if err != io.EOF {
						fmt.Fprintf(os.Stderr, "[ruyi-host-go] parent stdin closed: %v\n", err)
					}
					stop()
					return
				}
			}
		}()
	}

	ln, err := net.Listen("tcp", addr)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[ruyi-host-go] failed to listen on %s: %v\n", addr, err)
		os.Exit(1)
	}
	actualAddr := ln.Addr().String()

	go func() {
		<-ctx.Done()
		if sessions != nil {
			sessions.StopAll()
		}
		sCtx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		_ = srv.Shutdown(sCtx)
	}()

	kernelLabel := "none"
	if *kernelBin != "" {
		kernelLabel = *kernelBin
	}
	fmt.Printf("[ruyi-host-go] listening at http://%s\n  db:        %s\n  model:     %s\n  blobs:     %s\n  snapshots: %s\n  kernel:    %s\n", actualAddr, dbFile, reg.DefaultModel(), bRoot, sRoot, kernelLabel)
	if err := srv.Serve(ln); err != nil && err != http.ErrServerClosed {
		fmt.Fprintf(os.Stderr, "[ruyi-host-go] server error: %v\n", err)
		os.Exit(1)
	}
}
