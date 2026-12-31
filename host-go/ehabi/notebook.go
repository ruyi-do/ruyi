package ehabi

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"strings"
	"unicode/utf8"

	"ruyi.local/host/capability"
	"ruyi.local/host/eventstore"
	"ruyi.local/host/workspace"
)

// Notebook tool limits. Content is the source text of a single cell; cells is
// the total number of cells a notebook may hold after an insert.
const (
	NotebookMaxContentBytes = 200 * 1024
	NotebookMaxCells        = 1000
	NotebookReadMaxBytes    = 64 * 1024
)

// notebookDoc is a parsed nbformat 4 notebook that preserves every top-level
// field and every cell field verbatim except for the fields an edit replaces.
type notebookDoc struct {
	top   map[string]json.RawMessage
	cells []map[string]json.RawMessage
}

func parseNotebook(data []byte) (*notebookDoc, error) {
	var top map[string]json.RawMessage
	if err := json.Unmarshal(data, &top); err != nil || top == nil {
		return nil, fmt.Errorf("invalid notebook JSON")
	}
	if nbRaw, ok := top["nbformat"]; ok {
		var nb int
		if err := json.Unmarshal(nbRaw, &nb); err != nil || nb != 4 {
			return nil, fmt.Errorf("notebook nbformat must be 4")
		}
	}
	cellsRaw, ok := top["cells"]
	if !ok {
		return nil, fmt.Errorf("notebook missing cells array")
	}
	var cells []map[string]json.RawMessage
	if err := json.Unmarshal(cellsRaw, &cells); err != nil || cells == nil {
		return nil, fmt.Errorf("notebook cells must be an array of objects")
	}
	for i, cell := range cells {
		if cell == nil {
			return nil, fmt.Errorf("notebook cell %d must be an object", i)
		}
	}
	if len(cells) > NotebookMaxCells {
		return nil, fmt.Errorf("notebook has %d cells; limit is %d", len(cells), NotebookMaxCells)
	}
	return &notebookDoc{top: top, cells: cells}, nil
}

func isNotebookPath(path string) bool {
	return len(path) > len(".ipynb") && strings.HasSuffix(path, ".ipynb")
}

func notebookCellType(cell map[string]json.RawMessage) string {
	var ct string
	if raw, ok := cell["cell_type"]; ok {
		_ = json.Unmarshal(raw, &ct)
	}
	return ct
}

// notebookString accepts the nbformat multiline field shape: either a single
// string or an array of strings (joined without a separator, as Jupyter does).
func notebookString(raw json.RawMessage) (string, error) {
	if len(raw) == 0 || string(raw) == "null" {
		return "", nil
	}
	var single string
	if err := json.Unmarshal(raw, &single); err == nil {
		return single, nil
	}
	var parts []string
	if err := json.Unmarshal(raw, &parts); err == nil {
		return strings.Join(parts, ""), nil
	}
	return "", fmt.Errorf("notebook text field must be a string or array of strings")
}

func notebookOutputTexts(raw json.RawMessage) []string {
	if len(raw) == 0 {
		return nil
	}
	var outs []map[string]json.RawMessage
	if err := json.Unmarshal(raw, &outs); err != nil {
		return nil
	}
	out := make([]string, 0, len(outs))
	for _, o := range outs {
		if t, err := notebookString(o["text"]); err == nil && t != "" {
			out = append(out, t)
			continue
		}
		if dRaw, ok := o["data"]; ok {
			var data map[string]json.RawMessage
			if err := json.Unmarshal(dRaw, &data); err == nil {
				if t, err := notebookString(data["text/plain"]); err == nil && t != "" {
					out = append(out, t)
					continue
				}
			}
		}
		var ename, evalue string
		if e, ok := o["ename"]; ok {
			_ = json.Unmarshal(e, &ename)
		}
		if e, ok := o["evalue"]; ok {
			_ = json.Unmarshal(e, &evalue)
		}
		if ename != "" || evalue != "" {
			out = append(out, strings.TrimSpace(ename+": "+evalue))
		}
	}
	return out
}

// formatNotebook renders the model-facing text listing of a notebook, bounded
// to NotebookReadMaxBytes so a large notebook cannot flood a tool result.
func formatNotebook(doc *notebookDoc) (string, bool) {
	var b strings.Builder
	fmt.Fprintf(&b, "notebook: %d cell(s)\n", len(doc.cells))
	for i, cell := range doc.cells {
		ct := notebookCellType(cell)
		if ct == "" {
			ct = "unknown"
		}
		fmt.Fprintf(&b, "[%d] %s\n", i, ct)
		src, err := notebookString(cell["source"])
		if err != nil {
			src = ""
		}
		if trimmed := strings.TrimRight(src, "\n"); trimmed != "" {
			b.WriteString(trimmed)
			b.WriteByte('\n')
		}
		for oi, text := range notebookOutputTexts(cell["outputs"]) {
			trimmed := strings.TrimRight(text, "\n")
			if trimmed == "" {
				continue
			}
			fmt.Fprintf(&b, "  output[%d]: %s\n", oi, strings.ReplaceAll(trimmed, "\n", "\n    "))
		}
	}
	content := b.String()
	if len(content) <= NotebookReadMaxBytes {
		return content, false
	}
	cut := NotebookReadMaxBytes
	for cut > 0 && !utf8.RuneStart(content[cut]) {
		cut--
	}
	return content[:cut] + "\n[notebook truncated]\n", true
}

func notebookObservedEvent(resolved, contentHash string, size int, info os.FileInfo, turn int) map[string]any {
	obs := map[string]any{
		"path":        resolved,
		"contentHash": contentHash,
		"size":        size,
	}
	if info != nil {
		obs["mtimeNs"] = info.ModTime().UnixNano()
	}
	if turn > 0 {
		obs["turn"] = turn
	}
	return obs
}

func (s *Server) handleNotebookRead(id, rawParams json.RawMessage, sessionID, key string) *rpcResponse {
	deny := func(code, message string) *rpcResponse {
		return okResp(id, map[string]any{"ok": false, "error": map[string]string{"code": code, "message": message}})
	}
	var p struct {
		Path   string            `json:"path"`
		CallID string            `json:"callId"`
		Token  *capability.Token `json:"token"`
	}
	if err := json.Unmarshal(rawParams, &p); err != nil || p.Path == "" {
		return deny("INVALID_ARGS", "notebook requires path")
	}
	if !isNotebookPath(p.Path) {
		return deny("INVALID_ARGS", "notebook path must end with .ipynb")
	}
	resolved, err := workspace.ResolvePath(s.roots, p.Path, false)
	if err != nil {
		code := "PATH_DENIED"
		if errors.Is(err, workspace.ErrNotFound) {
			code = "NOT_FOUND"
		}
		return deny(code, err.Error())
	}
	digest, _, _, _ := s.foldedPolicy(sessionID)
	if err := s.verifier.VerifyAndConsume(capability.Expectation{
		SessionID: sessionID, EffectKind: "FsRead", Op: "notebook", Resource: resolved, Write: false, PolicyDigest: digest,
	}, p.Token); err != nil {
		return deny("CAPABILITY_DENIED", capabilityErrorMessage(err))
	}
	info, err := os.Stat(resolved)
	if err != nil {
		if os.IsNotExist(err) {
			return deny("NOT_FOUND", err.Error())
		}
		return deny("IO_ERROR", err.Error())
	}
	if info.IsDir() {
		return deny("INVALID_ARGS", "notebook path is a directory")
	}
	if info.Size() > MaxFsReadBytes {
		return deny("FILE_TOO_LARGE", fmt.Sprintf("file size %d exceeds read limit %d bytes", info.Size(), MaxFsReadBytes))
	}
	data, err := os.ReadFile(resolved)
	if err != nil {
		return deny("IO_ERROR", err.Error())
	}
	doc, err := parseNotebook(data)
	if err != nil {
		return deny("INVALID_ARGS", err.Error())
	}
	contentHash := workspace.SHA256Bytes(data)
	// Model reads (callId present) record fs/observed so a follow-up notebook
	// edit satisfies read-before-write freshness just like a plain fs.read.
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
	content, truncated := formatNotebook(doc)
	res := map[string]any{
		"ok":          true,
		"path":        resolved,
		"content":     content,
		"cells":       len(doc.cells),
		"size":        len(data),
		"contentHash": contentHash,
	}
	if truncated {
		res["truncated"] = true
	}
	if s.mode == ModeDryRun {
		res["simulated"] = true
	}
	s.fixtures.RecordEffect(key, res)
	return okResp(id, res)
}

type notebookWriteParams struct {
	Path     string            `json:"path"`
	Action   string            `json:"action"`
	Index    *int              `json:"index"`
	CellType string            `json:"cellType"`
	Content  *string           `json:"content"`
	Token    *capability.Token `json:"token"`
}

func parseNotebookWriteParams(rawParams json.RawMessage) (notebookWriteParams, string, *toolFailure) {
	var p notebookWriteParams
	if err := json.Unmarshal(rawParams, &p); err != nil || p.Path == "" {
		return p, "", &toolFailure{"INVALID_ARGS", "notebook requires path and action"}
	}
	if !isNotebookPath(p.Path) {
		return p, "", &toolFailure{"INVALID_ARGS", "notebook path must end with .ipynb"}
	}
	if p.Index == nil || *p.Index < 0 {
		return p, "", &toolFailure{"INVALID_ARGS", "notebook edit requires a non-negative index"}
	}
	content := ""
	if p.Content != nil {
		content = *p.Content
	}
	switch p.Action {
	case "replace_cell":
		if p.Content == nil {
			return p, content, &toolFailure{"INVALID_ARGS", "replace_cell requires content"}
		}
	case "insert_cell":
		if p.Content == nil {
			return p, content, &toolFailure{"INVALID_ARGS", "insert_cell requires content"}
		}
		if p.CellType != "code" && p.CellType != "markdown" {
			return p, content, &toolFailure{"INVALID_ARGS", "insert_cell requires cellType code or markdown"}
		}
	case "delete_cell":
	default:
		return p, content, &toolFailure{"INVALID_ARGS", "notebook action must be replace_cell, insert_cell, or delete_cell"}
	}
	if len(content) > NotebookMaxContentBytes {
		return p, content, &toolFailure{"INVALID_ARGS", fmt.Sprintf("content size %d exceeds notebook limit %d bytes", len(content), NotebookMaxContentBytes)}
	}
	return p, content, nil
}

func (s *Server) handleNotebookWrite(id, rawParams json.RawMessage, sessionID, key string) *rpcResponse {
	p, content, failure := parseNotebookWriteParams(rawParams)
	if failure != nil {
		return failure.response(id)
	}
	resolved, err := workspace.ResolvePath(s.roots, p.Path, false)
	if err != nil {
		code := "PATH_DENIED"
		if errors.Is(err, workspace.ErrNotFound) {
			code = "NOT_FOUND"
		}
		return toolError(id, code, err.Error())
	}
	digest, _, _, _ := s.foldedPolicy(sessionID)
	if err := s.verifier.VerifyAndConsume(capability.Expectation{
		SessionID: sessionID, EffectKind: "FsWrite", Op: "notebook", Resource: resolved, Write: true, PolicyDigest: digest,
	}, p.Token); err != nil {
		return toolError(id, "CAPABILITY_DENIED", capabilityErrorMessage(err))
	}
	origBytes, err := os.ReadFile(resolved)
	if err != nil {
		if os.IsNotExist(err) {
			return toolError(id, "NOT_FOUND", err.Error())
		}
		return toolError(id, "IO_ERROR", err.Error())
	}
	if failure := s.requireNotebookFreshRead(sessionID, resolved, origBytes); failure != nil {
		return failure.response(id)
	}
	doc, err := parseNotebook(origBytes)
	if err != nil {
		return toolError(id, "INVALID_ARGS", err.Error())
	}
	if failure := applyNotebookEdit(doc, p, content); failure != nil {
		return failure.response(id)
	}
	nextBytes, failure := encodeNotebook(doc)
	if failure != nil {
		return failure.response(id)
	}
	idx := *p.Index
	nextHash := workspace.SHA256Bytes(nextBytes)
	res := map[string]any{
		"ok":          true,
		"path":        resolved,
		"action":      p.Action,
		"index":       idx,
		"cells":       len(doc.cells),
		"size":        len(nextBytes),
		"contentHash": nextHash,
	}
	if s.mode == ModeDryRun {
		res["simulated"] = true
		s.fixtures.RecordEffect(key, res)
		return okResp(id, res)
	}
	if code, msg := s.runPreToolHooks(sessionID, "write", resolved, ""); code != "" {
		return toolError(id, code, msg)
	}
	if err := workspace.AtomicWrite(resolved, nextBytes, 0o644); err != nil {
		return toolError(id, "IO_ERROR", err.Error())
	}
	s.markStepDirtyPath(resolved)
	s.recordNotebookObservation(sessionID, resolved, nextHash, len(nextBytes), p.Token)
	if hookOut := s.runPostToolHooks(sessionID, "write", resolved, ""); hookOut != "" {
		res["hookOutput"] = hookOut
	}
	s.fixtures.RecordEffect(key, res)
	return okResp(id, res)
}

func (s *Server) requireNotebookFreshRead(sessionID, resolved string, current []byte) *toolFailure {
	if s.store == nil || sessionID == "" {
		return nil
	}
	obsHash, found, err := s.store.LatestFsObservedHash(sessionID, resolved)
	if err != nil {
		return &toolFailure{"STORE_ERROR", err.Error()}
	}
	if !found {
		return &toolFailure{"STALE_READ", "notebook must be read before editing"}
	}
	if obsHash != workspace.SHA256Bytes(current) {
		return &toolFailure{"STALE_READ", "notebook changed since last read; read it again before editing"}
	}
	return nil
}

func applyNotebookEdit(doc *notebookDoc, p notebookWriteParams, content string) *toolFailure {
	idx := *p.Index
	switch p.Action {
	case "replace_cell":
		if idx < 0 || idx >= len(doc.cells) {
			return &toolFailure{"INVALID_ARGS", fmt.Sprintf("cell index %d out of range (cells=%d)", idx, len(doc.cells))}
		}
		cell := doc.cells[idx]
		srcJSON, _ := json.Marshal(content)
		cell["source"] = srcJSON
		if notebookCellType(cell) == "code" {
			cell["outputs"] = json.RawMessage("[]")
			cell["execution_count"] = json.RawMessage("null")
		}
		doc.cells[idx] = cell
	case "insert_cell":
		if len(doc.cells) >= NotebookMaxCells {
			return &toolFailure{"INVALID_ARGS", fmt.Sprintf("notebook cell limit %d reached", NotebookMaxCells)}
		}
		if idx < 0 || idx > len(doc.cells) {
			return &toolFailure{"INVALID_ARGS", fmt.Sprintf("insert index %d out of range (cells=%d)", idx, len(doc.cells))}
		}
		ctJSON, _ := json.Marshal(p.CellType)
		srcJSON, _ := json.Marshal(content)
		cell := map[string]json.RawMessage{
			"cell_type": ctJSON,
			"metadata":  json.RawMessage("{}"),
			"source":    srcJSON,
		}
		if p.CellType == "code" {
			cell["outputs"] = json.RawMessage("[]")
			cell["execution_count"] = json.RawMessage("null")
		}
		next := make([]map[string]json.RawMessage, 0, len(doc.cells)+1)
		next = append(next, doc.cells[:idx]...)
		next = append(next, cell)
		next = append(next, doc.cells[idx:]...)
		doc.cells = next
	case "delete_cell":
		if idx < 0 || idx >= len(doc.cells) {
			return &toolFailure{"INVALID_ARGS", fmt.Sprintf("cell index %d out of range (cells=%d)", idx, len(doc.cells))}
		}
		doc.cells = append(doc.cells[:idx], doc.cells[idx+1:]...)
	}
	return nil
}

func encodeNotebook(doc *notebookDoc) ([]byte, *toolFailure) {
	cellsJSON, err := json.Marshal(doc.cells)
	if err != nil {
		return nil, &toolFailure{"IO_ERROR", err.Error()}
	}
	doc.top["cells"] = cellsJSON
	nextBytes, err := json.MarshalIndent(doc.top, "", "  ")
	if err != nil {
		return nil, &toolFailure{"IO_ERROR", err.Error()}
	}
	return append(nextBytes, '\n'), nil
}

func (s *Server) recordNotebookObservation(sessionID, resolved, contentHash string, size int, token *capability.Token) {
	if s.store == nil || sessionID == "" {
		return
	}
	var info os.FileInfo
	if st, err := os.Stat(resolved); err == nil {
		info = st
	}
	turn := 0
	if token != nil {
		turn = token.Turn
	}
	obs := notebookObservedEvent(resolved, contentHash, size, info, turn)
	_, _ = s.store.Append(sessionID, []eventstore.EventInput{
		{Type: "fs/observed", Data: obs},
	})
}
