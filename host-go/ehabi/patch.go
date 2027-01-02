package ehabi

import (
	"encoding/json"
	"fmt"
	"os"
	"strconv"
	"strings"

	"ruyi.local/host/capability"
	"ruyi.local/host/eventstore"
	"ruyi.local/host/workspace"
)

type patchHunkLine struct {
	kind byte // ' ', '+', '-'
	text string
}

type patchHunk struct {
	oldStart int
	oldCount int
	newStart int
	newCount int
	lines    []patchHunkLine
}

type patchFile struct {
	path  string
	hunks []patchHunk
}

type patchFileResult struct {
	Path       string `json:"path"`
	BeforeHash string `json:"beforeHash"`
	AfterHash  string `json:"afterHash"`
	Hunks      int    `json:"hunks"`
}

func stripPatchPrefix(raw string) string {
	s := strings.TrimSpace(raw)
	if idx := strings.IndexByte(s, '\t'); idx >= 0 {
		s = s[:idx]
	}
	if strings.HasPrefix(s, "a/") || strings.HasPrefix(s, "b/") {
		s = s[2:]
	}
	return s
}

func parseHunkHeader(line string) (oldStart, oldCount, newStart, newCount int, err error) {
	if !strings.HasPrefix(line, "@@ ") {
		return 0, 0, 0, 0, fmt.Errorf("invalid hunk header: %s", line)
	}
	end := strings.Index(line[3:], " @@")
	if end < 0 {
		return 0, 0, 0, 0, fmt.Errorf("unterminated hunk header: %s", line)
	}
	spec := strings.Fields(line[3 : 3+end])
	if len(spec) < 2 || !strings.HasPrefix(spec[0], "-") || !strings.HasPrefix(spec[1], "+") {
		return 0, 0, 0, 0, fmt.Errorf("malformed hunk ranges: %s", line)
	}
	parseRange := func(s string) (int, int, error) {
		parts := strings.SplitN(s, ",", 2)
		start, err := strconv.Atoi(parts[0])
		if err != nil || start < 0 {
			return 0, 0, fmt.Errorf("invalid range start: %s", s)
		}
		count := 1
		if len(parts) == 2 {
			count, err = strconv.Atoi(parts[1])
			if err != nil || count < 0 {
				return 0, 0, fmt.Errorf("invalid range count: %s", s)
			}
		}
		return start, count, nil
	}
	oldStart, oldCount, err = parseRange(spec[0][1:])
	if err != nil {
		return 0, 0, 0, 0, err
	}
	newStart, newCount, err = parseRange(spec[1][1:])
	if err != nil {
		return 0, 0, 0, 0, err
	}
	return oldStart, oldCount, newStart, newCount, nil
}

func parseUnifiedPatch(patchText string) ([]patchFile, error) {
	lines := strings.Split(strings.ReplaceAll(patchText, "\r\n", "\n"), "\n")
	var files []patchFile
	var current *patchFile
	var curHunk *patchHunk
	oldSeen, newSeen := 0, 0

	flushHunk := func() error {
		if curHunk == nil {
			return nil
		}
		if oldSeen != curHunk.oldCount || newSeen != curHunk.newCount {
			return fmt.Errorf("hunk line count mismatch: expected -%d/+%d, got -%d/+%d",
				curHunk.oldCount, curHunk.newCount, oldSeen, newSeen)
		}
		current.hunks = append(current.hunks, *curHunk)
		curHunk = nil
		oldSeen, newSeen = 0, 0
		return nil
	}

	for i := 0; i < len(lines); i++ {
		line := lines[i]
		if curHunk == nil {
			if strings.HasPrefix(line, "--- ") {
				if i+1 >= len(lines) || !strings.HasPrefix(lines[i+1], "+++ ") {
					return nil, fmt.Errorf("expected +++ header after ---")
				}
				target := stripPatchPrefix(strings.TrimPrefix(lines[i+1], "+++ "))
				if target == "" || target == "/dev/null" {
					return nil, fmt.Errorf("patch target deletion or empty path unsupported")
				}
				files = append(files, patchFile{path: target})
				current = &files[len(files)-1]
				i++
				continue
			}
			if strings.HasPrefix(line, "@@") {
				if current == nil {
					return nil, fmt.Errorf("hunk encountered before file header")
				}
				if !strings.HasPrefix(line, "@@ ") {
					return nil, fmt.Errorf("invalid hunk header %q: expected \"@@ -old,len +new,len @@\"", line)
				}
				os_, oc, ns, nc, err := parseHunkHeader(line)
				if err != nil {
					return nil, err
				}
				curHunk = &patchHunk{oldStart: os_, oldCount: oc, newStart: ns, newCount: nc}
				oldSeen, newSeen = 0, 0
				continue
			}
			continue
		}
		if strings.HasPrefix(line, `\ No newline`) {
			continue
		}
		if oldSeen >= curHunk.oldCount && newSeen >= curHunk.newCount {
			if err := flushHunk(); err != nil {
				return nil, err
			}
			i--
			continue
		}
		if line == "" {
			return nil, fmt.Errorf("unexpected empty line inside hunk")
		}
		prefix := line[0]
		text := line[1:]
		switch prefix {
		case ' ':
			oldSeen++
			newSeen++
			curHunk.lines = append(curHunk.lines, patchHunkLine{kind: ' ', text: text})
		case '-':
			oldSeen++
			curHunk.lines = append(curHunk.lines, patchHunkLine{kind: '-', text: text})
		case '+':
			newSeen++
			curHunk.lines = append(curHunk.lines, patchHunkLine{kind: '+', text: text})
		default:
			return nil, fmt.Errorf("unexpected hunk line prefix %q", string(prefix))
		}
	}
	if err := flushHunk(); err != nil {
		return nil, err
	}
	for _, pf := range files {
		if len(pf.hunks) == 0 {
			return nil, fmt.Errorf("patch for %s contains no hunks; expected \"@@ -old,len +new,len @@\"", pf.path)
		}
	}
	return files, nil
}

func applyHunks(content string, hunks []patchHunk) (string, error) {
	hadTrailingNL := strings.HasSuffix(content, "\n")
	trimmed := content
	if hadTrailingNL {
		trimmed = content[:len(content)-1]
	}
	srcLines := []string{}
	if trimmed != "" || content != "" {
		srcLines = strings.Split(trimmed, "\n")
	}
	var out []string
	cursor := 0
	for _, h := range hunks {
		start := h.oldStart - 1
		if h.oldStart == 0 {
			start = 0
		}
		if start < cursor || start > len(srcLines) {
			return "", fmt.Errorf("hunk start %d out of range", h.oldStart)
		}
		out = append(out, srcLines[cursor:start]...)
		idx := start
		for _, hl := range h.lines {
			switch hl.kind {
			case ' ':
				if idx >= len(srcLines) || srcLines[idx] != hl.text {
					return "", fmt.Errorf("context mismatch at line %d", idx+1)
				}
				out = append(out, hl.text)
				idx++
			case '-':
				if idx >= len(srcLines) || srcLines[idx] != hl.text {
					return "", fmt.Errorf("delete mismatch at line %d", idx+1)
				}
				idx++
			case '+':
				out = append(out, hl.text)
			}
		}
		cursor = idx
	}
	out = append(out, srcLines[cursor:]...)
	res := strings.Join(out, "\n")
	if len(out) > 0 && (hadTrailingNL || content == "") {
		res += "\n"
	}
	return res, nil
}

const maxPatchBytes = 4 * 1024 * 1024

type patchParams struct {
	Patch string            `json:"patch"`
	Token *capability.Token `json:"token"`
}

type stagedPatchWrite struct {
	resolved   string
	beforeHash string
	afterHash  string
	after      string
	orig       []byte
	existed    bool
	hunks      int
}

func (s *Server) handleFsPatch(id, rawParams json.RawMessage, sessionID string) *rpcResponse {
	if !s.patchEnabled {
		return toolError(id, "CAPABILITY_DENIED", "patch tool is disabled unless enabled")
	}
	key := effectFixtureKey("fs.patch", rawParams)
	if s.mode == ModeReplay {
		if rec, ok := s.fixtures.GetEffect(key); ok {
			return okResp(id, rec)
		}
		return toolError(id, "REPLAY_MISMATCH", "no recorded fs.patch outcome")
	}
	params, failure := parsePatchParams(rawParams)
	if failure != nil {
		return failure.response(id)
	}
	digest, _, _, _ := s.foldedPolicy(sessionID)
	if err := s.verifier.VerifyAndConsume(capability.Expectation{
		SessionID: sessionID, EffectKind: "FsWrite", Op: "patch", Resource: workspace.SHA256Text(params.Patch), Write: true, PolicyDigest: digest,
	}, params.Token); err != nil {
		return toolError(id, "CAPABILITY_DENIED", capabilityErrorMessage(err))
	}
	if strings.Contains(params.Patch, "*** Begin Patch") || strings.Contains(params.Patch, "*** Update File:") {
		return toolError(id, "INVALID_PATCH", "unsupported '*** Begin Patch' format; use standard unified diff (--- a/path, +++ b/path, @@ -old,len +new,len @@)")
	}
	parsed, err := parseUnifiedPatch(params.Patch)
	if err != nil || len(parsed) == 0 {
		msg := "patch contains no file entries; expected standard unified diff (--- a/path, +++ b/path, @@ -old,len +new,len @@)"
		if err != nil {
			msg = err.Error()
		}
		return toolError(id, "INVALID_PATCH", msg)
	}
	targets, failure := s.resolvePatchTargets(parsed)
	if failure != nil {
		return failure.response(id)
	}
	staged, failure := s.stagePatchWrites(sessionID, parsed, targets)
	if failure != nil {
		return failure.response(id)
	}
	if s.mode == ModeDryRun {
		res := map[string]any{"ok": true, "simulated": true, "files": patchResults(staged)}
		s.fixtures.RecordEffect(key, res)
		return okResp(id, res)
	}
	if code, msg := s.runPreToolHooksWithPaths(sessionID, "patch", targets[0], "", targets); code != "" {
		return toolError(id, code, msg)
	}
	files, failure := s.commitStagedPatch(sessionID, staged, params.Token)
	if failure != nil {
		return failure.response(id)
	}
	res := map[string]any{"ok": true, "files": files}
	if hookOut := s.runPostToolHooksWithPaths(sessionID, "patch", targets[0], "", targets); hookOut != "" {
		res["hookOutput"] = hookOut
	}
	s.fixtures.RecordEffect(key, res)
	return okResp(id, res)
}

func parsePatchParams(rawParams json.RawMessage) (patchParams, *toolFailure) {
	var params patchParams
	if err := json.Unmarshal(rawParams, &params); err != nil || params.Patch == "" {
		return params, &toolFailure{"INVALID_PATCH", "fs.patch requires a non-empty patch string"}
	}
	if len(params.Patch) > maxPatchBytes {
		return params, &toolFailure{"INVALID_PATCH", "patch exceeds 4 MiB limit"}
	}
	return params, nil
}

func (s *Server) resolvePatchTargets(parsed []patchFile) ([]string, *toolFailure) {
	targets := make([]string, len(parsed))
	seen := make(map[string]bool, len(parsed))
	for i, pf := range parsed {
		resolved, err := workspace.ResolvePath(s.roots, pf.path, true)
		if err != nil {
			return nil, &toolFailure{"PATH_DENIED", err.Error()}
		}
		if seen[resolved] {
			return nil, &toolFailure{"INVALID_PATCH", "patch references the same target file multiple times"}
		}
		seen[resolved] = true
		targets[i] = resolved
	}
	return targets, nil
}

func (s *Server) stagePatchWrites(sessionID string, parsed []patchFile, targets []string) ([]stagedPatchWrite, *toolFailure) {
	staged := make([]stagedPatchWrite, 0, len(parsed))
	for i, pf := range parsed {
		resolved := targets[i]
		origBytes, existed, failure := s.readPatchTarget(sessionID, resolved)
		if failure != nil {
			return nil, failure
		}
		orig := string(origBytes)
		next, err := applyHunks(orig, pf.hunks)
		if err != nil {
			return nil, &toolFailure{"PATCH_FAILED", err.Error()}
		}
		staged = append(staged, stagedPatchWrite{
			resolved:   resolved,
			beforeHash: workspace.SHA256Text(orig),
			afterHash:  workspace.SHA256Text(next),
			after:      next,
			orig:       origBytes,
			existed:    existed,
			hunks:      len(pf.hunks),
		})
	}
	return staged, nil
}

func (s *Server) readPatchTarget(sessionID, resolved string) ([]byte, bool, *toolFailure) {
	origBytes, readErr := os.ReadFile(resolved)
	if readErr != nil {
		if !os.IsNotExist(readErr) {
			return nil, false, &toolFailure{"IO_ERROR", readErr.Error()}
		}
		return nil, false, nil
	}
	// Existing files must be read before patching, with the same freshness
	// rule as fs.edit. New files are allowed without a prior read.
	if s.store != nil && sessionID != "" {
		if failure := s.requireFreshRead(sessionID, resolved, origBytes); failure != nil {
			return nil, false, failure
		}
	}
	return origBytes, true, nil
}

func (s *Server) requireFreshRead(sessionID, resolved string, current []byte) *toolFailure {
	obsHash, found, err := s.store.LatestFsObservedHash(sessionID, resolved)
	if err != nil {
		return &toolFailure{"STORE_ERROR", err.Error()}
	}
	if !found {
		return &toolFailure{"STALE_READ", "file must be read before patching"}
	}
	if obsHash != workspace.SHA256Bytes(current) {
		return &toolFailure{"STALE_READ", "file changed since last read; read it again before patching"}
	}
	return nil
}

func (s *Server) commitStagedPatch(sessionID string, staged []stagedPatchWrite, token *capability.Token) ([]patchFileResult, *toolFailure) {
	written := make([]stagedPatchWrite, 0, len(staged))
	for _, st := range staged {
		if err := workspace.AtomicWrite(st.resolved, []byte(st.after), 0o644); err != nil {
			rollbackPatchWrites(written)
			return nil, &toolFailure{"IO_ERROR", err.Error()}
		}
		written = append(written, st)
		s.markStepDirtyPath(st.resolved)
		s.recordPatchObservation(sessionID, st, token)
	}
	return patchResults(staged), nil
}

func rollbackPatchWrites(written []stagedPatchWrite) {
	for i := len(written) - 1; i >= 0; i-- {
		prev := written[i]
		if prev.existed {
			_ = workspace.AtomicWrite(prev.resolved, prev.orig, 0o644)
		} else {
			_ = os.Remove(prev.resolved)
		}
	}
}

func (s *Server) recordPatchObservation(sessionID string, st stagedPatchWrite, token *capability.Token) {
	if s.store == nil || sessionID == "" {
		return
	}
	obs := map[string]any{
		"path":        st.resolved,
		"contentHash": st.afterHash,
		"size":        len(st.after),
	}
	if info, err := os.Stat(st.resolved); err == nil {
		obs["mtimeNs"] = info.ModTime().UnixNano()
	}
	if token != nil && token.Turn > 0 {
		obs["turn"] = token.Turn
	}
	_, _ = s.store.Append(sessionID, []eventstore.EventInput{
		{Type: "fs/observed", Data: obs},
	})
}

func patchResults(staged []stagedPatchWrite) []patchFileResult {
	files := make([]patchFileResult, 0, len(staged))
	for _, st := range staged {
		files = append(files, patchFileResult{
			Path:       st.resolved,
			BeforeHash: st.beforeHash,
			AfterHash:  st.afterHash,
			Hunks:      st.hunks,
		})
	}
	return files
}
