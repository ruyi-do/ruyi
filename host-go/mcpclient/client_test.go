package mcpclient

import (
	"bufio"
	"bytes"
	"context"
	"errors"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
	"testing"
	"time"
)

func TestReadBoundedLineRespectsCap(t *testing.T) {
	small := bufio.NewReader(strings.NewReader("{\"ok\":true}\n"))
	got, err := readBoundedLine(small, 64)
	if err != nil {
		t.Fatalf("expected valid line, got error: %v", err)
	}
	if string(bytes.TrimSpace(got)) != `{"ok":true}` {
		t.Fatalf("unexpected line: %q", string(got))
	}

	// Single oversized line without newline must return errFrameTooLarge instead of allocating unboundedly.
	oversized := bufio.NewReaderSize(strings.NewReader(strings.Repeat("a", 512)), 64)
	if _, err := readBoundedLine(oversized, 128); !errors.Is(err, errFrameTooLarge) {
		t.Fatalf("expected errFrameTooLarge, got %v", err)
	}

	// Oversized line followed by valid line must drain the bad line cleanly.
	stream := bufio.NewReaderSize(strings.NewReader(strings.Repeat("x", 300)+"\n{\"id\":2}\n"), 64)
	if _, err := readBoundedLine(stream, 128); !errors.Is(err, errFrameTooLarge) {
		t.Fatalf("expected errFrameTooLarge on first line, got %v", err)
	}
	next, err := readBoundedLine(stream, 128)
	if err != nil {
		t.Fatalf("expected clean second line, got %v", err)
	}
	if string(bytes.TrimSpace(next)) != `{"id":2}` {
		t.Fatalf("unexpected second line: %q", string(next))
	}
}

func TestFailAllPendingDeliversError(t *testing.T) {
	tr := &stdioTransport{
		pending: map[int64]chan rpcEnvelope{},
	}
	ch := make(chan rpcEnvelope, 1)
	tr.pending[7] = ch
	tr.failAllPending(errFrameTooLarge)
	select {
	case env := <-ch:
		if env.Error == nil || !strings.Contains(env.Error.Message, "16 MiB") {
			t.Fatalf("unexpected envelope: %+v", env)
		}
	default:
		t.Fatal("expected pending channel to receive error envelope")
	}
	if len(tr.pending) != 0 {
		t.Fatalf("expected pending map cleared, got %d", len(tr.pending))
	}
}

func TestStdioTransportCloseKillsProcessGroup(t *testing.T) {
	pidFile := filepath.Join(t.TempDir(), "child.pid")
	tr, err := newStdioTransport(context.Background(), map[string]any{
		"command": "/bin/sh",
		"args":    []string{"-c", "sleep 30 & echo $! > " + pidFile + "; wait"},
	})
	if err != nil {
		t.Fatalf("newStdioTransport failed: %v", err)
	}
	var childPID int
	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		raw, err := os.ReadFile(pidFile)
		if err == nil {
			if pid, pErr := strconv.Atoi(strings.TrimSpace(string(raw))); pErr == nil && pid > 1 {
				childPID = pid
				break
			}
		}
		time.Sleep(20 * time.Millisecond)
	}
	if childPID == 0 {
		_ = tr.close()
		t.Fatal("child pid file was not populated")
	}
	if err := tr.close(); err != nil {
		t.Fatalf("close failed: %v", err)
	}
	// Verify grandchild sleep process is terminated.
	killDeadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(killDeadline) {
		if err := syscall.Kill(childPID, 0); err != nil {
			return
		}
		time.Sleep(25 * time.Millisecond)
	}
	_ = syscall.Kill(childPID, syscall.SIGKILL)
	t.Fatalf("grandchild pid %d survived stdioTransport.close()", childPID)
}
