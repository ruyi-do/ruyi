package ehabi

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"syscall"
	"time"

	"ruyi.local/host/blob"
	"ruyi.local/host/capability"
	"ruyi.local/host/eventstore"
	"ruyi.local/host/executil"
	"ruyi.local/host/jobs"
	"ruyi.local/host/workspace"
)

// MaxFsReadBytes bounds single fs.read responses to keep memory and EHABI frames bounded (§12.4).
const MaxFsReadBytes = 2 * 1024 * 1024

// probeOp extracts the optional multiplexed op field. Invalid JSON is handled
// by the caller's typed Unmarshal so error formatting stays in one place.
func probeOp(rawParams json.RawMessage) string {
	var opProbe struct {
		Op string `json:"op"`
	}
	_ = json.Unmarshal(rawParams, &opProbe)
	return opProbe.Op
}

func fsErrResp(id json.RawMessage, code, msg string) *rpcResponse {
	return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": code, "message": msg}})
}

// capabilityErrorMessage returns the CheckError detail without duplicating the
// error code prefix that callers already attach in the RPC error envelope.
func capabilityErrorMessage(err error) string {
	var ce *capability.CheckError
	if errors.As(err, &ce) {
		return ce.Message
	}
	return err.Error()
}

func shellErrResp(id json.RawMessage, code, msg string) *rpcResponse {
	return okResp(id, map[string]any{
		"ok": false, "exitCode": -1, "timedOut": false, "stdout": "", "stderr": msg, "truncated": false,
		"error": map[string]string{"code": code, "message": msg},
	})
}

func (s *Server) appendFsObserved(sessionID, resolved, contentHash string, size int, mtimeNs int64, callID string, tok *capability.Token) {
	if s.store == nil || sessionID == "" {
		return
	}
	obs := map[string]any{
		"path":        resolved,
		"contentHash": contentHash,
		"size":        size,
	}
	if mtimeNs > 0 {
		obs["mtimeNs"] = mtimeNs
	}
	if callID != "" {
		obs["callId"] = callID
	}
	if tok != nil && tok.Turn > 0 {
		obs["turn"] = tok.Turn
	}
	_, _ = s.store.Append(sessionID, []eventstore.EventInput{
		{Type: "fs/observed", Data: obs},
	})
}

func (s *Server) handleFsRead(id, rawParams json.RawMessage, sessionID string) *rpcResponse {
	key := effectFixtureKey("fs.read", rawParams)
	if s.mode == ModeReplay {
		if rec, ok := s.fixtures.GetEffect(key); ok {
			return okResp(id, rec)
		}
		return fsErrResp(id, "REPLAY_MISMATCH", "no recorded fs.read outcome")
	}
	// list_dir / glob / grep are read-only search ops multiplexed over fs.read
	// (the EHABI method count stays at 20). They carry op != "" / "read".
	op := probeOp(rawParams)
	switch op {
	case "list_dir", "glob", "grep":
		return s.handleFsSearch(id, rawParams, sessionID, key)
	case "webfetch":
		return s.handleWebFetch(id, rawParams, sessionID, key)
	case "websearch":
		return s.handleWebSearch(id, rawParams, sessionID, key)
	case "skill":
		return s.handleFsSkill(id, rawParams, sessionID, key)
	case "notebook":
		return s.handleNotebookRead(id, rawParams, sessionID, key)
	case "", "read":
	default:
		return fsErrResp(id, "INVALID_ARGS", "unsupported fs.read op: "+op)
	}
	var p fsReadParams
	if err := json.Unmarshal(rawParams, &p); err != nil || p.Path == "" {
		return errResp(id, -32602, "fs.read requires path", nil)
	}
	if strings.HasPrefix(p.Path, BlobHandlePrefix) {
		return s.handleFsReadBlob(id, sessionID, key, p)
	}
	resolved, err := workspace.ResolvePath(s.roots, p.Path, false)
	if err != nil {
		code := "PATH_DENIED"
		if errors.Is(err, workspace.ErrNotFound) {
			code = "NOT_FOUND"
		}
		return fsErrResp(id, code, err.Error())
	}
	digest, _, _, _ := s.foldedPolicy(sessionID)
	if err := s.verifier.VerifyAndConsume(capability.Expectation{
		SessionID: sessionID, EffectKind: "FsRead", Op: "read", Resource: resolved, Write: false, PolicyDigest: digest,
	}, p.Token); err != nil {
		return fsErrResp(id, "CAPABILITY_DENIED", capabilityErrorMessage(err))
	}
	if p.CallID != "" {
		if code, msg := s.runPreToolHooks(sessionID, "read", resolved, ""); code != "" {
			return fsErrResp(id, code, msg)
		}
	}
	info, err := os.Stat(resolved)
	if err != nil {
		return fsErrResp(id, "NOT_FOUND", err.Error())
	}
	isPDF := !info.IsDir() && strings.EqualFold(filepath.Ext(resolved), ".pdf")
	if isPDF && info.Size() > MaxPDFFileBytes {
		return fsErrResp(id, "PDF_TOO_LARGE", fmt.Sprintf("PDF file size %d exceeds limit %d bytes", info.Size(), MaxPDFFileBytes))
	}
	if !isPDF && !info.IsDir() && info.Size() > MaxFsReadBytes {
		return fsErrResp(id, "FILE_TOO_LARGE", fmt.Sprintf("file size %d exceeds read limit %d bytes", info.Size(), MaxFsReadBytes))
	}
	data, err := os.ReadFile(resolved)
	if err != nil {
		return fsErrResp(id, "NOT_FOUND", err.Error())
	}
	if isPDF {
		resp := s.handleFsReadPDF(id, sessionID, key, resolved, data, info, p)
		if p.CallID != "" {
			resp = s.withPostToolHook(resp, sessionID, "read", resolved)
		}
		return resp
	}
	contentHash := workspace.SHA256Bytes(data)
	// Model reads (callId present) record fs/observed for read-before-edit freshness.
	// Internal recovery pre-reads omit callId and hook-only subagent reads set
	// noObserve, so neither satisfies the parent session's read-before-edit check.
	if p.CallID != "" && !p.NoObserve {
		s.appendFsObserved(sessionID, resolved, contentHash, len(data), info.ModTime().UnixNano(), p.CallID, p.Token)
	}
	outContent := string(data)
	ranged := false
	rangeOffset := int64(0)
	rangeTruncated := false
	if p.Offset > 0 || p.Limit > 0 {
		ranged = true
		start := p.Offset
		if start < 0 {
			start = 0
		}
		if start > int64(len(data)) {
			start = int64(len(data))
		}
		end := int64(len(data))
		if p.Limit > 0 && start+p.Limit < end {
			end = start + p.Limit
		}
		outContent = string(data[start:end])
		rangeOffset = start
		rangeTruncated = end < int64(len(data))
	}
	spilled := false
	blobHash := ""
	// Only spill observing model reads; hook-only subagent reads keep plain content.
	if p.CallID != "" && !p.NoObserve && s.blobs != nil {
		sr := MaybeSpill(s.blobs, outContent, "fs-read")
		outContent = sr.Content
		spilled = sr.Spilled
		blobHash = sr.BlobHash
	}
	// Path-scoped project rules ride along with normal file reads. The footer
	// never changes size/contentHash, which always describe the original file.
	if footer := pathRulesFooterForFile(resolved, s.roots); footer != "" {
		outContent += footer
	}
	res := map[string]any{"ok": true, "path": resolved, "content": outContent, "size": len(data), "contentHash": contentHash}
	if ranged {
		res["offset"] = rangeOffset
		res["limit"] = p.Limit
		res["truncated"] = rangeTruncated
	}
	if spilled {
		res["spilled"] = true
		res["blobHandle"] = BlobHandlePrefix + blobHash
	}
	if s.mode == ModeDryRun {
		res["simulated"] = true
	}
	if p.CallID != "" {
		if out := s.runPostToolHooks(sessionID, "read", resolved, ""); out != "" {
			res["hookOutput"] = out
		}
	}
	s.fixtures.RecordEffect(key, res)
	return okResp(id, res)
}

type fsReadParams struct {
	Path      string            `json:"path"`
	CallID    string            `json:"callId"`
	NoObserve bool              `json:"noObserve"`
	Offset    int64             `json:"offset"`
	Limit     int64             `json:"limit"`
	Token     *capability.Token `json:"token"`
}

func (s *Server) handleFsReadBlob(id json.RawMessage, sessionID, key string, p fsReadParams) *rpcResponse {
	hash := strings.TrimPrefix(p.Path, BlobHandlePrefix)
	if !blob.IsValidHash(hash) {
		return fsErrResp(id, "INVALID_HANDLE", "invalid blob handle")
	}
	digest, _, _, _ := s.foldedPolicy(sessionID)
	if err := s.verifier.VerifyAndConsume(capability.Expectation{
		SessionID: sessionID, EffectKind: "FsRead", Op: "read", Resource: p.Path, Write: false, PolicyDigest: digest,
	}, p.Token); err != nil {
		return fsErrResp(id, "CAPABILITY_DENIED", capabilityErrorMessage(err))
	}
	if p.CallID != "" {
		if code, msg := s.runPreToolHooks(sessionID, "read", p.Path, ""); code != "" {
			return fsErrResp(id, code, msg)
		}
	}
	if s.blobs == nil {
		return fsErrResp(id, "BLOB_UNAVAILABLE", "blob store is not configured")
	}
	chunk, total, truncated, err := s.blobs.ReadRange(hash, p.Offset, p.Limit)
	if err != nil {
		return fsErrResp(id, "NOT_FOUND", err.Error())
	}
	res := map[string]any{
		"ok":        true,
		"path":      p.Path,
		"content":   string(chunk),
		"size":      len(chunk),
		"totalSize": total,
		"offset":    p.Offset,
		"truncated": truncated,
	}
	if s.mode == ModeDryRun {
		res["simulated"] = true
	}
	if p.CallID != "" {
		if out := s.runPostToolHooks(sessionID, "read", p.Path, ""); out != "" {
			res["hookOutput"] = out
		}
	}
	s.fixtures.RecordEffect(key, res)
	return okResp(id, res)
}

// withPostToolHook attaches postTool hook output to a successful result.
func (s *Server) withPostToolHook(resp *rpcResponse, sessionID, tool, path string) *rpcResponse {
	if resp == nil || resp.Error != nil {
		return resp
	}
	res, ok := resp.Result.(map[string]any)
	if !ok || res["ok"] != true {
		return resp
	}
	if out := s.runPostToolHooks(sessionID, tool, path, ""); out != "" {
		res["hookOutput"] = out
	}
	return resp
}

func (s *Server) handleFsReadPDF(id json.RawMessage, sessionID, key, resolved string, data []byte, info os.FileInfo, p fsReadParams) *rpcResponse {
	if len(data) > MaxPDFFileBytes {
		return fsErrResp(id, "PDF_TOO_LARGE", fmt.Sprintf("PDF file size %d exceeds limit %d bytes", len(data), MaxPDFFileBytes))
	}
	text, truncated, pdfErr := extractPDFText(data)
	if pdfErr != nil {
		code := "PDF_INVALID"
		message := pdfErr.Error()
		var pe *PDFError
		if errors.As(pdfErr, &pe) {
			code = pe.Code
			message = pe.Message
		}
		return fsErrResp(id, code, message)
	}
	contentHash := workspace.SHA256Bytes(data)
	if p.CallID != "" && !p.NoObserve {
		s.appendFsObserved(sessionID, resolved, contentHash, len(data), info.ModTime().UnixNano(), p.CallID, p.Token)
	}
	content := text
	if truncated {
		content += pdfTruncatedMarker
	}
	res := map[string]any{
		"ok":          true,
		"path":        resolved,
		"content":     content,
		"size":        len(data),
		"contentHash": contentHash,
		"pdf":         true,
		"truncated":   truncated,
	}
	if s.mode == ModeDryRun {
		res["simulated"] = true
	}
	s.fixtures.RecordEffect(key, res)
	return okResp(id, res)
}

func (s *Server) handleFsWrite(id, rawParams json.RawMessage, sessionID string) *rpcResponse {
	key := effectFixtureKey("fs.write", rawParams)
	if s.mode == ModeReplay {
		if rec, ok := s.fixtures.GetEffect(key); ok {
			return okResp(id, rec)
		}
		return fsErrResp(id, "REPLAY_MISMATCH", "no recorded fs.write outcome")
	}
	// The project-memory op is multiplexed over fs.write (the EHABI method
	// count stays unchanged). It only touches the hashed memory file under
	// RuyiHome, never a caller-supplied path.
	switch probeOp(rawParams) {
	case "memory":
		return s.handleMemory(id, rawParams, sessionID, key)
	case "notebook":
		return s.handleNotebookWrite(id, rawParams, sessionID, key)
	}
	var p struct {
		Path    string            `json:"path"`
		Content string            `json:"content"`
		Token   *capability.Token `json:"token"`
	}
	if err := json.Unmarshal(rawParams, &p); err != nil || p.Path == "" {
		return fsErrResp(id, "INVALID_ARGS", "fs.write requires path and content")
	}
	resolved, err := workspace.ResolvePath(s.roots, p.Path, true)
	if err != nil {
		return fsErrResp(id, "PATH_DENIED", err.Error())
	}
	digest, _, _, _ := s.foldedPolicy(sessionID)
	if err := s.verifier.VerifyAndConsume(capability.Expectation{
		SessionID: sessionID, EffectKind: "FsWrite", Op: "write", Resource: resolved, Write: true, PolicyDigest: digest,
	}, p.Token); err != nil {
		return fsErrResp(id, "CAPABILITY_DENIED", capabilityErrorMessage(err))
	}
	if s.mode == ModeDryRun {
		res := map[string]any{
			"ok":          true,
			"simulated":   true,
			"path":        resolved,
			"size":        len(p.Content),
			"contentHash": workspace.SHA256Text(p.Content),
		}
		s.fixtures.RecordEffect(key, res)
		return okResp(id, res)
	}
	if code, msg := s.runPreToolHooks(sessionID, "write", resolved, ""); code != "" {
		return fsErrResp(id, code, msg)
	}
	if err := workspace.AtomicWrite(resolved, []byte(p.Content), 0o644); err != nil {
		return fsErrResp(id, "IO_ERROR", err.Error())
	}
	s.markStepDirtyPath(resolved)
	contentHash := workspace.SHA256Text(p.Content)
	var mtimeNs int64
	if info, stErr := os.Stat(resolved); stErr == nil {
		mtimeNs = info.ModTime().UnixNano()
	}
	s.appendFsObserved(sessionID, resolved, contentHash, len(p.Content), mtimeNs, "", p.Token)
	res := map[string]any{
		"ok":          true,
		"path":        resolved,
		"size":        len(p.Content),
		"contentHash": contentHash,
	}
	if hookOut := s.runPostToolHooks(sessionID, "write", resolved, ""); hookOut != "" {
		res["hookOutput"] = hookOut
	}
	s.fixtures.RecordEffect(key, res)
	return okResp(id, res)
}

func (s *Server) handleFsEdit(id, rawParams json.RawMessage, sessionID string) *rpcResponse {
	key := effectFixtureKey("fs.edit", rawParams)
	if s.mode == ModeReplay {
		if rec, ok := s.fixtures.GetEffect(key); ok {
			return okResp(id, rec)
		}
		return fsErrResp(id, "REPLAY_MISMATCH", "no recorded fs.edit outcome")
	}
	var p struct {
		Path       string            `json:"path"`
		OldString  string            `json:"oldString"`
		NewString  string            `json:"newString"`
		ReplaceAll bool              `json:"replaceAll"`
		Token      *capability.Token `json:"token"`
	}
	if err := json.Unmarshal(rawParams, &p); err != nil || p.Path == "" || p.OldString == "" {
		return fsErrResp(id, "INVALID_ARGS", "fs.edit requires path and oldString")
	}
	resolved, err := workspace.ResolvePath(s.roots, p.Path, false)
	if err != nil {
		code := "PATH_DENIED"
		if errors.Is(err, workspace.ErrNotFound) {
			code = "NOT_FOUND"
		}
		return fsErrResp(id, code, err.Error())
	}
	digest, _, _, _ := s.foldedPolicy(sessionID)
	if err := s.verifier.VerifyAndConsume(capability.Expectation{
		SessionID: sessionID, EffectKind: "FsWrite", Op: "edit", Resource: resolved, Write: true, PolicyDigest: digest,
	}, p.Token); err != nil {
		return fsErrResp(id, "CAPABILITY_DENIED", capabilityErrorMessage(err))
	}
	origBytes, err := os.ReadFile(resolved)
	if err != nil {
		return fsErrResp(id, "NOT_FOUND", err.Error())
	}
	if s.store != nil && sessionID != "" {
		curHash := workspace.SHA256Bytes(origBytes)
		obsHash, found, obsErr := s.store.LatestFsObservedHash(sessionID, resolved)
		if obsErr != nil {
			return fsErrResp(id, "STORE_ERROR", obsErr.Error())
		}
		if !found {
			return fsErrResp(id, "STALE_READ", "file must be read before editing")
		}
		if obsHash != curHash {
			return fsErrResp(id, "STALE_READ", "file changed since last read; read it again before editing")
		}
	}
	orig := string(origBytes)
	count := strings.Count(orig, p.OldString)
	if count == 0 {
		return fsErrResp(id, "EDIT_NOT_FOUND", "oldString not found in file")
	}
	if count > 1 && !p.ReplaceAll {
		return fsErrResp(id, "EDIT_AMBIGUOUS", "oldString matched multiple locations")
	}
	next := strings.Replace(orig, p.OldString, p.NewString, 1)
	replacements := 1
	if p.ReplaceAll {
		next = strings.ReplaceAll(orig, p.OldString, p.NewString)
		replacements = count
	}
	nextHash := workspace.SHA256Text(next)
	res := map[string]any{
		"ok":           true,
		"path":         resolved,
		"size":         len(next),
		"replacements": replacements,
		"contentHash":  nextHash,
	}
	if s.mode == ModeDryRun {
		res["simulated"] = true
		s.fixtures.RecordEffect(key, res)
		return okResp(id, res)
	}
	if code, msg := s.runPreToolHooks(sessionID, "edit", resolved, ""); code != "" {
		return fsErrResp(id, code, msg)
	}
	if err := workspace.AtomicWrite(resolved, []byte(next), 0o644); err != nil {
		return fsErrResp(id, "IO_ERROR", err.Error())
	}
	s.markStepDirtyPath(resolved)
	var mtimeNs int64
	if info, stErr := os.Stat(resolved); stErr == nil {
		mtimeNs = info.ModTime().UnixNano()
	}
	s.appendFsObserved(sessionID, resolved, nextHash, len(next), mtimeNs, "", p.Token)
	if hookOut := s.runPostToolHooks(sessionID, "edit", resolved, ""); hookOut != "" {
		res["hookOutput"] = hookOut
	}
	s.fixtures.RecordEffect(key, res)
	return okResp(id, res)
}

type shellExecParams struct {
	Command    string            `json:"command"`
	Workdir    string            `json:"workdir"`
	TimeoutMs  int               `json:"timeoutMs"`
	Background bool              `json:"background"`
	PTY        bool              `json:"pty"`
	CallID     string            `json:"callId"`
	EffectID   string            `json:"effectId"`
	Token      *capability.Token `json:"token"`
}

func (s *Server) handleShellExec(ctx context.Context, id, rawParams json.RawMessage, sessionID string) *rpcResponse {
	key := effectFixtureKey("shell.exec", rawParams)
	if s.mode == ModeReplay {
		if rec, ok := s.fixtures.GetEffect(key); ok {
			return okResp(id, rec)
		}
		return shellErrResp(id, "REPLAY_MISMATCH", "no recorded shell.exec outcome")
	}
	// job_output / job_input / job_kill are multiplexed over shell.exec via an
	// optional op field (the EHABI method count stays unchanged). Existing shell
	// requests omit op and keep the exec path below.
	op := probeOp(rawParams)
	if strings.HasPrefix(op, "job_") {
		return s.handleShellJob(id, rawParams, sessionID, op, key)
	}
	if op == "verify" {
		return s.handleShellVerify(ctx, id, rawParams, sessionID, key)
	}
	var p shellExecParams
	if err := json.Unmarshal(rawParams, &p); err != nil || p.Command == "" {
		return okResp(id, map[string]any{"ok": false, "exitCode": -1, "timedOut": false, "stdout": "", "stderr": "", "truncated": false})
	}
	workdir, errCode, errMsg := s.resolveShellWorkdir(p.Workdir)
	if errCode != "" {
		return shellErrResp(id, errCode, errMsg)
	}
	digest, _, _, _ := s.foldedPolicy(sessionID)
	if err := s.verifier.VerifyAndConsume(capability.Expectation{
		SessionID: sessionID, EffectKind: "ShellExec", Op: "exec", Resource: p.Command, Write: true, PolicyDigest: digest,
	}, p.Token); err != nil {
		return shellErrResp(id, "CAPABILITY_DENIED", capabilityErrorMessage(err))
	}
	if s.mode == ModeDryRun {
		res := map[string]any{
			"ok":        true,
			"simulated": true,
			"exitCode":  0,
			"timedOut":  false,
			"stdout":    "[dry-run] would run: " + p.Command,
			"stderr":    "",
			"truncated": false,
		}
		s.fixtures.RecordEffect(key, res)
		return okResp(id, res)
	}
	if code, msg := s.runPreToolHooks(sessionID, "shell", "", p.Command); code != "" {
		return shellErrResp(id, code, msg)
	}
	s.markStepUncontrolled()
	if p.Background {
		return s.startBackgroundShellJob(id, sessionID, workdir, p)
	}
	callCtx, cleanup := s.trackActive(ctx, id, p.EffectID)
	defer cleanup()

	timeout := time.Duration(p.TimeoutMs) * time.Millisecond
	if timeout <= 0 {
		timeout = 120 * time.Second
	}
	shellHome, err := s.sessionShellHome()
	if err != nil {
		return shellErrResp(id, "SANDBOX_UNAVAILABLE", err.Error())
	}
	res, err := executil.RunSandboxedWithHome(callCtx, s.roots, workdir, p.Command, shellHome, timeout, executil.DefaultMaxOutput)
	if err != nil {
		return shellErrResp(id, "SANDBOX_UNAVAILABLE", err.Error())
	}
	if hookOut := s.runPostToolHooks(sessionID, "shell", "", p.Command); hookOut != "" {
		res.HookOutput = hookOut
	}
	if s.blobs != nil {
		if sr := MaybeSpill(s.blobs, res.Stdout, "shell-stdout"); sr.Spilled {
			res.Stdout = sr.Content
			res.Truncated = true
		}
		if sr := MaybeSpill(s.blobs, res.Stderr, "shell-stderr"); sr.Spilled {
			res.Stderr = sr.Content
			res.Truncated = true
		}
	}
	s.fixtures.RecordEffect(key, res)
	return okResp(id, res)
}

func (s *Server) resolveShellWorkdir(rawWorkdir string) (workdir, errCode, errMsg string) {
	if len(s.roots) == 0 {
		return "", "PATH_DENIED", "no workspace roots configured"
	}
	if rawWorkdir == "" {
		return s.roots[0], "", ""
	}
	resolved, err := workspace.ResolvePath(s.roots, rawWorkdir, false)
	if err != nil {
		return "", "PATH_DENIED", err.Error()
	}
	info, stErr := os.Stat(resolved)
	if stErr != nil || !info.IsDir() {
		return "", "INVALID_WORKDIR", "workdir must be an existing directory inside the workspace"
	}
	return resolved, "", ""
}

func (s *Server) startBackgroundShellJob(id json.RawMessage, sessionID, workdir string, p shellExecParams) *rpcResponse {
	if s.jobs == nil || sessionID == "" {
		return shellErrResp(id, "BACKGROUND_UNAVAILABLE", "background jobs manager is not configured")
	}
	if s.jobs.ActiveCount(sessionID) >= jobs.MaxJobsPerSession {
		return shellErrResp(id, "JOB_LIMIT", fmt.Sprintf("session already has %d active background jobs", jobs.MaxJobsPerSession))
	}
	shellHome, err := os.MkdirTemp("", "ruyi-go-job-home-*")
	if err != nil {
		return shellErrResp(id, "SANDBOX_UNAVAILABLE", err.Error())
	}
	timeout := time.Duration(p.TimeoutMs) * time.Millisecond
	if timeout <= 0 {
		timeout = 30 * time.Minute
	}
	jobCtx, cancelJob := context.WithTimeout(context.Background(), timeout)
	cleanupJob := func() {
		cancelJob()
		_ = os.RemoveAll(shellHome)
	}
	var cmd *exec.Cmd
	if p.PTY {
		cmd, err = executil.BuildSandboxPTYCmd(jobCtx, s.roots, workdir, p.Command, shellHome)
	} else {
		cmd, err = executil.BuildSandboxCmd(jobCtx, s.roots, workdir, p.Command, shellHome)
	}
	if err != nil {
		cleanupJob()
		return shellErrResp(id, "SANDBOX_UNAVAILABLE", err.Error())
	}
	stdinPipe, stdoutPipe, stderrPipe, err := openCmdPipes(cmd)
	if err != nil {
		cleanupJob()
		return shellErrResp(id, "SPAWN_FAILED", err.Error())
	}
	if err := cmd.Start(); err != nil {
		_ = stdinPipe.Close()
		_ = stdoutPipe.Close()
		_ = stderrPipe.Close()
		cleanupJob()
		return shellErrResp(id, "SPAWN_FAILED", err.Error())
	}
	jobID := randomBrokerID("job")
	jobKind := "shell"
	if p.PTY {
		jobKind = "pty"
	}
	job, err := s.jobs.Register(jobID, sessionID, jobKind, cmd.Process.Pid, stdinPipe)
	if err != nil {
		executil.KillGroup(cmd.Process.Pid, syscall.SIGKILL)
		_ = cmd.Wait()
		cleanupJob()
		return shellErrResp(id, "JOB_LIMIT", err.Error())
	}
	if p.CallID != "" {
		job.SetCallID(p.CallID)
	}
	go s.watchBackgroundJob(jobID, jobCtx, cancelJob, shellHome, cmd, job, stdoutPipe, stderrPipe)
	resp := map[string]any{
		"ok":        true,
		"exitCode":  0,
		"timedOut":  false,
		"stdout":    "started background job " + jobID,
		"stderr":    "",
		"truncated": false,
		"jobId":     jobID,
	}
	if hookOut := s.runPostToolHooks(sessionID, "shell", "", p.Command); hookOut != "" {
		resp["hookOutput"] = hookOut
	}
	return okResp(id, resp)
}

func openCmdPipes(cmd *exec.Cmd) (io.WriteCloser, io.ReadCloser, io.ReadCloser, error) {
	stdinPipe, err := cmd.StdinPipe()
	if err != nil {
		return nil, nil, nil, fmt.Errorf("stdin pipe: %w", err)
	}
	stdoutPipe, err := cmd.StdoutPipe()
	if err != nil {
		_ = stdinPipe.Close()
		return nil, nil, nil, fmt.Errorf("stdout pipe: %w", err)
	}
	stderrPipe, err := cmd.StderrPipe()
	if err != nil {
		_ = stdinPipe.Close()
		_ = stdoutPipe.Close()
		return nil, nil, nil, fmt.Errorf("stderr pipe: %w", err)
	}
	return stdinPipe, stdoutPipe, stderrPipe, nil
}

func (s *Server) watchBackgroundJob(
	jobID string,
	jobCtx context.Context,
	cancelJob context.CancelFunc,
	shellHome string,
	cmd *exec.Cmd,
	job *jobs.ActiveJob,
	stdoutPipe, stderrPipe io.ReadCloser,
) {
	defer cancelJob()
	defer os.RemoveAll(shellHome)
	var pipeWg sync.WaitGroup
	drain := func(r io.Reader) {
		defer pipeWg.Done()
		if r == nil {
			return
		}
		buf := make([]byte, 8192)
		for {
			n, rErr := r.Read(buf)
			if n > 0 {
				job.AppendOutput(buf[:n], jobs.MaxOutputBytes)
			}
			if rErr != nil {
				return
			}
		}
	}
	pipeWg.Add(2)
	go drain(stdoutPipe)
	go drain(stderrPipe)
	waitErr := cmd.Wait()
	if jobCtx.Err() == context.DeadlineExceeded && cmd.Process != nil {
		executil.KillGroup(cmd.Process.Pid, syscall.SIGKILL)
	}
	pipeWg.Wait()
	exitCode := 0
	if waitErr != nil {
		if ee, ok := waitErr.(*exec.ExitError); ok {
			exitCode = ee.ExitCode()
		} else {
			exitCode = -1
		}
	}
	if jobCtx.Err() == context.DeadlineExceeded {
		s.jobs.MarkTimedOut(jobID, exitCode)
	} else {
		s.jobs.MarkDone(jobID, exitCode)
	}
}
