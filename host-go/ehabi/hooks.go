package ehabi

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"syscall"
	"time"
	"unicode/utf8"

	"ruyi.local/host/executil"
	"ruyi.local/host/extensions"
	"ruyi.local/host/provider"
)

const (
	defaultHookTimeout = 30 * time.Second
	hookMaxOutput      = 8 * 1024
	hookTruncatedMark  = "\n[hook output truncated]"
	// maxStopHookContinuations bounds how many consecutive stop-hook
	// continuations may be admitted before the host lets the turn stay stopped.
	maxStopHookContinuations = 3
)

// hookEntry mirrors one entry in $RUYI_HOME/hooks.json. Events are preTool,
// postTool, userPromptSubmit, and stop. Empty Tools means every supported tool
// (write, edit, patch, shell, read, list_dir, glob, grep, skill) for tool
// events. Higher Priority runs first; equal priorities keep load order.
type hookEntry struct {
	Event    string   `json:"event"`
	Tools    []string `json:"tools"`
	Command  string   `json:"command"`
	Priority int      `json:"priority"`
}

type hookConfig struct {
	Hooks []hookEntry `json:"hooks"`
}

// hookPayload is the deterministic JSON document written to the hook's stdin.
type hookPayload struct {
	Event          string   `json:"event"`
	Tool           string   `json:"tool,omitempty"`
	SessionID      string   `json:"sessionId"`
	Path           string   `json:"path,omitempty"`
	Paths          []string `json:"paths,omitempty"`
	Command        string   `json:"command,omitempty"`
	OK             *bool    `json:"ok,omitempty"`
	Prompt         string   `json:"prompt,omitempty"`
	Turn           uint64   `json:"turn,omitempty"`
	Reason         string   `json:"reason,omitempty"`
	StopHookActive *bool    `json:"stopHookActive,omitempty"`
	EffectID       string   `json:"effectId,omitempty"`
	Model          string   `json:"model,omitempty"`
	UsedModel      string   `json:"usedModel,omitempty"`
	MessageCount   int      `json:"messageCount,omitempty"`
	ToolCount      int      `json:"toolCount,omitempty"`
	FinishReason   string   `json:"finishReason,omitempty"`
	FailureCode    string   `json:"failureCode,omitempty"`
	InputTokens    int      `json:"inputTokens,omitempty"`
	OutputTokens   int      `json:"outputTokens,omitempty"`
	CacheRead      int      `json:"cacheReadTokens,omitempty"`
	CacheWrite     int      `json:"cacheWriteTokens,omitempty"`
	DurationMs     int64    `json:"durationMs,omitempty"`
}

type hookRunResult struct {
	Output   string
	ExitCode int
	TimedOut bool
}

func hooksConfigPath() string {
	return filepath.Join(provider.RuyiHome(os.Getenv), "hooks.json")
}

// loadHooksFile reads the user-level hooks config. A missing or malformed
// file, or entries with unknown events or empty commands, are ignored so a bad
// config never breaks tool execution.
func loadHooksFile() []hookEntry {
	raw, err := os.ReadFile(hooksConfigPath())
	if err != nil {
		return nil
	}
	var cfg hookConfig
	if err := json.Unmarshal(raw, &cfg); err != nil {
		return nil
	}
	out := make([]hookEntry, 0, len(cfg.Hooks))
	for _, h := range cfg.Hooks {
		if !extensions.HookEventAllowed(h.Event) {
			continue
		}
		if strings.TrimSpace(h.Command) == "" {
			continue
		}
		out = append(out, h)
	}
	return out
}

// loadExtensionHooks reads enabled hook-kind extension manifests from dir.
// Invalid manifests are skipped by LoadFromDir; entries are ordered by id.
func loadExtensionHooks(dir string) []hookEntry {
	if strings.TrimSpace(dir) == "" {
		return nil
	}
	reg := extensions.NewRegistry()
	_, _ = reg.LoadFromDir(dir)
	var out []hookEntry
	for _, m := range reg.List() {
		if !m.Enabled || m.Kind != "hook" {
			continue
		}
		out = append(out, hookEntry{Event: m.Event, Tools: m.Tools, Command: m.Command})
	}
	return out
}

// loadHooks merges hooks.json entries first, then user extension hooks
// ($RUYI_HOME/extensions) and workspace extension hooks
// (<workspace>/.ruyi/extensions), each sorted by extension id. A missing or
// malformed file is ignored so a bad config never breaks tool execution.
func loadHooks(workspaceRoot string) []hookEntry {
	out := loadHooksFile()
	if ruyiHome := provider.RuyiHome(os.Getenv); ruyiHome != "" {
		out = append(out, loadExtensionHooks(filepath.Join(ruyiHome, "extensions"))...)
	}
	if root := strings.TrimSpace(workspaceRoot); root != "" {
		out = append(out, loadExtensionHooks(filepath.Join(root, ".ruyi", "extensions"))...)
	}
	// Higher priority runs first; equal priorities keep load order (hooks.json,
	// then user extensions by id, then workspace extensions by id).
	sort.SliceStable(out, func(i, j int) bool { return out[i].Priority > out[j].Priority })
	return out
}

func (s *Server) hooksWorkspaceRoot() string {
	if len(s.roots) > 0 {
		return s.roots[0]
	}
	return ""
}

func hookMatches(h hookEntry, event, tool string) bool {
	if h.Event != event {
		return false
	}
	if !extensions.HookEventUsesTools(event) {
		return true
	}
	if len(h.Tools) == 0 {
		return true
	}
	for _, t := range h.Tools {
		if t == tool {
			return true
		}
	}
	return false
}

func newPreToolPayload(sessionID, tool, path, command string, paths []string) hookPayload {
	return hookPayload{Event: "preTool", Tool: tool, SessionID: sessionID, Path: path, Paths: paths, Command: command}
}

func newPostToolPayload(sessionID, tool, path, command string, paths []string) hookPayload {
	ok := true
	return hookPayload{Event: "postTool", Tool: tool, SessionID: sessionID, Path: path, Paths: paths, Command: command, OK: &ok}
}

// capHookOutput bounds hook feedback to hookMaxOutput bytes while keeping valid
// UTF-8 and a truncation marker.
func capHookOutput(s string) string {
	if len(s) <= hookMaxOutput {
		return s
	}
	limit := hookMaxOutput - len(hookTruncatedMark)
	if limit < 0 {
		limit = 0
	}
	for limit > 0 && !utf8.RuneStart(s[limit]) {
		limit--
	}
	return s[:limit] + hookTruncatedMark
}

type hookCappedBuffer struct {
	mu        sync.Mutex
	buf       bytes.Buffer
	max       int
	truncated bool
}

func (b *hookCappedBuffer) Write(p []byte) (int, error) {
	b.mu.Lock()
	defer b.mu.Unlock()
	rem := b.max - b.buf.Len()
	if rem > 0 {
		if len(p) > rem {
			_, _ = b.buf.Write(p[:rem])
			b.truncated = true
		} else {
			_, _ = b.buf.Write(p)
		}
	} else if len(p) > 0 {
		b.truncated = true
	}
	return len(p), nil
}

func (b *hookCappedBuffer) String() string {
	b.mu.Lock()
	defer b.mu.Unlock()
	s := b.buf.String()
	if b.truncated {
		s += hookTruncatedMark
	}
	return s
}

// runHook executes one hook command in the same workspace sandbox as shell,
// feeding the payload on stdin and exposing event/tool via env. HOME/TMPDIR
// point at an ephemeral directory removed after the hook exits.
func (s *Server) runHook(h hookEntry, payload hookPayload) (hookRunResult, error) {
	return runHookCommand(s.roots, s.hookTimeout, h, payload)
}

func runHookCommand(roots []string, configuredTimeout time.Duration, h hookEntry, payload hookPayload) (res hookRunResult, err error) {
	started := time.Now()
	defer func() {
		extensions.RecordHookRuntime(
			h.Event,
			time.Since(started).Milliseconds(),
			res.ExitCode,
			err,
			res.TimedOut,
		)
	}()
	workdir := "."
	if len(roots) > 0 {
		workdir = roots[0]
	}
	shellHome, err := os.MkdirTemp("", "ruyi-go-hook-home-*")
	if err != nil {
		return hookRunResult{}, err
	}
	defer os.RemoveAll(shellHome)

	timeout := configuredTimeout
	if timeout <= 0 {
		timeout = defaultHookTimeout
	}
	ctx, cancel := context.WithTimeout(context.Background(), timeout)
	defer cancel()

	cmd, err := executil.BuildSandboxCmd(ctx, roots, workdir, h.Command, shellHome)
	if err != nil {
		return hookRunResult{}, err
	}
	payloadBytes, err := json.Marshal(payload)
	if err != nil {
		return hookRunResult{}, err
	}
	cmd.Stdin = bytes.NewReader(payloadBytes)
	cmd.Env = append(cmd.Env, "RUYI_HOOK_EVENT="+payload.Event, "RUYI_HOOK_TOOL="+payload.Tool)
	cmd.Cancel = func() error {
		if cmd.Process != nil {
			executil.KillGroup(cmd.Process.Pid, syscall.SIGKILL)
		}
		return os.ErrProcessDone
	}
	cmd.WaitDelay = 500 * time.Millisecond

	out := &hookCappedBuffer{max: hookMaxOutput - len(hookTruncatedMark)}
	cmd.Stdout = out
	cmd.Stderr = out
	if err := cmd.Start(); err != nil {
		return hookRunResult{}, err
	}
	waitErr := cmd.Wait()
	if ctx.Err() == context.DeadlineExceeded {
		return hookRunResult{Output: out.String(), TimedOut: true}, fmt.Errorf("hook timed out after %s", timeout)
	}
	exitCode := 0
	if waitErr != nil {
		var ee *exec.ExitError
		if errors.As(waitErr, &ee) {
			exitCode = ee.ExitCode()
		} else {
			return hookRunResult{Output: out.String()}, waitErr
		}
	}
	return hookRunResult{Output: out.String(), ExitCode: exitCode}, nil
}

// runPreToolHooks executes matching preTool hooks in config order. The first
// non-zero exit or execution failure blocks the tool: non-zero returns
// HOOK_BLOCKED, execution errors/timeouts return HOOK_FAILED.
func (s *Server) runPreToolHooks(sessionID, tool, path, command string) (code, message string) {
	return s.runPreToolHooksWithPaths(sessionID, tool, path, command, nil)
}

func (s *Server) runPreToolHooksWithPaths(sessionID, tool, path, command string, paths []string) (code, message string) {
	entries := loadHooks(s.hooksWorkspaceRoot())
	if len(entries) == 0 {
		return "", ""
	}
	payload := newPreToolPayload(sessionID, tool, path, command, paths)
	for _, h := range entries {
		if !hookMatches(h, "preTool", tool) {
			continue
		}
		res, err := s.runHook(h, payload)
		if err != nil {
			return "HOOK_FAILED", fmt.Sprintf("preTool hook failed %s: %v", tool, err)
		}
		if res.ExitCode != 0 {
			out := strings.TrimSpace(res.Output)
			if out == "" {
				out = fmt.Sprintf("hook exited with code %d", res.ExitCode)
			}
			return "HOOK_BLOCKED", fmt.Sprintf("preTool hook blocked %s: %s", tool, out)
		}
	}
	return "", ""
}

// runPostToolHooks executes matching postTool hooks and returns their combined
// output for the model. Hook failures never fail the tool itself; non-zero
// exits are marked inline with [hook exit N].
func (s *Server) runPostToolHooks(sessionID, tool, path, command string) string {
	return s.runPostToolHooksWithPaths(sessionID, tool, path, command, nil)
}

func (s *Server) runPostToolHooksWithPaths(sessionID, tool, path, command string, paths []string) string {
	entries := loadHooks(s.hooksWorkspaceRoot())
	if len(entries) == 0 {
		return ""
	}
	payload := newPostToolPayload(sessionID, tool, path, command, paths)
	var parts []string
	for _, h := range entries {
		if !hookMatches(h, "postTool", tool) {
			continue
		}
		res, err := s.runHook(h, payload)
		part := strings.TrimRight(res.Output, "\r\n\t ")
		if err != nil {
			if part != "" {
				part += "\n"
			}
			part += fmt.Sprintf("[hook failed: %v]", err)
			parts = append(parts, part)
			continue
		}
		if res.ExitCode != 0 {
			if part == "" {
				part = fmt.Sprintf("[hook exit %d]", res.ExitCode)
			} else {
				part += fmt.Sprintf("\n[hook exit %d]", res.ExitCode)
			}
		}
		if part != "" {
			parts = append(parts, part)
		}
	}
	if len(parts) == 0 {
		return ""
	}
	return capHookOutput(strings.Join(parts, "\n"))
}

// PromptHookOutcome is the result of running userPromptSubmit hooks before a
// prompt is admitted. Blocked prompts are rejected without touching the inbox;
// Context is appended to the model-facing prompt while displayText keeps the
// original user input.
type PromptHookOutcome struct {
	Blocked bool
	Code    string
	Message string
	Context string
}

// RunUserPromptSubmitHooks executes userPromptSubmit hooks in priority order.
// A non-zero exit blocks prompt admission; stdout/stderr from passing hooks is
// collected as additional model context.
func RunUserPromptSubmitHooks(roots []string, sessionID, prompt string, timeout time.Duration) PromptHookOutcome {
	root := ""
	if len(roots) > 0 {
		root = roots[0]
	}
	entries := loadHooks(root)
	if len(entries) == 0 {
		return PromptHookOutcome{}
	}
	payload := hookPayload{Event: "userPromptSubmit", SessionID: sessionID, Prompt: prompt}
	var contexts []string
	for _, h := range entries {
		if !hookMatches(h, "userPromptSubmit", "") {
			continue
		}
		res, err := runHookCommand(roots, timeout, h, payload)
		if err != nil {
			return PromptHookOutcome{
				Blocked: true,
				Code:    "HOOK_FAILED",
				Message: fmt.Sprintf("userPromptSubmit hook failed: %v", err),
			}
		}
		if res.ExitCode != 0 {
			out := strings.TrimSpace(res.Output)
			if out == "" {
				out = fmt.Sprintf("hook exited with code %d", res.ExitCode)
			}
			return PromptHookOutcome{
				Blocked: true,
				Code:    "HOOK_BLOCKED",
				Message: fmt.Sprintf("userPromptSubmit hook blocked prompt: %s", out),
			}
		}
		if out := strings.TrimSpace(res.Output); out != "" {
			contexts = append(contexts, out)
		}
	}
	return PromptHookOutcome{Context: capHookOutput(strings.Join(contexts, "\n"))}
}

// runStopHooks executes stop hooks when a turn completes. A non-zero exit
// blocks termination and returns the hook output as the continuation reason.
// Hook execution failures are ignored so a broken hook cannot trap a turn.
func (s *Server) runStopHooks(sessionID string, turn uint64, reason string, stopHookActive bool) (bool, string) {
	entries := loadHooks(s.hooksWorkspaceRoot())
	if len(entries) == 0 {
		return false, ""
	}
	active := stopHookActive
	payload := hookPayload{
		Event:          "stop",
		SessionID:      sessionID,
		Turn:           turn,
		Reason:         reason,
		StopHookActive: &active,
	}
	for _, h := range entries {
		if !hookMatches(h, "stop", "") {
			continue
		}
		res, err := s.runHook(h, payload)
		if err != nil {
			continue
		}
		if res.ExitCode != 0 {
			out := strings.TrimSpace(res.Output)
			if out == "" {
				out = fmt.Sprintf("stop hook exited with code %d", res.ExitCode)
			}
			return true, capHookOutput(out)
		}
	}
	return false, ""
}

// runPreLLMHooks executes preLLM hooks before a model request. A non-zero exit
// blocks the request (HOOK_BLOCKED); execution failures return HOOK_FAILED.
func (s *Server) runPreLLMHooks(sessionID, effectID, model string, messageCount, toolCount int) (code, message string) {
	entries := loadHooks(s.hooksWorkspaceRoot())
	if len(entries) == 0 {
		return "", ""
	}
	payload := hookPayload{
		Event:        "preLLM",
		SessionID:    sessionID,
		EffectID:     effectID,
		Model:        model,
		MessageCount: messageCount,
		ToolCount:    toolCount,
	}
	for _, h := range entries {
		if !hookMatches(h, "preLLM", "") {
			continue
		}
		res, err := s.runHook(h, payload)
		if err != nil {
			return "HOOK_FAILED", fmt.Sprintf("preLLM hook failed: %v", err)
		}
		if res.ExitCode != 0 {
			out := strings.TrimSpace(res.Output)
			if out == "" {
				out = fmt.Sprintf("hook exited with code %d", res.ExitCode)
			}
			return "HOOK_BLOCKED", fmt.Sprintf("preLLM hook blocked request: %s", out)
		}
	}
	return "", ""
}

// runPostLLMHooks executes postLLM hooks after a model request completes.
// Hook failures and non-zero exits never affect the model result.
func (s *Server) runPostLLMHooks(sessionID string, rr routedStreamResult, requestedModel, effectID string) {
	entries := loadHooks(s.hooksWorkspaceRoot())
	if len(entries) == 0 {
		return
	}
	ok := rr.OK
	payload := hookPayload{
		Event:        "postLLM",
		SessionID:    sessionID,
		EffectID:     effectID,
		Model:        requestedModel,
		UsedModel:    rr.UsedModel,
		FinishReason: rr.FinishReason,
		FailureCode:  rr.FailureCode,
		InputTokens:  rr.PromptTokens,
		OutputTokens: rr.OutputTokens,
		CacheRead:    rr.CacheRead,
		CacheWrite:   rr.CacheWrite,
		DurationMs:   rr.DurationMs,
		OK:           &ok,
	}
	for _, h := range entries {
		if !hookMatches(h, "postLLM", "") {
			continue
		}
		_, _ = s.runHook(h, payload)
	}
}

func (s *Server) noteClaimedInput(sourceKind string) {
	s.mu.Lock()
	s.turnSourceKind = sourceKind
	s.mu.Unlock()
}

func (s *Server) currentTurnSourceKind() string {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.turnSourceKind
}

func (s *Server) allowStopContinuation(stopHookActive bool) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	if !stopHookActive {
		s.stopHookStreak = 0
	}
	if s.stopHookStreak >= maxStopHookContinuations {
		return false
	}
	s.stopHookStreak++
	return true
}

func (s *Server) resetStopContinuation() {
	s.mu.Lock()
	s.stopHookStreak = 0
	s.mu.Unlock()
}

func turnUint64(v any) uint64 {
	switch n := v.(type) {
	case float64:
		if n < 0 {
			return 0
		}
		return uint64(n)
	case int:
		if n < 0 {
			return 0
		}
		return uint64(n)
	case int64:
		if n < 0 {
			return 0
		}
		return uint64(n)
	case uint64:
		return n
	case json.Number:
		parsed, err := n.Int64()
		if err != nil || parsed < 0 {
			return 0
		}
		return uint64(parsed)
	}
	return 0
}
