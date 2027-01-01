package scheduler

import (
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
)

func TestStoreAddLoadPermissions(t *testing.T) {
	home := filepath.Join(t.TempDir(), "nested", "ruyi-home")
	path := filepath.Join(home, "schedules.json")
	st, err := Open(path)
	if err != nil {
		t.Fatalf("Open: %v", err)
	}
	if got := st.List(); len(got) != 0 {
		t.Fatalf("new store should be empty, got %v", got)
	}
	sc, err := st.Add(Schedule{Name: "daily", Prompt: "say hi", Cron: "0 9 * * *", Enabled: true})
	if err != nil {
		t.Fatalf("Add: %v", err)
	}
	if !strings.HasPrefix(sc.ID, "sch_") || sc.ID == "sch_" {
		t.Fatalf("unexpected ID %q", sc.ID)
	}
	if sc.CreatedAt <= 0 {
		t.Fatalf("CreatedAt not set: %d", sc.CreatedAt)
	}
	if sc.LastRunAt != nil {
		t.Fatalf("LastRunAt should be nil, got %v", *sc.LastRunAt)
	}

	info, err := os.Stat(path)
	if err != nil {
		t.Fatalf("stat schedules.json: %v", err)
	}
	if perm := info.Mode().Perm(); perm != 0o600 {
		t.Fatalf("schedules.json perm = %o, want 600", perm)
	}
	dirInfo, err := os.Stat(home)
	if err != nil {
		t.Fatalf("stat home: %v", err)
	}
	if perm := dirInfo.Mode().Perm(); perm != 0o700 {
		t.Fatalf("home dir perm = %o, want 700", perm)
	}

	raw, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	var doc struct {
		Schedules []Schedule `json:"schedules"`
	}
	if err := json.Unmarshal(raw, &doc); err != nil {
		t.Fatalf("decode persisted file: %v", err)
	}
	if len(doc.Schedules) != 1 || doc.Schedules[0].ID != sc.ID || doc.Schedules[0].Prompt != "say hi" {
		t.Fatalf("unexpected persisted doc: %+v", doc)
	}

	reloaded, err := Open(path)
	if err != nil {
		t.Fatalf("reopen: %v", err)
	}
	got, ok := reloaded.Get(sc.ID)
	if !ok {
		t.Fatalf("reloaded store missing %s", sc.ID)
	}
	if got.Name != "daily" || got.Cron != "0 9 * * *" || !got.Enabled || got.Prompt != "say hi" {
		t.Fatalf("unexpected reloaded schedule: %+v", got)
	}
}

func TestStoreSkipsInvalidFileAndEntries(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "schedules.json")

	if err := os.WriteFile(path, []byte("{not json"), 0o600); err != nil {
		t.Fatal(err)
	}
	st, err := Open(path)
	if err != nil {
		t.Fatalf("Open with corrupt file: %v", err)
	}
	if len(st.List()) != 0 {
		t.Fatalf("corrupt file should load empty, got %v", st.List())
	}

	doc := map[string]any{
		"schedules": []any{
			map[string]any{"id": "sch_ok", "name": "ok", "prompt": "p", "cron": "*/5 * * * *", "timezone": "Asia/Shanghai", "enabled": true, "createdAt": 1, "lastRunAt": nil},
			map[string]any{"id": "", "prompt": "p", "cron": "* * * * *"},
			map[string]any{"id": "sch_noprompt", "prompt": " ", "cron": "* * * * *"},
			map[string]any{"id": "sch_badcron", "prompt": "p", "cron": "nope"},
			map[string]any{"id": "sch_badtz", "prompt": "p", "cron": "* * * * *", "timezone": "Mars/Olympus"},
			map[string]any{"id": "sch_relroot", "prompt": "p", "cron": "* * * * *", "workspaceRoot": "relative/path"},
			map[string]any{"id": "sch_ok", "prompt": "duplicate", "cron": "* * * * *"},
			map[string]any{"id": "sch_bigprompt", "prompt": strings.Repeat("x", MaxPromptBytes+1), "cron": "* * * * *"},
		},
	}
	raw, _ := json.Marshal(doc)
	if err := os.WriteFile(path, raw, 0o600); err != nil {
		t.Fatal(err)
	}
	st, err = Open(path)
	if err != nil {
		t.Fatalf("Open with invalid entries: %v", err)
	}
	list := st.List()
	if len(list) != 1 || list[0].ID != "sch_ok" || list[0].Prompt != "p" || list[0].Timezone != "Asia/Shanghai" {
		t.Fatalf("invalid entries not skipped correctly: %+v", list)
	}
}

func TestStoreUpdateDeleteMark(t *testing.T) {
	path := filepath.Join(t.TempDir(), "schedules.json")
	st, err := Open(path)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := st.Update("missing", func(sc *Schedule) error { return nil }); !errors.Is(err, ErrNotFound) {
		t.Fatalf("Update missing: want ErrNotFound, got %v", err)
	}
	if ok, err := st.Delete("missing"); err != nil || ok {
		t.Fatalf("Delete missing: ok=%v err=%v", ok, err)
	}

	sc, err := st.Add(Schedule{ID: "sch_fixed", Name: "n", Prompt: "p", Cron: "0 9 * * *", Enabled: true, CreatedAt: 100})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := st.Add(Schedule{ID: "sch_fixed", Prompt: "p", Cron: "0 9 * * *"}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("duplicate Add: want ErrInvalid, got %v", err)
	}
	if _, err := st.Add(Schedule{Prompt: "", Cron: "0 9 * * *"}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("invalid Add: want ErrInvalid, got %v", err)
	}

	updated, err := st.Update(sc.ID, func(s *Schedule) error {
		s.Enabled = false
		s.Name = "renamed"
		s.Cron = "*/10 * * * *"
		return nil
	})
	if err != nil {
		t.Fatalf("Update: %v", err)
	}
	if updated.Enabled || updated.Name != "renamed" || updated.Cron != "*/10 * * * *" {
		t.Fatalf("unexpected updated schedule: %+v", updated)
	}
	if updated.CreatedAt != 100 {
		t.Fatalf("CreatedAt changed: %d", updated.CreatedAt)
	}

	failed, err := st.Update(sc.ID, func(s *Schedule) error {
		s.Prompt = ""
		return nil
	})
	if !errors.Is(err, ErrInvalid) {
		t.Fatalf("invalid update: want ErrInvalid, got %v (schedule %+v)", err, failed)
	}
	if cur, _ := st.Get(sc.ID); cur.Prompt != "p" {
		t.Fatalf("invalid update persisted: %+v", cur)
	}

	marked, err := st.MarkRun(sc.ID, 123456)
	if err != nil {
		t.Fatalf("MarkRun: %v", err)
	}
	if marked.LastRunAt == nil || *marked.LastRunAt != 123456 || marked.LastError != "" {
		t.Fatalf("unexpected MarkRun result: %+v", marked)
	}
	errored, err := st.MarkError(sc.ID, "boom")
	if err != nil {
		t.Fatalf("MarkError: %v", err)
	}
	if errored.LastError != "boom" || errored.LastRunAt == nil || *errored.LastRunAt != 123456 {
		t.Fatalf("unexpected MarkError result: %+v", errored)
	}
	cleared, err := st.MarkRun(sc.ID, 200)
	if err != nil {
		t.Fatal(err)
	}
	if cleared.LastError != "" || *cleared.LastRunAt != 200 {
		t.Fatalf("MarkRun did not clear error: %+v", cleared)
	}

	reloaded, err := Open(path)
	if err != nil {
		t.Fatal(err)
	}
	got, ok := reloaded.Get(sc.ID)
	if !ok || got.Name != "renamed" || got.Enabled || got.LastError != "" || got.LastRunAt == nil || *got.LastRunAt != 200 {
		t.Fatalf("reloaded state mismatch: %+v ok=%v", got, ok)
	}

	if ok, err := st.Delete(sc.ID); err != nil || !ok {
		t.Fatalf("Delete: ok=%v err=%v", ok, err)
	}
	reloaded, err = Open(path)
	if err != nil {
		t.Fatal(err)
	}
	if len(reloaded.List()) != 0 {
		t.Fatalf("deleted schedule persisted: %+v", reloaded.List())
	}
}

func TestStoreConcurrentAddUpdateDeleteNoLeakedTemps(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "schedules.json")
	st, err := Open(path)
	if err != nil {
		t.Fatal(err)
	}
	const workers = 12
	var wg sync.WaitGroup
	errs := make(chan error, workers*3)
	for i := 0; i < workers; i++ {
		wg.Add(1)
		go func(i int) {
			defer wg.Done()
			sc, err := st.Add(Schedule{Name: "w", Prompt: "run", Cron: "*/5 * * * *", Enabled: true})
			if err != nil {
				errs <- err
				return
			}
			if _, err := st.MarkRun(sc.ID, int64(i+1)); err != nil {
				errs <- err
				return
			}
			if i%2 == 0 {
				if _, err := st.Delete(sc.ID); err != nil {
					errs <- err
				}
			}
		}(i)
	}
	wg.Wait()
	close(errs)
	for err := range errs {
		t.Fatalf("concurrent store op failed: %v", err)
	}
	reloaded, err := Open(path)
	if err != nil {
		t.Fatal(err)
	}
	if len(reloaded.List()) != workers/2 {
		t.Fatalf("expected %d surviving schedules, got %d", workers/2, len(reloaded.List()))
	}
	matches, _ := filepath.Glob(filepath.Join(dir, ".schedules-*.tmp"))
	if len(matches) != 0 {
		t.Fatalf("leaked temp files: %v", matches)
	}
}
