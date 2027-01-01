package scheduler

import (
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

// MaxPromptBytes is the maximum prompt size a schedule may store.
const MaxPromptBytes = 8 * 1024

// ErrNotFound is returned when a schedule ID does not exist.
var ErrNotFound = errors.New("schedule not found")

// ErrInvalid is wrapped by validation errors returned from the store.
var ErrInvalid = errors.New("invalid schedule")

// Schedule is one persisted scheduled task.
type Schedule struct {
	ID            string `json:"id"`
	Name          string `json:"name"`
	Prompt        string `json:"prompt"`
	WorkspaceRoot string `json:"workspaceRoot"`
	Cron          string `json:"cron"`
	Timezone      string `json:"timezone"`
	Enabled       bool   `json:"enabled"`
	CreatedAt     int64  `json:"createdAt"`
	LastRunAt     *int64 `json:"lastRunAt"`
	LastError     string `json:"lastError,omitempty"`
}

// ScheduleLocation resolves a schedule's IANA timezone name. An empty name
// means the host local timezone (time.Local). Invalid names return an error
// wrapping ErrInvalid.
func ScheduleLocation(name string) (*time.Location, error) {
	name = strings.TrimSpace(name)
	if name == "" {
		return time.Local, nil
	}
	loc, err := time.LoadLocation(name)
	if err != nil {
		return nil, fmt.Errorf("%w: invalid timezone %q", ErrInvalid, name)
	}
	return loc, nil
}

type fileDoc struct {
	Schedules []Schedule `json:"schedules"`
}

// Store keeps schedules in a JSON file with atomic temp+rename writes.
type Store struct {
	path      string
	mu        sync.Mutex
	schedules []Schedule
}

// Open loads the schedule store at path. A missing or unparsable file yields
// an empty store; invalid individual entries are skipped.
func Open(path string) (*Store, error) {
	if strings.TrimSpace(path) == "" {
		return nil, errors.New("scheduler: empty store path")
	}
	s := &Store{path: path, schedules: []Schedule{}}
	if err := s.load(); err != nil {
		return nil, err
	}
	return s, nil
}

// Path returns the backing file path.
func (s *Store) Path() string { return s.path }

func (s *Store) load() error {
	raw, err := os.ReadFile(s.path)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return nil
		}
		return err
	}
	var doc fileDoc
	if err := json.Unmarshal(raw, &doc); err != nil {
		return nil
	}
	seen := map[string]bool{}
	valid := make([]Schedule, 0, len(doc.Schedules))
	for _, sc := range doc.Schedules {
		if validateSchedule(sc) != nil {
			continue
		}
		if seen[sc.ID] {
			continue
		}
		seen[sc.ID] = true
		valid = append(valid, cloneSchedule(sc))
	}
	s.schedules = valid
	return nil
}

func validateSchedule(sc Schedule) error {
	if strings.TrimSpace(sc.ID) == "" {
		return fmt.Errorf("%w: id is required", ErrInvalid)
	}
	if strings.TrimSpace(sc.Prompt) == "" {
		return fmt.Errorf("%w: prompt must be non-empty", ErrInvalid)
	}
	if len(sc.Prompt) > MaxPromptBytes {
		return fmt.Errorf("%w: prompt exceeds %d bytes", ErrInvalid, MaxPromptBytes)
	}
	if _, err := ParseCron(sc.Cron); err != nil {
		return fmt.Errorf("%w: %v", ErrInvalid, err)
	}
	if _, err := ScheduleLocation(sc.Timezone); err != nil {
		return err
	}
	if sc.WorkspaceRoot != "" && !filepath.IsAbs(sc.WorkspaceRoot) {
		return fmt.Errorf("%w: workspaceRoot must be absolute", ErrInvalid)
	}
	return nil
}

func cloneSchedule(sc Schedule) Schedule {
	out := sc
	if sc.LastRunAt != nil {
		v := *sc.LastRunAt
		out.LastRunAt = &v
	}
	return out
}

func newScheduleID() string {
	var b [8]byte
	if _, err := rand.Read(b[:]); err != nil {
		return fmt.Sprintf("sch_%d", time.Now().UnixNano())
	}
	return "sch_" + hex.EncodeToString(b[:])
}

// List returns a snapshot copy of all schedules in creation order.
func (s *Store) List() []Schedule {
	s.mu.Lock()
	defer s.mu.Unlock()
	out := make([]Schedule, 0, len(s.schedules))
	for _, sc := range s.schedules {
		out = append(out, cloneSchedule(sc))
	}
	return out
}

// Get returns one schedule by ID.
func (s *Store) Get(id string) (Schedule, bool) {
	s.mu.Lock()
	defer s.mu.Unlock()
	idx := s.indexLocked(id)
	if idx < 0 {
		return Schedule{}, false
	}
	return cloneSchedule(s.schedules[idx]), true
}

func (s *Store) indexLocked(id string) int {
	for i, sc := range s.schedules {
		if sc.ID == id {
			return i
		}
	}
	return -1
}

// Add assigns an ID and CreatedAt when unset and persists the new schedule.
func (s *Store) Add(sc Schedule) (Schedule, error) {
	if sc.ID == "" {
		sc.ID = newScheduleID()
	}
	if sc.CreatedAt == 0 {
		sc.CreatedAt = time.Now().UnixMilli()
	}
	if err := validateSchedule(sc); err != nil {
		return Schedule{}, err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.indexLocked(sc.ID) >= 0 {
		return Schedule{}, fmt.Errorf("%w: schedule %q already exists", ErrInvalid, sc.ID)
	}
	next := make([]Schedule, 0, len(s.schedules)+1)
	next = append(next, s.schedules...)
	next = append(next, cloneSchedule(sc))
	if err := s.writeLocked(next); err != nil {
		return Schedule{}, err
	}
	s.schedules = next
	return cloneSchedule(sc), nil
}

// Update applies fn to a copy of the schedule and persists it when fn and
// validation succeed.
func (s *Store) Update(id string, fn func(*Schedule) error) (Schedule, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	idx := s.indexLocked(id)
	if idx < 0 {
		return Schedule{}, ErrNotFound
	}
	updated := cloneSchedule(s.schedules[idx])
	if err := fn(&updated); err != nil {
		return Schedule{}, err
	}
	updated.ID = id
	if err := validateSchedule(updated); err != nil {
		return Schedule{}, err
	}
	next := make([]Schedule, len(s.schedules))
	copy(next, s.schedules)
	next[idx] = updated
	if err := s.writeLocked(next); err != nil {
		return Schedule{}, err
	}
	s.schedules = next
	return cloneSchedule(updated), nil
}

// Delete removes a schedule, returning false when the ID is unknown.
func (s *Store) Delete(id string) (bool, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	idx := s.indexLocked(id)
	if idx < 0 {
		return false, nil
	}
	next := make([]Schedule, 0, len(s.schedules)-1)
	next = append(next, s.schedules[:idx]...)
	next = append(next, s.schedules[idx+1:]...)
	if err := s.writeLocked(next); err != nil {
		return false, err
	}
	s.schedules = next
	return true, nil
}

// MarkRun records a successful run at the given Unix millisecond timestamp
// and clears any previous error message.
func (s *Store) MarkRun(id string, at int64) (Schedule, error) {
	return s.Update(id, func(sc *Schedule) error {
		v := at
		sc.LastRunAt = &v
		sc.LastError = ""
		return nil
	})
}

// MarkError records the latest fire failure without advancing LastRunAt.
func (s *Store) MarkError(id string, msg string) (Schedule, error) {
	return s.Update(id, func(sc *Schedule) error {
		sc.LastError = msg
		return nil
	})
}

func (s *Store) writeLocked(list []Schedule) error {
	dir := filepath.Dir(s.path)
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return err
	}
	if list == nil {
		list = []Schedule{}
	}
	data, err := json.MarshalIndent(fileDoc{Schedules: list}, "", "  ")
	if err != nil {
		return err
	}
	data = append(data, '\n')
	tmp, err := os.CreateTemp(dir, ".schedules-*.tmp")
	if err != nil {
		return err
	}
	tmpName := tmp.Name()
	cleanup := func() {
		_ = tmp.Close()
		_ = os.Remove(tmpName)
	}
	if err := tmp.Chmod(0o600); err != nil {
		cleanup()
		return err
	}
	if _, err := tmp.Write(data); err != nil {
		cleanup()
		return err
	}
	if err := tmp.Sync(); err != nil {
		cleanup()
		return err
	}
	if err := tmp.Close(); err != nil {
		_ = os.Remove(tmpName)
		return err
	}
	if err := os.Rename(tmpName, s.path); err != nil {
		_ = os.Remove(tmpName)
		return err
	}
	return nil
}
