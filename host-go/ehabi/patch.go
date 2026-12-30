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
			if strings.HasPrefix(line, "@@ ") {
				if current == nil {
					return nil, fmt.Errorf("hunk encountered before file header")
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

func (s *Server) handleFsPatch(id, rawParams json.RawMessage, sessionID string) *rpcResponse {
	if !s.patchEnabled {
		return okResp(id, map[string]any{
			"ok":    false,
			"error": map[string]string{"code": "CAPABILITY_DENIED", "message": "patch tool is disabled unless enabled"},
		})
	}
	key := effectFixtureKey("fs.patch", rawParams)
	if s.mode == ModeReplay {
		if rec, ok := s.fixtures.GetEffect(key); ok {
			return okResp(id, rec)
		}
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": "REPLAY_MISMATCH", "message": "no recorded fs.patch outcome"}})
	}
	var p struct {
		Patch string            `json:"patch"`
		Token *capability.Token `json:"token"`
	}
	if err := json.Unmarshal(rawParams, &p); err != nil || p.Patch == "" {
		return okResp(id, map[string]any{
			"ok":    false,
			"error": map[string]string{"code": "INVALID_PATCH", "message": "fs.patch requires a non-empty patch string"},
		})
	}
	if len(p.Patch) > maxPatchBytes {
		return okResp(id, map[string]any{
			"ok":    false,
			"error": map[string]string{"code": "INVALID_PATCH", "message": "patch exceeds 4 MiB limit"},
		})
	}
	digest, _, _, _ := s.foldedPolicy(sessionID)
	if err := s.verifier.VerifyAndConsume(capability.Expectation{
		SessionID: sessionID, EffectKind: "FsWrite", Op: "patch", Resource: workspace.SHA256Text(p.Patch), Write: true, PolicyDigest: digest,
	}, p.Token); err != nil {
		return okResp(id, map[string]any{
			"ok":    false,
			"error": map[string]string{"code": "CAPABILITY_DENIED", "message": err.Error()},
		})
	}
	parsed, err := parseUnifiedPatch(p.Patch)
	if err != nil || len(parsed) == 0 {
		msg := "patch contains no file entries"
		if err != nil {
			msg = err.Error()
		}
		return okResp(id, map[string]any{
			"ok":    false,
			"error": map[string]string{"code": "INVALID_PATCH", "message": msg},
		})
	}

	type stagedWrite struct {
		resolved   string
		beforeHash string
		afterHash  string
		after      string
		orig       []byte
		existed    bool
		hunks      int
	}
	targets := make([]string, len(parsed))
	seenTargets := make(map[string]bool, len(parsed))
	for i, pf := range parsed {
		resolved, rErr := workspace.ResolvePath(s.roots, pf.path, true)
		if rErr != nil {
			return okResp(id, map[string]any{
				"ok":    false,
				"error": map[string]string{"code": "PATH_DENIED", "message": rErr.Error()},
			})
		}
		if seenTargets[resolved] {
			return okResp(id, map[string]any{
				"ok":    false,
				"error": map[string]string{"code": "INVALID_PATCH", "message": "patch references the same target file multiple times"},
			})
		}
		seenTargets[resolved] = true
		targets[i] = resolved
	}
	staged := make([]stagedWrite, 0, len(parsed))
	for i, pf := range parsed {
		resolved := targets[i]
		origBytes, readErr := os.ReadFile(resolved)
		orig := ""
		existed := false
		if readErr == nil {
			orig = string(origBytes)
			existed = true
		} else if !os.IsNotExist(readErr) {
			return okResp(id, map[string]any{
				"ok":    false,
				"error": map[string]string{"code": "IO_ERROR", "message": readErr.Error()},
			})
		}
		// Existing files must be read before patching, with the same freshness
		// rule as fs.edit. New files are allowed without a prior read.
		if existed && s.store != nil && sessionID != "" {
			curHash := workspace.SHA256Bytes(origBytes)
			obsHash, found, obsErr := s.store.LatestFsObservedHash(sessionID, resolved)
			if obsErr != nil {
				return okResp(id, map[string]any{
					"ok":    false,
					"error": map[string]string{"code": "STORE_ERROR", "message": obsErr.Error()},
				})
			}
			if !found {
				return okResp(id, map[string]any{
					"ok":    false,
					"error": map[string]string{"code": "STALE_READ", "message": "file must be read before patching"},
				})
			}
			if obsHash != curHash {
				return okResp(id, map[string]any{
					"ok":    false,
					"error": map[string]string{"code": "STALE_READ", "message": "file changed since last read; read it again before patching"},
				})
			}
		}
		next, aErr := applyHunks(orig, pf.hunks)
		if aErr != nil {
			return okResp(id, map[string]any{
				"ok":    false,
				"error": map[string]string{"code": "PATCH_FAILED", "message": aErr.Error()},
			})
		}
		staged = append(staged, stagedWrite{
			resolved:   resolved,
			beforeHash: workspace.SHA256Text(orig),
			afterHash:  workspace.SHA256Text(next),
			after:      next,
			orig:       origBytes,
			existed:    existed,
			hunks:      len(pf.hunks),
		})
	}

	files := make([]patchFileResult, 0, len(staged))
	if s.mode == ModeDryRun {
		for _, st := range staged {
			files = append(files, patchFileResult{
				Path:       st.resolved,
				BeforeHash: st.beforeHash,
				AfterHash:  st.afterHash,
				Hunks:      st.hunks,
			})
		}
		res := map[string]any{"ok": true, "simulated": true, "files": files}
		s.fixtures.RecordEffect(key, res)
		return okResp(id, res)
	}
	if code, msg := s.runPreToolHooks(sessionID, "patch", targets[0], ""); code != "" {
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": code, "message": msg}})
	}
	written := make([]stagedWrite, 0, len(staged))
	for _, st := range staged {
		if err := workspace.AtomicWrite(st.resolved, []byte(st.after), 0o644); err != nil {
			for i := len(written) - 1; i >= 0; i-- {
				prev := written[i]
				if prev.existed {
					_ = workspace.AtomicWrite(prev.resolved, prev.orig, 0o644)
				} else {
					_ = os.Remove(prev.resolved)
				}
			}
			return okResp(id, map[string]any{
				"ok":    false,
				"error": map[string]string{"code": "IO_ERROR", "message": err.Error()},
			})
		}
		written = append(written, st)
		s.markStepDirtyPath(st.resolved)
		if s.store != nil && sessionID != "" {
			obs := map[string]any{
				"path":        st.resolved,
				"contentHash": st.afterHash,
				"size":        len(st.after),
			}
			if info, stErr := os.Stat(st.resolved); stErr == nil {
				obs["mtimeNs"] = info.ModTime().UnixNano()
			}
			if p.Token != nil && p.Token.Turn > 0 {
				obs["turn"] = p.Token.Turn
			}
			_, _ = s.store.Append(sessionID, []eventstore.EventInput{
				{Type: "fs/observed", Data: obs},
			})
		}
		files = append(files, patchFileResult{
			Path:       st.resolved,
			BeforeHash: st.beforeHash,
			AfterHash:  st.afterHash,
			Hunks:      st.hunks,
		})
	}
	res := map[string]any{"ok": true, "files": files}
	if hookOut := s.runPostToolHooks(sessionID, "patch", targets[0], ""); hookOut != "" {
		res["hookOutput"] = hookOut
	}
	s.fixtures.RecordEffect(key, res)
	return okResp(id, res)
}
