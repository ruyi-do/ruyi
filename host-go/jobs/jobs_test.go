package jobs

import (
	"bytes"
	"errors"
	"fmt"
	"io"
	"sync"
	"testing"
	"time"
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

func TestJobManagerEvictsOldExitedJobs(t *testing.T) {
	mgr := NewManager()
	total := MaxRetainedExited + 5
	for i := 0; i < total; i++ {
		id := fmt.Sprintf("exited_%d", i)
		j, err := mgr.Register(id, "s_evict", "shell", 990000+i, nil)
		if err != nil {
			t.Fatalf("Register %s failed: %v", id, err)
		}
		j.AppendOutput([]byte("payload"), 1024)
		mgr.MarkDone(id, 0)
	}
	if _, ok := mgr.PeekOutput("exited_0", 0, 64); ok {
		t.Fatal("expected oldest exited job to be evicted")
	}
	if _, ok := mgr.PeekOutput(fmt.Sprintf("exited_%d", total-1), 0, 64); !ok {
		t.Fatal("expected newest exited job to remain retained")
	}
	if got := len(mgr.List("s_evict")); got != MaxRetainedExited {
		t.Fatalf("expected %d retained exited jobs, got %d", MaxRetainedExited, got)
	}
	mgr.KillSession("s_evict")
	if got := len(mgr.List("s_evict")); got != 0 {
		t.Fatalf("expected KillSession to clear exited jobs, got %d", got)
	}
}

type blockingStdin struct {
	entered chan struct{}
	closed  chan struct{}
	once    sync.Once
}

func (b *blockingStdin) Write(p []byte) (int, error) {
	select {
	case b.entered <- struct{}{}:
	default:
	}
	<-b.closed
	return 0, io.ErrClosedPipe
}

func (b *blockingStdin) Close() error {
	b.once.Do(func() { close(b.closed) })
	return nil
}

func TestWriteInputDoesNotBlockJobState(t *testing.T) {
	mgr := NewManager()
	stdin := &blockingStdin{entered: make(chan struct{}, 1), closed: make(chan struct{})}
	if _, err := mgr.Register("blocked", "s_block", "pty", 990010, stdin); err != nil {
		t.Fatalf("Register failed: %v", err)
	}
	writeDone := make(chan error, 1)
	go func() {
		_, err := mgr.WriteInput("blocked", "hello")
		writeDone <- err
	}()
	select {
	case <-stdin.entered:
	case <-time.After(2 * time.Second):
		t.Fatal("WriteInput never reached the pipe write")
	}

	stateDone := make(chan struct{})
	go func() {
		mgr.PeekOutput("blocked", 0, 16)
		mgr.List("s_block")
		mgr.Get("s_block", "blocked")
		mgr.Kill("blocked")
		close(stateDone)
	}()
	select {
	case <-stateDone:
	case <-time.After(2 * time.Second):
		t.Fatal("job state operations blocked while stdin write was stalled")
	}
	select {
	case err := <-writeDone:
		if !errors.Is(err, ErrJobNotRunning) {
			t.Fatalf("expected ErrJobNotRunning after kill, got %v", err)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("WriteInput did not unblock after kill")
	}
}
