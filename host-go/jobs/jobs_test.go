package jobs

import (
	"bytes"
	"errors"
	"fmt"
	"io"
	"os/exec"
	"sort"
	"sync"
	"syscall"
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

func TestKillPreservesOutputAndEscalatesToSIGKILL(t *testing.T) {
	oldGrace := killGrace
	killGrace = 60 * time.Millisecond
	defer func() { killGrace = oldGrace }()

	cmd := exec.Command("sh", "-c", "trap '' TERM; echo ready; while :; do :; done")
	cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
	readyPipe, err := cmd.StdoutPipe()
	if err != nil {
		t.Fatalf("stdout pipe: %v", err)
	}
	if err := cmd.Start(); err != nil {
		t.Fatalf("start sleeping child: %v", err)
	}
	ready := make([]byte, 6)
	if _, err := io.ReadFull(readyPipe, ready); err != nil || string(ready) != "ready\n" {
		_ = cmd.Process.Kill()
		t.Fatalf("child failed to install TERM trap: %q err=%v", string(ready), err)
	}
	mgr := NewManager()
	j, err := mgr.Register("victim", "s_kill", "pty", cmd.Process.Pid, nil)
	if err != nil {
		_ = cmd.Process.Kill()
		t.Fatalf("Register failed: %v", err)
	}
	j.AppendOutput([]byte("kept output"), 1024)
	killStart := time.Now()
	if !mgr.Kill("victim") {
		t.Fatal("expected Kill true")
	}
	slice, ok := mgr.PeekOutput("victim", 0, 64)
	if !ok || slice.Content != "kept output" || !slice.EOF {
		t.Fatalf("expected killed job output retained, got %+v ok=%v", slice, ok)
	}
	summary, ok := mgr.Get("s_kill", "victim")
	if !ok || summary.Status != "killed" || summary.EndedAt == nil {
		t.Fatalf("expected killed summary retained, got %+v ok=%v", summary, ok)
	}
	waitDone := make(chan error, 1)
	go func() { waitDone <- cmd.Wait() }()
	select {
	case err := <-waitDone:
		if err == nil {
			t.Fatal("expected SIGKILL termination error for TERM-ignoring process")
		}
		if elapsed := time.Since(killStart); elapsed < killGrace/2 {
			t.Fatalf("process exited before SIGKILL grace elapsed: %v", elapsed)
		}
	case <-time.After(3 * time.Second):
		_ = syscall.Kill(-cmd.Process.Pid, syscall.SIGKILL)
		t.Fatal("TERM-ignoring job was not escalated to SIGKILL")
	}
}

func TestListOrderingDeterministic(t *testing.T) {
	mgr := NewManager()
	for _, id := range []string{"j_c", "j_a", "j_b"} {
		if _, err := mgr.Register(id, "s_order", "shell", 990100, nil); err != nil {
			t.Fatalf("Register %s: %v", id, err)
		}
	}
	list := mgr.List("s_order")
	if !sort.SliceIsSorted(list, func(i, k int) bool {
		if list[i].StartedAt != list[k].StartedAt {
			return list[i].StartedAt < list[k].StartedAt
		}
		return list[i].JobID < list[k].JobID
	}) {
		t.Fatalf("List not deterministically ordered: %+v", list)
	}
}

func TestJobLifecycleHook(t *testing.T) {
	mgr := NewManager()
	var events []LifecycleEvent
	var statuses []string
	mgr.SetHook(func(evt LifecycleEvent, sum JobSummary) {
		events = append(events, evt)
		statuses = append(statuses, sum.Status)
	})
	if _, err := mgr.Register("h1", "s_h", "shell", 990200, nil); err != nil {
		t.Fatalf("Register h1: %v", err)
	}
	mgr.MarkDone("h1", 0)
	if _, err := mgr.Register("h2", "s_h", "pty", 990201, nil); err != nil {
		t.Fatalf("Register h2: %v", err)
	}
	mgr.Kill("h2")
	want := []LifecycleEvent{LifecycleStarted, LifecycleExited, LifecycleStarted, LifecycleKilled}
	if len(events) != len(want) {
		t.Fatalf("expected %v, got %v", want, events)
	}
	for i := range want {
		if events[i] != want[i] {
			t.Fatalf("event %d: want %s got %s", i, want[i], events[i])
		}
	}
	if statuses[1] != "exited" || statuses[3] != "killed" {
		t.Fatalf("unexpected hook statuses: %v", statuses)
	}
	// Killing an already exited or killed job must be a no-op (prevents signaling a recycled PGID).
	if mgr.Kill("h1") {
		t.Fatal("Kill on already exited job must return false")
	}
	if mgr.Kill("h2") {
		t.Fatal("Kill on already killed job must return false")
	}
	if got, ok := mgr.Get("s_h", "h1"); !ok || got.Status != "exited" {
		t.Fatalf("exited status must not be overwritten, got %+v ok=%v", got, ok)
	}
}

func TestJobManagerActiveCountAndPeekBounds(t *testing.T) {
	mgr := NewManager()
	j, err := mgr.Register("b1", "s_bounds", "shell", 990300, nil)
	if err != nil {
		t.Fatal(err)
	}
	j.AppendOutput([]byte("abcdef"), 1024)
	if sl, ok := mgr.PeekOutput("b1", -5, 0); !ok || sl.Offset != 0 || sl.Content != "abcdef" || sl.NextOffset != 6 {
		t.Fatalf("unexpected negative-offset slice: %+v ok=%v", sl, ok)
	}
	if sl, ok := mgr.PeekOutput("b1", 99, 2000000); !ok || sl.Offset != 6 || sl.Content != "" || sl.NextOffset != 6 {
		t.Fatalf("unexpected past-end slice: %+v ok=%v", sl, ok)
	}

	var wg sync.WaitGroup
	for i := 0; i < 8; i++ {
		wg.Add(1)
		go func(idx int) {
			defer wg.Done()
			sid := fmt.Sprintf("s_conc_%d", idx)
			for r := 0; r < 10; r++ {
				id := fmt.Sprintf("j_%d_%d", idx, r)
				job, err := mgr.Register(id, sid, "shell", 991000+idx*100+r, nil)
				if err != nil {
					t.Errorf("Register %s: %v", id, err)
					return
				}
				job.AppendOutput([]byte("ok"), 64)
				if r%2 == 0 {
					mgr.Kill(id)
				} else {
					mgr.MarkDone(id, 0)
				}
			}
			if got := mgr.ActiveCount(sid); got != 0 {
				t.Errorf("session %s expected active count 0, got %d", sid, got)
			}
		}(i)
	}
	wg.Wait()
}
