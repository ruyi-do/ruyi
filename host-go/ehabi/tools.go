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

func (s *Server) handleFsRead(id, rawParams json.RawMessage, sessionID string) *rpcResponse {
	key := effectFixtureKey("fs.read", rawParams)
	if s.mode == ModeReplay {
		if rec, ok := s.fixtures.GetEffect(key); ok {
			return okResp(id, rec)
		}
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": "REPLAY_MISMATCH", "message": "no recorded fs.read outcome"}})
	}
	// list_dir / glob / grep are read-only search ops multiplexed over fs.read
	// (the EHABI method count stays at 20). They carry op != "" / "read".
	var opProbe struct {
		Op string `json:"op"`
	}
	_ = json.Unmarshal(rawParams, &opProbe)
	switch opProbe.Op {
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
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": "INVALID_ARGS", "message": "unsupported fs.read op: " + opProbe.Op}})
	}
	var p struct {
		Path   string            `json:"path"`
		CallID string            `json:"callId"`
		Offset int64             `json:"offset"`
		Limit  int64             `json:"limit"`
		Token  *capability.Token `json:"token"`
	}
	if err := json.Unmarshal(rawParams, &p); err != nil || p.Path == "" {
		return errResp(id, -32602, "fs.read requires path", nil)
	}
	if strings.HasPrefix(p.Path, BlobHandlePrefix) {
		hash := strings.TrimPrefix(p.Path, BlobHandlePrefix)
		if !blob.IsValidHash(hash) {
			return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": "INVALID_HANDLE", "message": "invalid blob handle"}})
		}
		digest, _, _, _ := s.foldedPolicy(sessionID)
		if err := s.verifier.VerifyAndConsume(capability.Expectation{
			SessionID: sessionID, EffectKind: "FsRead", Op: "read", Resource: p.Path, Write: false, PolicyDigest: digest,
		}, p.Token); err != nil {
			return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": "CAPABILITY_DENIED", "message": err.Error()}})
		}
		if s.blobs == nil {
			return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": "BLOB_UNAVAILABLE", "message": "blob store is not configured"}})
		}
		chunk, total, truncated, err := s.blobs.ReadRange(hash, p.Offset, p.Limit)
		if err != nil {
			return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": "NOT_FOUND", "message": err.Error()}})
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
		s.fixtures.RecordEffect(key, res)
		return okResp(id, res)
	}
	resolved, err := workspace.ResolvePath(s.roots, p.Path, false)
	if err != nil {
		code := "PATH_DENIED"
		if errors.Is(err, workspace.ErrNotFound) {
			code = "NOT_FOUND"
		}
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": code, "message": err.Error()}})
	}
	digest, _, _, _ := s.foldedPolicy(sessionID)
	if err := s.verifier.VerifyAndConsume(capability.Expectation{
		SessionID: sessionID, EffectKind: "FsRead", Op: "read", Resource: resolved, Write: false, PolicyDigest: digest,
	}, p.Token); err != nil {
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": "CAPABILITY_DENIED", "message": err.Error()}})
	}
	info, err := os.Stat(resolved)
	if err != nil {
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": "NOT_FOUND", "message": err.Error()}})
	}
	isPDF := !info.IsDir() && strings.EqualFold(filepath.Ext(resolved), ".pdf")
	if isPDF {
		if info.Size() > MaxPDFFileBytes {
			return okResp(id, map[string]any{"ok": false, "error": map[string]string{
				"code":    "PDF_TOO_LARGE",
				"message": fmt.Sprintf("PDF file size %d exceeds limit %d bytes", info.Size(), MaxPDFFileBytes),
			}})
		}
	} else if !info.IsDir() && info.Size() > MaxFsReadBytes {
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{
			"code":    "FILE_TOO_LARGE",
			"message": fmt.Sprintf("file size %d exceeds read limit %d bytes", info.Size(), MaxFsReadBytes),
		}})
	}
	data, err := os.ReadFile(resolved)
	if err != nil {
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": "NOT_FOUND", "message": err.Error()}})
	}
	contentHash := workspace.SHA256Bytes(data)
	if isPDF {
		if len(data) > MaxPDFFileBytes {
			return okResp(id, map[string]any{"ok": false, "error": map[string]string{
				"code":    "PDF_TOO_LARGE",
				"message": fmt.Sprintf("PDF file size %d exceeds limit %d bytes", len(data), MaxPDFFileBytes),
			}})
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
			return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": code, "message": message}})
		}
		if p.CallID != "" && s.store != nil && sessionID != "" {
			obs := map[string]any{
				"path":        resolved,
				"contentHash": contentHash,
				"size":        len(data),
				"mtimeNs":     info.ModTime().UnixNano(),
				"callId":      p.CallID,
			}
			if p.Token != nil && p.Token.Turn > 0 {
				obs["turn"] = p.Token.Turn
			}
			_, _ = s.store.Append(sessionID, []eventstore.EventInput{
				{Type: "fs/observed", Data: obs},
			})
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
	// Model reads (callId present) record fs/observed for read-before-edit freshness.
	// Internal recovery pre-reads omit callId and must not satisfy read-before-edit.
	if p.CallID != "" && s.store != nil && sessionID != "" {
		obs := map[string]any{
			"path":        resolved,
			"contentHash": contentHash,
			"size":        len(data),
			"mtimeNs":     info.ModTime().UnixNano(),
			"callId":      p.CallID,
		}
		if p.Token != nil && p.Token.Turn > 0 {
			obs["turn"] = p.Token.Turn
		}
		_, _ = s.store.Append(sessionID, []eventstore.EventInput{
			{Type: "fs/observed", Data: obs},
		})
	}
	outContent := string(data)
	spilled := false
	blobHash := ""
	// Only spill model reads (callId present); internal pre-reads need full bytes to hash edits.
	if p.CallID != "" && s.blobs != nil {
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
	if spilled {
		res["spilled"] = true
		res["blobHandle"] = BlobHandlePrefix + blobHash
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
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": "REPLAY_MISMATCH", "message": "no recorded fs.write outcome"}})
	}
	// The project-memory op is multiplexed over fs.write (the EHABI method
	// count stays unchanged). It only touches the hashed memory file under
	// RuyiHome, never a caller-supplied path.
	var opProbe struct {
		Op string `json:"op"`
	}
	_ = json.Unmarshal(rawParams, &opProbe)
	if opProbe.Op == "memory" {
		return s.handleMemory(id, rawParams, sessionID, key)
	}
	if opProbe.Op == "notebook" {
		return s.handleNotebookWrite(id, rawParams, sessionID, key)
	}
	var p struct {
		Path    string            `json:"path"`
		Content string            `json:"content"`
		Token   *capability.Token `json:"token"`
	}
	if err := json.Unmarshal(rawParams, &p); err != nil || p.Path == "" {
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": "INVALID_ARGS", "message": "fs.write requires path and content"}})
	}
	resolved, err := workspace.ResolvePath(s.roots, p.Path, true)
	if err != nil {
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": "PATH_DENIED", "message": err.Error()}})
	}
	digest, _, _, _ := s.foldedPolicy(sessionID)
	if err := s.verifier.VerifyAndConsume(capability.Expectation{
		SessionID: sessionID, EffectKind: "FsWrite", Op: "write", Resource: resolved, Write: true, PolicyDigest: digest,
	}, p.Token); err != nil {
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": "CAPABILITY_DENIED", "message": err.Error()}})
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
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": code, "message": msg}})
	}
	if err := workspace.AtomicWrite(resolved, []byte(p.Content), 0o644); err != nil {
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": "IO_ERROR", "message": err.Error()}})
	}
	s.markStepDirtyPath(resolved)
	contentHash := workspace.SHA256Text(p.Content)
	if s.store != nil && sessionID != "" {
		obs := map[string]any{
			"path":        resolved,
			"contentHash": contentHash,
			"size":        len(p.Content),
		}
		if info, stErr := os.Stat(resolved); stErr == nil {
			obs["mtimeNs"] = info.ModTime().UnixNano()
		}
		if p.Token != nil && p.Token.Turn > 0 {
			obs["turn"] = p.Token.Turn
		}
		_, _ = s.store.Append(sessionID, []eventstore.EventInput{
			{Type: "fs/observed", Data: obs},
		})
	}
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
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": "REPLAY_MISMATCH", "message": "no recorded fs.edit outcome"}})
	}
	var p struct {
		Path       string            `json:"path"`
		OldString  string            `json:"oldString"`
		NewString  string            `json:"newString"`
		ReplaceAll bool              `json:"replaceAll"`
		Token      *capability.Token `json:"token"`
	}
	if err := json.Unmarshal(rawParams, &p); err != nil || p.Path == "" || p.OldString == "" {
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": "INVALID_ARGS", "message": "fs.edit requires path and oldString"}})
	}
	resolved, err := workspace.ResolvePath(s.roots, p.Path, false)
	if err != nil {
		code := "PATH_DENIED"
		if errors.Is(err, workspace.ErrNotFound) {
			code = "NOT_FOUND"
		}
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": code, "message": err.Error()}})
	}
	digest, _, _, _ := s.foldedPolicy(sessionID)
	if err := s.verifier.VerifyAndConsume(capability.Expectation{
		SessionID: sessionID, EffectKind: "FsWrite", Op: "edit", Resource: resolved, Write: true, PolicyDigest: digest,
	}, p.Token); err != nil {
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": "CAPABILITY_DENIED", "message": err.Error()}})
	}
	origBytes, err := os.ReadFile(resolved)
	if err != nil {
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": "NOT_FOUND", "message": err.Error()}})
	}
	if s.store != nil && sessionID != "" {
		curHash := workspace.SHA256Bytes(origBytes)
		obsHash, found, obsErr := s.store.LatestFsObservedHash(sessionID, resolved)
		if obsErr != nil {
			return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": "STORE_ERROR", "message": obsErr.Error()}})
		}
		if !found {
			return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": "STALE_READ", "message": "file must be read before editing"}})
		}
		if obsHash != curHash {
			return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": "STALE_READ", "message": "file changed since last read; read it again before editing"}})
		}
	}
	orig := string(origBytes)
	count := strings.Count(orig, p.OldString)
	if count == 0 {
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": "EDIT_NOT_FOUND", "message": "oldString not found in file"}})
	}
	if count > 1 && !p.ReplaceAll {
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": "EDIT_AMBIGUOUS", "message": "oldString matched multiple locations"}})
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
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": code, "message": msg}})
	}
	if err := workspace.AtomicWrite(resolved, []byte(next), 0o644); err != nil {
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": "IO_ERROR", "message": err.Error()}})
	}
	s.markStepDirtyPath(resolved)
	if s.store != nil && sessionID != "" {
		obs := map[string]any{
			"path":        resolved,
			"contentHash": nextHash,
			"size":        len(next),
		}
		if info, stErr := os.Stat(resolved); stErr == nil {
			obs["mtimeNs"] = info.ModTime().UnixNano()
		}
		if p.Token != nil && p.Token.Turn > 0 {
			obs["turn"] = p.Token.Turn
		}
		_, _ = s.store.Append(sessionID, []eventstore.EventInput{
			{Type: "fs/observed", Data: obs},
		})
	}
	if hookOut := s.runPostToolHooks(sessionID, "edit", resolved, ""); hookOut != "" {
		res["hookOutput"] = hookOut
	}
	s.fixtures.RecordEffect(key, res)
	return okResp(id, res)
}

func (s *Server) handleShellExec(ctx context.Context, id, rawParams json.RawMessage, sessionID string) *rpcResponse {
	key := effectFixtureKey("shell.exec", rawParams)
	if s.mode == ModeReplay {
		if rec, ok := s.fixtures.GetEffect(key); ok {
			return okResp(id, rec)
		}
		return okResp(id, map[string]any{
			"ok": false, "exitCode": -1, "timedOut": false, "stdout": "", "stderr": "", "truncated": false,
			"error": map[string]string{"code": "REPLAY_MISMATCH", "message": "no recorded shell.exec outcome"},
		})
	}
	// job_output / job_input / job_kill are multiplexed over shell.exec via an
	// optional op field (the EHABI method count stays unchanged). Existing shell
	// requests omit op and keep the exec path below.
	var opProbe struct {
		Op string `json:"op"`
	}
	_ = json.Unmarshal(rawParams, &opProbe)
	if strings.HasPrefix(opProbe.Op, "job_") {
		return s.handleShellJob(id, rawParams, sessionID, opProbe.Op, key)
	}
	if opProbe.Op == "verify" {
		return s.handleShellVerify(ctx, id, rawParams, sessionID, key)
	}
	var p struct {
		Command    string            `json:"command"`
		Workdir    string            `json:"workdir"`
		TimeoutMs  int               `json:"timeoutMs"`
		Background bool              `json:"background"`
		PTY        bool              `json:"pty"`
		CallID     string            `json:"callId"`
		EffectID   string            `json:"effectId"`
		Token      *capability.Token `json:"token"`
	}
	if err := json.Unmarshal(rawParams, &p); err != nil || p.Command == "" {
		return okResp(id, map[string]any{"ok": false, "exitCode": -1, "timedOut": false, "stdout": "", "stderr": "", "truncated": false})
	}
	shellErr := func(code, msg string) *rpcResponse {
		return okResp(id, map[string]any{
			"ok": false, "exitCode": -1, "timedOut": false, "stdout": "", "stderr": msg, "truncated": false,
			"error": map[string]string{"code": code, "message": msg},
		})
	}
	if len(s.roots) == 0 {
		return shellErr("PATH_DENIED", "no workspace roots configured")
	}
	workdir := s.roots[0]
	if p.Workdir != "" {
		resolved, err := workspace.ResolvePath(s.roots, p.Workdir, false)
		if err != nil {
			return shellErr("PATH_DENIED", err.Error())
		}
		info, stErr := os.Stat(resolved)
		if stErr != nil || !info.IsDir() {
			return shellErr("INVALID_WORKDIR", "workdir must be an existing directory inside the workspace")
		}
		workdir = resolved
	}
	digest, _, _, _ := s.foldedPolicy(sessionID)
	if err := s.verifier.VerifyAndConsume(capability.Expectation{
		SessionID: sessionID, EffectKind: "ShellExec", Op: "exec", Resource: p.Command, Write: true, PolicyDigest: digest,
	}, p.Token); err != nil {
		return shellErr("CAPABILITY_DENIED", err.Error())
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
		return shellErr(code, msg)
	}
	s.markStepUncontrolled()
	if p.Background {
		if s.jobs == nil || sessionID == "" {
			return okResp(id, map[string]any{
				"ok": false, "exitCode": -1, "timedOut": false, "stdout": "", "stderr": "background jobs unavailable", "truncated": false,
				"error": map[string]string{"code": "BACKGROUND_UNAVAILABLE", "message": "background jobs manager is not configured"},
			})
		}
		if s.jobs.ActiveCount(sessionID) >= jobs.MaxJobsPerSession {
			return okResp(id, map[string]any{
				"ok": false, "exitCode": -1, "timedOut": false, "stdout": "", "stderr": "job limit exceeded", "truncated": false,
				"error": map[string]string{"code": "JOB_LIMIT", "message": fmt.Sprintf("session already has %d active background jobs", jobs.MaxJobsPerSession)},
			})
		}
		shellHome, err := os.MkdirTemp("", "ruyi-go-job-home-*")
		if err != nil {
			return okResp(id, map[string]any{
				"ok": false, "exitCode": -1, "timedOut": false, "stdout": "", "stderr": err.Error(), "truncated": false,
				"error": map[string]string{"code": "SANDBOX_UNAVAILABLE", "message": err.Error()},
			})
		}
		timeout := time.Duration(p.TimeoutMs) * time.Millisecond
		if timeout <= 0 {
			timeout = 30 * time.Minute
		}
		jobCtx, cancelJob := context.WithTimeout(context.Background(), timeout)
		var cmd *exec.Cmd
		if p.PTY {
			cmd, err = executil.BuildSandboxPTYCmd(jobCtx, s.roots, workdir, p.Command, shellHome)
		} else {
			cmd, err = executil.BuildSandboxCmd(jobCtx, s.roots, workdir, p.Command, shellHome)
		}
		if err != nil {
			cancelJob()
			_ = os.RemoveAll(shellHome)
			return okResp(id, map[string]any{
				"ok": false, "exitCode": -1, "timedOut": false, "stdout": "", "stderr": err.Error(), "truncated": false,
				"error": map[string]string{"code": "SANDBOX_UNAVAILABLE", "message": err.Error()},
			})
		}
		stdinPipe, err := cmd.StdinPipe()
		if err != nil {
			cancelJob()
			_ = os.RemoveAll(shellHome)
			return shellErr("SPAWN_FAILED", "stdin pipe: "+err.Error())
		}
		stdoutPipe, err := cmd.StdoutPipe()
		if err != nil {
			_ = stdinPipe.Close()
			cancelJob()
			_ = os.RemoveAll(shellHome)
			return shellErr("SPAWN_FAILED", "stdout pipe: "+err.Error())
		}
		stderrPipe, err := cmd.StderrPipe()
		if err != nil {
			_ = stdinPipe.Close()
			_ = stdoutPipe.Close()
			cancelJob()
			_ = os.RemoveAll(shellHome)
			return shellErr("SPAWN_FAILED", "stderr pipe: "+err.Error())
		}
		if err := cmd.Start(); err != nil {
			_ = stdinPipe.Close()
			_ = stdoutPipe.Close()
			_ = stderrPipe.Close()
			cancelJob()
			_ = os.RemoveAll(shellHome)
			return shellErr("SPAWN_FAILED", err.Error())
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
			cancelJob()
			_ = os.RemoveAll(shellHome)
			return okResp(id, map[string]any{
				"ok": false, "exitCode": -1, "timedOut": false, "stdout": "", "stderr": err.Error(), "truncated": false,
				"error": map[string]string{"code": "JOB_LIMIT", "message": err.Error()},
			})
		}
		if p.CallID != "" {
			job.SetCallID(p.CallID)
		}
		go func() {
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
		}()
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
	callCtx, cleanup := s.trackActive(ctx, id, p.EffectID)
	defer cleanup()

	timeout := time.Duration(p.TimeoutMs) * time.Millisecond
	if timeout <= 0 {
		timeout = 120 * time.Second
	}
	shellHome, err := s.sessionShellHome()
	if err != nil {
		return okResp(id, map[string]any{
			"ok": false, "exitCode": -1, "timedOut": false, "stdout": "", "stderr": err.Error(), "truncated": false,
			"error": map[string]string{"code": "SANDBOX_UNAVAILABLE", "message": err.Error()},
		})
	}
	res, err := executil.RunSandboxedWithHome(callCtx, s.roots, workdir, p.Command, shellHome, timeout, executil.DefaultMaxOutput)
	if err != nil {
		return okResp(id, map[string]any{
			"ok": false, "exitCode": -1, "timedOut": false, "stdout": "", "stderr": err.Error(), "truncated": false,
			"error": map[string]string{"code": "SANDBOX_UNAVAILABLE", "message": err.Error()},
		})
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
