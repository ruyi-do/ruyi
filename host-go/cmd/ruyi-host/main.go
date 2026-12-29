package main

import (
	"context"
	"flag"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"os/signal"
	"path/filepath"
	"syscall"
	"time"

	"ruyi.local/host/blob"
	"ruyi.local/host/ehabi"
	"ruyi.local/host/eventstore"
	"ruyi.local/host/httpapi"
	"ruyi.local/host/jobs"
	"ruyi.local/host/mcpclient"
	"ruyi.local/host/provider"
	"ruyi.local/host/snapshot"
)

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
		if _, err := os.Stat(defaultCfg); err == nil {
			configPaths = append(configPaths, defaultCfg)
		}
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
	jobMgr := jobs.NewManager()
	mcpMgr := mcpclient.NewManager()
	mcpMgr.StartBackground()
	defer mcpMgr.Close()
	var sessions *ehabi.SessionManager
	if *kernelBin != "" {
		sessions = ehabi.NewSessionManager(store, reg, snaps, *kernelBin, reg.DefaultModel())
		sessions.Jobs = jobMgr
		sessions.PatchEnabled = *enablePatch
		sessions.MCP = mcpMgr
	}
	handler := httpapi.New(httpapi.Options{
		ClientToken:  *token,
		Providers:    reg,
		Blobs:        blob.New(bRoot),
		Store:        store,
		Jobs:         jobMgr,
		Sessions:     sessions,
		Snapshots:    snaps,
		MCP:          mcpMgr,
		DefaultRoots: []string{ws},
	})

	addr := fmt.Sprintf("%s:%d", *host, *port)
	srv := &http.Server{
		Addr:              addr,
		Handler:           handler,
		ReadHeaderTimeout: 10 * time.Second,
	}

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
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
