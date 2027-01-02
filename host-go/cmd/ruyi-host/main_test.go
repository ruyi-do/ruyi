package main

import (
	"fmt"
	"net"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"syscall"
	"testing"
	"time"
)

func TestRuyiHostBinarySmoke(t *testing.T) {
	bin := filepath.Join(t.TempDir(), "ruyi-host")
	build := exec.Command("go", "build", "-o", bin, ".")
	if out, err := build.CombinedOutput(); err != nil {
		t.Fatalf("build ruyi-host failed: %v\n%s", err, string(out))
	}

	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("listen ephemeral port failed: %v", err)
	}
	port := ln.Addr().(*net.TCPAddr).Port
	_ = ln.Close()

	baseURL := fmt.Sprintf("http://127.0.0.1:%d", port)
	cmd := exec.Command(bin,
		"-host", "127.0.0.1",
		"-port", fmt.Sprintf("%d", port),
		"-db", ":memory:",
		"-blobs", filepath.Join(t.TempDir(), "blobs"),
		"-snapshots", filepath.Join(t.TempDir(), "snaps"),
		"-workspace", t.TempDir(),
	)
	if err := cmd.Start(); err != nil {
		t.Fatalf("start ruyi-host failed: %v", err)
	}
	defer func() {
		_ = cmd.Process.Signal(syscall.SIGTERM)
		_ = cmd.Wait()
	}()

	var resp *http.Response
	deadline := time.Now().Add(5 * time.Second)
	for time.Now().Before(deadline) {
		resp, err = http.Get(baseURL + "/health")
		if err == nil && resp.StatusCode == http.StatusOK {
			break
		}
		time.Sleep(30 * time.Millisecond)
	}
	if err != nil || resp == nil || resp.StatusCode != http.StatusOK {
		t.Fatalf("ruyi-host /health never became ready: err=%v resp=%v", err, resp)
	}
	_ = resp.Body.Close()

	for _, ep := range []struct {
		method, path, body string
		wantStatus         int
	}{
		{"GET", "/providers", "", http.StatusOK},
		{"POST", "/sessions", `{"sessionId":"ses_smoke"}`, http.StatusCreated},
		{"GET", "/sessions/ses_smoke/policy", "", http.StatusOK},
		{"GET", "/sessions/ses_smoke/jobs", "", http.StatusOK},
		{"GET", "/sessions/ses_smoke/snapshots", "", http.StatusOK},
	} {
		var req *http.Request
		if ep.body != "" {
			req, _ = http.NewRequest(ep.method, baseURL+ep.path, strings.NewReader(ep.body))
		} else {
			req, _ = http.NewRequest(ep.method, baseURL+ep.path, nil)
		}
		r, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatalf("%s %s failed: %v", ep.method, ep.path, err)
		}
		_ = r.Body.Close()
		if r.StatusCode != ep.wantStatus {
			t.Fatalf("%s %s status=%d want=%d", ep.method, ep.path, r.StatusCode, ep.wantStatus)
		}
	}

	if err := cmd.Process.Signal(syscall.SIGTERM); err != nil {
		t.Fatalf("send SIGTERM failed: %v", err)
	}
	if err := cmd.Wait(); err != nil {
		t.Fatalf("expected clean exit on SIGTERM, got %v", err)
	}
}

func TestLoadHostRuntimeConfig(t *testing.T) {
	dir := t.TempDir()
	cfgPath := filepath.Join(dir, "ruyi.json")
	content := `{
		"enablePatch": true,
		"requireWriteApproval": true,
		"webSearchEndpoint": "https://search.example/find?q={query}",
		"verifyCommand": "go test ./...",
		"turnTokenBudget": 500000,
		"turnTimeBudgetMs": 900000,
		"otelEndpoint": "https://collector.example/v1/traces",
		"otelIntervalSeconds": 15,
		"otelHeaders": {"Authorization": "{{SECRET_4m7fqk2a}}", "X-Scope-OrgID": "ruyi"},
		"lsp": [
			{"command": ["gopls"], "extensions": [".go"]},
			{"command": []}
		]
	}`
	if err := os.WriteFile(cfgPath, []byte(content), 0o600); err != nil {
		t.Fatal(err)
	}
	cfg := loadHostRuntimeConfig([]string{filepath.Join(dir, "missing.json"), cfgPath})
	if !cfg.EnablePatch {
		t.Fatal("expected EnablePatch=true")
	}
	if !cfg.RequireWriteApproval {
		t.Fatal("expected RequireWriteApproval=true")
	}
	if cfg.WebSearchEndpoint != "https://search.example/find?q={query}" {
		t.Fatalf("expected WebSearchEndpoint loaded, got %q", cfg.WebSearchEndpoint)
	}
	if cfg.VerifyCommand != "go test ./..." {
		t.Fatalf("expected VerifyCommand loaded, got %q", cfg.VerifyCommand)
	}
	if cfg.TurnTokenBudget != 500000 {
		t.Fatalf("expected TurnTokenBudget=500000, got %d", cfg.TurnTokenBudget)
	}
	if cfg.TurnTimeBudgetMs != 900000 {
		t.Fatalf("expected TurnTimeBudgetMs=900000, got %d", cfg.TurnTimeBudgetMs)
	}
	if len(cfg.LSPServers) != 1 || cfg.LSPServers[0].Command[0] != "gopls" {
		t.Fatalf("expected 1 valid LSP server (gopls), got %+v", cfg.LSPServers)
	}
	if cfg.OtelEndpoint != "https://collector.example/v1/traces" {
		t.Fatalf("expected OtelEndpoint loaded, got %q", cfg.OtelEndpoint)
	}
	if cfg.OtelIntervalSeconds != 15 {
		t.Fatalf("expected OtelIntervalSeconds=15, got %d", cfg.OtelIntervalSeconds)
	}
	if cfg.OtelHeaders["Authorization"] != "{{SECRET_4m7fqk2a}}" || cfg.OtelHeaders["X-Scope-OrgID"] != "ruyi" {
		t.Fatalf("expected OtelHeaders loaded, got %+v", cfg.OtelHeaders)
	}
}

func TestLoadVerifyCommandSettingHotReload(t *testing.T) {
	dir := t.TempDir()
	cfgPath := filepath.Join(dir, "ruyi.json")
	if err := os.WriteFile(cfgPath, []byte(`{"verifyCommand":" go test ./... "}`), 0o600); err != nil {
		t.Fatal(err)
	}
	if cmd, ok := loadVerifyCommandSetting([]string{cfgPath}); !ok || cmd != "go test ./..." {
		t.Fatalf("loadVerifyCommandSetting = %q, %v; want %q, true", cmd, ok, "go test ./...")
	}
	if err := os.WriteFile(cfgPath, []byte(`{"verifyCommand":""}`), 0o600); err != nil {
		t.Fatal(err)
	}
	if cmd, ok := loadVerifyCommandSetting([]string{cfgPath}); !ok || cmd != "" {
		t.Fatalf("explicit empty verifyCommand should disable: got %q, %v", cmd, ok)
	}
	if err := os.WriteFile(cfgPath, []byte(`{"enablePatch":true}`), 0o600); err != nil {
		t.Fatal(err)
	}
	if _, ok := loadVerifyCommandSetting([]string{cfgPath}); ok {
		t.Fatal("config without verifyCommand key should report not configured")
	}
}

func TestLoadHostRuntimeConfigOTelDefaults(t *testing.T) {
	dir := t.TempDir()
	cfgPath := filepath.Join(dir, "ruyi.json")
	if err := os.WriteFile(cfgPath, []byte(`{}`), 0o600); err != nil {
		t.Fatal(err)
	}
	cfg := loadHostRuntimeConfig([]string{cfgPath})
	if cfg.RequireWriteApproval {
		t.Fatal("expected RequireWriteApproval=false by default")
	}
	if cfg.OtelEndpoint != "" {
		t.Fatalf("expected empty OtelEndpoint by default, got %q", cfg.OtelEndpoint)
	}
	if cfg.OtelIntervalSeconds != 30 {
		t.Fatalf("expected default OtelIntervalSeconds=30, got %d", cfg.OtelIntervalSeconds)
	}
	if len(cfg.OtelHeaders) != 0 {
		t.Fatalf("expected no OtelHeaders by default, got %+v", cfg.OtelHeaders)
	}

	content := `{"otelEndpoint": "  http://127.0.0.1:4318/v1/traces  ", "otelIntervalSeconds": 0}`
	if err := os.WriteFile(cfgPath, []byte(content), 0o600); err != nil {
		t.Fatal(err)
	}
	cfg = loadHostRuntimeConfig([]string{cfgPath})
	if cfg.OtelEndpoint != "http://127.0.0.1:4318/v1/traces" {
		t.Fatalf("expected trimmed OtelEndpoint, got %q", cfg.OtelEndpoint)
	}
	if cfg.OtelIntervalSeconds != 30 {
		t.Fatalf("non-positive OtelIntervalSeconds must keep default 30, got %d", cfg.OtelIntervalSeconds)
	}

	content = `{"otelIntervalSeconds": -5}`
	if err := os.WriteFile(cfgPath, []byte(content), 0o600); err != nil {
		t.Fatal(err)
	}
	cfg = loadHostRuntimeConfig([]string{cfgPath})
	if cfg.OtelIntervalSeconds != 30 {
		t.Fatalf("negative OtelIntervalSeconds must keep default 30, got %d", cfg.OtelIntervalSeconds)
	}
}

func TestDefaultOTelWatermarkPathUsesRuyiHome(t *testing.T) {
	home := t.TempDir()
	t.Setenv("RUYI_HOME", home)
	want := filepath.Join(home, "otel_export_watermarks.json")
	if got := defaultOTelWatermarkPath(); got != want {
		t.Fatalf("defaultOTelWatermarkPath = %q, want %q", got, want)
	}
}
