package ehabi

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path"
	"path/filepath"
	"strings"
	"sync"

	"ruyi.local/host/adapter"
	"ruyi.local/host/eventstore"
	"ruyi.local/host/extensions"
	"ruyi.local/host/provider"
	"ruyi.local/host/snapshot"
)

// SubagentWorktreeManager is the minimal subset of *snapshot.ShadowGit needed
// for isolated parallel subagent worktrees. Using this interface lets httpapi
// pass its SnapshotService without importing the snapshot package (guard A2).
type SubagentWorktreeManager interface {
	AddSubagentWorktree(sessionID, subID, repoRoot string) (snapshot.WorktreeStatus, error)
	CommitAndMergeSubagentWorktree(sessionID, subID, message string, removeAfter bool) (snapshot.GitMergeResult, error)
	RemoveSubagentWorktree(sessionID, subID string, force bool) error
}

const (
	defaultSubagentMaxSteps    = 8
	maxSubagentMaxSteps        = 16
	defaultSubagentConcurrency = 4
	maxSubagentConcurrency     = 8
)

// SubagentTask describes one child subagent task in a parallel batch.
type SubagentTask struct {
	ID       string `json:"id"`
	Task     string `json:"task"`
	Mode     string `json:"mode,omitempty"`     // "read" (default) | "write"
	MaxSteps int    `json:"maxSteps,omitempty"` // 1..16, default 8
	// Agent optionally references a subagent manifest id from
	// ~/.ruyi/subagents or <workspace>/.ruyi/subagents.
	Agent string `json:"agent,omitempty"`
}

// SubagentUsage aggregates token counts across a child subagent's LLM steps.
type SubagentUsage struct {
	InputTokens      int `json:"inputTokens"`
	OutputTokens     int `json:"outputTokens"`
	CacheReadTokens  int `json:"cacheReadTokens"`
	CacheWriteTokens int `json:"cacheWriteTokens"`
}

// SubagentTaskResult captures the outcome of one child task.
type SubagentTaskResult struct {
	ID                string        `json:"id"`
	Agent             string        `json:"agent,omitempty"`
	Mode              string        `json:"mode"`
	OK                bool          `json:"ok"`
	Code              string        `json:"code,omitempty"`
	Text              string        `json:"text"`
	Wrote             bool          `json:"wrote"`
	WorktreePath      string        `json:"worktreePath,omitempty"`
	Branch            string        `json:"branch,omitempty"`
	Merged            bool          `json:"merged,omitempty"`
	MergeCommit       string        `json:"mergeCommit,omitempty"`
	CleanedUp         bool          `json:"cleanedUp,omitempty"`
	Error             string        `json:"error,omitempty"`
	Steps             int           `json:"steps,omitempty"`
	DurationMs        int64         `json:"durationMs,omitempty"`
	UsedModel         string        `json:"usedModel,omitempty"`
	FallbackFrom      string        `json:"fallbackFrom,omitempty"`
	Usage             SubagentUsage `json:"usage,omitempty"`
	TranscriptBlobRef string        `json:"transcriptBlobRef,omitempty"`
}

type subagentLoopTelemetry struct {
	steps        int
	durationMs   int64
	usedModel    string
	fallbackFrom string
	usage        SubagentUsage
	transcript   []adapter.Message
}

// ParallelSubagentsRequest configures a parallel batch of subagent tasks.
type ParallelSubagentsRequest struct {
	Model          string         `json:"model,omitempty"`
	ThinkingMode   string         `json:"thinkingMode,omitempty"`
	MaxConcurrency int            `json:"maxConcurrency,omitempty"`
	Merge          bool           `json:"merge,omitempty"`
	Tasks          []SubagentTask `json:"tasks"`
	// ApproveFunc optionally resolves write approval prompts when inherited
	// policy requires ask. When nil, unapproved writes return APPROVAL_REQUIRED.
	ApproveFunc func(ctx context.Context, taskID, action, relPath string) bool `json:"-"`
}

// ParallelSubagentsResponse aggregates the outcomes of all child tasks in order.
type ParallelSubagentsResponse struct {
	Results []SubagentTaskResult `json:"results"`
}

// RunParallelSubagents executes read and write subagent tasks concurrently.
// Write-mode tasks receive isolated git worktrees (branches under the host
// worktree root), inherit the parent session's preset, approval mode, and
// saved rules, merge back sequentially on success when req.Merge is true, and
// always clean up their worktrees on failure or cancellation.
func (s *Server) RunParallelSubagents(ctx context.Context, sessionID string, req ParallelSubagentsRequest) (ParallelSubagentsResponse, error) {
	if len(req.Tasks) == 0 {
		return ParallelSubagentsResponse{Results: []SubagentTaskResult{}}, nil
	}
	if s.providers == nil {
		return ParallelSubagentsResponse{}, errors.New("provider registry not configured")
	}
	if len(s.roots) == 0 {
		return ParallelSubagentsResponse{}, errors.New("workspace root not configured")
	}
	repoRoot := s.roots[0]

	modelRef := strings.TrimSpace(req.Model)
	if modelRef == "" {
		modelRef = s.providers.DefaultModel()
	}
	thinkingMode := strings.TrimSpace(req.ThinkingMode)
	if thinkingMode == "" {
		thinkingMode = "off"
	}

	_, preset, approval, savedRules := s.foldedPolicy(sessionID)

	concurrency := req.MaxConcurrency
	if concurrency <= 0 {
		concurrency = defaultSubagentConcurrency
	}
	if concurrency > maxSubagentConcurrency {
		concurrency = maxSubagentConcurrency
	}
	if concurrency > len(req.Tasks) {
		concurrency = len(req.Tasks)
	}

	results := make([]SubagentTaskResult, len(req.Tasks))
	sem := make(chan struct{}, concurrency)
	var wg sync.WaitGroup

	runCfg := subagentRunConfig{
		sessionID:    sessionID,
		repoRoot:     repoRoot,
		modelRef:     modelRef,
		thinkingMode: thinkingMode,
		preset:       preset,
		merge:        req.Merge,
		agents:       s.loadSubagentSpecs(repoRoot),
		policy: subagentPolicyContext{
			approval:   approval,
			savedRules: savedRules,
			approveFn:  req.ApproveFunc,
		},
	}

	for i, task := range req.Tasks {
		i := i
		task := task
		wg.Add(1)
		go func() {
			defer wg.Done()
			select {
			case sem <- struct{}{}:
				defer func() { <-sem }()
			case <-ctx.Done():
				results[i] = SubagentTaskResult{
					ID:    task.ID,
					Mode:  normalizeSubagentMode(task.Mode),
					OK:    false,
					Code:  "CANCELLED",
					Error: "canceled before start",
				}
				return
			}
			results[i] = s.runOneIsolatedSubagent(ctx, runCfg, task)
		}()
	}
	wg.Wait()
	return ParallelSubagentsResponse{Results: results}, nil
}

func normalizeSubagentMode(raw string) string {
	if strings.EqualFold(strings.TrimSpace(raw), "write") {
		return "write"
	}
	return "read"
}

type subagentPolicyContext struct {
	approval   string
	savedRules []PolicyRule
	approveFn  func(context.Context, string, string, string) bool
}

type subagentRunConfig struct {
	sessionID    string
	repoRoot     string
	modelRef     string
	thinkingMode string
	preset       string
	merge        bool
	agents       map[string]extensions.SubagentSpec
	policy       subagentPolicyContext
}

func (s *Server) loadSubagentSpecs(repoRoot string) map[string]extensions.SubagentSpec {
	dirs := make([]string, 0, 2)
	if home := provider.RuyiHome(os.Getenv); home != "" {
		dirs = append(dirs, filepath.Join(home, "subagents"))
	}
	if strings.TrimSpace(repoRoot) != "" {
		dirs = append(dirs, filepath.Join(repoRoot, ".ruyi", "subagents"))
	}
	out := make(map[string]extensions.SubagentSpec)
	for _, spec := range extensions.LoadSubagentsFromDirs(dirs) {
		out[spec.ID] = spec
	}
	return out
}

func (s *Server) runOneIsolatedSubagent(ctx context.Context, cfg subagentRunConfig, task SubagentTask) (res SubagentTaskResult) {
	mode := normalizeSubagentMode(task.Mode)
	res = SubagentTaskResult{
		ID:   task.ID,
		Mode: mode,
	}
	agentID := strings.TrimSpace(task.Agent)
	var spec *extensions.SubagentSpec
	if agentID != "" {
		found, ok := cfg.agents[agentID]
		if !ok {
			res.Code = "AGENT_NOT_FOUND"
			res.Error = fmt.Sprintf("subagent manifest %q not found", agentID)
			return res
		}
		spec = &found
		res.Agent = agentID
		if spec.ReadOnly {
			if mode == "write" {
				res.Code = "CAPABILITY_DENIED"
				res.Error = fmt.Sprintf("readonly subagent manifest %q cannot run in write mode", agentID)
				return res
			}
			mode = "read"
			res.Mode = mode
		}
	}
	taskText := strings.TrimSpace(task.Task)
	if taskText == "" {
		res.Code = "INVALID_TASK"
		res.Error = "task must not be empty"
		return res
	}
	maxSteps := task.MaxSteps
	if spec != nil && spec.MaxSteps > 0 && (maxSteps <= 0 || maxSteps > spec.MaxSteps) {
		maxSteps = spec.MaxSteps
	}
	if maxSteps <= 0 {
		maxSteps = defaultSubagentMaxSteps
	}
	if maxSteps > maxSubagentMaxSteps {
		maxSteps = maxSubagentMaxSteps
	}
	modelRef := cfg.modelRef
	systemPrompt := ""
	var allowedTools []string
	if spec != nil {
		if strings.TrimSpace(spec.Model) != "" {
			modelRef = strings.TrimSpace(spec.Model)
		}
		systemPrompt = spec.SystemPrompt
		allowedTools = spec.AllowedTools
	}

	// Enforce parent plan preset: write-mode subagents are denied immediately.
	if mode == "write" && strings.EqualFold(strings.TrimSpace(cfg.preset), "plan") {
		res.Code = "CAPABILITY_DENIED"
		res.Error = "write-mode subagent is denied while session preset is plan"
		return res
	}

	childRoot := cfg.repoRoot
	hasWorktree := false
	if mode == "write" {
		if s.snapshots == nil {
			res.Code = "WORKTREE_UNAVAILABLE"
			res.Error = "snapshot/worktree manager is not configured"
			return res
		}
		wt, err := s.snapshots.AddSubagentWorktree(cfg.sessionID, task.ID, cfg.repoRoot)
		if err != nil {
			res.Code = "WORKTREE_CREATE_FAILED"
			res.Error = err.Error()
			return res
		}
		hasWorktree = true
		childRoot = wt.Path
		res.WorktreePath = wt.Path
		res.Branch = wt.Branch
	}

	cleanupWorktree := func() {
		if hasWorktree && !res.CleanedUp {
			if err := s.snapshots.RemoveSubagentWorktree(cfg.sessionID, task.ID, true); err == nil {
				res.CleanedUp = true
			}
		}
	}
	var transcript []adapter.Message
	defer func() {
		if !res.OK {
			cleanupWorktree()
		}
		s.spillSubagentTranscript(&res, transcript)
		s.recordSubagentCompletedEvent(cfg.sessionID, &res)
	}()

	// Run child LLM loop scoped to childRoot.
	summary, wrote, tel, errCode, err := s.execSubagentLoop(ctx, subagentLoopConfig{
		sessionID:    cfg.sessionID,
		childRoot:    childRoot,
		modelRef:     modelRef,
		thinkingMode: cfg.thinkingMode,
		mode:         mode,
		taskID:       task.ID,
		taskText:     taskText,
		maxSteps:     maxSteps,
		systemPrompt: systemPrompt,
		allowedTools: allowedTools,
		policy:       cfg.policy,
	})
	res.Wrote = wrote
	res.Steps = tel.steps
	res.DurationMs = tel.durationMs
	res.UsedModel = tel.usedModel
	res.FallbackFrom = tel.fallbackFrom
	res.Usage = tel.usage
	transcript = tel.transcript
	if err != nil {
		res.Code = errCode
		if res.Code == "" {
			res.Code = "SUBAGENT_FAILED"
		}
		res.Error = err.Error()
		return res
	}
	res.Text = summary

	if mode == "write" && hasWorktree && cfg.merge {
		if wrote {
			s.subagentMergeMu.Lock()
			mergeRes, mErr := s.snapshots.CommitAndMergeSubagentWorktree(cfg.sessionID, task.ID, fmt.Sprintf("subagent(%s): %s", task.ID, truncateLine(taskText, 64)), true)
			s.subagentMergeMu.Unlock()
			if mErr != nil {
				res.Code = "WORKTREE_MERGE_FAILED"
				res.Error = mErr.Error()
				return res
			}
			res.Merged = mergeRes.Merged
			res.MergeCommit = mergeRes.Commit
			res.CleanedUp = true
		} else {
			cleanupWorktree()
		}
	}

	res.OK = true
	return res
}

type subagentLoopConfig struct {
	sessionID    string
	childRoot    string
	modelRef     string
	thinkingMode string
	mode         string
	taskID       string
	taskText     string
	maxSteps     int
	systemPrompt string
	allowedTools []string
	policy       subagentPolicyContext
}

func (s *Server) execSubagentLoop(ctx context.Context, cfg subagentLoopConfig) (summary string, wrote bool, tel subagentLoopTelemetry, errCode string, err error) {
	sysPrompt := "You are a read-only research subagent. Use read and list_dir to investigate the workspace and finish with a concise summary."
	if cfg.mode == "write" {
		sysPrompt = "You are an isolated workspace subagent with write access in your own git worktree. Use read, list_dir, write, and edit to complete the task. Always read a file before editing it. Finish with a concise summary of changes."
	}
	if strings.TrimSpace(cfg.systemPrompt) != "" {
		sysPrompt = strings.TrimSpace(cfg.systemPrompt)
	}

	tools := subagentToolSchemas(cfg.mode)
	if len(cfg.allowedTools) > 0 {
		tools = filterSubagentTools(tools, cfg.allowedTools)
	}
	messages := []adapter.Message{
		{Role: "system", Content: sysPrompt},
		{Role: "user", Content: cfg.taskText},
	}
	defer func() {
		tel.transcript = messages
	}()
	observed := map[string]bool{}
	promptCacheKey := "ruyi-" + cfg.sessionID + "-sub-" + cfg.taskID

	for step := 1; step <= cfg.maxSteps; step++ {
		if ctx.Err() != nil {
			return "", wrote, tel, "CANCELLED", ctx.Err()
		}
		rr := s.streamWithRouting(ctx, routedStreamRequest{
			PrimaryRef:     cfg.modelRef,
			PromptCacheKey: promptCacheKey,
			ThinkingMode:   cfg.thinkingMode,
			Messages:       messages,
			Tools:          tools,
			HookSessionID:  cfg.sessionID,
			HookEffectID:   fmt.Sprintf("subagent-%s-step-%d", cfg.taskID, step),
		})
		tel.steps = step
		tel.durationMs += rr.DurationMs
		tel.usage.InputTokens += rr.PromptTokens
		tel.usage.OutputTokens += rr.OutputTokens
		tel.usage.CacheReadTokens += rr.CacheRead
		tel.usage.CacheWriteTokens += rr.CacheWrite
		if rr.UsedModel != "" {
			tel.usedModel = rr.UsedModel
		}
		if rr.FallbackFrom != "" {
			tel.fallbackFrom = rr.FallbackFrom
		}
		if !rr.OK {
			if rr.Cancelled || errors.Is(ctx.Err(), context.Canceled) {
				return "", wrote, tel, "CANCELLED", errors.New("request canceled")
			}
			code := rr.FailureCode
			if code == "" {
				code = "TRANSPORT"
			}
			msg := rr.FailureMsg
			if msg == "" {
				msg = "subagent model call failed"
			}
			return "", wrote, tel, code, errors.New(msg)
		}
		if len(rr.ToolCalls) == 0 {
			if rr.FinishReason == "stop" {
				return strings.TrimSpace(rr.Text), wrote, tel, "", nil
			}
			return "", wrote, tel, "SUBAGENT_FAILED", fmt.Errorf("subagent ended with finish_reason=%s", rr.FinishReason)
		}

		// Record assistant message with tool calls.
		var adapterCalls []adapter.ToolCall
		for _, tc := range rr.ToolCalls {
			var c adapter.ToolCall
			c.ID = tc.ID
			c.Type = "function"
			c.Function.Name = tc.Name
			c.Function.Arguments = tc.ArgumentsRaw
			adapterCalls = append(adapterCalls, c)
		}
		messages = append(messages, adapter.Message{
			Role:      "assistant",
			Content:   rr.Text,
			ToolCalls: adapterCalls,
		})

		// Execute each tool call strictly inside childRoot.
		toolEnv := subagentToolEnv{
			childRoot: cfg.childRoot,
			mode:      cfg.mode,
			taskID:    cfg.taskID,
			policy:    cfg.policy,
			observed:  observed,
			allowed:   cfg.allowedTools,
		}
		for _, tc := range rr.ToolCalls {
			out, didWrite := execSubagentChildTool(ctx, toolEnv, tc.Name, tc.ArgumentsRaw)
			if didWrite {
				wrote = true
			}
			messages = append(messages, adapter.Message{
				Role:       "tool",
				ToolCallID: tc.ID,
				Content:    out,
			})
		}
	}
	return "", wrote, tel, "SUBAGENT_STEP_LIMIT", fmt.Errorf("subagent reached maxSteps (%d)", cfg.maxSteps)
}

// spillSubagentTranscript is best-effort so audit persistence never masks the subagent outcome.
func (s *Server) spillSubagentTranscript(res *SubagentTaskResult, transcript []adapter.Message) {
	if s.blobs == nil || len(transcript) == 0 || res.TranscriptBlobRef != "" {
		return
	}
	raw, err := json.Marshal(transcript)
	if err != nil {
		return
	}
	rec, err := s.blobs.Put(raw, "subagent-transcript")
	if err != nil {
		return
	}
	res.TranscriptBlobRef = rec.Hash
}

// recordSubagentCompletedEvent is best-effort so audit persistence never masks the subagent outcome.
func (s *Server) recordSubagentCompletedEvent(sessionID string, res *SubagentTaskResult) {
	if s.store == nil || sessionID == "" || res == nil {
		return
	}
	data := map[string]any{
		"taskId":     res.ID,
		"mode":       res.Mode,
		"ok":         res.OK,
		"code":       res.Code,
		"steps":      res.Steps,
		"wrote":      res.Wrote,
		"merged":     res.Merged,
		"durationMs": res.DurationMs,
	}
	if res.Agent != "" {
		data["agent"] = res.Agent
	}
	if res.MergeCommit != "" {
		data["mergeCommit"] = res.MergeCommit
	}
	if res.UsedModel != "" {
		data["usedModel"] = res.UsedModel
	}
	if res.FallbackFrom != "" {
		data["fallbackFrom"] = res.FallbackFrom
	}
	if res.Usage.InputTokens > 0 || res.Usage.OutputTokens > 0 || res.Usage.CacheReadTokens > 0 || res.Usage.CacheWriteTokens > 0 {
		data["usage"] = map[string]any{
			"inputTokens":      res.Usage.InputTokens,
			"outputTokens":     res.Usage.OutputTokens,
			"cacheReadTokens":  res.Usage.CacheReadTokens,
			"cacheWriteTokens": res.Usage.CacheWriteTokens,
		}
	}
	if res.TranscriptBlobRef != "" {
		data["transcriptBlobRef"] = res.TranscriptBlobRef
	}
	appended, err := s.store.Append(sessionID, []eventstore.EventInput{{
		Type: "subagent/completed",
		Data: data,
	}})
	if err == nil && len(appended) > 0 && res.TranscriptBlobRef != "" && s.blobs != nil {
		var sz int64
		if info, statErr := os.Stat(s.blobs.PathFor(res.TranscriptBlobRef)); statErr == nil {
			sz = info.Size()
		}
		_ = s.store.RecordBlobRef(sessionID, appended[0].Seq, res.TranscriptBlobRef, sz, "subagent-transcript")
	}
}

type subagentToolEnv struct {
	childRoot string
	mode      string
	taskID    string
	policy    subagentPolicyContext
	observed  map[string]bool
	allowed   []string
}

func execSubagentChildTool(ctx context.Context, env subagentToolEnv, name, rawArgs string) (output string, wrote bool) {
	if len(env.allowed) > 0 && !subagentToolAllowed(env.allowed, name) {
		return fmt.Sprintf("CAPABILITY_DENIED: tool %s is not allowed by agent manifest", name), false
	}
	switch name {
	case "read":
		var a struct {
			Path string `json:"path"`
		}
		if err := json.Unmarshal([]byte(rawArgs), &a); err != nil || strings.TrimSpace(a.Path) == "" {
			return "INVALID_ARGS: read requires path", false
		}
		full, rel, err := resolveSubagentPath(env.childRoot, a.Path)
		if err != nil {
			return "PATH_DENIED: " + err.Error(), false
		}
		data, err := os.ReadFile(full)
		if err != nil {
			return "READ_ERROR: " + err.Error(), false
		}
		env.observed[rel] = true
		return string(data), false

	case "list_dir":
		var a struct {
			Path string `json:"path"`
		}
		_ = json.Unmarshal([]byte(rawArgs), &a)
		target := a.Path
		if strings.TrimSpace(target) == "" {
			target = "."
		}
		full, _, err := resolveSubagentPath(env.childRoot, target)
		if err != nil {
			return "PATH_DENIED: " + err.Error(), false
		}
		entries, err := os.ReadDir(full)
		if err != nil {
			return "LIST_ERROR: " + err.Error(), false
		}
		var names []string
		for _, e := range entries {
			n := e.Name()
			if e.IsDir() {
				n += "/"
			}
			names = append(names, n)
		}
		return strings.Join(names, "\n"), false

	case "write":
		if env.mode != "write" {
			return "CAPABILITY_DENIED: write is not allowed in read-only subagent", false
		}
		var a struct {
			Path    string `json:"path"`
			Content string `json:"content"`
		}
		if err := json.Unmarshal([]byte(rawArgs), &a); err != nil || strings.TrimSpace(a.Path) == "" {
			return "INVALID_ARGS: write requires path and content", false
		}
		full, rel, err := resolveSubagentPath(env.childRoot, a.Path)
		if err != nil {
			return "PATH_DENIED: " + err.Error(), false
		}
		if !subagentWriteAllowed(ctx, env.taskID, env.policy, "write", rel) {
			return "APPROVAL_REQUIRED: write to " + rel + " denied by inherited session policy", false
		}
		if err := os.MkdirAll(filepath.Dir(full), 0o755); err != nil {
			return "WRITE_ERROR: " + err.Error(), false
		}
		if err := os.WriteFile(full, []byte(a.Content), 0o644); err != nil {
			return "WRITE_ERROR: " + err.Error(), false
		}
		env.observed[rel] = true
		return fmt.Sprintf("wrote %s (%d bytes)", rel, len(a.Content)), true

	case "edit":
		if env.mode != "write" {
			return "CAPABILITY_DENIED: edit is not allowed in read-only subagent", false
		}
		var a struct {
			Path      string `json:"path"`
			OldString string `json:"oldString"`
			NewString string `json:"newString"`
		}
		if err := json.Unmarshal([]byte(rawArgs), &a); err != nil || strings.TrimSpace(a.Path) == "" {
			return "INVALID_ARGS: edit requires path, oldString, newString", false
		}
		full, rel, err := resolveSubagentPath(env.childRoot, a.Path)
		if err != nil {
			return "PATH_DENIED: " + err.Error(), false
		}
		if !env.observed[rel] {
			return "STALE_READ: read " + rel + " before editing it", false
		}
		if !subagentWriteAllowed(ctx, env.taskID, env.policy, "edit", rel) {
			return "APPROVAL_REQUIRED: edit to " + rel + " denied by inherited session policy", false
		}
		raw, err := os.ReadFile(full)
		if err != nil {
			return "EDIT_ERROR: " + err.Error(), false
		}
		src := string(raw)
		if !strings.Contains(src, a.OldString) {
			return "EDIT_ERROR: oldString not found in " + rel, false
		}
		updated := strings.Replace(src, a.OldString, a.NewString, 1)
		if err := os.WriteFile(full, []byte(updated), 0o644); err != nil {
			return "EDIT_ERROR: " + err.Error(), false
		}
		return fmt.Sprintf("edited %s (1 replacement)", rel), true

	default:
		return fmt.Sprintf("CAPABILITY_DENIED: tool %s is not allowed in %s-mode subagent", name, env.mode), false
	}
}

func subagentToolAllowed(allowed []string, name string) bool {
	for _, tool := range allowed {
		if tool == name {
			return true
		}
		if tool == "read" && name == "list_dir" {
			return true
		}
	}
	return false
}

func filterSubagentTools(schemas []adapter.ToolSchema, allowed []string) []adapter.ToolSchema {
	out := make([]adapter.ToolSchema, 0, len(schemas))
	for _, schema := range schemas {
		if subagentToolAllowed(allowed, schema.Function.Name) {
			out = append(out, schema)
		}
	}
	return out
}

func resolveSubagentPath(root, raw string) (fullPath, relPath string, err error) {
	cleaned := filepath.Clean(strings.TrimSpace(raw))
	if filepath.IsAbs(cleaned) {
		return "", "", errors.New("absolute paths are not allowed")
	}
	absRoot, err := filepath.Abs(root)
	if err != nil {
		return "", "", err
	}
	realRoot, err := filepath.EvalSymlinks(absRoot)
	if err != nil {
		return "", "", err
	}
	candidate := filepath.Join(realRoot, cleaned)
	rel, err := filepath.Rel(realRoot, candidate)
	if err != nil || rel == ".." || strings.HasPrefix(rel, ".."+string(filepath.Separator)) {
		return "", "", errors.New("path escapes subagent worktree")
	}
	if _, statErr := os.Lstat(candidate); statErr == nil {
		resolved, evalErr := filepath.EvalSymlinks(candidate)
		if evalErr != nil {
			return "", "", evalErr
		}
		rel2, rErr := filepath.Rel(realRoot, resolved)
		if rErr != nil || rel2 == ".." || strings.HasPrefix(rel2, ".."+string(filepath.Separator)) {
			return "", "", errors.New("symlink escapes subagent worktree")
		}
	}
	return candidate, filepath.ToSlash(rel), nil
}

// subagentWriteAllowed evaluates parent session approval policy and savedRules
// (decision priority: explicit deny rule > allow rule > session approval mode).
func subagentWriteAllowed(
	ctx context.Context,
	taskID string,
	policy subagentPolicyContext,
	action, relPath string,
) bool {
	matchedAllow := false
	matchedAsk := false
	for _, r := range policy.savedRules {
		if r.Action != "*" && !strings.EqualFold(r.Action, action) && !strings.EqualFold(r.Action, "fs.write") {
			continue
		}
		if !matchRuleResource(r.Resource, relPath) {
			continue
		}
		decision := strings.ToLower(strings.TrimSpace(r.Decision))
		if decision == "" {
			decision = "allow"
		}
		switch decision {
		case "deny":
			return false
		case "allow":
			matchedAllow = true
		case "ask":
			matchedAsk = true
		}
	}
	if matchedAsk {
		if policy.approveFn != nil {
			return policy.approveFn(ctx, taskID, action, relPath)
		}
		return false
	}
	if matchedAllow {
		return true
	}
	switch strings.ToLower(strings.TrimSpace(policy.approval)) {
	case "never", "auto", "allow", "allow_all", "allow-all":
		return true
	case "deny":
		return false
	default:
		if policy.approveFn != nil {
			return policy.approveFn(ctx, taskID, action, relPath)
		}
		return false
	}
}

func matchRuleResource(pattern, relPath string) bool {
	p := strings.TrimSpace(pattern)
	if p == "" || p == "*" {
		return true
	}
	if ok, _ := path.Match(p, relPath); ok {
		return true
	}
	if strings.HasSuffix(p, "/*") {
		prefix := strings.TrimSuffix(p, "*")
		return strings.HasPrefix(relPath, prefix)
	}
	return p == relPath
}

func subagentToolSchemas(mode string) []adapter.ToolSchema {
	mk := func(name, desc string, params map[string]any) adapter.ToolSchema {
		var s adapter.ToolSchema
		s.Type = "function"
		s.Function.Name = name
		s.Function.Description = desc
		s.Function.Parameters = params
		return s
	}
	schemas := []adapter.ToolSchema{
		mk("read", "Read a UTF-8 file in the worktree", map[string]any{
			"type":       "object",
			"properties": map[string]any{"path": map[string]any{"type": "string"}},
			"required":   []string{"path"},
		}),
		mk("list_dir", "List directory entries in the worktree", map[string]any{
			"type":       "object",
			"properties": map[string]any{"path": map[string]any{"type": "string"}},
		}),
	}
	if mode == "write" {
		schemas = append(schemas,
			mk("write", "Write a UTF-8 file in the worktree", map[string]any{
				"type": "object",
				"properties": map[string]any{
					"path":    map[string]any{"type": "string"},
					"content": map[string]any{"type": "string"},
				},
				"required": []string{"path", "content"},
			}),
			mk("edit", "Replace text in a file (read first)", map[string]any{
				"type": "object",
				"properties": map[string]any{
					"path":      map[string]any{"type": "string"},
					"oldString": map[string]any{"type": "string"},
					"newString": map[string]any{"type": "string"},
				},
				"required": []string{"path", "oldString", "newString"},
			}),
		)
	}
	return schemas
}

func truncateLine(s string, maxLen int) string {
	s = strings.Join(strings.Fields(s), " ")
	if len(s) > maxLen {
		return s[:maxLen]
	}
	return s
}

func (s *Server) handleSubagentParallel(ctx context.Context, id, rawParams json.RawMessage, sessionID string) *rpcResponse {
	key := effectFixtureKey("subagent.parallel", rawParams)
	if s.mode == ModeReplay {
		if rec, ok := s.fixtures.GetEffect(key); ok {
			return okResp(id, rec)
		}
		return okResp(id, map[string]any{
			"ok":    false,
			"error": map[string]string{"code": "REPLAY_MISMATCH", "message": "no recorded subagent.parallel outcome"},
		})
	}
	var req ParallelSubagentsRequest
	if err := json.Unmarshal(rawParams, &req); err != nil {
		return errResp(id, -32602, "invalid subagent.parallel params", nil)
	}
	if len(req.Tasks) == 0 {
		return errResp(id, -32602, "subagent.parallel requires non-empty tasks", nil)
	}
	if len(req.Tasks) > 16 {
		return errResp(id, -32602, "subagent.parallel accepts at most 16 tasks", nil)
	}
	if s.mode == ModeDryRun {
		results := make([]SubagentTaskResult, len(req.Tasks))
		for i, task := range req.Tasks {
			results[i] = SubagentTaskResult{
				ID:   task.ID,
				Mode: normalizeSubagentMode(task.Mode),
				OK:   true,
				Text: "simulated subagent output",
			}
		}
		sim := map[string]any{"results": results, "simulated": true}
		s.fixtures.RecordEffect(key, sim)
		return okResp(id, sim)
	}
	res, err := s.RunParallelSubagents(ctx, sessionID, req)
	if err != nil {
		return errResp(id, -32000, err.Error(), nil)
	}
	s.fixtures.RecordEffect(key, res)
	return okResp(id, res)
}

// RunParallelSubagentsWithWorktrees executes RunParallelSubagents using a
// caller-supplied worktree manager (such as *snapshot.ShadowGit) without
// requiring the caller package to import snapshot directly.
func RunParallelSubagentsWithWorktrees(
	ctx context.Context,
	store *eventstore.Store,
	providers *provider.Registry,
	wtManager SubagentWorktreeManager,
	workspaceRoots []string,
	sessionID string,
	req ParallelSubagentsRequest,
) (ParallelSubagentsResponse, error) {
	sg, _ := wtManager.(*snapshot.ShadowGit)
	runner := NewServer(Options{
		Store:          store,
		Providers:      providers,
		Snapshots:      sg,
		WorkspaceRoots: workspaceRoots,
	})
	return runner.RunParallelSubagents(ctx, sessionID, req)
}
