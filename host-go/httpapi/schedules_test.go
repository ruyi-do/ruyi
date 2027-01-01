package httpapi

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"ruyi.local/host/ehabi"
	"ruyi.local/host/eventstore"
	"ruyi.local/host/provider"
	"ruyi.local/host/scheduler"
	"ruyi.local/host/snapshot"
)

func newScheduleTestHost(t *testing.T, defaultRoots []string) (*Server, *eventstore.Store, *httptest.Server, string) {
	t.Helper()
	home := filepath.Join(t.TempDir(), "ruyi-home")
	t.Setenv("RUYI_HOME", home)
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	srv := New(Options{Store: store, DefaultRoots: defaultRoots})
	ts := httptest.NewServer(srv)
	t.Cleanup(func() {
		ts.Close()
		_ = store.Close()
	})
	return srv, store, ts, home
}

func doScheduleJSON(t *testing.T, method, url, body string) (*http.Response, map[string]any) {
	t.Helper()
	var rdr io.Reader
	if body != "" {
		rdr = strings.NewReader(body)
	}
	req, err := http.NewRequest(method, url, rdr)
	if err != nil {
		t.Fatalf("new request: %v", err)
	}
	if body != "" {
		req.Header.Set("Content-Type", "application/json")
	}
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatalf("%s %s: %v", method, url, err)
	}
	defer resp.Body.Close()
	raw, _ := io.ReadAll(resp.Body)
	var out map[string]any
	if len(raw) > 0 {
		_ = json.Unmarshal(raw, &out)
	}
	return resp, out
}

func createSchedule(t *testing.T, url, body string) map[string]any {
	t.Helper()
	resp, out := doScheduleJSON(t, http.MethodPost, url+"/schedules", body)
	if resp.StatusCode != http.StatusCreated {
		t.Fatalf("POST /schedules status=%d body=%v", resp.StatusCode, out)
	}
	return out
}

func TestScheduleCRUDAndPersistence(t *testing.T) {
	_, store, ts, home := newScheduleTestHost(t, []string{t.TempDir()})

	created := createSchedule(t, ts.URL, `{"name":"morning","prompt":"summarize inbox","cron":"*/5 * * * *"}`)
	id, _ := created["id"].(string)
	if !strings.HasPrefix(id, "sch_") || len(id) < 6 {
		t.Fatalf("unexpected id: %v", created["id"])
	}
	if created["name"] != "morning" || created["prompt"] != "summarize inbox" || created["cron"] != "*/5 * * * *" {
		t.Fatalf("unexpected schedule fields: %v", created)
	}
	if created["enabled"] != true {
		t.Fatalf("enabled should default to true: %v", created["enabled"])
	}
	if created["workspaceRoot"] != "" {
		t.Fatalf("expected empty workspaceRoot, got %v", created["workspaceRoot"])
	}
	if created["lastRunAt"] != nil {
		t.Fatalf("lastRunAt should be null, got %v", created["lastRunAt"])
	}
	if n, ok := created["createdAt"].(float64); !ok || n <= 0 {
		t.Fatalf("createdAt missing: %v", created["createdAt"])
	}
	next, ok := created["nextRunAt"].(float64)
	if !ok || next <= float64(time.Now().UnixMilli()) {
		t.Fatalf("enabled schedule should include future nextRunAt, got %v", created["nextRunAt"])
	}

	// Persistent file exists with 0600 and the home dir was created 0700.
	info, err := os.Stat(filepath.Join(home, "schedules.json"))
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

	// GET /schedules returns the schedule with computed nextRunAt.
	resp, listBody := doScheduleJSON(t, http.MethodGet, ts.URL+"/schedules", "")
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("GET /schedules status=%d", resp.StatusCode)
	}
	list, _ := listBody["schedules"].([]any)
	if len(list) != 1 {
		t.Fatalf("expected 1 schedule, got %v", listBody)
	}
	first, _ := list[0].(map[string]any)
	if first["id"] != id || first["nextRunAt"] == nil {
		t.Fatalf("list entry mismatch: %v", first)
	}

	// A fresh Server over the same RUYI_HOME sees the persisted schedule.
	checkServer := New(Options{Store: store, DefaultRoots: []string{t.TempDir()}})
	checkTS := httptest.NewServer(checkServer)
	resp, listBody = doScheduleJSON(t, http.MethodGet, checkTS.URL+"/schedules", "")
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("GET /schedules on new server status=%d", resp.StatusCode)
	}
	list, _ = listBody["schedules"].([]any)
	if len(list) != 1 || list[0].(map[string]any)["id"] != id {
		t.Fatalf("schedule did not persist across server instances: %v", listBody)
	}
	checkTS.Close()

	// PATCH disables the schedule: nextRunAt becomes null.
	resp, patched := doScheduleJSON(t, http.MethodPatch, ts.URL+"/schedules/"+id, `{"enabled":false}`)
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("PATCH status=%d body=%v", resp.StatusCode, patched)
	}
	if patched["enabled"] != false {
		t.Fatalf("enabled not updated: %v", patched)
	}
	if v, present := patched["nextRunAt"]; !present || v != nil {
		t.Fatalf("disabled schedule nextRunAt should be null, got %v (present=%v)", v, present)
	}

	// PUT updates name, prompt, cron and re-enables.
	resp, updated := doScheduleJSON(t, http.MethodPut, ts.URL+"/schedules/"+id, `{"name":"renamed","prompt":"new prompt","cron":"0 9 * * *","enabled":true}`)
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("PUT status=%d body=%v", resp.StatusCode, updated)
	}
	if updated["name"] != "renamed" || updated["prompt"] != "new prompt" || updated["cron"] != "0 9 * * *" || updated["enabled"] != true {
		t.Fatalf("update mismatch: %v", updated)
	}
	if updated["nextRunAt"] == nil {
		t.Fatalf("re-enabled schedule should have nextRunAt: %v", updated)
	}

	// Persisted update is visible from a freshly loaded server instance.
	other := New(Options{Store: store, DefaultRoots: []string{t.TempDir()}})
	otherTS := httptest.NewServer(other)
	defer otherTS.Close()
	resp, listBody = doScheduleJSON(t, http.MethodGet, otherTS.URL+"/schedules", "")
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("GET after update status=%d", resp.StatusCode)
	}
	list, _ = listBody["schedules"].([]any)
	first, _ = list[0].(map[string]any)
	if first["name"] != "renamed" || first["cron"] != "0 9 * * *" || first["enabled"] != true {
		t.Fatalf("update not persisted: %v", first)
	}

	// DELETE -> 204, second DELETE -> 404.
	resp, _ = doScheduleJSON(t, http.MethodDelete, ts.URL+"/schedules/"+id, "")
	if resp.StatusCode != http.StatusNoContent {
		t.Fatalf("DELETE status=%d", resp.StatusCode)
	}
	resp, out := doScheduleJSON(t, http.MethodDelete, ts.URL+"/schedules/"+id, "")
	if resp.StatusCode != http.StatusNotFound {
		t.Fatalf("second DELETE status=%d body=%v", resp.StatusCode, out)
	}
	resp, listBody = doScheduleJSON(t, http.MethodGet, ts.URL+"/schedules", "")
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("GET after delete status=%d", resp.StatusCode)
	}
	if list, _ := listBody["schedules"].([]any); len(list) != 0 {
		t.Fatalf("expected empty list after delete, got %v", listBody)
	}
}

func TestScheduleCreateValidation(t *testing.T) {
	ws := t.TempDir()
	fileAsRoot := filepath.Join(t.TempDir(), "file")
	if err := os.WriteFile(fileAsRoot, []byte("x"), 0o600); err != nil {
		t.Fatal(err)
	}
	_, _, ts, _ := newScheduleTestHost(t, []string{ws})

	tooLong := fmt.Sprintf(`{"name":"x","prompt":%q,"cron":"* * * * *"}`, strings.Repeat("a", scheduler.MaxPromptBytes+1))
	exactLimit := fmt.Sprintf(`{"name":"x","prompt":%q,"cron":"* * * * *"}`, strings.Repeat("a", scheduler.MaxPromptBytes))
	cases := []struct {
		name     string
		body     string
		wantCode string
	}{
		{"empty-prompt", `{"name":"x","prompt":"   ","cron":"* * * * *"}`, "INVALID_PROMPT"},
		{"missing-prompt", `{"name":"x","cron":"* * * * *"}`, "INVALID_PROMPT"},
		{"prompt-too-long", tooLong, "INVALID_PROMPT"},
		{"missing-cron", `{"name":"x","prompt":"hi"}`, "INVALID_CRON"},
		{"bad-cron-fields", `{"name":"x","prompt":"hi","cron":"* * *"}`, "INVALID_CRON"},
		{"bad-cron-value", `{"name":"x","prompt":"hi","cron":"61 * * * *"}`, "INVALID_CRON"},
		{"relative-root", `{"name":"x","prompt":"hi","cron":"* * * * *","workspaceRoot":"relative/dir"}`, "INVALID_WORKSPACE_ROOT"},
		{"missing-root", `{"name":"x","prompt":"hi","cron":"* * * * *","workspaceRoot":"/definitely/not/here/ruyi"}`, "INVALID_WORKSPACE_ROOT"},
		{"file-root", fmt.Sprintf(`{"name":"x","prompt":"hi","cron":"* * * * *","workspaceRoot":%q}`, fileAsRoot), "INVALID_WORKSPACE_ROOT"},
		{"bad-timezone", `{"name":"x","prompt":"hi","cron":"* * * * *","timezone":"Mars/Olympus"}`, "INVALID_TIMEZONE"},
		{"malformed-json", `{bad`, "INVALID_BODY"},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			resp, out := doScheduleJSON(t, http.MethodPost, ts.URL+"/schedules", tc.body)
			if resp.StatusCode != http.StatusBadRequest {
				t.Fatalf("status=%d want 400 body=%v", resp.StatusCode, out)
			}
			errObj, _ := out["error"].(map[string]any)
			if errObj["code"] != tc.wantCode {
				t.Fatalf("error code=%v want %s body=%v", errObj["code"], tc.wantCode, out)
			}
		})
	}

	// Exactly 8 KiB prompt is accepted.
	created := createSchedule(t, ts.URL, exactLimit)
	if len(created["prompt"].(string)) != scheduler.MaxPromptBytes {
		t.Fatalf("boundary prompt length mismatch")
	}

	// Invalid update leaves stored state untouched and returns 400.
	id := created["id"].(string)
	resp, out := doScheduleJSON(t, http.MethodPatch, ts.URL+"/schedules/"+id, `{"cron":"nope"}`)
	if resp.StatusCode != http.StatusBadRequest {
		t.Fatalf("PATCH bad cron status=%d body=%v", resp.StatusCode, out)
	}
	if errObj, _ := out["error"].(map[string]any); errObj["code"] != "INVALID_CRON" {
		t.Fatalf("unexpected error: %v", out)
	}
	resp, listBody := doScheduleJSON(t, http.MethodGet, ts.URL+"/schedules", "")
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("GET status=%d", resp.StatusCode)
	}
	list, _ := listBody["schedules"].([]any)
	if len(list) != 1 || list[0].(map[string]any)["cron"] != "* * * * *" {
		t.Fatalf("invalid update changed stored schedule: %v", listBody)
	}

	for _, tc := range []struct {
		method string
		path   string
		body   string
	}{
		{http.MethodPatch, "/schedules/missing", `{"enabled":false}`},
		{http.MethodPut, "/schedules/missing", `{"enabled":false}`},
		{http.MethodDelete, "/schedules/missing", ""},
		{http.MethodPost, "/schedules/missing/run-now", ""},
	} {
		resp, out := doScheduleJSON(t, tc.method, ts.URL+tc.path, tc.body)
		if resp.StatusCode != http.StatusNotFound {
			t.Fatalf("%s %s status=%d body=%v, want 404", tc.method, tc.path, resp.StatusCode, out)
		}
	}
}

func scheduleInputText(t *testing.T, raw json.RawMessage) string {
	t.Helper()
	var m map[string]any
	if err := json.Unmarshal(raw, &m); err != nil {
		t.Fatalf("decode input content: %v", err)
	}
	text, _ := m["text"].(string)
	return text
}

func TestScheduleTimezoneAndFireDue(t *testing.T) {
	ws := t.TempDir()
	srv, store, ts, _ := newScheduleTestHost(t, []string{ws})
	const tz = "Pacific/Kiritimati"
	loc, err := time.LoadLocation(tz)
	if err != nil {
		t.Fatalf("load %s: %v", tz, err)
	}
	created := createSchedule(t, ts.URL, fmt.Sprintf(`{"name":"tz","prompt":"run tz","cron":"0 9 * * *","timezone":%q}`, tz))
	id := created["id"].(string)
	if created["timezone"] != tz {
		t.Fatalf("timezone not echoed: %v", created)
	}
	nextMs := int64(created["nextRunAt"].(float64))
	localNext := time.UnixMilli(nextMs).In(loc)
	if localNext.Hour() != 9 || localNext.Minute() != 0 {
		t.Fatalf("nextRunAt in %s = %v, want 09:00", tz, localNext)
	}

	// FireDue evaluates the cron schedule in the task timezone, not host local.
	if fired := srv.FireDue(time.UnixMilli(nextMs).Add(-time.Minute)); fired != 0 {
		t.Fatalf("FireDue before due fired=%d, want 0", fired)
	}
	if fired := srv.FireDue(time.UnixMilli(nextMs)); fired != 1 {
		t.Fatalf("FireDue at due fired=%d, want 1", fired)
	}
	sessions, _ := store.ListSessions(false)
	if len(sessions) != 1 {
		t.Fatalf("expected 1 session, got %d", len(sessions))
	}
	inputs, _ := store.ListInputs(sessions[0].SessionID, "")
	if len(inputs) != 1 || scheduleInputText(t, inputs[0].Content) != "run tz" {
		t.Fatalf("unexpected fired inputs: %+v", inputs)
	}

	// PATCH can change the timezone (UTC here) and clear it back to host local.
	resp, patched := doScheduleJSON(t, http.MethodPatch, ts.URL+"/schedules/"+id, `{"timezone":"UTC"}`)
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("PATCH timezone status=%d body=%v", resp.StatusCode, patched)
	}
	utcNext := time.UnixMilli(int64(patched["nextRunAt"].(float64))).UTC()
	if patched["timezone"] != "UTC" || utcNext.Hour() != 9 || utcNext.Minute() != 0 {
		t.Fatalf("patched UTC next = %v (%v)", utcNext, patched)
	}
	resp, cleared := doScheduleJSON(t, http.MethodPatch, ts.URL+"/schedules/"+id, `{"timezone":""}`)
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("PATCH clear timezone status=%d body=%v", resp.StatusCode, cleared)
	}
	if cleared["timezone"] != "" {
		t.Fatalf("cleared timezone = %v, want empty", cleared["timezone"])
	}
	localNextMs := int64(cleared["nextRunAt"].(float64))
	hostNext := time.UnixMilli(localNextMs).In(time.Local)
	if hostNext.Hour() != 9 || hostNext.Minute() != 0 {
		t.Fatalf("host-local next = %v, want 09:00 local", hostNext)
	}

	// Invalid timezone on update is rejected without changing stored state.
	resp, out := doScheduleJSON(t, http.MethodPatch, ts.URL+"/schedules/"+id, `{"timezone":"Not/AZone"}`)
	if resp.StatusCode != http.StatusBadRequest {
		t.Fatalf("PATCH invalid timezone status=%d body=%v", resp.StatusCode, out)
	}
	if errObj, _ := out["error"].(map[string]any); errObj["code"] != "INVALID_TIMEZONE" {
		t.Fatalf("unexpected error: %v", out)
	}
}

func TestFireDueCreatesSessionOnce(t *testing.T) {
	ws := t.TempDir()
	custom := t.TempDir()
	srv, store, ts, _ := newScheduleTestHost(t, []string{ws})

	created := createSchedule(t, ts.URL, fmt.Sprintf(`{"name":"every-minute","prompt":"nightly check","cron":"* * * * *","workspaceRoot":%q}`, custom))
	id := created["id"].(string)
	createdAt := int64(created["createdAt"].(float64))
	c, err := scheduler.ParseCron("* * * * *")
	if err != nil {
		t.Fatal(err)
	}
	due, err := c.Next(time.UnixMilli(createdAt))
	if err != nil {
		t.Fatal(err)
	}
	now1 := due.Add(time.Second)

	if fired := srv.FireDue(now1); fired != 1 {
		t.Fatalf("FireDue fired=%d want 1", fired)
	}
	sessions, err := store.ListSessions(false)
	if err != nil {
		t.Fatal(err)
	}
	if len(sessions) != 1 {
		t.Fatalf("expected 1 session, got %d", len(sessions))
	}
	ses := sessions[0]
	if ses.Mode != "real" {
		t.Fatalf("session mode=%q want real", ses.Mode)
	}
	if len(ses.WorkspaceRoots) != 1 || ses.WorkspaceRoots[0] != custom {
		t.Fatalf("session roots=%v want [%s]", ses.WorkspaceRoots, custom)
	}
	inputs, err := store.ListInputs(ses.SessionID, "")
	if err != nil {
		t.Fatal(err)
	}
	if len(inputs) != 1 {
		t.Fatalf("expected 1 input, got %d", len(inputs))
	}
	in := inputs[0]
	if in.Delivery != "queue" || in.Kind != "prompt" {
		t.Fatalf("input delivery=%q kind=%q want queue/prompt", in.Delivery, in.Kind)
	}
	wantKey := fmt.Sprintf("schedule:%s:%d", id, due.Unix())
	if in.IdempotencyKey != wantKey {
		t.Fatalf("idempotency key=%q want %q", in.IdempotencyKey, wantKey)
	}
	if text := scheduleInputText(t, in.Content); text != "nightly check" {
		t.Fatalf("input text=%q want nightly check", text)
	}

	// List shows lastRunAt persisted.
	_, listBody := doScheduleJSON(t, http.MethodGet, ts.URL+"/schedules", "")
	list := listBody["schedules"].([]any)
	entry := list[0].(map[string]any)
	if entry["lastRunAt"] == nil || int64(entry["lastRunAt"].(float64)) != now1.UnixMilli() {
		t.Fatalf("lastRunAt=%v want %d", entry["lastRunAt"], now1.UnixMilli())
	}

	// Same due again must not refire.
	if fired := srv.FireDue(now1); fired != 0 {
		t.Fatalf("second FireDue same due fired=%d want 0", fired)
	}
	if fired := srv.FireDue(now1.Add(500 * time.Millisecond)); fired != 0 {
		t.Fatalf("FireDue before next due fired=%d want 0", fired)
	}
	sessions, _ = store.ListSessions(false)
	if len(sessions) != 1 {
		t.Fatalf("refired duplicate session, count=%d", len(sessions))
	}

	// The following minute fires a fresh session.
	now2 := due.Add(time.Minute + 2*time.Second)
	if fired := srv.FireDue(now2); fired != 1 {
		t.Fatalf("next-minute FireDue fired=%d want 1", fired)
	}
	sessions, _ = store.ListSessions(false)
	if len(sessions) != 2 {
		t.Fatalf("expected 2 sessions after next minute, got %d", len(sessions))
	}
	ses2 := sessions[1]
	if ses2.SessionID == ses.SessionID {
		t.Fatalf("expected a new session per run, got same id %s", ses2.SessionID)
	}
	inputs2, _ := store.ListInputs(ses2.SessionID, "")
	if len(inputs2) != 1 || !strings.HasPrefix(inputs2[0].IdempotencyKey, "schedule:"+id+":") {
		t.Fatalf("unexpected second run input: %+v", inputs2)
	}
}

func TestFireDueDefaultRootAndDisabledSkipped(t *testing.T) {
	ws := t.TempDir()
	srv, store, ts, _ := newScheduleTestHost(t, []string{ws})

	created := createSchedule(t, ts.URL, `{"name":"a","prompt":"run a","cron":"* * * * *"}`)
	createSchedule(t, ts.URL, `{"name":"disabled","prompt":"run b","cron":"* * * * *","enabled":false}`)

	// Disabled schedule validates and returns nextRunAt null on create.
	_, listBody := doScheduleJSON(t, http.MethodGet, ts.URL+"/schedules", "")
	list := listBody["schedules"].([]any)
	if len(list) != 2 {
		t.Fatalf("expected 2 schedules, got %d", len(list))
	}
	var disabled map[string]any
	for _, raw := range list {
		entry := raw.(map[string]any)
		if entry["name"] == "disabled" {
			disabled = entry
		}
	}
	if disabled == nil || disabled["enabled"] != false || disabled["nextRunAt"] != nil {
		t.Fatalf("unexpected disabled schedule view: %v", disabled)
	}

	c, err := scheduler.ParseCron("* * * * *")
	if err != nil {
		t.Fatal(err)
	}
	due, err := c.Next(time.UnixMilli(int64(created["createdAt"].(float64))))
	if err != nil {
		t.Fatal(err)
	}
	if fired := srv.FireDue(due.Add(time.Second)); fired != 1 {
		t.Fatalf("FireDue fired=%d want 1 (disabled must be skipped)", fired)
	}
	sessions, _ := store.ListSessions(false)
	if len(sessions) != 1 {
		t.Fatalf("expected 1 session, got %d", len(sessions))
	}
	if len(sessions[0].WorkspaceRoots) != 1 || sessions[0].WorkspaceRoots[0] != ws {
		t.Fatalf("expected default workspace root %q, got %v", ws, sessions[0].WorkspaceRoots)
	}
	inputs, _ := store.ListInputs(sessions[0].SessionID, "")
	if len(inputs) != 1 || scheduleInputText(t, inputs[0].Content) != "run a" {
		t.Fatalf("unexpected fired inputs: %+v", inputs)
	}

	// Next minute still skips the disabled schedule.
	if fired := srv.FireDue(due.Add(time.Minute + 2*time.Second)); fired != 1 {
		t.Fatalf("second minute FireDue fired=%d want 1", fired)
	}
	sessions, _ = store.ListSessions(false)
	if len(sessions) != 2 {
		t.Fatalf("expected 2 sessions, got %d", len(sessions))
	}
	for _, ses := range sessions {
		ins, _ := store.ListInputs(ses.SessionID, "")
		for _, in := range ins {
			if scheduleInputText(t, in.Content) == "run b" {
				t.Fatalf("disabled schedule fired")
			}
		}
	}
}

func TestFireDueRecordsFailureAndContinues(t *testing.T) {
	root := t.TempDir()
	gone := filepath.Join(t.TempDir(), "gone")
	if err := os.Mkdir(gone, 0o700); err != nil {
		t.Fatal(err)
	}
	srv, store, ts, _ := newScheduleTestHost(t, []string{root})

	bad := createSchedule(t, ts.URL, fmt.Sprintf(`{"name":"bad","prompt":"bad","cron":"* * * * *","workspaceRoot":%q}`, gone))
	good := createSchedule(t, ts.URL, `{"name":"good","prompt":"good","cron":"* * * * *"}`)
	if err := os.RemoveAll(gone); err != nil {
		t.Fatal(err)
	}
	c, _ := scheduler.ParseCron("* * * * *")
	due, err := c.Next(time.UnixMilli(int64(bad["createdAt"].(float64))))
	if err != nil {
		t.Fatal(err)
	}
	if fired := srv.FireDue(due.Add(time.Second)); fired != 1 {
		t.Fatalf("expected only good schedule to fire, fired=%d", fired)
	}
	sessions, _ := store.ListSessions(false)
	if len(sessions) != 1 {
		t.Fatalf("expected 1 session from good schedule, got %d", len(sessions))
	}
	inputs, _ := store.ListInputs(sessions[0].SessionID, "")
	if len(inputs) != 1 || scheduleInputText(t, inputs[0].Content) != "good" {
		t.Fatalf("unexpected input: %+v", inputs)
	}
	_, listBody := doScheduleJSON(t, http.MethodGet, ts.URL+"/schedules", "")
	for _, raw := range listBody["schedules"].([]any) {
		entry := raw.(map[string]any)
		if entry["id"] == bad["id"] {
			if entry["lastRunAt"] != nil {
				t.Fatalf("failed schedule should not advance lastRunAt: %v", entry)
			}
			if msg, _ := entry["lastError"].(string); msg == "" {
				t.Fatalf("failed schedule should record lastError: %v", entry)
			}
		}
		if entry["id"] == good["id"] && entry["lastError"] != nil {
			t.Fatalf("good schedule should not record error: %v", entry)
		}
	}
}

func TestRunScheduleNow(t *testing.T) {
	ws := t.TempDir()
	_, store, ts, _ := newScheduleTestHost(t, []string{ws})

	created := createSchedule(t, ts.URL, `{"name":"manual","prompt":"run immediately","cron":"0 0 1 1 *","enabled":false}`)
	id := created["id"].(string)
	resp, out := doScheduleJSON(t, http.MethodPost, ts.URL+"/schedules/"+id+"/run-now", "")
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("run-now status=%d body=%v", resp.StatusCode, out)
	}
	if out["ok"] != true {
		t.Fatalf("run-now ok missing: %v", out)
	}
	sessionID, _ := out["sessionId"].(string)
	if !strings.HasPrefix(sessionID, "ses_") {
		t.Fatalf("run-now sessionId=%v", out["sessionId"])
	}
	sessions, _ := store.ListSessions(false)
	if len(sessions) != 1 || sessions[0].SessionID != sessionID {
		t.Fatalf("unexpected sessions: %+v", sessions)
	}
	if len(sessions[0].WorkspaceRoots) != 1 || sessions[0].WorkspaceRoots[0] != ws {
		t.Fatalf("unexpected roots: %v", sessions[0].WorkspaceRoots)
	}
	inputs, _ := store.ListInputs(sessionID, "")
	if len(inputs) != 1 || inputs[0].Delivery != "queue" || inputs[0].Kind != "prompt" {
		t.Fatalf("unexpected inputs: %+v", inputs)
	}
	if scheduleInputText(t, inputs[0].Content) != "run immediately" {
		t.Fatalf("unexpected prompt text: %s", scheduleInputText(t, inputs[0].Content))
	}
	if !strings.HasPrefix(inputs[0].IdempotencyKey, "schedule:"+id+":") {
		t.Fatalf("unexpected idempotency key: %q", inputs[0].IdempotencyKey)
	}
	schedOut, _ := out["schedule"].(map[string]any)
	if schedOut == nil || schedOut["lastRunAt"] == nil {
		t.Fatalf("run-now should update lastRunAt: %v", out)
	}
	if schedOut["enabled"] != false {
		t.Fatalf("run-now should not enable schedule: %v", schedOut)
	}

	// Persisted lastRunAt visible via GET.
	_, listBody := doScheduleJSON(t, http.MethodGet, ts.URL+"/schedules", "")
	entry := listBody["schedules"].([]any)[0].(map[string]any)
	if entry["lastRunAt"] == nil {
		t.Fatalf("lastRunAt not persisted after run-now: %v", entry)
	}
}

func TestStartSchedulerFiresAndStops(t *testing.T) {
	ws := t.TempDir()
	home := filepath.Join(t.TempDir(), "ruyi-home")
	t.Setenv("RUYI_HOME", home)
	if err := os.MkdirAll(home, 0o700); err != nil {
		t.Fatal(err)
	}
	seed := map[string]any{"schedules": []any{map[string]any{
		"id":            "sch_due",
		"name":          "due",
		"prompt":        "tick prompt",
		"workspaceRoot": "",
		"cron":          "* * * * *",
		"enabled":       true,
		"createdAt":     time.Now().Add(-time.Hour).UnixMilli(),
		"lastRunAt":     nil,
	}}}
	raw, _ := json.Marshal(seed)
	if err := os.WriteFile(filepath.Join(home, "schedules.json"), raw, 0o600); err != nil {
		t.Fatal(err)
	}
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	srv := New(Options{Store: store, DefaultRoots: []string{ws}})
	ctx, cancel := context.WithCancel(context.Background())
	srv.StartSchedulerEvery(ctx, 5*time.Millisecond)

	deadline := time.Now().Add(2 * time.Second)
	for {
		sessions, _ := store.ListSessions(false)
		if len(sessions) == 1 {
			break
		}
		if time.Now().After(deadline) {
			t.Fatal("scheduler loop did not fire due schedule")
		}
		time.Sleep(10 * time.Millisecond)
	}
	cancel()
	// Give the loop time to observe cancellation, then make the schedule due
	// again in the persisted store. A stopped loop must not fire it.
	time.Sleep(50 * time.Millisecond)
	st, err := srv.scheduleStore()
	if err != nil {
		t.Fatal(err)
	}
	if _, err := st.MarkRun("sch_due", time.Now().Add(-time.Hour).UnixMilli()); err != nil {
		t.Fatal(err)
	}
	time.Sleep(50 * time.Millisecond)
	sessions, _ := store.ListSessions(false)
	if len(sessions) != 1 {
		t.Fatalf("scheduler loop kept firing after cancel: %d sessions", len(sessions))
	}
}

func TestFireDueStartsRealKernelAndRunsScheduledPrompt(t *testing.T) {
	kernelBin := filepath.Join("..", "..", ".probe-out", "ruyi_kernel")
	if _, err := os.Stat(kernelBin); err != nil {
		t.Skipf("ruyi_kernel not built at %s; skipping scheduled kernel test", kernelBin)
	}
	home := filepath.Join(t.TempDir(), "ruyi-home")
	t.Setenv("RUYI_HOME", home)
	t.Setenv("HOME", t.TempDir())
	root, err := filepath.EvalSymlinks(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}

	var mu sync.Mutex
	var bodies []string
	llm := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		raw, _ := io.ReadAll(r.Body)
		mu.Lock()
		bodies = append(bodies, string(raw))
		mu.Unlock()
		w.Header().Set("Content-Type", "text/event-stream")
		fmt.Fprint(w, "data: {\"choices\":[{\"delta\":{\"content\":\"scheduled reply\"}}]}\n\n")
		fmt.Fprint(w, "data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}],\"usage\":{\"prompt_tokens\":5,\"completion_tokens\":2}}\n\n")
		fmt.Fprint(w, "data: [DONE]\n\n")
	}))
	defer llm.Close()

	cfgPath := filepath.Join(t.TempDir(), "ruyi.json")
	cfgJSON, _ := json.Marshal(map[string]any{
		"providers": map[string]any{
			"local": map[string]any{
				"name":         "Local Mock",
				"baseUrl":      llm.URL,
				"authOptional": true,
				"models":       map[string]any{"mock-1": map[string]any{"name": "Mock 1"}},
			},
		},
	})
	if err := os.WriteFile(cfgPath, cfgJSON, 0o600); err != nil {
		t.Fatal(err)
	}
	reg := provider.NewRegistry(provider.RegistryOptions{
		AuthFilePath: "/nonexistent/auth.json",
		ConfigPaths:  []string{cfgPath},
		DefaultModel: "local/mock-1",
	})
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	sessions := ehabi.NewSessionManager(store, reg, snapshot.New(t.TempDir()), kernelBin, "local/mock-1")
	defer sessions.StopAll()
	srv := New(Options{
		Store:        store,
		Providers:    reg,
		Sessions:     sessions,
		DefaultRoots: []string{root},
	})
	ts := httptest.NewServer(srv)
	defer ts.Close()

	created := createSchedule(t, ts.URL, `{"name":"kernel","prompt":"scheduled prompt","cron":"* * * * *"}`)
	c, err := scheduler.ParseCron("* * * * *")
	if err != nil {
		t.Fatal(err)
	}
	due, err := c.Next(time.UnixMilli(int64(created["createdAt"].(float64))))
	if err != nil {
		t.Fatal(err)
	}
	if fired := srv.FireDue(due.Add(time.Second)); fired != 1 {
		t.Fatalf("FireDue fired=%d, want 1", fired)
	}

	listed, err := store.ListSessions(false)
	if err != nil || len(listed) != 1 {
		t.Fatalf("sessions = %+v, err=%v, want 1 scheduled session", listed, err)
	}
	sessionID := listed[0].SessionID
	deadline := time.Now().Add(20 * time.Second)
	sawAssistant := false
	sawTurnEnd := false
	var evs []eventstore.Event
	for time.Now().Before(deadline) {
		evs, _ = store.ReadAfter(sessionID, -1)
		for _, ev := range evs {
			if ev.Type == "assistant/message" && strings.Contains(string(ev.Data), "scheduled reply") {
				sawAssistant = true
			}
			if ev.Type == "turn/end" {
				sawTurnEnd = true
			}
		}
		if sawAssistant && sawTurnEnd {
			break
		}
		time.Sleep(25 * time.Millisecond)
	}
	if !sawAssistant {
		t.Fatalf("scheduled session never produced kernel assistant reply: %+v", evs)
	}
	if !sawTurnEnd {
		t.Fatalf("scheduled session never finished a turn: %+v", evs)
	}
	mu.Lock()
	defer mu.Unlock()
	if len(bodies) == 0 || !strings.Contains(bodies[0], "scheduled prompt") {
		t.Fatalf("kernel model request missing scheduled prompt (%d requests): %v", len(bodies), bodies)
	}
}
