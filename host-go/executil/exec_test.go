package executil

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestSafePGIDAndScrubEnv(t *testing.T) {
	if SafePGID(0) || SafePGID(1) || SafePGID(-5) || SafePGID(os.Getpid()) || SafePGID(os.Getppid()) {
		t.Fatal("SafePGID failed to reject unsafe pid")
	}
	t.Setenv("DEEPSEEK_API_KEY", "sk-must-not-leak")
	env := ScrubEnv(map[string]string{"FOO": "bar"})
	joined := strings.Join(env, "\n")
	if strings.Contains(joined, "sk-must-not-leak") {
		t.Fatal("credential leaked into scrubbed env")
	}
	if !strings.Contains(joined, "FOO=bar") {
		t.Fatal("extra env missing")
	}
}

func TestRunSandboxedWritesWorkspaceAndTruncates(t *testing.T) {
	dir := t.TempDir()
	root, _ := filepath.EvalSymlinks(dir)
	res, err := RunSandboxed(context.Background(), []string{root}, root, "printf 1234567890", 5*time.Second, 6)
	if err != nil {
		t.Skipf("sandbox unavailable on this runner: %v", err)
	}
	if !res.OK || res.Stdout != "123456" || !res.Truncated {
		t.Fatalf("unexpected sandbox result: %+v", res)
	}
}
