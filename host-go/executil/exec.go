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
		realHome := os.Getenv("HOME")
		var denyReads strings.Builder
		if realHome != "" {
			for _, sub := range []string{".ssh", ".aws", ".gnupg", ".kube", filepath.Join(".config", "gcloud")} {
				fmt.Fprintf(&denyReads, `(subpath "%s") `, sandboxEscape(filepath.Join(realHome, sub)))
			}
		}
		denyReads.WriteString(`(literal "/etc/shadow")`)
		profile := fmt.Sprintf(`(version 1)(allow default)(deny network-outbound)(deny file-read* %s)(deny file-write*)%s`, denyReads.String(), writes.String())
		cmd := exec.CommandContext(ctx, DefaultSandboxExec, "-p", profile, "/bin/sh", "-c", command)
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
		args = append(args, "--bind", shellHome, shellHome, "--dev-bind", "/dev", "/dev", "--unshare-net", "--chdir", workdir, "/bin/sh", "-c", command)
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
