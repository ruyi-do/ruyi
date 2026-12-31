package ehabi

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"strings"
	"sync"
	"syscall"
	"time"

	"ruyi.local/host/capability"
	"ruyi.local/host/executil"
)

const (
	verifyDefaultTimeout   = 120 * time.Second
	verifyDefaultMaxOutput = 32 * 1024
	verifyResource         = "verify"
)

type shellVerifyParams struct {
	Op     string            `json:"op"`
	CallID string            `json:"callId"`
	Token  *capability.Token `json:"token"`
}

// cappedVerifyBuffer stores combined stdout/stderr up to max bytes and is safe
// for the concurrent copy goroutines os/exec starts for distinct streams.
type cappedVerifyBuffer struct {
	mu        sync.Mutex
	buf       bytes.Buffer
	max       int
	truncated bool
}

func (b *cappedVerifyBuffer) Write(p []byte) (int, error) {
	b.mu.Lock()
	defer b.mu.Unlock()
	rem := b.max - b.buf.Len()
	if rem <= 0 {
		b.truncated = true
		return len(p), nil
	}
	if len(p) > rem {
		b.buf.Write(p[:rem])
		b.truncated = true
		return len(p), nil
	}
	b.buf.Write(p)
	return len(p), nil
}

func (b *cappedVerifyBuffer) String() string {
	b.mu.Lock()
	defer b.mu.Unlock()
	return b.buf.String()
}

func (b *cappedVerifyBuffer) Truncated() bool {
	b.mu.Lock()
	defer b.mu.Unlock()
	return b.truncated
}

type verifyRunResult struct {
	exitCode  int
	timedOut  bool
	output    string
	truncated bool
}

func verifyError(id json.RawMessage, code, message string, extra map[string]any) *rpcResponse {
	res := map[string]any{"ok": false, "error": map[string]string{"code": code, "message": message}}
	for k, v := range extra {
		res[k] = v
	}
	return okResp(id, res)
}

// handleShellVerify runs the host-configured verifyCommand inside the session
// sandbox. It is multiplexed over shell.exec via op:"verify" so the EHABI
// method count stays unchanged and no interactive approval is required: the
// kernel's ShellExec capability token (op=verify, resource=verify, write=false)
// is the only gate.
func (s *Server) handleShellVerify(ctx context.Context, id, rawParams json.RawMessage, sessionID, key string) *rpcResponse {
	verifyCommand := s.currentVerifyCommand()
	if verifyCommand == "" {
		return verifyError(id, "VERIFY_DISABLED", "verifyCommand is not configured in ruyi.json", nil)
	}
	var p shellVerifyParams
	if err := json.Unmarshal(rawParams, &p); err != nil {
		return verifyError(id, "INVALID_ARGS", "invalid verify params", nil)
	}
	digest, _, _, _ := s.foldedPolicy(sessionID)
	if err := s.verifier.VerifyAndConsume(capability.Expectation{
		SessionID: sessionID, EffectKind: "ShellExec", Op: "verify", Resource: verifyResource, Write: false, PolicyDigest: digest,
	}, p.Token); err != nil {
		return verifyError(id, "CAPABILITY_DENIED", capabilityErrorMessage(err), nil)
	}
	if s.mode == ModeDryRun {
		res := map[string]any{
			"ok":        true,
			"simulated": true,
			"exitCode":  0,
			"timedOut":  false,
			"output":    "[dry-run] would run verifyCommand",
			"truncated": false,
		}
		s.fixtures.RecordEffect(key, res)
		return okResp(id, res)
	}
	if len(s.roots) == 0 {
		return verifyError(id, "SANDBOX_UNAVAILABLE", "no workspace roots configured", nil)
	}
	timeout := s.verifyTimeout
	if timeout <= 0 {
		timeout = verifyDefaultTimeout
	}
	maxOutput := s.verifyMaxOutput
	if maxOutput <= 0 {
		maxOutput = verifyDefaultMaxOutput
	}
	runRes, err := runSandboxedVerify(ctx, s.roots, s.roots[0], verifyCommand, timeout, maxOutput)
	if err != nil {
		return verifyError(id, "SANDBOX_UNAVAILABLE", err.Error(), nil)
	}
	res := map[string]any{
		"ok":        true,
		"exitCode":  runRes.exitCode,
		"timedOut":  runRes.timedOut,
		"output":    runRes.output,
		"truncated": runRes.truncated,
	}
	if runRes.timedOut {
		res["ok"] = false
		res["error"] = map[string]string{
			"code":    "VERIFY_TIMEOUT",
			"message": fmt.Sprintf("verifyCommand timed out after %s", timeout),
		}
	}
	s.fixtures.RecordEffect(key, res)
	return okResp(id, res)
}

// currentVerifyCommand returns the effective verify command, preferring the
// live resolver so config reloads apply without restarting the host.
func (s *Server) currentVerifyCommand() string {
	if s.verifyCommandResolver != nil {
		return strings.TrimSpace(s.verifyCommandResolver())
	}
	return strings.TrimSpace(s.verifyCommand)
}

func runSandboxedVerify(ctx context.Context, roots []string, workdir, command string, timeout time.Duration, maxOutput int) (verifyRunResult, error) {
	if timeout <= 0 {
		timeout = verifyDefaultTimeout
	}
	if maxOutput <= 0 {
		maxOutput = verifyDefaultMaxOutput
	}
	shellHome, err := os.MkdirTemp("", "ruyi-go-verify-home-*")
	if err != nil {
		return verifyRunResult{}, err
	}
	defer os.RemoveAll(shellHome)
	tCtx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()
	cmd, err := executil.BuildSandboxCmd(tCtx, roots, workdir, command, shellHome)
	if err != nil {
		return verifyRunResult{}, err
	}
	cmd.Cancel = func() error {
		if cmd.Process != nil {
			executil.KillGroup(cmd.Process.Pid, syscall.SIGKILL)
		}
		return os.ErrProcessDone
	}
	cmd.WaitDelay = 500 * time.Millisecond
	out := &cappedVerifyBuffer{max: maxOutput}
	cmd.Stdout = out
	cmd.Stderr = out
	if err := cmd.Start(); err != nil {
		return verifyRunResult{}, err
	}
	waitErr := cmd.Wait()
	timedOut := tCtx.Err() == context.DeadlineExceeded
	if timedOut && cmd.Process != nil {
		executil.KillGroup(cmd.Process.Pid, syscall.SIGKILL)
	}
	exitCode := 0
	if waitErr != nil {
		var ee *exec.ExitError
		if errors.As(waitErr, &ee) {
			exitCode = ee.ExitCode()
		} else {
			exitCode = -1
		}
	}
	return verifyRunResult{
		exitCode:  exitCode,
		timedOut:  timedOut,
		output:    out.String(),
		truncated: out.Truncated(),
	}, nil
}
