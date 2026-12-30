package ehabi

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"ruyi.local/host/capability"
	"ruyi.local/host/jobs"
)

type jobFakeStdin struct {
	mu     sync.Mutex
	buf    bytes.Buffer
	closed bool
}

func (f *jobFakeStdin) Write(p []byte) (int, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.closed {
		return 0, errors.New("stdin closed")
	}
	return f.buf.Write(p)
}

func (f *jobFakeStdin) Close() error {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.closed = true
	return nil
}

func (f *jobFakeStdin) String() string {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.buf.String()
}

func (f *jobFakeStdin) isClosed() bool {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.closed
}

func newJobControlTestServer(t *testing.T, mode string, fixtures *FixtureStore, sessionID string) (*Server, context.Context, *jobs.Manager, string) {
	t.Helper()
	ws := t.TempDir()
	root, err := filepath.EvalSymlinks(ws)
	if err != nil {
		t.Fatal(err)
	}
	jm := jobs.NewManager()
	srv := NewServer(Options{WorkspaceRoots: []string{root}, Jobs: jm, Mode: mode, Fixtures: fixtures})
	ctx := context.Background()
	initRaw, _ := json.Marshal(map[string]any{
		"jsonrpc": "2.0", "id": 1, "method": "ehabi.initialize",
		"params": map[string]any{"protocolVersion": "1", "sessionId": sessionID},
	})
	resp := srv.Handle(ctx, initRaw)
	if resp == nil || resp.Error != nil {
		t.Fatalf("initialize failed: %+v", resp)
	}
	result, ok := resp.Result.(map[string]any)
	if !ok {
		t.Fatalf("unexpected initialize result: %+v", resp.Result)
	}
	digest, _ := result["policyDigest"].(string)
	if digest == "" {
		t.Fatalf("initialize returned empty digest: %+v", result)
	}
	return srv, ctx, jm, digest
}

func jobCtlToken(sessionID, digest, capID, op, jobID string, write bool, preset string) *capability.Token {
	now := time.Now().UnixMilli()
	if preset == "" {
		preset = "build"
	}
	return &capability.Token{
		CapID: capID, SessionID: sessionID, Turn: 1, Step: 1,
		EffectKind: "ShellExec", Ops: []string{op}, Resources: []string{jobID},
		Write: write, Preset: preset, PolicyDigest: digest, IssuedAt: now, ExpiresAt: now + 60000,
	}
}

func jobCtlRaw(t *testing.T, id int, op, jobID string, extra map[string]any, tok *capability.Token) []byte {
	t.Helper()
	params := map[string]any{"op": op, "jobId": jobID, "callId": "call_job"}
	for k, v := range extra {
		params[k] = v
	}
	if tok != nil {
		params["token"] = tok
	}
	raw, err := json.Marshal(map[string]any{"jsonrpc": "2.0", "id": id, "method": "shell.exec", "params": params})
	if err != nil {
		t.Fatalf("marshal: %v", err)
	}
	return raw
}

func jobCtlCall(t *testing.T, srv *Server, ctx context.Context, raw []byte) map[string]any {
	t.Helper()
	resp := srv.Handle(ctx, raw)
	if resp == nil || resp.Error != nil {
		t.Fatalf("unexpected rpc error: %+v", resp)
	}
	res, ok := resp.Result.(map[string]any)
	if !ok {
		t.Fatalf("unexpected result: %+v", resp.Result)
	}
	return res
}

func jobNum(t *testing.T, v any) int {
	t.Helper()
	switch n := v.(type) {
	case int:
		return n
	case int64:
		return int(n)
	case float64:
		return int(n)
	default:
		t.Fatalf("expected number, got %T %v", v, v)
		return 0
	}
}

func TestEhabiShellJobOutputReturnsOutputAndPages(t *testing.T) {
	srv, ctx, jm, digest := newJobControlTestServer(t, ModeReal, NewFixtureStore(), "ses_job_out")
	job, err := jm.Register("job_out", "ses_job_out", "shell", 991101, nil)
	if err != nil {
		t.Fatal(err)
	}
	job.AppendOutput([]byte("hello world"), 1024)

	first := jobCtlCall(t, srv, ctx, jobCtlRaw(t, 2, "job_output", "job_out", map[string]any{"offset": 0, "limit": 5},
		jobCtlToken("ses_job_out", digest, "cap_out_1", "job_output", "job_out", false, "")))
	if first["ok"] != true {
		t.Fatalf("job_output failed: %+v", first)
	}
	if first["output"] != "hello" || jobNum(t, first["offset"]) != 0 || jobNum(t, first["nextOffset"]) != 5 ||
		jobNum(t, first["totalBytes"]) != 11 || first["truncated"] != false || first["eof"] != false || first["status"] != "running" {
		t.Fatalf("unexpected first slice: %+v", first)
	}

	second := jobCtlCall(t, srv, ctx, jobCtlRaw(t, 3, "job_output", "job_out", map[string]any{"offset": 6, "limit": 100},
		jobCtlToken("ses_job_out", digest, "cap_out_2", "job_output", "job_out", false, "")))
	if second["ok"] != true || second["output"] != "world" || jobNum(t, second["offset"]) != 6 ||
		jobNum(t, second["nextOffset"]) != 11 || jobNum(t, second["totalBytes"]) != 11 || second["eof"] != false {
		t.Fatalf("unexpected second slice: %+v", second)
	}

	// Default limit (0) and negative offset are normalized by the manager.
	defaulted := jobCtlCall(t, srv, ctx, jobCtlRaw(t, 4, "job_output", "job_out", map[string]any{"offset": -3},
		jobCtlToken("ses_job_out", digest, "cap_out_3", "job_output", "job_out", false, "")))
	if defaulted["ok"] != true || defaulted["output"] != "hello world" || jobNum(t, defaulted["offset"]) != 0 || jobNum(t, defaulted["nextOffset"]) != 11 {
		t.Fatalf("unexpected defaulted slice: %+v", defaulted)
	}

	// Terminal jobs keep their retained output and report eof/status/exitCode.
	jm.MarkDone("job_out", 0)
	terminal := jobCtlCall(t, srv, ctx, jobCtlRaw(t, 5, "job_output", "job_out", map[string]any{"offset": 0, "limit": 65536},
		jobCtlToken("ses_job_out", digest, "cap_out_4", "job_output", "job_out", false, "")))
	if terminal["ok"] != true || terminal["output"] != "hello world" || terminal["status"] != "exited" ||
		jobNum(t, terminal["exitCode"]) != 0 || terminal["eof"] != true {
		t.Fatalf("unexpected terminal output: %+v", terminal)
	}

	// Plan preset permits the read-only job_output op.
	plan := jobCtlCall(t, srv, ctx, jobCtlRaw(t, 6, "job_output", "job_out", nil,
		jobCtlToken("ses_job_out", digest, "cap_out_plan", "job_output", "job_out", false, "plan")))
	if plan["ok"] != true || plan["output"] != "hello world" {
		t.Fatalf("plan preset job_output should succeed: %+v", plan)
	}
}

func TestEhabiShellJobInputWritesToStdin(t *testing.T) {
	srv, ctx, jm, digest := newJobControlTestServer(t, ModeReal, NewFixtureStore(), "ses_job_in")
	stdin := &jobFakeStdin{}
	if _, err := jm.Register("job_in", "ses_job_in", "pty", 991102, stdin); err != nil {
		t.Fatal(err)
	}
	data := "echo hi\n"
	res := jobCtlCall(t, srv, ctx, jobCtlRaw(t, 2, "job_input", "job_in", map[string]any{"data": data},
		jobCtlToken("ses_job_in", digest, "cap_in_1", "job_input", "job_in", true, "")))
	if res["ok"] != true || jobNum(t, res["bytesWritten"]) != len(data) || res["status"] != "running" {
		t.Fatalf("unexpected job_input result: %+v", res)
	}
	if got := stdin.String(); got != data {
		t.Fatalf("stdin got %q want %q", got, data)
	}

	// Input exceeding the hard cap fails and leaves stdin untouched.
	tooLarge := strings.Repeat("x", jobs.MaxInputBytes+1)
	big := jobCtlCall(t, srv, ctx, jobCtlRaw(t, 3, "job_input", "job_in", map[string]any{"data": tooLarge},
		jobCtlToken("ses_job_in", digest, "cap_in_big", "job_input", "job_in", true, "")))
	if big["ok"] != false || errCode(big) != "JOB_INPUT_FAILED" {
		t.Fatalf("expected JOB_INPUT_FAILED for oversized input: %+v", big)
	}
	if got := stdin.String(); got != data {
		t.Fatalf("oversized input reached stdin: got %d bytes", len(got))
	}

	// Terminal jobs reject further stdin.
	jm.MarkDone("job_in", 0)
	closed := jobCtlCall(t, srv, ctx, jobCtlRaw(t, 4, "job_input", "job_in", map[string]any{"data": "late"},
		jobCtlToken("ses_job_in", digest, "cap_in_term", "job_input", "job_in", true, "")))
	if closed["ok"] != false || errCode(closed) != "JOB_INPUT_FAILED" {
		t.Fatalf("expected JOB_INPUT_FAILED for terminal job: %+v", closed)
	}
	if !stdin.isClosed() {
		t.Fatal("MarkDone must close the job stdin")
	}
}

func TestEhabiShellJobKillMarksJobKilled(t *testing.T) {
	srv, ctx, jm, digest := newJobControlTestServer(t, ModeReal, NewFixtureStore(), "ses_job_kill")
	stdin := &jobFakeStdin{}
	if _, err := jm.Register("job_kill", "ses_job_kill", "shell", 991103, stdin); err != nil {
		t.Fatal(err)
	}
	res := jobCtlCall(t, srv, ctx, jobCtlRaw(t, 2, "job_kill", "job_kill", nil,
		jobCtlToken("ses_job_kill", digest, "cap_kill_1", "job_kill", "job_kill", true, "")))
	if res["ok"] != true || res["killed"] != true || res["status"] != "killed" {
		t.Fatalf("unexpected job_kill result: %+v", res)
	}
	if !stdin.isClosed() {
		t.Fatal("job_kill must close job stdin")
	}
	if sum, ok := jm.Get("ses_job_kill", "job_kill"); !ok || sum.Status != "killed" {
		t.Fatalf("expected manager status killed, got %+v ok=%v", sum, ok)
	}
	if jm.ActiveCount("ses_job_kill") != 0 {
		t.Fatalf("expected no active jobs after kill, got %d", jm.ActiveCount("ses_job_kill"))
	}

	// Killing a terminal job is a successful no-op, not a panic or error.
	again := jobCtlCall(t, srv, ctx, jobCtlRaw(t, 3, "job_kill", "job_kill", nil,
		jobCtlToken("ses_job_kill", digest, "cap_kill_2", "job_kill", "job_kill", true, "")))
	if again["ok"] != true || again["killed"] != false || again["status"] != "killed" {
		t.Fatalf("unexpected second job_kill result: %+v", again)
	}

	if _, err := jm.Register("job_exited", "ses_job_kill", "shell", 991104, nil); err != nil {
		t.Fatal(err)
	}
	jm.MarkDone("job_exited", 7)
	exited := jobCtlCall(t, srv, ctx, jobCtlRaw(t, 4, "job_kill", "job_exited", nil,
		jobCtlToken("ses_job_kill", digest, "cap_kill_3", "job_kill", "job_exited", true, "")))
	if exited["ok"] != true || exited["killed"] != false || exited["status"] != "exited" || jobNum(t, exited["exitCode"]) != 7 {
		t.Fatalf("unexpected terminal job_kill result: %+v", exited)
	}
}

func TestEhabiShellJobControlEnforcesTokenAndOwnership(t *testing.T) {
	srv, ctx, jm, digest := newJobControlTestServer(t, ModeReal, NewFixtureStore(), "ses_job_sec")
	stdin := &jobFakeStdin{}
	if _, err := jm.Register("job_mine", "ses_job_sec", "shell", 991105, stdin); err != nil {
		t.Fatal(err)
	}
	if _, err := jm.Register("job_other", "ses_other", "shell", 991106, nil); err != nil {
		t.Fatal(err)
	}

	cases := []struct {
		name string
		raw  []byte
		code string
	}{
		{
			name: "cross-session job_output",
			raw: jobCtlRaw(t, 2, "job_output", "job_other", nil,
				jobCtlToken("ses_job_sec", digest, "cap_sec_cross_out", "job_output", "job_other", false, "")),
			code: "JOB_NOT_FOUND",
		},
		{
			name: "cross-session job_input",
			raw: jobCtlRaw(t, 3, "job_input", "job_other", map[string]any{"data": "x"},
				jobCtlToken("ses_job_sec", digest, "cap_sec_cross_in", "job_input", "job_other", true, "")),
			code: "JOB_NOT_FOUND",
		},
		{
			name: "cross-session job_kill",
			raw: jobCtlRaw(t, 4, "job_kill", "job_other", nil,
				jobCtlToken("ses_job_sec", digest, "cap_sec_cross_kill", "job_kill", "job_other", true, "")),
			code: "JOB_NOT_FOUND",
		},
		{
			name: "unknown job",
			raw: jobCtlRaw(t, 5, "job_output", "job_missing", nil,
				jobCtlToken("ses_job_sec", digest, "cap_sec_missing", "job_output", "job_missing", false, "")),
			code: "JOB_NOT_FOUND",
		},
		{
			name: "wrong op token",
			raw: jobCtlRaw(t, 6, "job_output", "job_mine", nil,
				jobCtlToken("ses_job_sec", digest, "cap_sec_wrongop", "exec", "job_mine", false, "")),
			code: "CAPABILITY_DENIED",
		},
		{
			name: "job_output token resource mismatch",
			raw: jobCtlRaw(t, 7, "job_output", "job_mine", nil,
				jobCtlToken("ses_job_sec", digest, "cap_sec_outop", "job_output", "job_other", false, "")),
			code: "CAPABILITY_DENIED",
		},
		{
			name: "job_input with read-only token",
			raw: jobCtlRaw(t, 8, "job_input", "job_mine", map[string]any{"data": "x"},
				jobCtlToken("ses_job_sec", digest, "cap_sec_in_ro", "job_input", "job_mine", false, "")),
			code: "CAPABILITY_DENIED",
		},
		{
			name: "job_kill with read-only token",
			raw: jobCtlRaw(t, 9, "job_kill", "job_mine", nil,
				jobCtlToken("ses_job_sec", digest, "cap_sec_kill_ro", "job_kill", "job_mine", false, "")),
			code: "CAPABILITY_DENIED",
		},
		{
			name: "job_input under plan preset",
			raw: jobCtlRaw(t, 10, "job_input", "job_mine", map[string]any{"data": "x"},
				jobCtlToken("ses_job_sec", digest, "cap_sec_plan_in", "job_input", "job_mine", true, "plan")),
			code: "CAPABILITY_DENIED",
		},
		{
			name: "job_kill under plan preset",
			raw: jobCtlRaw(t, 11, "job_kill", "job_mine", nil,
				jobCtlToken("ses_job_sec", digest, "cap_sec_plan_kill", "job_kill", "job_mine", true, "plan")),
			code: "CAPABILITY_DENIED",
		},
		{
			name: "job_output token used for job_input",
			raw: jobCtlRaw(t, 12, "job_input", "job_mine", map[string]any{"data": "x"},
				jobCtlToken("ses_job_sec", digest, "cap_sec_in_wrongop", "job_output", "job_mine", true, "")),
			code: "CAPABILITY_DENIED",
		},
		{
			name: "job_input token used for job_kill",
			raw: jobCtlRaw(t, 13, "job_kill", "job_mine", nil,
				jobCtlToken("ses_job_sec", digest, "cap_sec_kill_wrongop", "job_input", "job_mine", true, "")),
			code: "CAPABILITY_DENIED",
		},
		{
			name: "missing token",
			raw:  jobCtlRaw(t, 14, "job_output", "job_mine", nil, nil),
			code: "CAPABILITY_DENIED",
		},
		{
			name: "empty jobId",
			raw: jobCtlRaw(t, 15, "job_output", "", nil,
				jobCtlToken("ses_job_sec", digest, "cap_sec_empty", "job_output", "", false, "")),
			code: "INVALID_ARGS",
		},
		{
			name: "unknown job op",
			raw: jobCtlRaw(t, 16, "job_bogus", "job_mine", nil,
				jobCtlToken("ses_job_sec", digest, "cap_sec_bogus", "job_bogus", "job_mine", false, "")),
			code: "INVALID_ARGS",
		},
	}
	for _, tc := range cases {
		res := jobCtlCall(t, srv, ctx, tc.raw)
		if res["ok"] != false || errCode(res) != tc.code {
			t.Fatalf("%s: got %+v, want code %s", tc.name, res, tc.code)
		}
	}
	if got := stdin.String(); got != "" {
		t.Fatalf("denied job_input wrote to stdin: %q", got)
	}
	reuseTok := jobCtlToken("ses_job_sec", digest, "cap_sec_replay", "job_output", "job_mine", false, "")
	if res := jobCtlCall(t, srv, ctx, jobCtlRaw(t, 17, "job_output", "job_mine", nil, reuseTok)); res["ok"] != true {
		t.Fatalf("first use of token should succeed: %+v", res)
	}
	reused := jobCtlCall(t, srv, ctx, jobCtlRaw(t, 18, "job_output", "job_mine", nil, reuseTok))
	if reused["ok"] != false || errCode(reused) != "CAPABILITY_DENIED" {
		t.Fatalf("replayed token must be denied: %+v", reused)
	}
}

func TestEhabiShellJobControlDryRunAndReplay(t *testing.T) {
	fixtures := NewFixtureStore()
	dry, dryCtx, _, dryDigest := newJobControlTestServer(t, ModeDryRun, fixtures, "ses_job_dry")
	outReq := jobCtlRaw(t, 2, "job_output", "job_dry", map[string]any{"offset": 3, "limit": 7},
		jobCtlToken("ses_job_dry", dryDigest, "cap_dry_out", "job_output", "job_dry", false, ""))
	outRes := jobCtlCall(t, dry, dryCtx, outReq)
	if outRes["ok"] != true || outRes["simulated"] != true || outRes["status"] != "running" || jobNum(t, outRes["offset"]) != 3 {
		t.Fatalf("unexpected dry-run job_output: %+v", outRes)
	}
	inReq := jobCtlRaw(t, 3, "job_input", "job_dry", map[string]any{"data": "abc"},
		jobCtlToken("ses_job_dry", dryDigest, "cap_dry_in", "job_input", "job_dry", true, ""))
	inRes := jobCtlCall(t, dry, dryCtx, inReq)
	if inRes["ok"] != true || inRes["simulated"] != true || jobNum(t, inRes["bytesWritten"]) != 3 {
		t.Fatalf("unexpected dry-run job_input: %+v", inRes)
	}
	killReq := jobCtlRaw(t, 4, "job_kill", "job_dry", nil,
		jobCtlToken("ses_job_dry", dryDigest, "cap_dry_kill", "job_kill", "job_dry", true, ""))
	killRes := jobCtlCall(t, dry, dryCtx, killReq)
	if killRes["ok"] != true || killRes["simulated"] != true || killRes["killed"] != true || killRes["status"] != "killed" {
		t.Fatalf("unexpected dry-run job_kill: %+v", killRes)
	}

	// Dry-run still verifies the capability token before simulating.
	badDry := jobCtlCall(t, dry, dryCtx, jobCtlRaw(t, 5, "job_kill", "job_dry", nil,
		jobCtlToken("ses_job_dry", dryDigest, "cap_dry_bad", "job_kill", "job_dry", false, "")))
	if badDry["ok"] != false || errCode(badDry) != "CAPABILITY_DENIED" {
		t.Fatalf("dry-run must deny bad token: %+v", badDry)
	}

	// Replay serves the recorded fixture without touching a jobs manager.
	rep, repCtx, _, _ := newJobControlTestServer(t, ModeReplay, fixtures, "ses_job_dry")
	replayedOut := jobCtlCall(t, rep, repCtx, outReq)
	if replayedOut["ok"] != true || replayedOut["simulated"] != true || jobNum(t, replayedOut["offset"]) != 3 {
		t.Fatalf("replayed job_output mismatch: %+v", replayedOut)
	}
	replayedKill := jobCtlCall(t, rep, repCtx, killReq)
	if replayedKill["ok"] != true || replayedKill["simulated"] != true || replayedKill["killed"] != true {
		t.Fatalf("replayed job_kill mismatch: %+v", replayedKill)
	}
	missing := jobCtlCall(t, rep, repCtx, jobCtlRaw(t, 6, "job_kill", "job_unrecorded", nil,
		jobCtlToken("ses_job_dry", dryDigest, "cap_rep_miss", "job_kill", "job_unrecorded", true, "")))
	if missing["ok"] != false || errCode(missing) != "REPLAY_MISMATCH" {
		t.Fatalf("expected REPLAY_MISMATCH, got %+v", missing)
	}
}
