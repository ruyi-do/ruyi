package main

import (
	"context"
	"flag"
	"fmt"
	"net/http"
	"os"
	"os/signal"
	"path/filepath"
	"syscall"
	"time"

	"ruyi.local/host/blob"
	"ruyi.local/host/httpapi"
	"ruyi.local/host/provider"
)

func main() {
	host := flag.String("host", "127.0.0.1", "Bind address")
	port := flag.Int("port", 8788, "Listen port")
	token := flag.String("token", os.Getenv("RUYI_CLIENT_TOKEN"), "Optional Bearer client token")
	defaultModel := flag.String("model", os.Getenv("RUYI_MODEL"), "Default provider/model")
	blobRoot := flag.String("blobs", "", "Blob store directory (default: ~/.local/state/ruyi/blobs)")
	flag.Parse()

	bRoot := *blobRoot
	if bRoot == "" {
		if home, err := os.UserHomeDir(); err == nil {
			bRoot = filepath.Join(home, ".local", "state", "ruyi", "blobs")
		} else {
			bRoot = ".ruyi-blobs"
		}
	}

	reg := provider.NewRegistry(provider.RegistryOptions{DefaultModel: *defaultModel})
	handler := httpapi.New(httpapi.Options{
		ClientToken: *token,
		Providers:   reg,
		Blobs:       blob.New(bRoot),
	})

	addr := fmt.Sprintf("%s:%d", *host, *port)
	srv := &http.Server{
		Addr:              addr,
		Handler:           handler,
		ReadHeaderTimeout: 10 * time.Second,
	}

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	go func() {
		<-ctx.Done()
		sCtx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		_ = srv.Shutdown(sCtx)
	}()

	fmt.Printf("[ruyi-host-go] listening at http://%s\n  model: %s\n  blobs: %s\n", addr, reg.DefaultModel(), bRoot)
	if err := srv.ListenAndServe(); err != nil && err != http.ErrServerClosed {
		fmt.Fprintf(os.Stderr, "[ruyi-host-go] server error: %v\n", err)
		os.Exit(1)
	}
}
