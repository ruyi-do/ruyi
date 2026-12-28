package jobs

import (
	"bytes"
	"errors"
	"testing"
)

type memWriteCloser struct{ bytes.Buffer }

func (m *memWriteCloser) Close() error { return nil }

func TestJobManagerCapPeekInputKill(t *testing.T) {
	mgr := NewManager()
	if _, err := mgr.Register("bad", "s1", "shell", 1, nil); !errors.Is(err, ErrInvalidPGID) {
		t.Fatalf("expected ErrInvalidPGID, got %v", err)
	}
	var last *ActiveJob
	stdin := &memWriteCloser{}
	for i := 0; i < MaxJobsPerSession; i++ {
		j, err := mgr.Register("j"+string(rune('0'+i)), "s1", "pty", 999900+i, stdin)
		if err != nil {
			t.Fatalf("Register %d failed: %v", i, err)
		}
		last = j
	}
	if _, err := mgr.Register("j5", "s1", "shell", 999999, nil); !errors.Is(err, ErrJobLimit) {
		t.Fatalf("expected ErrJobLimit, got %v", err)
	}
	last.AppendOutput([]byte("hello world"), 8)
	slice, ok := mgr.PeekOutput(last.ID, 0, 5)
	if !ok || slice.Content != "hello" || !slice.Truncated || slice.TotalBytes != 8 {
		t.Fatalf("unexpected peek slice: %+v ok=%v", slice, ok)
	}
	if _, err := mgr.WriteInput(last.ID, string(make([]byte, MaxInputBytes+1))); !errors.Is(err, ErrInputTooLarge) {
		t.Fatalf("expected ErrInputTooLarge, got %v", err)
	}
	if n, err := mgr.WriteInput(last.ID, "yes\n"); err != nil || n != 4 || stdin.String() != "yes\n" {
		t.Fatalf("WriteInput failed: n=%d err=%v got=%q", n, err, stdin.String())
	}
	if !mgr.Kill(last.ID) {
		t.Fatal("expected Kill to succeed")
	}
	if mgr.ActiveCount("s1") != MaxJobsPerSession-1 {
		t.Fatalf("unexpected active count: %d", mgr.ActiveCount("s1"))
	}
}
