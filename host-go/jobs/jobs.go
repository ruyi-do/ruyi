package jobs

import (
	"bytes"
	"errors"
	"fmt"
	"io"
	"sync"
	"syscall"
	"time"

	"ruyi.local/host/executil"
)

const (
	MaxJobsPerSession = 4
	MaxOutputBytes    = 16 * 1024 * 1024
	MaxInputBytes     = 64 * 1024
)

var (
	ErrJobLimit      = errors.New("JOB_LIMIT")
	ErrJobNotRunning = errors.New("JOB_NOT_RUNNING")
	ErrInputTooLarge = errors.New("INPUT_TOO_LARGE")
	ErrInvalidPGID   = errors.New("INVALID_PGID")
)

type OutputSlice struct {
	Content    string `json:"content"`
	Offset     int    `json:"offset"`
	NextOffset int    `json:"nextOffset"`
	TotalBytes int    `json:"totalBytes"`
	Truncated  bool   `json:"truncated"`
	EOF        bool   `json:"eof"`
}

type ActiveJob struct {
	ID        string
	SessionID string
	Kind      string
	PGID      int
	StartedAt int64
	mu        sync.Mutex
	buf       bytes.Buffer
	stdin     io.WriteCloser
	truncated bool
	closed    bool
}

type Manager struct {
	mu      sync.Mutex
	maxJobs int
	maxOut  int
	active  map[string]*ActiveJob
}

func NewManager() *Manager {
	return &Manager{
		maxJobs: MaxJobsPerSession,
		maxOut:  MaxOutputBytes,
		active:  map[string]*ActiveJob{},
	}
}

func (m *Manager) ActiveCount(sessionID string) int {
	m.mu.Lock()
	defer m.mu.Unlock()
	count := 0
	for _, j := range m.active {
		if j.SessionID == sessionID && !j.closed {
			count++
		}
	}
	return count
}

func (m *Manager) Register(id, sessionID, kind string, pgid int, stdin io.WriteCloser) (*ActiveJob, error) {
	if !executil.SafePGID(pgid) {
		return nil, fmt.Errorf("%w: %d", ErrInvalidPGID, pgid)
	}
	m.mu.Lock()
	defer m.mu.Unlock()
	count := 0
	for _, j := range m.active {
		if j.SessionID == sessionID && !j.closed {
			count++
		}
	}
	if count >= m.maxJobs {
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
		j.truncated = true
		return
	}
	if len(p) > rem {
		j.buf.Write(p[:rem])
		j.truncated = true
		return
	}
	j.buf.Write(p)
}

func (m *Manager) PeekOutput(jobID string, offset, limit int) (OutputSlice, bool) {
	m.mu.Lock()
	j, ok := m.active[jobID]
	m.mu.Unlock()
	if !ok {
		return OutputSlice{}, false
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
	return OutputSlice{
		Content:    string(data[offset:end]),
		Offset:     offset,
		NextOffset: end,
		TotalBytes: total,
		Truncated:  j.truncated,
		EOF:        j.closed && end >= total,
	}, true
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
	defer j.mu.Unlock()
	if j.closed || j.stdin == nil {
		return 0, ErrJobNotRunning
	}
	return j.stdin.Write([]byte(data))
}

func (m *Manager) Kill(jobID string) bool {
	m.mu.Lock()
	j, ok := m.active[jobID]
	if ok {
		delete(m.active, jobID)
	}
	m.mu.Unlock()
	if !ok {
		return false
	}
	j.mu.Lock()
	j.closed = true
	j.buf.Reset()
	j.mu.Unlock()
	executil.KillGroup(j.PGID, syscall.SIGTERM)
	return true
}
