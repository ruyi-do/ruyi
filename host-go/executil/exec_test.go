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

func TestSandboxEscapeAndCappedBuffer(t *testing.T) {
	if got := sandboxEscape(`/a/"b"\c`); got != `/a/\"b\"\\c` {
		t.Fatalf("unexpected sandboxEscape output: %q", got)
	}
	cb := &cappedBuffer{max: 5}
	n, err := cb.Write([]byte("abc"))
	if err != nil || n != 3 || cb.truncated {
		t.Fatalf("unexpected write 1: n=%d err=%v truncated=%v", n, err, cb.truncated)
	}
	n, err = cb.Write([]byte("defg"))
	if err != nil || n != 4 || !cb.truncated || cb.buf.String() != "abcde" {
		t.Fatalf("unexpected write 2: n=%d err=%v truncated=%v buf=%q", n, err, cb.truncated, cb.buf.String())
	}
	n, err = cb.Write([]byte("zzz"))
	if err != nil || n != 3 || !cb.truncated || cb.buf.String() != "abcde" {
		t.Fatalf("unexpected write 3: n=%d err=%v truncated=%v buf=%q", n, err, cb.truncated, cb.buf.String())
	}
}

func TestRunSandboxedNonZeroAndTimeout(t *testing.T) {
	dir := t.TempDir()
	root, _ := filepath.EvalSymlinks(dir)
	res, err := RunSandboxed(context.Background(), []string{root}, root, "echo err >&2; exit 7", 5*time.Second, 1024)
	if err != nil {
		t.Skipf("sandbox unavailable on this runner: %v", err)
	}
	if res.OK || res.ExitCode != 7 || res.TimedOut || !strings.Contains(res.Stderr, "err") {
		t.Fatalf("unexpected nonzero result: %+v", res)
	}
	toRes, err := RunSandboxed(context.Background(), []string{root}, root, "sleep 5", 150*time.Millisecond, 1024)
	if err != nil {
		t.Skipf("sandbox unavailable on this runner: %v", err)
	}
	if toRes.OK || !toRes.TimedOut {
		t.Fatalf("expected timeout result, got %+v", toRes)
	}
	start := time.Now()
	grandchildRes, err := RunSandboxed(context.Background(), []string{root}, root, "sleep 30 & wait", 150*time.Millisecond, 1024)
	if err != nil {
		t.Skipf("sandbox unavailable on this runner: %v", err)
	}
	if !grandchildRes.TimedOut || time.Since(start) > 3*time.Second {
		t.Fatalf("grandchild timeout failed: res=%+v elapsed=%v", grandchildRes, time.Since(start))
	}
}
