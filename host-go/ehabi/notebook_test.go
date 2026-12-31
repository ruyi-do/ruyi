package ehabi

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"ruyi.local/host/capability"
	"ruyi.local/host/eventstore"
	"ruyi.local/host/workspace"
)

const notebookTestFixture = `{
  "cells": [
    {"cell_type": "markdown", "metadata": {}, "source": ["# Title\n", "Intro"]},
    {"cell_type": "code", "execution_count": 2, "metadata": {"tags": ["keep"]}, "source": "print('hi')\n", "outputs": [
      {"output_type": "stream", "name": "stdout", "text": ["hi\n"]},
      {"output_type": "execute_result", "data": {"text/plain": ["1"]}, "metadata": {}, "execution_count": 2},
      {"output_type": "error", "ename": "ValueError", "evalue": "boom", "traceback": []}
    ]}
  ],
  "metadata": {"kernelspec": {"name": "python3", "display_name": "Python 3"}},
  "nbformat": 4,
  "nbformat_minor": 5,
  "custom": {"keep": true}
}
`

type notebookHarness struct {
	srv    *Server
	ctx    context.Context
	root   string
	parent string
	digest string
	store  *eventstore.Store
}

func newNotebookHarness(t *testing.T, mode string, fixtures *FixtureStore, notebookJSON string) *notebookHarness {
	t.Helper()
	parentDir := t.TempDir()
	parent, err := filepath.EvalSymlinks(parentDir)
	if err != nil {
		t.Fatal(err)
	}
	root := filepath.Join(parent, "ws")
	if err := os.MkdirAll(root, 0o755); err != nil {
		t.Fatal(err)
	}
	if notebookJSON != "" {
		if err := os.WriteFile(filepath.Join(root, "nb.ipynb"), []byte(notebookJSON), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { store.Close() })
	srv := NewServer(Options{Store: store, WorkspaceRoots: []string{root}, Mode: mode, Fixtures: fixtures})
	ctx := context.Background()
	initRaw, _ := json.Marshal(map[string]any{
		"jsonrpc": "2.0", "id": 1, "method": "ehabi.initialize",
		"params": map[string]any{"protocolVersion": "1", "sessionId": "ses_nb"},
	})
	resp := srv.Handle(ctx, initRaw)
	if resp == nil || resp.Error != nil {
		t.Fatalf("initialize failed: %+v", resp)
	}
	result, ok := resp.Result.(map[string]any)
	if !ok {
		t.Fatalf("unexpected initialize result: %+v", resp.Result)
	}
	digest, _ := result["policyDigest"].(string)
	if digest == "" {
		t.Fatalf("initialize returned empty digest: %+v", result)
	}
	return &notebookHarness{srv: srv, ctx: ctx, root: root, parent: parent, digest: digest, store: store}
}

func (h *notebookHarness) target() string {
	return filepath.Join(h.root, "nb.ipynb")
}

func (h *notebookHarness) token(capID, kind, op, resource string, write bool) *capability.Token {
	now := time.Now().UnixMilli()
	return &capability.Token{
		CapID: capID, SessionID: "ses_nb", Turn: 1, Step: 1,
		EffectKind: kind, Ops: []string{op}, Resources: []string{resource},
		Write: write, Preset: "build", PolicyDigest: h.digest, IssuedAt: now, ExpiresAt: now + 60000,
	}
}

func (h *notebookHarness) rpc(t *testing.T, id int, method string, params map[string]any) map[string]any {
	t.Helper()
	raw, err := json.Marshal(params)
	if err != nil {
		t.Fatal(err)
	}
	req, err := json.Marshal(map[string]any{"jsonrpc": "2.0", "id": id, "method": method, "params": json.RawMessage(raw)})
	if err != nil {
		t.Fatal(err)
	}
	resp := h.srv.Handle(h.ctx, req)
	if resp == nil || resp.Error != nil {
		t.Fatalf("unexpected rpc error: %+v", resp)
	}
	m, ok := resp.Result.(map[string]any)
	if !ok {
		t.Fatalf("unexpected result: %+v", resp.Result)
	}
	return m
}

func (h *notebookHarness) readReq(t *testing.T, id int, capID, op, callID string) map[string]any {
	t.Helper()
	params := map[string]any{"op": "notebook", "path": "nb.ipynb", "token": h.token(capID, "FsRead", op, h.target(), false)}
	if callID != "" {
		params["callId"] = callID
	}
	return h.rpc(t, id, "fs.read", params)
}

func (h *notebookHarness) writeReq(t *testing.T, id int, capID, op, resource, action string, index any, cellType, content any, withContent bool) map[string]any {
	t.Helper()
	params := map[string]any{
		"op": "notebook", "path": "nb.ipynb", "action": action,
		"token": h.token(capID, "FsWrite", op, resource, true),
	}
	if index != nil {
		params["index"] = index
	}
	if cellType != nil {
		params["cellType"] = cellType
	}
	if withContent {
		params["content"] = content
	}
	return h.rpc(t, id, "fs.write", params)
}

func notebookInt(v any) int {
	switch n := v.(type) {
	case int:
		return n
	case int64:
		return int(n)
	case float64:
		return int(n)
	case json.Number:
		i, _ := n.Int64()
		return int(i)
	}
	return -1
}

func notebookErrorCode(m map[string]any) string {
	switch e := m["error"].(type) {
	case map[string]string:
		return e["code"]
	case map[string]any:
		code, _ := e["code"].(string)
		return code
	}
	return ""
}

func readNotebookJSON(t *testing.T, path string) map[string]any {
	t.Helper()
	raw, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	var doc map[string]any
	if err := json.Unmarshal(raw, &doc); err != nil {
		t.Fatalf("notebook is not valid JSON: %v\n%s", err, raw)
	}
	return doc
}

func notebookCells(t *testing.T, doc map[string]any) []any {
	t.Helper()
	cells, ok := doc["cells"].([]any)
	if !ok {
		t.Fatalf("notebook cells missing: %+v", doc)
	}
	return cells
}

func notebookSourceText(v any) string {
	switch s := v.(type) {
	case string:
		return s
	case []any:
		var b strings.Builder
		for _, part := range s {
			if text, ok := part.(string); ok {
				b.WriteString(text)
			}
		}
		return b.String()
	}
	return ""
}

func TestNotebookReadFormatsCellsAndRecordsObserved(t *testing.T) {
	h := newNotebookHarness(t, ModeReal, NewFixtureStore(), notebookTestFixture)
	res := h.readReq(t, 2, "cap_nb_r1", "notebook", "call_nb_read")
	if res["ok"] != true {
		t.Fatalf("notebook read failed: %+v", res)
	}
	content, _ := res["content"].(string)
	wantParts := []string{
		"notebook: 2 cell(s)\n",
		"[0] markdown\n# Title\nIntro\n",
		"[1] code\nprint('hi')\n",
		"  output[0]: hi\n",
		"  output[1]: 1\n",
		"  output[2]: ValueError: boom\n",
	}
	for _, part := range wantParts {
		if !strings.Contains(content, part) {
			t.Fatalf("notebook content missing %q:\n%s", part, content)
		}
	}
	if notebookInt(res["cells"]) != 2 {
		t.Fatalf("cells = %v, want 2", res["cells"])
	}
	wantHash := workspace.SHA256Text(notebookTestFixture)
	if res["contentHash"] != wantHash || notebookInt(res["size"]) != len(notebookTestFixture) {
		t.Fatalf("size/hash mismatch: %+v want hash %s size %d", res, wantHash, len(notebookTestFixture))
	}
	if res["path"] != h.target() {
		t.Fatalf("path = %v, want %s", res["path"], h.target())
	}
	obsHash, found, err := h.store.LatestFsObservedHash("ses_nb", h.target())
	if err != nil || !found || obsHash != wantHash {
		t.Fatalf("fs/observed = (%q, %v, %v), want %q", obsHash, found, err, wantHash)
	}
	// Internal reads (no callId) must not append another fs/observed event.
	if res2 := h.readReq(t, 3, "cap_nb_r2", "notebook", ""); res2["ok"] != true {
		t.Fatalf("internal notebook read failed: %+v", res2)
	}
	evs, _ := h.store.ReadAfter("ses_nb", -1)
	observed := 0
	for _, ev := range evs {
		if ev.Type == "fs/observed" {
			observed++
		}
	}
	if observed != 1 {
		t.Fatalf("fs/observed count = %d, want 1", observed)
	}
}

func TestNotebookReadRejectsInvalidArgsAndTokens(t *testing.T) {
	h := newNotebookHarness(t, ModeReal, NewFixtureStore(), notebookTestFixture)
	if res := h.readReq(t, 2, "cap_bad_op", "read", "call_1"); res["ok"] != false || notebookErrorCode(res) != "CAPABILITY_DENIED" {
		t.Fatalf("expected CAPABILITY_DENIED for op=read token, got %+v", res)
	}
	badRes := h.rpc(t, 3, "fs.read", map[string]any{
		"op": "notebook", "path": "nb.ipynb",
		"token": h.token("cap_bad_res", "FsRead", "notebook", filepath.Join(h.root, "other.ipynb"), false),
	})
	if badRes["ok"] != false || notebookErrorCode(badRes) != "CAPABILITY_DENIED" {
		t.Fatalf("expected CAPABILITY_DENIED for wrong resource, got %+v", badRes)
	}
	noTok := h.rpc(t, 4, "fs.read", map[string]any{"op": "notebook", "path": "nb.ipynb"})
	if noTok["ok"] != false || notebookErrorCode(noTok) != "CAPABILITY_DENIED" {
		t.Fatalf("expected CAPABILITY_DENIED without token, got %+v", noTok)
	}
	if res := h.rpc(t, 5, "fs.read", map[string]any{"op": "notebook", "path": "notes.txt", "token": h.token("cap_ext", "FsRead", "notebook", filepath.Join(h.root, "notes.txt"), false)}); res["ok"] != false || notebookErrorCode(res) != "INVALID_ARGS" {
		t.Fatalf("expected INVALID_ARGS for non-ipynb path, got %+v", res)
	}
	if err := os.WriteFile(filepath.Join(h.root, "broken.ipynb"), []byte("not json"), 0o644); err != nil {
		t.Fatal(err)
	}
	broken := h.rpc(t, 6, "fs.read", map[string]any{
		"op": "notebook", "path": "broken.ipynb",
		"token": h.token("cap_broken", "FsRead", "notebook", filepath.Join(h.root, "broken.ipynb"), false),
	})
	if broken["ok"] != false || notebookErrorCode(broken) != "INVALID_ARGS" {
		t.Fatalf("expected INVALID_ARGS for invalid notebook JSON, got %+v", broken)
	}
	if res := h.rpc(t, 7, "fs.read", map[string]any{
		"op": "notebook", "path": "missing.ipynb",
		"token": h.token("cap_missing", "FsRead", "notebook", filepath.Join(h.root, "missing.ipynb"), false),
	}); res["ok"] != false || notebookErrorCode(res) != "NOT_FOUND" {
		t.Fatalf("expected NOT_FOUND for missing notebook, got %+v", res)
	}
}

func TestNotebookReadTruncatesLargeContent(t *testing.T) {
	bigSource := strings.Repeat("line of code\n", 6000)
	fixture, _ := json.Marshal(map[string]any{
		"nbformat": 4, "nbformat_minor": 5, "metadata": map[string]any{},
		"cells": []any{map[string]any{"cell_type": "code", "metadata": map[string]any{}, "source": bigSource, "outputs": []any{}, "execution_count": nil}},
	})
	h := newNotebookHarness(t, ModeReal, NewFixtureStore(), string(fixture))
	res := h.readReq(t, 2, "cap_big", "notebook", "call_big")
	if res["ok"] != true || res["truncated"] != true {
		t.Fatalf("expected truncated notebook read, got %+v", res)
	}
	content, _ := res["content"].(string)
	if len(content) > NotebookReadMaxBytes+len("\n[notebook truncated]\n") {
		t.Fatalf("truncated content len = %d, want <= %d", len(content), NotebookReadMaxBytes)
	}
	if !strings.HasSuffix(content, "\n[notebook truncated]\n") {
		t.Fatalf("truncated content missing marker")
	}
}

func TestNotebookEditActionsAndFreshness(t *testing.T) {
	h := newNotebookHarness(t, ModeReal, NewFixtureStore(), notebookTestFixture)
	target := h.target()
	// Editing before reading -> STALE_READ.
	if res := h.writeReq(t, 2, "cap_w0", "notebook", target, "replace_cell", 1, nil, "print('new')\n", true); res["ok"] != false || notebookErrorCode(res) != "STALE_READ" {
		t.Fatalf("expected STALE_READ before read, got %+v", res)
	}
	// Model read records fs/observed and unlocks edits.
	if res := h.readReq(t, 3, "cap_r1", "notebook", "call_nb_1"); res["ok"] != true {
		t.Fatalf("notebook read failed: %+v", res)
	}
	// replace_cell replaces source and clears code outputs/execution_count.
	if res := h.writeReq(t, 4, "cap_w1", "notebook", target, "replace_cell", 1, nil, "print('new')\n", true); res["ok"] != true {
		t.Fatalf("replace_cell failed: %+v", res)
	}
	doc := readNotebookJSON(t, target)
	cells := notebookCells(t, doc)
	if len(cells) != 2 {
		t.Fatalf("cells after replace = %d, want 2", len(cells))
	}
	c0 := cells[0].(map[string]any)
	if notebookSourceText(c0["source"]) != "# Title\nIntro" {
		t.Fatalf("cell 0 changed: %+v", c0)
	}
	c1 := cells[1].(map[string]any)
	if c1["source"] != "print('new')\n" {
		t.Fatalf("cell 1 source = %v", c1["source"])
	}
	if outs, ok := c1["outputs"].([]any); !ok || len(outs) != 0 {
		t.Fatalf("code cell outputs not cleared: %+v", c1["outputs"])
	}
	if ec, ok := c1["execution_count"]; !ok || ec != nil {
		t.Fatalf("code cell execution_count not reset to null: %+v", ec)
	}
	if doc["custom"] == nil || doc["nbformat_minor"] != float64(5) || doc["nbformat"] != float64(4) {
		t.Fatalf("top-level fields not preserved: %+v", doc)
	}
	// Chained edit succeeds without re-reading because the write refreshed fs/observed.
	if res := h.writeReq(t, 5, "cap_w2", "notebook", target, "replace_cell", 1, nil, "print('again')\n", true); res["ok"] != true {
		t.Fatalf("chained replace_cell failed: %+v", res)
	}
	// insert_cell at index 1 inserts before the existing cell.
	insert := h.writeReq(t, 6, "cap_w3", "notebook", target, "insert_cell", 1, "markdown", "## Inserted", true)
	if insert["ok"] != true || notebookInt(insert["cells"]) != 3 || notebookInt(insert["index"]) != 1 || insert["action"] != "insert_cell" {
		t.Fatalf("insert_cell failed: %+v", insert)
	}
	doc = readNotebookJSON(t, target)
	cells = notebookCells(t, doc)
	if len(cells) != 3 {
		t.Fatalf("cells after insert = %d, want 3", len(cells))
	}
	ins := cells[1].(map[string]any)
	if ins["cell_type"] != "markdown" || ins["source"] != "## Inserted" {
		t.Fatalf("inserted cell mismatch: %+v", ins)
	}
	if _, hasOutputs := ins["outputs"]; hasOutputs {
		t.Fatalf("markdown cell must not have outputs: %+v", ins)
	}
	if md, ok := ins["metadata"].(map[string]any); !ok || len(md) != 0 {
		t.Fatalf("inserted cell metadata = %v, want {}", ins["metadata"])
	}
	if cells[2].(map[string]any)["source"] != "print('again')\n" {
		t.Fatalf("insert did not preserve following cell: %+v", cells[2])
	}
	// insert_cell at index == len appends; a code cell gets empty outputs and null execution_count.
	if res := h.writeReq(t, 7, "cap_w4", "notebook", target, "insert_cell", 3, "code", "x = 1", true); res["ok"] != true || notebookInt(res["cells"]) != 4 {
		t.Fatalf("append insert_cell failed: %+v", res)
	}
	doc = readNotebookJSON(t, target)
	appended := notebookCells(t, doc)[3].(map[string]any)
	if appended["cell_type"] != "code" || appended["source"] != "x = 1" {
		t.Fatalf("appended code cell mismatch: %+v", appended)
	}
	if outs, ok := appended["outputs"].([]any); !ok || len(outs) != 0 {
		t.Fatalf("appended code cell outputs = %v, want []", appended["outputs"])
	}
	if ec, ok := appended["execution_count"]; !ok || ec != nil {
		t.Fatalf("appended code cell execution_count = %v, want null", appended["execution_count"])
	}
	// delete_cell removes the cell at index.
	if res := h.writeReq(t, 8, "cap_w5", "notebook", target, "delete_cell", 0, nil, nil, false); res["ok"] != true || notebookInt(res["cells"]) != 3 {
		t.Fatalf("delete_cell failed: %+v", res)
	}
	doc = readNotebookJSON(t, target)
	if notebookCells(t, doc)[0].(map[string]any)["source"] != "## Inserted" {
		t.Fatalf("delete_cell removed wrong cell: %+v", doc)
	}
	// External modification invalidates freshness -> STALE_READ.
	if err := os.WriteFile(target, append([]byte(" \n"), mustReadFile(t, target)...), 0o644); err != nil {
		t.Fatal(err)
	}
	if res := h.writeReq(t, 9, "cap_w6", "notebook", target, "delete_cell", 0, nil, nil, false); res["ok"] != false || notebookErrorCode(res) != "STALE_READ" {
		t.Fatalf("expected STALE_READ after external change, got %+v", res)
	}
}

func mustReadFile(t *testing.T, path string) []byte {
	t.Helper()
	b, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	return b
}

func TestNotebookWriteValidationAndPathDenied(t *testing.T) {
	h := newNotebookHarness(t, ModeReal, NewFixtureStore(), notebookTestFixture)
	target := h.target()
	if res := h.readReq(t, 2, "cap_r1", "notebook", "call_v1"); res["ok"] != true {
		t.Fatalf("notebook read failed: %+v", res)
	}
	before := mustReadFile(t, target)
	cases := []struct {
		name       string
		capID      string
		op         string
		path       string
		resource   string
		action     string
		index      any
		cellType   any
		content    any
		hasContent bool
		wantCode   string
	}{
		{"replace out of range", "c1", "notebook", "nb.ipynb", target, "replace_cell", 5, nil, "x", true, "INVALID_ARGS"},
		{"delete out of range", "c2", "notebook", "nb.ipynb", target, "delete_cell", 2, nil, nil, false, "INVALID_ARGS"},
		{"insert past end", "c3", "notebook", "nb.ipynb", target, "insert_cell", 4, "markdown", "x", true, "INVALID_ARGS"},
		{"insert invalid cellType", "c4", "notebook", "nb.ipynb", target, "insert_cell", 0, "raw", "x", true, "INVALID_ARGS"},
		{"insert missing cellType", "c5", "notebook", "nb.ipynb", target, "insert_cell", 0, nil, "x", true, "INVALID_ARGS"},
		{"replace missing content", "c6", "notebook", "nb.ipynb", target, "replace_cell", 0, nil, nil, false, "INVALID_ARGS"},
		{"insert missing content", "c7", "notebook", "nb.ipynb", target, "insert_cell", 0, "markdown", nil, false, "INVALID_ARGS"},
		{"negative index", "c8", "notebook", "nb.ipynb", target, "delete_cell", -1, nil, nil, false, "INVALID_ARGS"},
		{"missing index", "c9", "notebook", "nb.ipynb", target, "delete_cell", nil, nil, nil, false, "INVALID_ARGS"},
		{"invalid action", "c10", "notebook", "nb.ipynb", target, "read", 0, nil, nil, false, "INVALID_ARGS"},
		{"non ipynb path", "c11", "notebook", "notes.txt", filepath.Join(h.root, "notes.txt"), "delete_cell", 0, nil, nil, false, "INVALID_ARGS"},
		{"huge content", "c12", "notebook", "nb.ipynb", target, "replace_cell", 0, nil, strings.Repeat("a", NotebookMaxContentBytes+1), true, "INVALID_ARGS"},
		{"wrong token op", "c13", "write", "nb.ipynb", target, "delete_cell", 0, nil, nil, false, "CAPABILITY_DENIED"},
		{"wrong token resource", "c14", "notebook", "nb.ipynb", filepath.Join(h.root, "other.ipynb"), "delete_cell", 0, nil, nil, false, "CAPABILITY_DENIED"},
	}
	for i, tc := range cases {
		params := map[string]any{
			"op": "notebook", "path": tc.path, "action": tc.action,
			"token": h.token(tc.capID, "FsWrite", tc.op, tc.resource, true),
		}
		if tc.index != nil {
			params["index"] = tc.index
		}
		if tc.cellType != nil {
			params["cellType"] = tc.cellType
		}
		if tc.hasContent {
			params["content"] = tc.content
		}
		res := h.rpc(t, 10+i, "fs.write", params)
		if res["ok"] != false || notebookErrorCode(res) != tc.wantCode {
			t.Fatalf("%s: got %+v, want code %s", tc.name, res, tc.wantCode)
		}
	}
	if string(mustReadFile(t, target)) != string(before) {
		t.Fatal("rejected notebook edits must not modify the file")
	}
	// A notebook in a sensitive directory is denied before any token check.
	gitDir := filepath.Join(h.root, ".git")
	if err := os.MkdirAll(gitDir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(gitDir, "secret.ipynb"), []byte(notebookTestFixture), 0o644); err != nil {
		t.Fatal(err)
	}
	denied := h.rpc(t, 40, "fs.write", map[string]any{
		"op": "notebook", "path": ".git/secret.ipynb", "action": "delete_cell", "index": 0,
		"token": h.token("cap_denied", "FsWrite", "notebook", filepath.Join(gitDir, "secret.ipynb"), true),
	})
	if denied["ok"] != false || notebookErrorCode(denied) != "PATH_DENIED" {
		t.Fatalf("expected PATH_DENIED for sensitive dir, got %+v", denied)
	}
	// A file outside the workspace root is denied as well.
	outside := filepath.Join(h.parent, "outside.ipynb")
	if err := os.WriteFile(outside, []byte(notebookTestFixture), 0o644); err != nil {
		t.Fatal(err)
	}
	escape := h.rpc(t, 41, "fs.write", map[string]any{
		"op": "notebook", "path": "../outside.ipynb", "action": "delete_cell", "index": 0,
		"token": h.token("cap_escape", "FsWrite", "notebook", outside, true),
	})
	if escape["ok"] != false || notebookErrorCode(escape) != "PATH_DENIED" {
		t.Fatalf("expected PATH_DENIED for path escape, got %+v", escape)
	}
}

func TestNotebookCellLimit(t *testing.T) {
	var b strings.Builder
	b.WriteString(`{"nbformat":4,"nbformat_minor":5,"metadata":{},"cells":[`)
	for i := 0; i < NotebookMaxCells; i++ {
		if i > 0 {
			b.WriteString(",")
		}
		b.WriteString(`{"cell_type":"markdown","metadata":{},"source":"x"}`)
	}
	b.WriteString("]}")
	h := newNotebookHarness(t, ModeReal, NewFixtureStore(), b.String())
	target := h.target()
	if res := h.readReq(t, 2, "cap_full_r", "notebook", "call_full"); res["ok"] != true || notebookInt(res["cells"]) != NotebookMaxCells {
		t.Fatalf("full notebook read failed: %+v", res)
	}
	res := h.writeReq(t, 3, "cap_full_w", "notebook", target, "insert_cell", NotebookMaxCells, "markdown", "y", true)
	if res["ok"] != false || notebookErrorCode(res) != "INVALID_ARGS" {
		t.Fatalf("expected INVALID_ARGS at cell limit, got %+v", res)
	}
	// A notebook above the cell cap is rejected on read as well.
	var over strings.Builder
	over.WriteString(`{"nbformat":4,"nbformat_minor":5,"metadata":{},"cells":[`)
	for i := 0; i <= NotebookMaxCells; i++ {
		if i > 0 {
			over.WriteString(",")
		}
		over.WriteString(`{"cell_type":"markdown","metadata":{},"source":"x"}`)
	}
	over.WriteString("]}")
	tooBig := newNotebookHarness(t, ModeReal, NewFixtureStore(), over.String())
	if res := tooBig.readReq(t, 2, "cap_over_r", "notebook", "call_over"); res["ok"] != false || notebookErrorCode(res) != "INVALID_ARGS" {
		t.Fatalf("expected INVALID_ARGS above cell limit, got %+v", res)
	}
}

func TestNotebookDryRunAndReplay(t *testing.T) {
	fixtures := NewFixtureStore()
	dry := newNotebookHarness(t, ModeDryRun, fixtures, notebookTestFixture)
	target := dry.target()
	orig := mustReadFile(t, target)
	readParams := map[string]any{"op": "notebook", "path": "nb.ipynb", "callId": "call_dry", "token": dry.token("cap_dr", "FsRead", "notebook", target, false)}
	readRes := dry.rpc(t, 2, "fs.read", readParams)
	if readRes["ok"] != true || readRes["simulated"] != true {
		t.Fatalf("dry-run notebook read failed: %+v", readRes)
	}
	writeParams := map[string]any{
		"op": "notebook", "path": "nb.ipynb", "action": "replace_cell", "index": 1, "content": "print('dry')\n",
		"token": dry.token("cap_dw", "FsWrite", "notebook", target, true),
	}
	writeRes := dry.rpc(t, 3, "fs.write", writeParams)
	if writeRes["ok"] != true || writeRes["simulated"] != true || notebookInt(writeRes["cells"]) != 2 {
		t.Fatalf("dry-run notebook write failed: %+v", writeRes)
	}
	if string(mustReadFile(t, target)) != string(orig) {
		t.Fatal("dry-run notebook write must not modify the file")
	}
	replay := newNotebookHarness(t, ModeReplay, fixtures, notebookTestFixture)
	replayRead := replay.rpc(t, 2, "fs.read", readParams)
	if replayRead["ok"] != true || replayRead["simulated"] != true {
		t.Fatalf("replay notebook read mismatch: %+v", replayRead)
	}
	replayWrite := replay.rpc(t, 3, "fs.write", writeParams)
	if replayWrite["ok"] != true || replayWrite["simulated"] != true {
		t.Fatalf("replay notebook write mismatch: %+v", replayWrite)
	}
	if string(mustReadFile(t, target)) != string(orig) {
		t.Fatal("replay notebook write must not modify the file")
	}
}
