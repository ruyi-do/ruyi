package ehabi

import (
	"encoding/json"

	"ruyi.local/host/capability"
)

type shellJobParams struct {
	JobID  string            `json:"jobId"`
	Offset int               `json:"offset"`
	Limit  int               `json:"limit"`
	Data   string            `json:"data"`
	CallID string            `json:"callId"`
	Token  *capability.Token `json:"token"`
}

// handleShellJob serves the job_output / job_input / job_kill operations
// multiplexed over shell.exec. Existing shell requests have no op field.
func (s *Server) handleShellJob(id json.RawMessage, rawParams json.RawMessage, sessionID, op, key string) *rpcResponse {
	var p shellJobParams
	if err := json.Unmarshal(rawParams, &p); err != nil {
		return toolError(id, "INVALID_ARGS", "invalid job control params")
	}
	if p.JobID == "" {
		return toolError(id, "INVALID_ARGS", op+" requires jobId")
	}
	write := true
	switch op {
	case "job_output":
		write = false
	case "job_input", "job_kill":
	default:
		return toolError(id, "INVALID_ARGS", "unsupported shell.exec op: "+op)
	}
	digest, _, _, _ := s.foldedPolicy(sessionID)
	if err := s.verifier.VerifyAndConsume(capability.Expectation{
		SessionID: sessionID, EffectKind: "ShellExec", Op: op, Resource: p.JobID, Write: write, PolicyDigest: digest,
	}, p.Token); err != nil {
		return toolError(id, "CAPABILITY_DENIED", capabilityErrorMessage(err))
	}
	if s.mode == ModeDryRun {
		offset := p.Offset
		if offset < 0 {
			offset = 0
		}
		res := map[string]any{"ok": true, "simulated": true, "jobId": p.JobID, "status": "running"}
		switch op {
		case "job_output":
			res["output"] = ""
			res["offset"] = offset
			res["nextOffset"] = offset
			res["totalBytes"] = 0
			res["truncated"] = false
			res["eof"] = false
		case "job_input":
			res["bytesWritten"] = len(p.Data)
		case "job_kill":
			res["status"] = "killed"
			res["killed"] = true
		}
		s.fixtures.RecordEffect(key, res)
		return okResp(id, res)
	}
	if s.jobs == nil {
		return toolError(id, "JOB_NOT_FOUND", "background jobs are not configured")
	}
	sum, ok := s.jobs.Get(sessionID, p.JobID)
	if !ok {
		return toolError(id, "JOB_NOT_FOUND", "unknown job")
	}
	res := map[string]any{"ok": true, "jobId": p.JobID, "status": sum.Status}
	if sum.ExitCode != nil {
		res["exitCode"] = *sum.ExitCode
	}
	switch op {
	case "job_output":
		slice, found := s.jobs.PeekOutput(p.JobID, p.Offset, p.Limit)
		if !found {
			return toolError(id, "JOB_NOT_FOUND", "unknown job")
		}
		res["output"] = slice.Content
		res["offset"] = slice.Offset
		res["nextOffset"] = slice.NextOffset
		res["totalBytes"] = slice.TotalBytes
		res["truncated"] = slice.Truncated
		res["eof"] = slice.EOF
	case "job_input":
		n, err := s.jobs.WriteInput(p.JobID, p.Data)
		if err != nil {
			return toolError(id, "JOB_INPUT_FAILED", err.Error())
		}
		res["bytesWritten"] = n
	case "job_kill":
		killed := s.jobs.Kill(p.JobID)
		res["killed"] = killed
		if after, found := s.jobs.Get(sessionID, p.JobID); found {
			res["status"] = after.Status
			if after.ExitCode != nil {
				res["exitCode"] = *after.ExitCode
			}
		}
	}
	s.fixtures.RecordEffect(key, res)
	return okResp(id, res)
}
