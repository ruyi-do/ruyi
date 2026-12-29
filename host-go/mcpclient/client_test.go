package mcpclient

import (
	"bufio"
	"bytes"
	"errors"
	"strings"
	"testing"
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
