package httpapi

import (
	"context"
	"errors"
	"fmt"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"time"

	"ruyi.local/host/ehabi"
	"ruyi.local/host/provider"
	"ruyi.local/host/scheduler"
)

// SchedulerTickInterval is how often the background scheduler checks for due
// schedules once StartScheduler has been called.
const SchedulerTickInterval = 15 * time.Second

// scheduleView is the API representation of a schedule with its computed
// next run time in Unix milliseconds (null when disabled).
type scheduleView struct {
	scheduler.Schedule
	NextRunAt *int64 `json:"nextRunAt"`
}

type scheduleBody struct {
	Name          *string `json:"name"`
	Prompt        *string `json:"prompt"`
	WorkspaceRoot *string `json:"workspaceRoot"`
	Cron          *string `json:"cron"`
	Timezone      *string `json:"timezone"`
	Enabled       *bool   `json:"enabled"`
}

type scheduleValidationError struct {
	code    string
	message string
}

func (e *scheduleValidationError) Error() string { return e.message }

func (s *Server) scheduleStore() (*scheduler.Store, error) {
	s.schedMu.Lock()
	defer s.schedMu.Unlock()
	if s.schedules != nil {
		return s.schedules, nil
	}
	path := filepath.Join(provider.RuyiHome(os.Getenv), "schedules.json")
	st, err := scheduler.Open(path)
	if err != nil {
		return nil, err
	}
	s.schedules = st
	return st, nil
}

func scheduleViewOf(sc scheduler.Schedule, now time.Time) scheduleView {
	v := scheduleView{Schedule: sc}
	if sc.Enabled {
		if c, err := scheduler.ParseCron(sc.Cron); err == nil {
			if loc, err := scheduler.ScheduleLocation(sc.Timezone); err == nil {
				if next, err := c.NextIn(now, loc); err == nil {
					ms := next.UnixMilli()
					v.NextRunAt = &ms
				}
			}
		}
	}
	return v
}

func validateScheduleFields(sc *scheduler.Schedule) *scheduleValidationError {
	if strings.TrimSpace(sc.Prompt) == "" {
		return &scheduleValidationError{"INVALID_PROMPT", "prompt must be non-empty"}
	}
	if len(sc.Prompt) > scheduler.MaxPromptBytes {
		return &scheduleValidationError{"INVALID_PROMPT", fmt.Sprintf("prompt exceeds %d bytes", scheduler.MaxPromptBytes)}
	}
	if _, err := scheduler.ParseCron(sc.Cron); err != nil {
		return &scheduleValidationError{"INVALID_CRON", err.Error()}
	}
	if _, err := scheduler.ScheduleLocation(sc.Timezone); err != nil {
		return &scheduleValidationError{"INVALID_TIMEZONE", "timezone must be a valid IANA name (for example Asia/Shanghai) or empty for host local time"}
	}
	if sc.WorkspaceRoot != "" {
		if !filepath.IsAbs(sc.WorkspaceRoot) {
			return &scheduleValidationError{"INVALID_WORKSPACE_ROOT", "workspaceRoot must be an absolute path"}
		}
		info, err := os.Stat(sc.WorkspaceRoot)
		if err != nil || !info.IsDir() {
			return &scheduleValidationError{"INVALID_WORKSPACE_ROOT", "workspaceRoot must be an existing directory"}
		}
	}
	return nil
}

func (s *Server) handleListSchedules(w http.ResponseWriter, _ *http.Request) {
	st, err := s.scheduleStore()
	if err != nil {
		writeError(w, http.StatusInternalServerError, "SCHEDULE_STORE_ERROR", err.Error())
		return
	}
	now := time.Now()
	list := st.List()
	views := make([]scheduleView, 0, len(list))
	for _, sc := range list {
		views = append(views, scheduleViewOf(sc, now))
	}
	writeJSON(w, http.StatusOK, map[string]any{"schedules": views})
}

func (s *Server) handleCreateSchedule(w http.ResponseWriter, r *http.Request) {
	var body scheduleBody
	if !decodeJSONBody(w, r, 64<<10, &body, false) {
		return
	}
	sc := scheduler.Schedule{Enabled: true}
	if body.Name != nil {
		sc.Name = *body.Name
	}
	if body.Prompt != nil {
		sc.Prompt = *body.Prompt
	}
	if body.WorkspaceRoot != nil {
		sc.WorkspaceRoot = strings.TrimSpace(*body.WorkspaceRoot)
	}
	if body.Cron != nil {
		sc.Cron = strings.TrimSpace(*body.Cron)
	}
	if body.Timezone != nil {
		sc.Timezone = strings.TrimSpace(*body.Timezone)
	}
	if body.Enabled != nil {
		sc.Enabled = *body.Enabled
	}
	if verr := validateScheduleFields(&sc); verr != nil {
		writeError(w, http.StatusBadRequest, verr.code, verr.message)
		return
	}
	st, err := s.scheduleStore()
	if err != nil {
		writeError(w, http.StatusInternalServerError, "SCHEDULE_STORE_ERROR", err.Error())
		return
	}
	created, err := st.Add(sc)
	if err != nil {
		if errors.Is(err, scheduler.ErrInvalid) {
			writeError(w, http.StatusBadRequest, "INVALID_SCHEDULE", err.Error())
			return
		}
		writeError(w, http.StatusInternalServerError, "SCHEDULE_STORE_ERROR", err.Error())
		return
	}
	writeJSON(w, http.StatusCreated, scheduleViewOf(created, time.Now()))
}

func (s *Server) handleUpdateSchedule(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	var body scheduleBody
	if !decodeJSONBody(w, r, 64<<10, &body, false) {
		return
	}
	st, err := s.scheduleStore()
	if err != nil {
		writeError(w, http.StatusInternalServerError, "SCHEDULE_STORE_ERROR", err.Error())
		return
	}
	if _, ok := st.Get(id); !ok {
		writeError(w, http.StatusNotFound, "SCHEDULE_NOT_FOUND", "unknown schedule")
		return
	}
	updated, err := st.Update(id, func(sc *scheduler.Schedule) error {
		if body.Name != nil {
			sc.Name = *body.Name
		}
		if body.Prompt != nil {
			sc.Prompt = *body.Prompt
		}
		if body.WorkspaceRoot != nil {
			sc.WorkspaceRoot = strings.TrimSpace(*body.WorkspaceRoot)
		}
		if body.Cron != nil {
			sc.Cron = strings.TrimSpace(*body.Cron)
		}
		if body.Timezone != nil {
			sc.Timezone = strings.TrimSpace(*body.Timezone)
		}
		if body.Enabled != nil {
			sc.Enabled = *body.Enabled
		}
		if verr := validateScheduleFields(sc); verr != nil {
			return verr
		}
		return nil
	})
	if err != nil {
		var verr *scheduleValidationError
		if errors.As(err, &verr) {
			writeError(w, http.StatusBadRequest, verr.code, verr.message)
			return
		}
		if errors.Is(err, scheduler.ErrNotFound) {
			writeError(w, http.StatusNotFound, "SCHEDULE_NOT_FOUND", "unknown schedule")
			return
		}
		if errors.Is(err, scheduler.ErrInvalid) {
			writeError(w, http.StatusBadRequest, "INVALID_SCHEDULE", err.Error())
			return
		}
		writeError(w, http.StatusInternalServerError, "SCHEDULE_STORE_ERROR", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, scheduleViewOf(updated, time.Now()))
}

func (s *Server) handleDeleteSchedule(w http.ResponseWriter, r *http.Request) {
	st, err := s.scheduleStore()
	if err != nil {
		writeError(w, http.StatusInternalServerError, "SCHEDULE_STORE_ERROR", err.Error())
		return
	}
	removed, err := st.Delete(r.PathValue("id"))
	if err != nil {
		writeError(w, http.StatusInternalServerError, "SCHEDULE_STORE_ERROR", err.Error())
		return
	}
	if !removed {
		writeError(w, http.StatusNotFound, "SCHEDULE_NOT_FOUND", "unknown schedule")
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *Server) handleRunScheduleNow(w http.ResponseWriter, r *http.Request) {
	st, err := s.scheduleStore()
	if err != nil {
		writeError(w, http.StatusInternalServerError, "SCHEDULE_STORE_ERROR", err.Error())
		return
	}
	sc, ok := st.Get(r.PathValue("id"))
	if !ok {
		writeError(w, http.StatusNotFound, "SCHEDULE_NOT_FOUND", "unknown schedule")
		return
	}
	s.fireMu.Lock()
	defer s.fireMu.Unlock()
	now := time.Now()
	sessionID, err := s.fireSchedule(sc, now)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[ruyi-host-go] schedule %s run-now failed: %v\n", sc.ID, err)
		if _, merr := st.MarkError(sc.ID, err.Error()); merr != nil {
			fmt.Fprintf(os.Stderr, "[ruyi-host-go] schedule %s persist error failed: %v\n", sc.ID, merr)
		}
		writeError(w, http.StatusInternalServerError, "SCHEDULE_FIRE_FAILED", err.Error())
		return
	}
	updated, err := st.MarkRun(sc.ID, now.UnixMilli())
	if err != nil {
		fmt.Fprintf(os.Stderr, "[ruyi-host-go] schedule %s persist run failed: %v\n", sc.ID, err)
		updated = sc
		if v, ok := st.Get(sc.ID); ok {
			updated = v
		}
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"ok":        true,
		"sessionId": sessionID,
		"schedule":  scheduleViewOf(updated, time.Now()),
	})
}

// fireSchedule creates a new real session in the schedule workspace root and
// admits the configured prompt with a deterministic idempotency key. When the
// host has a kernel SessionManager attached, the new session is started first.
func (s *Server) fireSchedule(sc scheduler.Schedule, due time.Time) (string, error) {
	if s.store == nil {
		return "", errors.New("event store not configured")
	}
	root := sc.WorkspaceRoot
	if root == "" {
		if len(s.defaultRoots) == 0 {
			return "", errors.New("no default workspace root configured")
		}
		root = s.defaultRoots[0]
	}
	if !filepath.IsAbs(root) {
		return "", fmt.Errorf("workspace root %q is not absolute", root)
	}
	info, err := os.Stat(root)
	if err != nil || !info.IsDir() {
		return "", fmt.Errorf("workspace root %q is not an existing directory", root)
	}
	roots := []string{root}
	sessionID := newSessionID()
	ses, err := s.store.OpenSession(sessionID, roots, ehabi.ModeReal)
	if err != nil {
		return "", err
	}
	if s.sessions != nil {
		if err := s.sessions.StartSession(context.Background(), ses.SessionID, roots, ""); err != nil {
			_ = s.store.DeleteSession(ses.SessionID)
			s.invalidateMetricsCache(ses.SessionID)
			return "", err
		}
	}
	key := fmt.Sprintf("schedule:%s:%d", sc.ID, due.Unix())
	if _, _, err := s.store.AdmitInput(ses.SessionID, "queue", "prompt", key, map[string]any{"text": sc.Prompt}); err != nil {
		return "", err
	}
	return ses.SessionID, nil
}

// FireDue fires every enabled schedule whose next occurrence is due at now.
// Each schedule fires at most once per call; missed occurrences while the host
// was down are not replayed. It returns the number of schedules fired.
func (s *Server) FireDue(now time.Time) int {
	st, err := s.scheduleStore()
	if err != nil {
		fmt.Fprintf(os.Stderr, "[ruyi-host-go] scheduler store error: %v\n", err)
		return 0
	}
	s.fireMu.Lock()
	defer s.fireMu.Unlock()
	fired := 0
	for _, sc := range st.List() {
		if !sc.Enabled {
			continue
		}
		c, err := scheduler.ParseCron(sc.Cron)
		if err != nil {
			continue
		}
		loc, err := scheduler.ScheduleLocation(sc.Timezone)
		if err != nil {
			continue
		}
		ref := sc.CreatedAt
		if ref <= 0 {
			ref = now.UnixMilli()
		}
		if sc.LastRunAt != nil {
			ref = *sc.LastRunAt
		}
		due, err := c.NextIn(time.UnixMilli(ref), loc)
		if err != nil || due.After(now) {
			continue
		}
		if _, err := s.fireSchedule(sc, due); err != nil {
			fmt.Fprintf(os.Stderr, "[ruyi-host-go] schedule %s failed: %v\n", sc.ID, err)
			if _, merr := st.MarkError(sc.ID, err.Error()); merr != nil {
				fmt.Fprintf(os.Stderr, "[ruyi-host-go] schedule %s persist error failed: %v\n", sc.ID, merr)
			}
			continue
		}
		if _, err := st.MarkRun(sc.ID, now.UnixMilli()); err != nil {
			fmt.Fprintf(os.Stderr, "[ruyi-host-go] schedule %s persist run failed: %v\n", sc.ID, err)
		}
		fired++
	}
	return fired
}

// StartScheduler starts the background scheduling loop using the default tick
// interval. The loop stops when ctx is canceled.
func (s *Server) StartScheduler(ctx context.Context) {
	s.StartSchedulerEvery(ctx, SchedulerTickInterval)
}

// StartSchedulerEvery starts the background scheduling loop with a custom
// tick interval (useful for tests). The loop stops when ctx is canceled.
func (s *Server) StartSchedulerEvery(ctx context.Context, every time.Duration) {
	if every <= 0 {
		every = SchedulerTickInterval
	}
	go func() {
		ticker := time.NewTicker(every)
		defer ticker.Stop()
		for {
			select {
			case <-ctx.Done():
				return
			case <-ticker.C:
				s.FireDue(time.Now())
			}
		}
	}()
}
