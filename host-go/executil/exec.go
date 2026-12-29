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
	OK        bool   `json:"ok"`
	ExitCode  int    `json:"exitCode"`
	TimedOut  bool   `json:"timedOut"`
	Stdout    string `json:"stdout"`
	Stderr    string `json:"stderr"`
	Truncated bool   `json:"truncated"`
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

// BuildSandboxCmd builds a platform-sandboxed /bin/sh -c command (Seatbelt on macOS, bwrap on Linux).
func BuildSandboxCmd(ctx context.Context, roots []string, workdir, command, shellHome string) (*exec.Cmd, error) {
	return buildSandboxCmd(ctx, roots, workdir, command, shellHome, false)
}

// BuildSandboxPTYCmd builds a sandboxed command wrapped in a PTY via /usr/bin/script (or script on Linux).
// Only PTY devices and /dev/null are added to the write allowlist when running on macOS Seatbelt.
func BuildSandboxPTYCmd(ctx context.Context, roots []string, workdir, command, shellHome string) (*exec.Cmd, error) {
	return buildSandboxCmd(ctx, roots, workdir, command, shellHome, true)
}

func buildSandboxCmd(ctx context.Context, roots []string, workdir, command, shellHome string, pty bool) (*exec.Cmd, error) {
	switch runtime.GOOS {
	case "darwin":
		if _, err := os.Stat(DefaultSandboxExec); err != nil {
			return nil, fmt.Errorf("%w: sandbox-exec missing", ErrSandboxUnavailable)
		}
		var writes strings.Builder
		seen := map[string]bool{}
		for _, r := range append(append([]string(nil), roots...), shellHome) {
			if r == "" || seen[r] {
				continue
			}
			seen[r] = true
			fmt.Fprintf(&writes, `(allow file-write* (subpath "%s"))`, sandboxEscape(r))
		}
		if pty {
			writes.WriteString(`(allow file-write* (literal "/dev/null") (literal "/dev/ptmx") (regex #"^/dev/ttys[0-9]+$"))`)
		}
		realHome := os.Getenv("HOME")
		var denyReads strings.Builder
		if realHome != "" {
			for _, sub := range []string{".ssh", ".aws", ".gnupg", ".kube", filepath.Join(".config", "gcloud")} {
				fmt.Fprintf(&denyReads, `(subpath "%s") `, sandboxEscape(filepath.Join(realHome, sub)))
			}
		}
		denyReads.WriteString(`(literal "/etc/shadow")`)
		profile := fmt.Sprintf(`(version 1)(allow default)(deny network-outbound)(deny file-read* %s)(deny file-write*)%s`, denyReads.String(), writes.String())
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
		cmd.Env = ScrubEnv(map[string]string{"HOME": shellHome})
		cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
		return cmd, nil

	case "linux":
		if _, err := os.Stat(DefaultBwrap); err != nil {
			return nil, fmt.Errorf("%w: bubblewrap (bwrap) missing", ErrSandboxUnavailable)
		}
		args := []string{"--ro-bind", "/", "/"}
		for _, r := range roots {
			args = append(args, "--bind", r, r)
		}
		args = append(args, "--bind", shellHome, shellHome, "--dev-bind", "/dev", "/dev", "--unshare-net", "--chdir", workdir)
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
		cmd.Env = ScrubEnv(map[string]string{"HOME": shellHome})
		cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
		return cmd, nil

	default:
		return nil, fmt.Errorf("%w: unsupported platform %s", ErrSandboxUnavailable, runtime.GOOS)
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
	if timeout <= 0 {
		timeout = time.Duration(DefaultTimeoutMs) * time.Millisecond
	}
	if maxOutput <= 0 {
		maxOutput = DefaultMaxOutput
	}
	shellHome, err := os.MkdirTemp("", "ruyi-go-shell-home-*")
	if err != nil {
		return ShellResult{}, err
	}
	defer os.RemoveAll(shellHome)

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
