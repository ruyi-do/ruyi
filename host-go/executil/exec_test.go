package executil

import (
	"context"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
	"time"
)

func TestSafePGIDAndScrubEnv(t *testing.T) {
	if SafePGID(0) || SafePGID(1) || SafePGID(-5) || SafePGID(os.Getpid()) || SafePGID(os.Getppid()) {
		t.Fatal("SafePGID failed to reject unsafe pid")
	}
	t.Setenv("DEEPSEEK_API_KEY", "sk-must-not-leak")
	env := ScrubEnv(map[string]string{"FOO": "bar"})
	joined := strings.Join(env, "\n")
	if strings.Contains(joined, "sk-must-not-leak") {
		t.Fatal("credential leaked into scrubbed env")
	}
	if !strings.Contains(joined, "FOO=bar") {
		t.Fatal("extra env missing")
	}
}

func TestRunSandboxedWritesWorkspaceAndTruncates(t *testing.T) {
	dir := t.TempDir()
	root, _ := filepath.EvalSymlinks(dir)
	res, err := RunSandboxed(context.Background(), []string{root}, root, "printf 1234567890", 5*time.Second, 6)
	if err != nil {
		t.Skipf("sandbox unavailable on this runner: %v", err)
	}
	if !res.OK || res.Stdout != "123456" || !res.Truncated {
		t.Fatalf("unexpected sandbox result: %+v", res)
	}
}

func TestSandboxEscapeAndCappedBuffer(t *testing.T) {
	if got := sandboxEscape(`/a/"b"\c`); got != `/a/\"b\"\\c` {
		t.Fatalf("unexpected sandboxEscape output: %q", got)
	}
	cb := &cappedBuffer{max: 5}
	n, err := cb.Write([]byte("abc"))
	if err != nil || n != 3 || cb.truncated {
		t.Fatalf("unexpected write 1: n=%d err=%v truncated=%v", n, err, cb.truncated)
	}
	n, err = cb.Write([]byte("defg"))
	if err != nil || n != 4 || !cb.truncated || cb.buf.String() != "abcde" {
		t.Fatalf("unexpected write 2: n=%d err=%v truncated=%v buf=%q", n, err, cb.truncated, cb.buf.String())
	}
	n, err = cb.Write([]byte("zzz"))
	if err != nil || n != 3 || !cb.truncated || cb.buf.String() != "abcde" {
		t.Fatalf("unexpected write 3: n=%d err=%v truncated=%v buf=%q", n, err, cb.truncated, cb.buf.String())
	}
}

func TestRunSandboxedNonZeroAndTimeout(t *testing.T) {
	dir := t.TempDir()
	root, _ := filepath.EvalSymlinks(dir)
	res, err := RunSandboxed(context.Background(), []string{root}, root, "echo err >&2; exit 7", 5*time.Second, 1024)
	if err != nil {
		t.Skipf("sandbox unavailable on this runner: %v", err)
	}
	if res.OK || res.ExitCode != 7 || res.TimedOut || !strings.Contains(res.Stderr, "err") {
		t.Fatalf("unexpected nonzero result: %+v", res)
	}
	toRes, err := RunSandboxed(context.Background(), []string{root}, root, "sleep 5", 150*time.Millisecond, 1024)
	if err != nil {
		t.Skipf("sandbox unavailable on this runner: %v", err)
	}
	if toRes.OK || !toRes.TimedOut {
		t.Fatalf("expected timeout result, got %+v", toRes)
	}
	start := time.Now()
	grandchildRes, err := RunSandboxed(context.Background(), []string{root}, root, "sleep 30 & wait", 150*time.Millisecond, 1024)
	if err != nil {
		t.Skipf("sandbox unavailable on this runner: %v", err)
	}
	if !grandchildRes.TimedOut || time.Since(start) > 3*time.Second {
		t.Fatalf("grandchild timeout failed: res=%+v elapsed=%v", grandchildRes, time.Since(start))
	}
}

func TestRuyiStateDirAndSensitiveReadDirs(t *testing.T) {
	ruyiHome := t.TempDir()
	t.Setenv("RUYI_HOME", ruyiHome)
	got := SensitiveReadDirs("/home/alice")
	want := map[string]bool{ruyiHome: false, "/home/alice/.ssh": false, "/home/alice/.aws": false, "/home/alice/.gnupg": false, "/home/alice/.kube": false, "/home/alice/.config/gcloud": false}
	for _, d := range got {
		if _, ok := want[d]; ok {
			want[d] = true
		}
	}
	for d, seen := range want {
		if !seen {
			t.Fatalf("SensitiveReadDirs missing %q: %v", d, got)
		}
	}
}

func TestSeatbeltDenyReadsIncludesRuyiAuthAndSessions(t *testing.T) {
	ruyiHome := t.TempDir()
	t.Setenv("RUYI_HOME", ruyiHome)
	deny := seatbeltDenyReads("/Users/alice", "")
	if !strings.Contains(deny, sandboxEscape(ruyiHome)) {
		t.Fatalf("seatbelt denyReads missing ruyi home %q: %s", ruyiHome, deny)
	}
	if !strings.Contains(deny, sandboxEscape(filepath.Join("/Users/alice", ".ssh"))) {
		t.Fatalf("seatbelt denyReads missing .ssh: %s", deny)
	}
	if !strings.Contains(deny, `(literal "/etc/shadow")`) {
		t.Fatalf("seatbelt denyReads missing /etc/shadow: %s", deny)
	}
}

func TestSeatbeltDenyReadsShellHomeNestedUnderRuyi(t *testing.T) {
	ruyiHome := t.TempDir()
	t.Setenv("RUYI_HOME", ruyiHome)
	shellHome := filepath.Join(ruyiHome, "shell-home")
	deny := seatbeltDenyReads("/Users/alice", shellHome)
	// The whole ruyi dir must not be denied as a subpath (would break shellHome);
	// instead the sensitive files are denied literally.
	if strings.Contains(deny, `(subpath "`+sandboxEscape(ruyiHome)+`")`) {
		t.Fatalf("nested shellHome must not blanket-deny ruyi subpath: %s", deny)
	}
	for _, f := range []string{"auth.json", "sessions.db"} {
		want := `(literal "` + sandboxEscape(filepath.Join(ruyiHome, f)) + `")`
		if !strings.Contains(deny, want) {
			t.Fatalf("nested shellHome missing literal deny %s: %s", want, deny)
		}
	}
}

func TestLinuxMaskArgsOnlyExistingSensitiveDirs(t *testing.T) {
	ruyiHome := t.TempDir()
	t.Setenv("RUYI_HOME", ruyiHome)
	home := t.TempDir()
	if err := os.MkdirAll(filepath.Join(home, ".ssh"), 0o700); err != nil {
		t.Fatal(err)
	}
	args := linuxMaskArgs(home, nil)
	joined := strings.Join(args, " ")
	// Every mask is an adjacent --tmpfs <dir> pair.
	masked := map[string]bool{}
	for i := 0; i < len(args); i += 2 {
		if args[i] != "--tmpfs" {
			t.Fatalf("unexpected args shape at %d: %v", i, args)
		}
		masked[args[i+1]] = true
	}
	sshDir := filepath.Join(home, ".ssh")
	sshReal, _ := filepath.EvalSymlinks(sshDir)
	ruyiReal, _ := filepath.EvalSymlinks(ruyiHome)
	if !masked[sshDir] && !masked[sshReal] {
		t.Fatalf("linuxMaskArgs missing .ssh mask: %q", joined)
	}
	if !masked[ruyiHome] && !masked[ruyiReal] {
		t.Fatalf("linuxMaskArgs missing ruyi home mask: %q", joined)
	}
	if strings.Contains(joined, ".aws") {
		t.Fatalf("linuxMaskArgs must only mask existing dirs: %q", joined)
	}
}

func TestRunSandboxedDeniesRuyiAuthAndSessions(t *testing.T) {
	if testing.Short() {
		t.Skip("skipping sandbox exec test in short mode")
	}
	ruyiHome := t.TempDir()
	t.Setenv("RUYI_HOME", ruyiHome)
	authPath := filepath.Join(ruyiHome, "auth.json")
	if err := os.WriteFile(authPath, []byte(`{"deepseek":{"key":"sk-MUST-NOT-LEAK"}}`), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(ruyiHome, "sessions.db"), []byte("sqlite-secret"), 0o600); err != nil {
		t.Fatal(err)
	}
	root := t.TempDir()
	realRoot, err := filepath.EvalSymlinks(root)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(realRoot, "ok.txt"), []byte("hello-workspace"), 0o644); err != nil {
		t.Fatal(err)
	}
	cmd := "cat " + authPath + " 2>/dev/null; echo AUTH_RC=$?; cat " + filepath.Join(ruyiHome, "sessions.db") + " 2>/dev/null; echo DB_RC=$?; cat " + filepath.Join(realRoot, "ok.txt") + "; echo WRITE > w.txt && cat w.txt"
	res, err := RunSandboxed(context.Background(), []string{realRoot}, realRoot, cmd, 5*time.Second, 4096)
	if err != nil {
		t.Skipf("sandbox unavailable on this runner: %v", err)
	}
	if strings.Contains(res.Stdout, "sk-MUST-NOT-LEAK") || strings.Contains(res.Stdout, "sqlite-secret") {
		t.Fatalf("sandbox leaked ruyi secrets: %+v", res)
	}
	if !strings.Contains(res.Stdout, "AUTH_RC=1") || !strings.Contains(res.Stdout, "DB_RC=1") {
		t.Fatalf("expected auth/sessions reads to fail: %q", res.Stdout)
	}
	if !strings.Contains(res.Stdout, "hello-workspace") || !strings.Contains(res.Stdout, "WRITE") {
		t.Fatalf("workspace read/write regressed: %q", res.Stdout)
	}
}

func TestBuildSandboxCmdProfileDeniesRuyiState(t *testing.T) {
	if runtime.GOOS != "darwin" {
		t.Skip("darwin-only Seatbelt profile assertion")
	}
	if _, err := os.Stat(DefaultSandboxExec); err != nil {
		t.Skip("sandbox-exec unavailable")
	}
	ruyiHome := t.TempDir()
	t.Setenv("RUYI_HOME", ruyiHome)
	root := t.TempDir()
	cmd, err := BuildSandboxCmd(context.Background(), []string{root}, root, "echo hi", t.TempDir())
	if err != nil {
		t.Fatalf("BuildSandboxCmd: %v", err)
	}
	profile := strings.Join(cmd.Args, " ")
	if !strings.Contains(profile, sandboxEscape(ruyiHome)) {
		t.Fatalf("Seatbelt profile does not deny ruyi state dir %q: %s", ruyiHome, profile)
	}
	if !strings.Contains(profile, "deny network-outbound") {
		t.Fatalf("network denial must remain: %s", profile)
	}
}

func TestRunSandboxedHomeAndTmpdirWritable(t *testing.T) {
	if runtime.GOOS != "darwin" {
		t.Skip("macOS Seatbelt regression test")
	}
	root := t.TempDir()
	res, err := RunSandboxed(context.Background(), []string{root}, root, `mkdir -p "$HOME/Library/Caches/go-build" && echo ok > "$TMPDIR/probe.txt" && echo discard > /dev/null && cat "$TMPDIR/probe.txt"`, 10*time.Second, 0)
	if err != nil {
		t.Fatalf("RunSandboxed: %v", err)
	}
	if !res.OK || res.ExitCode != 0 || !strings.Contains(res.Stdout, "ok") {
		t.Fatalf("expected writable HOME and TMPDIR inside sandbox, got ok=%v exit=%d stdout=%q stderr=%q", res.OK, res.ExitCode, res.Stdout, res.Stderr)
	}
}

func TestBuildSandboxCmdOptInGoCache(t *testing.T) {
	if runtime.GOOS != "darwin" {
		t.Skip("macOS Seatbelt test")
	}
	root := t.TempDir()
	shellHome := t.TempDir()
	t.Setenv("RUYI_SANDBOX_GOCACHE", "")
	cmdDefault, err := BuildSandboxCmd(context.Background(), []string{root}, root, "echo hi", shellHome)
	if err != nil {
		t.Fatalf("BuildSandboxCmd default: %v", err)
	}
	for _, kv := range cmdDefault.Env {
		if strings.HasPrefix(kv, "GOCACHE=") {
			t.Fatalf("expected no GOCACHE by default, got %q", kv)
		}
	}

	cacheDir := filepath.Join(t.TempDir(), "go-build")
	t.Setenv("RUYI_SANDBOX_GOCACHE", cacheDir)
	cmdOptIn, err := BuildSandboxCmd(context.Background(), []string{root}, root, "echo hi", shellHome)
	if err != nil {
		t.Fatalf("BuildSandboxCmd opt-in: %v", err)
	}
	want := canonicalPath(cacheDir)
	foundEnv := false
	for _, kv := range cmdOptIn.Env {
		if kv == "GOCACHE="+want {
			foundEnv = true
		}
	}
	if !foundEnv {
		t.Fatalf("expected GOCACHE=%s in cmd.Env, got %v", want, cmdOptIn.Env)
	}
	profile := strings.Join(cmdOptIn.Args, " ")
	if !strings.Contains(profile, sandboxEscape(want)) {
		t.Fatalf("expected Seatbelt profile to allow opt-in GOCACHE %q: %s", want, profile)
	}
}
