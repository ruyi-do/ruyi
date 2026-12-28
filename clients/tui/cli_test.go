package main

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestCompareSemverGo(t *testing.T) {
	if compareSemver("0.1.0", "0.1.0") != 0 {
		t.Fatal("expected equal")
	}
	if compareSemver("0.1.0", "0.1.1") != -1 {
		t.Fatal("expected 0.1.0 < 0.1.1")
	}
	if compareSemver("0.10.0", "0.2.0") != 1 {
		t.Fatal("expected 0.10.0 > 0.2.0")
	}
	if compareSemver("0.1.0-alpha.1", "0.1.0") != -1 {
		t.Fatal("expected prerelease < release")
	}
	if compareSemver("0.1.0-alpha.2", "0.1.0-alpha.10") != -1 {
		t.Fatal("expected numeric prerelease ordering")
	}
}

func TestParseCLIArgsAndHelpGo(t *testing.T) {
	// Default (no args) launches TUI.
	def, err := parseCLIArgs(nil)
	if err != nil || def.Command != "tui" {
		t.Fatalf("expected default tui, got %+v err=%v", def, err)
	}
	// Legacy ruyi-tui flag compatibility.
	leg, err := parseCLIArgs([]string{"-url", "http://127.0.0.1:9999", "-session", "ses_old", "-mode", "plan"})
	if err != nil || leg.Command != "tui" || leg.URL != "http://127.0.0.1:9999" || leg.SessionID != "ses_old" || leg.PermissionMode != "plan" {
		t.Fatalf("legacy flags failed: %+v err=%v", leg, err)
	}
	// --flag=value syntax and aliases.
	runOpts, err := parseCLIArgs([]string{"run", "fix", "bug", "--url=http://127.0.0.1:8888", "--permission-mode=build", "--json"})
	if err != nil || runOpts.Command != "run" || runOpts.Task != "fix bug" || runOpts.PermissionMode != "build" || !runOpts.JSON {
		t.Fatalf("run parse failed: %+v err=%v", runOpts, err)
	}
	expOpts, err := parseCLIArgs([]string{"export", "--session-id=ses_1"})
	if err != nil || expOpts.Format != "jsonl" {
		t.Fatalf("export default format should be jsonl: %+v err=%v", expOpts, err)
	}
	if _, err := parseCLIArgs([]string{"job-output", "--offset=-1"}); err == nil {
		t.Fatal("expected error for negative --offset")
	}
	if !strings.Contains(formatHelp(""), "providers") || !strings.Contains(formatHelp("tui"), "/models") {
		t.Fatal("help text missing expected commands")
	}
}

func TestRunAuthCLIGo(t *testing.T) {
	dir := t.TempDir()
	authPath := filepath.Join(dir, "auth.json")
	var out, errBuf bytes.Buffer
	code := runAuthCLI("login", "openai", "sk-go-secret", true, authPath, strings.NewReader(""), &out, &errBuf)
	if code != 0 || strings.Contains(out.String(), "sk-go-secret") {
		t.Fatalf("login failed or leaked secret: code=%d out=%s err=%s", code, out.String(), errBuf.String())
	}
	info, err := os.Stat(authPath)
	if err != nil || info.Mode().Perm() != 0o600 {
		t.Fatalf("expected 0600 permissions, got %v err=%v", info.Mode().Perm(), err)
	}

	out.Reset()
	code = runAuthCLI("list", "", "", true, authPath, strings.NewReader(""), &out, &errBuf)
	if code != 0 || strings.Contains(out.String(), "sk-go-secret") || !strings.Contains(out.String(), "auth-file") {
		t.Fatalf("list failed: code=%d out=%s", code, out.String())
	}

	out.Reset()
	code = runAuthCLI("logout", "openai", "", true, authPath, strings.NewReader(""), &out, &errBuf)
	if code != 0 || !strings.Contains(out.String(), `"removed": true`) {
		t.Fatalf("logout failed: code=%d out=%s", code, out.String())
	}
}

func TestRunUpdateCLIGo(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, _ = w.Write([]byte(`{"version":"0.2.0"}`))
	}))
	defer srv.Close()

	var out, errBuf bytes.Buffer
	called := false
	code := runUpdateCLI(updateOptions{
		CurrentVer:  "0.1.1",
		RegistryURL: srv.URL,
		CheckOnly:   true,
		AsJSON:      true,
		RunInstall: func(cmd string, args []string) error {
			called = true
			return nil
		},
	}, &out, &errBuf)
	if code != 0 || called || !strings.Contains(out.String(), `"updateAvailable": true`) {
		t.Fatalf("check failed: code=%d called=%v out=%s", code, called, out.String())
	}

	out.Reset()
	var gotCmd string
	var gotArgs []string
	code = runUpdateCLI(updateOptions{
		CurrentVer:  "0.1.1",
		RegistryURL: srv.URL,
		RunInstall: func(cmd string, args []string) error {
			gotCmd = cmd
			gotArgs = args
			return nil
		},
	}, &out, &errBuf)
	if code != 0 || gotCmd != "npm" || len(gotArgs) != 3 || gotArgs[2] != "@ruyido/ruyi@0.2.0" {
		t.Fatalf("install failed: code=%d cmd=%s args=%v", code, gotCmd, gotArgs)
	}
}

func TestDispatchCLIEndToEndGo(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch {
		case r.Method == http.MethodGet && r.URL.Path == "/health":
			_, _ = w.Write([]byte(`{"ok":true,"service":"ruyi-host"}`))
		case r.Method == http.MethodGet && r.URL.Path == "/providers":
			_, _ = w.Write([]byte(`{"defaultModel":"deepseek/deepseek-flash","providers":[{"id":"deepseek","configured":true,"authSource":"env","modelCount":3,"baseUrl":"https://api.deepseek.com"}]}`))
		case r.Method == http.MethodGet && r.URL.Path == "/models":
			_, _ = w.Write([]byte(`{"defaultModel":"deepseek/deepseek-flash","models":[{"id":"deepseek/deepseek-flash","configured":true,"contextLimit":128000,"reasoning":true,"toolCall":true}]}`))
		case r.Method == http.MethodGet && r.URL.Path == "/sessions/ses_1":
			_, _ = w.Write([]byte(`{"sessionId":"ses_1"}`))
		case r.Method == http.MethodGet && r.URL.Path == "/sessions/ses_1/events":
			_, _ = w.Write([]byte(`{"events":[]}`))
		case r.Method == http.MethodGet && r.URL.Path == "/sessions/ses_1/stream":
			w.Header().Set("Content-Type", "text/event-stream")
			flusher, _ := w.(http.Flusher)
			_, _ = w.Write([]byte("event: session.event\ndata: {\"seq\":0,\"time\":1,\"type\":\"assistant/message\",\"data\":{\"message\":{\"content\":[{\"type\":\"text\",\"text\":\"hello from go cli\"}]}}}\n\n"))
			_, _ = w.Write([]byte("event: session.event\ndata: {\"seq\":1,\"time\":2,\"type\":\"turn/end\",\"data\":{\"turn\":1,\"reason\":\"completed\"}}\n\n"))
			if flusher != nil {
				flusher.Flush()
			}
		case r.Method == http.MethodPost && r.URL.Path == "/sessions/ses_1/prompt":
			w.WriteHeader(http.StatusAccepted)
			_, _ = w.Write([]byte(`{"inputId":"inp_1"}`))
		case r.Method == http.MethodGet && r.URL.Path == "/sessions/ses_1/export":
			_, _ = w.Write([]byte(`{"type":"session"}`))
		default:
			w.WriteHeader(http.StatusNotFound)
		}
	}))
	defer srv.Close()

	ctx := context.Background()
	var out, errBuf bytes.Buffer

	if code := dispatchCLI(ctx, []string{"--version"}, strings.NewReader(""), &out, &errBuf); code != 0 || strings.TrimSpace(out.String()) != ruyiVersion {
		t.Fatalf("version failed: code=%d out=%q", code, out.String())
	}
	out.Reset()
	if code := dispatchCLI(ctx, []string{"bogus"}, strings.NewReader(""), &out, &errBuf); code != 2 {
		t.Fatalf("expected exit 2 for unknown command, got %d", code)
	}
	out.Reset()
	errBuf.Reset()
	if code := dispatchCLI(ctx, []string{"health", "--url", srv.URL}, strings.NewReader(""), &out, &errBuf); code != 0 || !strings.Contains(out.String(), `"ok":true`) {
		t.Fatalf("health failed: code=%d out=%s err=%s", code, out.String(), errBuf.String())
	}
	out.Reset()
	if code := dispatchCLI(ctx, []string{"providers", "--url", srv.URL}, strings.NewReader(""), &out, &errBuf); code != 0 || !strings.Contains(out.String(), "ready (env)") {
		t.Fatalf("providers failed: code=%d out=%s", code, out.String())
	}
	out.Reset()
	if code := dispatchCLI(ctx, []string{"models", "--url", srv.URL}, strings.NewReader(""), &out, &errBuf); code != 0 || !strings.Contains(out.String(), "deepseek/deepseek-flash") {
		t.Fatalf("models failed: code=%d out=%s", code, out.String())
	}
	out.Reset()
	if code := dispatchCLI(ctx, []string{"export", "--url", srv.URL, "--session-id", "ses_1"}, strings.NewReader(""), &out, &errBuf); code != 0 || !strings.Contains(out.String(), `"type":"session"`) {
		t.Fatalf("export failed: code=%d out=%s", code, out.String())
	}
	out.Reset()
	errBuf.Reset()
	if code := dispatchCLI(ctx, []string{"run", "hi", "--url", srv.URL, "--session-id", "ses_1"}, strings.NewReader(""), &out, &errBuf); code != 0 || !strings.Contains(out.String(), "hello from go cli") {
		t.Fatalf("run failed: code=%d out=%s err=%s", code, out.String(), errBuf.String())
	}
}

func TestMetricsAndExportUseHostRoutes(t *testing.T) {
	var paths []string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		paths = append(paths, r.URL.RequestURI())
		_, _ = w.Write([]byte(`{"ok":true}`))
	}))
	defer srv.Close()

	cases := []struct {
		argv []string
		want string
	}{
		{[]string{"metrics", "--session-id", "ses_1", "--url", srv.URL}, "/sessions/ses_1/metrics"},
		{[]string{"metrics", "--session-id", "ses_1", "--format", "jsonl", "--url", srv.URL}, "/sessions/ses_1/export?format=jsonl"},
		{[]string{"metrics", "--session-id", "ses_1", "--format", "otel", "--url", srv.URL}, "/sessions/ses_1/export?format=otel"},
		{[]string{"export", "--session-id", "ses_1", "--url", srv.URL}, "/sessions/ses_1/export?format=jsonl"},
		{[]string{"export", "--session-id", "ses_1", "--format", "json", "--url", srv.URL}, "/sessions/ses_1/export?format=json"},
	}
	for _, tc := range cases {
		paths = nil
		var out, errBuf bytes.Buffer
		code := dispatchCLI(context.Background(), tc.argv, strings.NewReader(""), &out, &errBuf)
		if code != 0 {
			t.Fatalf("argv=%v failed code=%d stderr=%s", tc.argv, code, errBuf.String())
		}
		if len(paths) != 1 || paths[0] != tc.want {
			t.Fatalf("argv=%v requested %v, want %s", tc.argv, paths, tc.want)
		}
	}
}

func TestCLIApprovalQuestionAndRevertCommands(t *testing.T) {
	var reqs []string
	var lastBody map[string]any
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		reqs = append(reqs, r.Method+" "+r.URL.Path)
		lastBody = nil
		if r.Body != nil {
			_ = json.NewDecoder(r.Body).Decode(&lastBody)
		}
		switch {
		case r.URL.Path == "/sessions/s1/approvals" && r.Method == http.MethodGet:
			_, _ = w.Write([]byte(`{"approvals":[{"approvalId":"a1","toolName":"shell","action":"shell","resource":"echo hi","suggestedRule":{"action":"shell","resource":"echo *"}}]}`))
		case r.URL.Path == "/sessions/s1/approvals/a1/respond":
			_, _ = w.Write([]byte(`{"approvalId":"a1","outcome":"allowed-once"}`))
		case r.URL.Path == "/sessions/s1/questions":
			_, _ = w.Write([]byte(`{"questions":[{"questionId":"q1"}]}`))
		case r.URL.Path == "/sessions/s1/questions/q1/answer":
			_, _ = w.Write([]byte(`{"questionId":"q1","answered":true}`))
		case r.URL.Path == "/sessions/s1/snapshots":
			_, _ = w.Write([]byte(`{"snapshots":[{"snapshotId":"s_pre"}]}`))
		case r.URL.Path == "/sessions/s1/reverts":
			_, _ = w.Write([]byte(`{"reverts":[]}`))
		case r.URL.Path == "/sessions/s1/revert/stage" || r.URL.Path == "/sessions/s1/revert/commit" || r.URL.Path == "/sessions/s1/revert/cancel":
			_, _ = w.Write([]byte(`{"ok":true}`))
		default:
			http.NotFound(w, r)
		}
	}))
	defer srv.Close()
	run := func(argv ...string) (int, string, string) {
		reqs = nil
		var out, errBuf bytes.Buffer
		args := append(argv, "--url", srv.URL)
		code := dispatchCLI(context.Background(), args, strings.NewReader(""), &out, &errBuf)
		return code, out.String(), errBuf.String()
	}
	if code, out, errOut := run("approvals", "--session-id", "s1"); code != 0 || !strings.Contains(out, "a1") {
		t.Fatalf("approvals failed: %d out=%s err=%s", code, out, errOut)
	}
	if code, _, errOut := run("approve", "--session-id", "s1", "--approval-id", "a1", "--decision", "allow", "--save-rule"); code != 0 {
		t.Fatalf("approve --save-rule failed: %d err=%s", code, errOut)
	}
	if reqs[len(reqs)-1] != "POST /sessions/s1/approvals/a1/respond" || lastBody["decision"] != "allow" {
		t.Fatalf("unexpected approve request: reqs=%v body=%+v", reqs, lastBody)
	}
	rule, _ := lastBody["savedRule"].(map[string]any)
	if rule == nil || rule["resource"] != "echo *" {
		t.Fatalf("expected savedRule from suggestion, got %+v", lastBody)
	}
	if code, _, _ := run("approve", "--session-id", "s1", "--approval-id", "a1", "--decision", "maybe"); code != 2 {
		t.Fatalf("expected exit 2 for invalid decision, got %d", code)
	}
	if code, out, errOut := run("questions", "--session-id", "s1"); code != 0 || !strings.Contains(out, "q1") {
		t.Fatalf("questions failed: %d out=%s err=%s", code, out, errOut)
	}
	if code, _, errOut := run("answer", "--session-id", "s1", "--question-id", "q1", "--answer", "yes"); code != 0 {
		t.Fatalf("answer failed: %d err=%s", code, errOut)
	}
	if lastBody["answer"] != "yes" {
		t.Fatalf("unexpected answer body: %+v", lastBody)
	}
	if code, out, _ := run("snapshots", "--session-id", "s1"); code != 0 || !strings.Contains(out, "s_pre") {
		t.Fatalf("snapshots failed: %d out=%s", code, out)
	}
	if code, _, _ := run("reverts", "--session-id", "s1"); code != 0 {
		t.Fatalf("reverts failed: %d", code)
	}
	if code, _, errOut := run("revert-stage", "--session-id", "s1", "--target-seq", "4", "--snapshot-id", "s_pre"); code != 0 {
		t.Fatalf("revert-stage failed: %d err=%s", code, errOut)
	}
	if lastBody["targetSeq"].(float64) != 4 || lastBody["snapshotId"] != "s_pre" {
		t.Fatalf("unexpected revert-stage body: %+v", lastBody)
	}
	if code, _, _ := run("revert-commit", "--session-id", "s1", "--target-seq", "4"); code != 0 {
		t.Fatalf("revert-commit failed: %d", code)
	}
	if code, _, _ := run("revert-cancel", "--session-id", "s1", "--target-seq", "4"); code != 0 {
		t.Fatalf("revert-cancel failed: %d", code)
	}
}
