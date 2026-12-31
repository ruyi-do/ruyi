package executil

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"syscall"
	"time"
)

const (
	DefaultTimeoutMs   = 120_000
	DefaultMaxOutput   = 1024 * 1024
	DefaultSandboxExec = "/usr/bin/sandbox-exec"
	DefaultBwrap       = "/usr/bin/bwrap"
)

var DefaultEnvAllowlist = []string{"PATH", "HOME", "USER", "LANG", "LC_ALL", "TMPDIR", "TERM"}

var ErrSandboxUnavailable = errors.New("SANDBOX_UNAVAILABLE")

type ShellResult struct {
	OK         bool   `json:"ok"`
	ExitCode   int    `json:"exitCode"`
	TimedOut   bool   `json:"timedOut"`
	Stdout     string `json:"stdout"`
	Stderr     string `json:"stderr"`
	Truncated  bool   `json:"truncated"`
	HookOutput string `json:"hookOutput,omitempty"`
}

func SafePGID(pgid int) bool {
	return pgid > 1 && pgid != os.Getpid() && pgid != os.Getppid()
}

func KillGroup(pgid int, sig syscall.Signal) {
	if !SafePGID(pgid) {
		return
	}
	_ = syscall.Kill(-pgid, sig)
}

func ScrubEnv(extra map[string]string) []string {
	env := map[string]string{}
	for _, k := range DefaultEnvAllowlist {
		if v, ok := os.LookupEnv(k); ok {
			env[k] = v
		}
	}
	for k, v := range extra {
		env[k] = v
	}
	out := make([]string, 0, len(env))
	for k, v := range env {
		out = append(out, k+"="+v)
	}
	return out
}

func sandboxEscape(s string) string {
	s = strings.ReplaceAll(s, `\`, `\\`)
	return strings.ReplaceAll(s, `"`, `\"`)
}

// isPathWithin reports whether path is equal to or nested inside dir.
func isPathWithin(path, dir string) bool {
	if path == dir {
		return true
	}
	if !strings.HasSuffix(dir, string(filepath.Separator)) {
		dir += string(filepath.Separator)
	}
	return strings.HasPrefix(path, dir)
}

// RuyiStateDir resolves Ruyi's configuration and state directory the same way
// host-go/provider.RuyiHome does (RUYI_HOME override, else ~/.ruyi).
// executil is a dependency-free leaf package (architecture guard A2), so it
// cannot import provider; this mirrors that single resolution rule.
func RuyiStateDir(getenv func(string) string) string {
	if getenv != nil {
		if v := strings.TrimSpace(getenv("RUYI_HOME")); v != "" {
			return v
		}
	}
	if home, err := os.UserHomeDir(); err == nil && home != "" {
		return filepath.Join(home, ".ruyi")
	}
	return ".ruyi"
}

// sensitiveCredentialPaths lists home-level credential files and directories
// beyond the fixed sensitive dirs. dirByDefault only classifies paths that do
// not exist yet; an existing path's real filesystem type wins.
var sensitiveCredentialPaths = []struct {
	sub          string
	dirByDefault bool
}{
	{".netrc", false},
	{".npmrc", false},
	{".pypirc", false},
	{".git-credentials", false},
	{".docker", true},
	{filepath.Join(".config", "gh"), true},
	{filepath.Join("Library", "Keychains"), true},
}

func classifyHomeCredentialPaths(realHome string) (dirs, files []string) {
	if realHome == "" {
		return nil, nil
	}
	for _, c := range sensitiveCredentialPaths {
		p := filepath.Join(realHome, c.sub)
		isDir := c.dirByDefault
		if info, err := os.Stat(p); err == nil {
			isDir = info.IsDir()
		}
		if isDir {
			dirs = append(dirs, p)
		} else {
			files = append(files, p)
		}
	}
	return dirs, files
}

// SensitiveReadDirs returns the absolute sensitive directories that a sandboxed
// shell must never be able to read: credential directories under the real home
// plus Ruyi's own state directory (~/.ruyi: auth.json, sessions.db, ...).
func SensitiveReadDirs(realHome string) []string {
	dirs := []string{}
	if realHome != "" {
		for _, sub := range []string{".ssh", ".aws", ".gnupg", ".kube", filepath.Join(".config", "gcloud")} {
			dirs = append(dirs, filepath.Join(realHome, sub))
		}
		credDirs, _ := classifyHomeCredentialPaths(realHome)
		dirs = append(dirs, credDirs...)
	}
	if ruyi := RuyiStateDir(os.Getenv); ruyi != "" {
		if abs, err := filepath.Abs(ruyi); err == nil {
			ruyi = abs
		}
		dirs = append(dirs, ruyi)
	}
	seen := map[string]bool{}
	out := make([]string, 0, len(dirs))
	add := func(d string) {
		d = filepath.Clean(d)
		if d == "" || seen[d] {
			return
		}
		seen[d] = true
		out = append(out, d)
	}
	for _, d := range dirs {
		add(d)
		// Seatbelt/bwrap match on the canonical path; spill both the lexical
		// path and its symlink-resolved form (e.g. /var -> /private/var).
		if real, err := filepath.EvalSymlinks(d); err == nil && real != "" {
			add(real)
		}
	}
	return out
}

// SensitiveReadFiles returns the absolute home-level credential files that a
// sandboxed shell must never be able to read (e.g. ~/.netrc, ~/.npmrc). Paths
// that exist as directories are reported by SensitiveReadDirs instead; absent
// paths fall back to their conventional kind so the Seatbelt literal deny is
// still emitted.
func SensitiveReadFiles(realHome string) []string {
	_, files := classifyHomeCredentialPaths(realHome)
	seen := map[string]bool{}
	out := make([]string, 0, len(files)*2)
	add := func(f string) {
		f = filepath.Clean(f)
		if f == "" || seen[f] {
			return
		}
		seen[f] = true
		out = append(out, f)
	}
	for _, f := range files {
		add(f)
		// Seatbelt matches canonical paths; resolve parent symlinks (e.g.
		// /var -> /private/var) without following a credential symlink target.
		if parent, err := filepath.EvalSymlinks(filepath.Dir(f)); err == nil && parent != "" {
			add(filepath.Join(parent, filepath.Base(f)))
		}
	}
	return out
}

// seatbeltDenyReads returns the Seatbelt "deny file-read*" clause listing every
// sensitive directory (credential dirs + Ruyi state dir) and every sensitive
// credential file as a literal. When shellHome is nested inside a sensitive
// dir, only the sensitive files are denied so the per-command temp HOME stays
// usable.
func seatbeltDenyReads(realHome, shellHome string) string {
	var denyReads strings.Builder
	shellHomeAbs, _ := filepath.Abs(shellHome)
	for _, dir := range SensitiveReadDirs(realHome) {
		if shellHomeAbs != "" && isPathWithin(shellHomeAbs, dir) {
			for _, f := range []string{"auth.json", "sessions.db"} {
				fmt.Fprintf(&denyReads, `(literal "%s") `, sandboxEscape(filepath.Join(dir, f)))
			}
			continue
		}
		fmt.Fprintf(&denyReads, `(subpath "%s") `, sandboxEscape(dir))
	}
	for _, file := range SensitiveReadFiles(realHome) {
		fmt.Fprintf(&denyReads, `(literal "%s") `, sandboxEscape(file))
	}
	denyReads.WriteString(`(literal "/etc/shadow")`)
	return denyReads.String()
}

// linuxMaskArgs returns the bwrap arguments masking every sensitive path that
// exists on the host: "--tmpfs <dir>" for directories and
// "--ro-bind /dev/null <file>" for credential files. exists may be nil (os.Stat).
func linuxMaskArgs(realHome string, exists func(string) bool) []string {
	if exists == nil {
		exists = func(p string) bool {
			_, err := os.Stat(p)
			return err == nil
		}
	}
	var args []string
	for _, dir := range SensitiveReadDirs(realHome) {
		if exists(dir) {
			args = append(args, "--tmpfs", dir)
		}
	}
	for _, file := range SensitiveReadFiles(realHome) {
		if exists(file) {
			args = append(args, "--ro-bind", "/dev/null", file)
		}
	}
	return args
}

// BuildSandboxCmd builds a platform-sandboxed /bin/sh -c command (Seatbelt on macOS, bwrap on Linux).
func BuildSandboxCmd(ctx context.Context, roots []string, workdir, command, shellHome string) (*exec.Cmd, error) {
	return buildSandboxCmd(ctx, roots, workdir, command, shellHome, false)
}

// BuildSandboxPTYCmd builds a sandboxed command wrapped in a PTY via /usr/bin/script (or script on Linux).
// Only PTY devices and /dev/null are added to the write allowlist when running on macOS Seatbelt.
func BuildSandboxPTYCmd(ctx context.Context, roots []string, workdir, command, shellHome string) (*exec.Cmd, error) {
	return buildSandboxCmd(ctx, roots, workdir, command, shellHome, true)
}

func optInGoCacheDir() string {
	raw := strings.TrimSpace(os.Getenv("RUYI_SANDBOX_GOCACHE"))
	if raw == "" || !filepath.IsAbs(raw) {
		return ""
	}
	if err := os.MkdirAll(raw, 0o700); err != nil {
		return ""
	}
	return canonicalPath(raw)
}

func canonicalPath(p string) string {
	if p == "" {
		return ""
	}
	if resolved, err := filepath.EvalSymlinks(p); err == nil && resolved != "" {
		return resolved
	}
	return p
}

func buildSandboxCmd(ctx context.Context, roots []string, workdir, command, shellHome string, pty bool) (*exec.Cmd, error) {
	switch runtime.GOOS {
	case "darwin":
		if _, err := os.Stat(DefaultSandboxExec); err != nil {
			return nil, fmt.Errorf("%w: sandbox-exec missing", ErrSandboxUnavailable)
		}
		shellHomeResolved := canonicalPath(shellHome)
		goCacheResolved := optInGoCacheDir()
		var writes strings.Builder
		seen := map[string]bool{}
		writeRoots := append(append([]string(nil), roots...), shellHomeResolved)
		if goCacheResolved != "" {
			writeRoots = append(writeRoots, goCacheResolved)
		}
		for _, r := range writeRoots {
			cr := canonicalPath(r)
			if cr == "" || seen[cr] {
				continue
			}
			seen[cr] = true
			fmt.Fprintf(&writes, `(allow file-write* (subpath "%s"))`, sandboxEscape(cr))
		}
		writes.WriteString(`(allow file-write* (literal "/dev/null"))`)
		if pty {
			writes.WriteString(`(allow file-write* (literal "/dev/ptmx") (regex #"^/dev/ttys[0-9]+$"))`)
		}
		realHome := os.Getenv("HOME")
		denyReads := seatbeltDenyReads(realHome, shellHomeResolved)
		profile := fmt.Sprintf(`(version 1)(allow default)(deny network-outbound)(deny file-read* %s)(deny file-write*)%s`, denyReads, writes.String())
		args := []string{"-p", profile}
		if pty {
			if _, err := os.Stat("/usr/bin/script"); err != nil {
				return nil, fmt.Errorf("%w: /usr/bin/script missing for PTY", ErrSandboxUnavailable)
			}
			args = append(args, "/usr/bin/script", "-q", "/dev/null", "/bin/sh", "-c", command)
		} else {
			args = append(args, "/bin/sh", "-c", command)
		}
		cmd := exec.CommandContext(ctx, DefaultSandboxExec, args...)
		cmd.Dir = workdir
		envOverrides := map[string]string{"HOME": shellHomeResolved, "TMPDIR": shellHomeResolved}
		if shellHomeResolved != "" {
			// Command Line Tools shims (/usr/bin/git, /usr/bin/python3, etc.) ignore
			// TMPDIR and create xcrun_db-* under DARWIN_USER_TEMP_DIR unless xcrun_db
			// is set; redirect it into the already-writable ephemeral shellHome so
			// Seatbelt stays strict.
			envOverrides["xcrun_db"] = filepath.Join(shellHomeResolved, "xcrun_db")
		}
		if goCacheResolved != "" {
			envOverrides["GOCACHE"] = goCacheResolved
		}
		cmd.Env = ScrubEnv(envOverrides)
		cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
		return cmd, nil

	case "linux":
		if _, err := os.Stat(DefaultBwrap); err != nil {
			return nil, fmt.Errorf("%w: bubblewrap (bwrap) missing", ErrSandboxUnavailable)
		}
		shellHomeResolved := canonicalPath(shellHome)
		args := []string{"--ro-bind", "/", "/"}
		for _, r := range roots {
			cr := canonicalPath(r)
			if cr == "" {
				continue
			}
			args = append(args, "--bind", cr, cr)
		}
		goCacheResolved := optInGoCacheDir()
		if goCacheResolved != "" {
			goCacheResolved = canonicalPath(goCacheResolved)
			args = append(args, "--bind", goCacheResolved, goCacheResolved)
		}
		args = append(args, "--bind", shellHomeResolved, shellHomeResolved, "--dev-bind", "/dev", "/dev", "--unshare-net", "--chdir", workdir)
		// Mask sensitive directories that exist on the host with an empty tmpfs.
		// Placed after the root/workspace binds because bwrap applies the last
		// matching bind in argument order, so a workspace root cannot re-expose them.
		args = append(args, linuxMaskArgs(os.Getenv("HOME"), nil)...)
		if pty {
			scriptBin, err := exec.LookPath("script")
			if err != nil {
				return nil, fmt.Errorf("%w: script missing for PTY", ErrSandboxUnavailable)
			}
			args = append(args, scriptBin, "-q", "-e", "-f", "-c", command, "/dev/null")
		} else {
			args = append(args, "/bin/sh", "-c", command)
		}
		cmd := exec.CommandContext(ctx, DefaultBwrap, args...)
		cmd.Dir = workdir
		envOverrides := map[string]string{"HOME": shellHomeResolved, "TMPDIR": shellHomeResolved}
		if goCacheResolved != "" {
			envOverrides["GOCACHE"] = goCacheResolved
		}
		cmd.Env = ScrubEnv(envOverrides)
		cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
		return cmd, nil

	default:
		return nil, fmt.Errorf("%w: unsupported platform %s (sandboxed shell is supported on macOS Seatbelt and Linux bwrap only)", ErrSandboxUnavailable, runtime.GOOS)
	}
}

type cappedBuffer struct {
	buf       bytes.Buffer
	max       int
	truncated bool
}

func (c *cappedBuffer) Write(p []byte) (int, error) {
	rem := c.max - c.buf.Len()
	if rem <= 0 {
		c.truncated = true
		return len(p), nil
	}
	if len(p) > rem {
		c.buf.Write(p[:rem])
		c.truncated = true
		return len(p), nil
	}
	return c.buf.Write(p)
}

func RunSandboxed(ctx context.Context, roots []string, workdir, command string, timeout time.Duration, maxOutput int) (ShellResult, error) {
	shellHome, err := os.MkdirTemp("", "ruyi-go-shell-home-*")
	if err != nil {
		return ShellResult{}, err
	}
	defer os.RemoveAll(shellHome)
	return RunSandboxedWithHome(ctx, roots, workdir, command, shellHome, timeout, maxOutput)
}

// RunSandboxedWithHome runs a sandboxed shell command using a caller-managed
// ephemeral HOME/TMPDIR directory so build caches (e.g. GOCACHE) can be reused
// safely within a single session without leaking across sessions or host state.
func RunSandboxedWithHome(ctx context.Context, roots []string, workdir, command, shellHome string, timeout time.Duration, maxOutput int) (ShellResult, error) {
	if timeout <= 0 {
		timeout = time.Duration(DefaultTimeoutMs) * time.Millisecond
	}
	if maxOutput <= 0 {
		maxOutput = DefaultMaxOutput
	}
	if shellHome == "" {
		return RunSandboxed(ctx, roots, workdir, command, timeout, maxOutput)
	}
	tCtx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()
	cmd, err := BuildSandboxCmd(tCtx, roots, workdir, command, shellHome)
	if err != nil {
		return ShellResult{}, err
	}
	cmd.Cancel = func() error {
		if cmd.Process != nil {
			KillGroup(cmd.Process.Pid, syscall.SIGKILL)
		}
		return os.ErrProcessDone
	}
	cmd.WaitDelay = 500 * time.Millisecond
	stdout := &cappedBuffer{max: maxOutput}
	stderr := &cappedBuffer{max: maxOutput}
	cmd.Stdout = stdout
	cmd.Stderr = stderr

	if err := cmd.Start(); err != nil {
		return ShellResult{}, err
	}
	waitErr := cmd.Wait()
	timedOut := tCtx.Err() == context.DeadlineExceeded
	if timedOut && cmd.Process != nil {
		KillGroup(cmd.Process.Pid, syscall.SIGKILL)
	}
	exitCode := 0
	if waitErr != nil {
		if ee, ok := waitErr.(*exec.ExitError); ok {
			exitCode = ee.ExitCode()
		} else {
			exitCode = -1
		}
	}
	return ShellResult{
		OK:        exitCode == 0 && !timedOut,
		ExitCode:  exitCode,
		TimedOut:  timedOut,
		Stdout:    stdout.buf.String(),
		Stderr:    stderr.buf.String(),
		Truncated: stdout.truncated || stderr.truncated,
	}, nil
}
