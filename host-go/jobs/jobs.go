package jobs

import (
	"bytes"
	"errors"
	"fmt"
	"io"
	"sort"
	"sync"
	"syscall"
	"time"

	"ruyi.local/host/executil"
)

const (
	MaxJobsPerSession = 4
	MaxRetainedExited = 32
	MaxOutputBytes    = 16 * 1024 * 1024
	MaxInputBytes     = 64 * 1024
)

// LifecycleEvent identifies background job transitions delivered to an optional hook.
type LifecycleEvent string

const (
	LifecycleStarted LifecycleEvent = "started"
	LifecycleExited  LifecycleEvent = "exited"
	LifecycleKilled  LifecycleEvent = "killed"
)

// Hook observes job lifecycle transitions; it must not call back into blocking job methods.
type Hook func(event LifecycleEvent, summary JobSummary)

var (
	ErrJobLimit      = errors.New("JOB_LIMIT")
	ErrJobNotRunning = errors.New("JOB_NOT_RUNNING")
	ErrInputTooLarge = errors.New("INPUT_TOO_LARGE")
	ErrInvalidPGID   = errors.New("INVALID_PGID")
)

// killGrace is the delay between SIGTERM and SIGKILL when terminating a job.
var killGrace = 2 * time.Second

type OutputSlice struct {
	Content    string `json:"content"`
	Offset     int    `json:"offset"`
	NextOffset int    `json:"nextOffset"`
	TotalBytes int    `json:"totalBytes"`
	Truncated  bool   `json:"truncated"`
	EOF        bool   `json:"eof"`
}

type JobSummary struct {
	JobID      string `json:"jobId"`
	SessionID  string `json:"sessionId"`
	CallID     string `json:"callId,omitempty"`
	Kind       string `json:"kind"`
	PGID       int    `json:"pgid"`
	Status     string `json:"status"`
	StartedAt  int64  `json:"startedAt"`
	EndedAt    *int64 `json:"endedAt,omitempty"`
	ExitCode   *int   `json:"exitCode,omitempty"`
	OutputBlob string `json:"outputBlob,omitempty"`
}

type ActiveJob struct {
	ID         string
	SessionID  string
	CallID     string
	Kind       string
	PGID       int
	StartedAt  int64
	mu         sync.Mutex
	writeMu    sync.Mutex
	buf        bytes.Buffer
	stdin      io.WriteCloser
	truncated  bool
	closed     bool
	endedAt    *int64
	exitCode   *int
	status     string
	killTimer  *time.Timer
	outputBlob string
	changed    chan struct{}
}

func (j *ActiveJob) signalLocked() {
	if j.changed != nil {
		close(j.changed)
		j.changed = nil
	}
}

func (j *ActiveJob) SetCallID(callID string) {
	j.mu.Lock()
	j.CallID = callID
	j.mu.Unlock()
}

func (j *ActiveJob) summaryLocked() JobSummary {
	status := j.status
	if status == "" {
		if j.closed {
			status = "exited"
		} else {
			status = "running"
		}
	}
	return JobSummary{
		JobID:      j.ID,
		SessionID:  j.SessionID,
		CallID:     j.CallID,
		Kind:       j.Kind,
		PGID:       j.PGID,
		Status:     status,
		StartedAt:  j.StartedAt,
		EndedAt:    j.endedAt,
		ExitCode:   j.exitCode,
		OutputBlob: j.outputBlob,
	}
}

type Manager struct {
	mu                sync.Mutex
	maxJobs           int
	maxOut            int
	maxRetainedExited int
	active            map[string]*ActiveJob
	activeCounts      map[string]int
	exitedOrder       map[string][]string
	hook              Hook
}

func NewManager() *Manager {
	return &Manager{
		maxJobs:           MaxJobsPerSession,
		maxOut:            MaxOutputBytes,
		maxRetainedExited: MaxRetainedExited,
		active:            map[string]*ActiveJob{},
		activeCounts:      map[string]int{},
		exitedOrder:       map[string][]string{},
	}
}

func (m *Manager) SetHook(h Hook) {
	m.mu.Lock()
	m.hook = h
	m.mu.Unlock()
}

func (m *Manager) emit(event LifecycleEvent, summary JobSummary) {
	m.mu.Lock()
	h := m.hook
	m.mu.Unlock()
	if h != nil {
		h(event, summary)
	}
}

func (m *Manager) ActiveCount(sessionID string) int {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.activeCounts[sessionID]
}

func (m *Manager) Register(id, sessionID, kind string, pgid int, stdin io.WriteCloser) (*ActiveJob, error) {
	if !executil.SafePGID(pgid) {
		return nil, fmt.Errorf("%w: %d", ErrInvalidPGID, pgid)
	}
	m.mu.Lock()
	if m.activeCounts[sessionID] >= m.maxJobs {
		m.mu.Unlock()
		return nil, fmt.Errorf("%w: session already has %d active jobs", ErrJobLimit, m.maxJobs)
	}
	job := &ActiveJob{
		ID:        id,
		SessionID: sessionID,
		Kind:      kind,
		PGID:      pgid,
		StartedAt: time.Now().UnixMilli(),
		stdin:     stdin,
	}
	m.active[id] = job
	m.activeCounts[sessionID]++
	summary := job.summaryLocked()
	m.mu.Unlock()
	m.emit(LifecycleStarted, summary)
	return job, nil
}

func (j *ActiveJob) AppendOutput(p []byte, maxBytes int) {
	j.mu.Lock()
	defer j.mu.Unlock()
	if maxBytes <= 0 {
		maxBytes = MaxOutputBytes
	}
	rem := maxBytes - j.buf.Len()
	if rem <= 0 {
		if !j.truncated {
			j.truncated = true
			j.signalLocked()
		}
		return
	}
	if len(p) > rem {
		j.buf.Write(p[:rem])
		j.truncated = true
		j.signalLocked()
		return
	}
	if len(p) > 0 {
		j.buf.Write(p)
		j.signalLocked()
	}
}

// OutputBytes returns a copy of the retained in-memory output for jobID.
func (m *Manager) OutputBytes(jobID string) []byte {
	m.mu.Lock()
	j, ok := m.active[jobID]
	m.mu.Unlock()
	if !ok {
		return nil
	}
	j.mu.Lock()
	defer j.mu.Unlock()
	return append([]byte(nil), j.buf.Bytes()...)
}

// SetOutputBlob associates a persisted blob hash with the in-memory job summary.
func (m *Manager) SetOutputBlob(jobID, hash string) {
	m.mu.Lock()
	j, ok := m.active[jobID]
	m.mu.Unlock()
	if !ok {
		return
	}
	j.mu.Lock()
	j.outputBlob = hash
	j.mu.Unlock()
}

func (m *Manager) PeekOutput(jobID string, offset, limit int) (OutputSlice, bool) {
	slice, _, ok := m.peekOutput(jobID, offset, limit, false)
	return slice, ok
}

// PeekOutputNotify returns the current output slice along with a channel that closes
// on the next output append, truncation, job exit, or eviction.
func (m *Manager) PeekOutputNotify(jobID string, offset, limit int) (OutputSlice, <-chan struct{}, bool) {
	return m.peekOutput(jobID, offset, limit, true)
}

func (m *Manager) peekOutput(jobID string, offset, limit int, wantNotify bool) (OutputSlice, <-chan struct{}, bool) {
	m.mu.Lock()
	j, ok := m.active[jobID]
	m.mu.Unlock()
	if !ok {
		return OutputSlice{}, nil, false
	}
	j.mu.Lock()
	defer j.mu.Unlock()
	data := j.buf.Bytes()
	total := len(data)
	if offset < 0 {
		offset = 0
	}
	if limit <= 0 {
		limit = 65536
	}
	if limit > 1048576 {
		limit = 1048576
	}
	if offset > total {
		offset = total
	}
	end := offset + limit
	if end > total {
		end = total
	}
	eof := j.closed && end >= total
	var ch <-chan struct{}
	if wantNotify && !eof {
		if j.changed == nil {
			j.changed = make(chan struct{})
		}
		ch = j.changed
	}
	return OutputSlice{
		Content:    string(data[offset:end]),
		Offset:     offset,
		NextOffset: end,
		TotalBytes: total,
		Truncated:  j.truncated,
		EOF:        eof,
	}, ch, true
}

func (m *Manager) WriteInput(jobID, data string) (int, error) {
	if len(data) > MaxInputBytes {
		return 0, fmt.Errorf("%w: exceeds %d bytes", ErrInputTooLarge, MaxInputBytes)
	}
	m.mu.Lock()
	j, ok := m.active[jobID]
	m.mu.Unlock()
	if !ok {
		return 0, ErrJobNotRunning
	}
	j.mu.Lock()
	if j.closed || j.stdin == nil {
		j.mu.Unlock()
		return 0, ErrJobNotRunning
	}
	stdin := j.stdin
	j.mu.Unlock()

	// Serialize writes per job without holding j.mu so Kill/PeekOutput/markFinished never block on a stalled PTY.
	j.writeMu.Lock()
	defer j.writeMu.Unlock()
	n, err := stdin.Write([]byte(data))
	if err != nil {
		return n, ErrJobNotRunning
	}
	return n, nil
}

// retainExitedLocked records jobID in the per-session eviction queue; caller holds m.mu.
func (m *Manager) retainExitedLocked(sessionID, jobID string) {
	order := append(m.exitedOrder[sessionID], jobID)
	limit := m.maxRetainedExited
	if limit <= 0 {
		limit = MaxRetainedExited
	}
	for len(order) > limit {
		evictID := order[0]
		order = order[1:]
		if old, exists := m.active[evictID]; exists {
			delete(m.active, evictID)
			old.mu.Lock()
			if old.killTimer != nil {
				old.killTimer.Stop()
				old.killTimer = nil
			}
			old.buf.Reset()
			old.signalLocked()
			old.mu.Unlock()
		}
	}
	m.exitedOrder[sessionID] = order
}

func (m *Manager) Kill(jobID string) bool {
	m.mu.Lock()
	j, ok := m.active[jobID]
	if !ok {
		m.mu.Unlock()
		return false
	}
	j.mu.Lock()
	newlyClosed := false
	if !j.closed {
		now := time.Now().UnixMilli()
		j.closed = true
		j.endedAt = &now
		j.status = "killed"
		if j.stdin != nil {
			_ = j.stdin.Close()
			j.stdin = nil
		}
		newlyClosed = true
	}
	if !newlyClosed {
		j.mu.Unlock()
		m.mu.Unlock()
		return false
	}
	pgid := j.PGID
	grace := killGrace
	if j.killTimer == nil {
		// Only escalate processes that remain alive after the grace period; SIGKILL is ignored
		// once the job exits and markFinished stops the timer.
		j.killTimer = time.AfterFunc(grace, func() {
			executil.KillGroup(pgid, syscall.SIGKILL)
		})
	}
	sid := j.SessionID
	killedSummary := j.summaryLocked()
	j.signalLocked()
	j.mu.Unlock()
	m.decActiveLocked(sid)
	m.retainExitedLocked(sid, jobID)
	m.mu.Unlock()
	executil.KillGroup(pgid, syscall.SIGTERM)
	m.emit(LifecycleKilled, killedSummary)
	return true
}

func (m *Manager) markFinished(jobID string, exitCode int, status string) {
	m.mu.Lock()
	j, ok := m.active[jobID]
	if !ok {
		m.mu.Unlock()
		return
	}
	var newlyClosed bool
	var exitSummary JobSummary
	j.mu.Lock()
	if !j.closed {
		now := time.Now().UnixMilli()
		code := exitCode
		j.closed = true
		j.endedAt = &now
		j.exitCode = &code
		j.status = status
		if j.stdin != nil {
			_ = j.stdin.Close()
			j.stdin = nil
		}
		if j.killTimer != nil {
			j.killTimer.Stop()
			j.killTimer = nil
		}
		newlyClosed = true
		exitSummary = j.summaryLocked()
		j.signalLocked()
	}
	j.mu.Unlock()

	if newlyClosed {
		m.decActiveLocked(j.SessionID)
		m.retainExitedLocked(j.SessionID, jobID)
	}
	m.mu.Unlock()
	if newlyClosed {
		m.emit(LifecycleExited, exitSummary)
	}
}

func (m *Manager) decActiveLocked(sessionID string) {
	if c := m.activeCounts[sessionID]; c <= 1 {
		delete(m.activeCounts, sessionID)
	} else {
		m.activeCounts[sessionID] = c - 1
	}
}

func (m *Manager) MarkDone(jobID string, exitCode int) {
	m.markFinished(jobID, exitCode, "exited")
}

func (m *Manager) MarkTimedOut(jobID string, exitCode int) {
	m.markFinished(jobID, exitCode, "timed-out")
}

func (m *Manager) List(sessionID string) []JobSummary {
	m.mu.Lock()
	items := make([]*ActiveJob, 0, len(m.active))
	for _, j := range m.active {
		if sessionID == "" || j.SessionID == sessionID {
			items = append(items, j)
		}
	}
	m.mu.Unlock()
	out := make([]JobSummary, 0, len(items))
	for _, j := range items {
		j.mu.Lock()
		out = append(out, j.summaryLocked())
		j.mu.Unlock()
	}
	sort.Slice(out, func(i, k int) bool {
		if out[i].StartedAt != out[k].StartedAt {
			return out[i].StartedAt < out[k].StartedAt
		}
		return out[i].JobID < out[k].JobID
	})
	return out
}

func (m *Manager) Get(sessionID, jobID string) (JobSummary, bool) {
	m.mu.Lock()
	j, ok := m.active[jobID]
	m.mu.Unlock()
	if !ok || (sessionID != "" && j.SessionID != sessionID) {
		return JobSummary{}, false
	}
	j.mu.Lock()
	defer j.mu.Unlock()
	return j.summaryLocked(), true
}

func (m *Manager) KillSession(sessionID string) {
	m.mu.Lock()
	pgids := []int{}
	var killed []JobSummary
	for id, j := range m.active {
		if j.SessionID != sessionID {
			continue
		}
		delete(m.active, id)
		j.mu.Lock()
		if j.killTimer != nil {
			j.killTimer.Stop()
			j.killTimer = nil
		}
		if j.stdin != nil {
			_ = j.stdin.Close()
			j.stdin = nil
		}
		wasClosed := j.closed
		j.closed = true
		if !wasClosed {
			j.status = "killed"
			killed = append(killed, j.summaryLocked())
			pgids = append(pgids, j.PGID)
		}
		j.signalLocked()
		j.mu.Unlock()
	}
	delete(m.exitedOrder, sessionID)
	delete(m.activeCounts, sessionID)
	m.mu.Unlock()
	for _, pgid := range pgids {
		executil.KillGroup(pgid, syscall.SIGTERM)
	}
	for _, sum := range killed {
		m.emit(LifecycleKilled, sum)
	}
	if len(pgids) > 0 {
		list := pgids
		time.AfterFunc(killGrace, func() {
			for _, pgid := range list {
				executil.KillGroup(pgid, syscall.SIGKILL)
			}
		})
	}
}
