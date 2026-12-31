package ehabi

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"ruyi.local/host/eventstore"
	"ruyi.local/host/provider"
	"ruyi.local/host/snapshot"
)

const liveNotebookFixture = `{
  "cells": [
    {"cell_type": "markdown", "metadata": {}, "source": ["# Live\n", "Demo"]},
    {"cell_type": "code", "execution_count": 3, "metadata": {}, "source": "print('old')\n", "outputs": [{"output_type": "stream", "name": "stdout", "text": ["old\n"]}]}
  ],
  "metadata": {"kernelspec": {"name": "python3"}},
  "nbformat": 4,
  "nbformat_minor": 5
}
`

// TestRealBloodKernelNotebookTool pins the model-facing notebook tool end to end:
// the kernel mints FsRead/FsWrite capabilities (op=notebook), calls the Go host
// over fs.read/fs.write, and updates the .ipynb file through a mock LLM turn.
func TestRealBloodKernelNotebookTool(t *testing.T) {
	kernelBin := filepath.Join("..", "..", ".probe-out", "ruyi_kernel")
	if _, err := os.Stat(kernelBin); err != nil {
		t.Skipf("ruyi_kernel not built at %s; skipping live notebook test", kernelBin)
	}
	isolateSkillEnv(t)
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	target := filepath.Join(root, "nb.ipynb")
	if err := os.WriteFile(target, []byte(liveNotebookFixture), 0o644); err != nil {
		t.Fatal(err)
	}

	llm := fakeLLMServer(t, [][][3]string{
		{{"c1", "notebook", `{"path":"nb.ipynb","action":"read"}`}},
		{{"c2", "notebook", `{"path":"nb.ipynb","action":"replace_cell","index":1,"content":"print('updated')\n"}`}},
	})

	cfgPath := filepath.Join(t.TempDir(), "ruyi.json")
	cfgJSON, _ := json.Marshal(map[string]any{
		"providers": map[string]any{
			"local": map[string]any{
				"name":         "Local Mock",
				"baseUrl":      llm.URL,
				"authOptional": true,
				"models":       map[string]any{"mock-1": map[string]any{"name": "Mock 1"}},
			},
		},
	})
	if err := os.WriteFile(cfgPath, cfgJSON, 0o600); err != nil {
		t.Fatal(err)
	}
	reg := provider.NewRegistry(provider.RegistryOptions{AuthFilePath: "/nonexistent/auth.json", ConfigPaths: []string{cfgPath}, DefaultModel: "local/mock-1"})
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	if _, err := store.OpenSession("ses_notebook_live", []string{root}, ModeReal); err != nil {
		t.Fatal(err)
	}
	sm := NewSessionManager(store, reg, snapshot.New(t.TempDir()), kernelBin, "local/mock-1")
	if err := sm.StartSession(context.Background(), "ses_notebook_live", []string{root}, "local/mock-1"); err != nil {
		t.Fatal(err)
	}
	defer sm.StopAll()

	if _, _, err := store.AdmitInput("ses_notebook_live", "steer", "prompt", "notebook1", map[string]string{"text": "read then edit the notebook"}); err != nil {
		t.Fatal(err)
	}
	deadline := time.Now().Add(15 * time.Second)
	ended := false
	for time.Now().Before(deadline) {
		evs, _ := store.ReadAfter("ses_notebook_live", -1)
		for _, ev := range evs {
			if ev.Type == "turn/end" {
				ended = true
				break
			}
		}
		if ended {
			break
		}
		time.Sleep(25 * time.Millisecond)
	}
	if !ended {
		t.Fatal("timed out waiting for turn/end from live notebook tool turn")
	}
	evs, _ := store.ReadAfter("ses_notebook_live", -1)
	var callNames []string
	results := map[string]string{}
	sawReadCap := false
	sawWriteCap := false
	sawReadOutcome := false
	sawWriteOutcome := false
	readEffectIDs := map[string]bool{}
	writeEffectIDs := map[string]bool{}
	for _, ev := range evs {
		var data map[string]any
		_ = json.Unmarshal(ev.Data, &data)
		switch ev.Type {
		case "tool/call":
			if name, ok := data["name"].(string); ok {
				callNames = append(callNames, name)
			}
		case "tool/result":
			if cid, ok := data["callId"].(string); ok {
				var text string
				if msg, ok := data["message"].(map[string]any); ok {
					if cts, ok := msg["content"].([]any); ok {
						for _, ct := range cts {
							if m, ok := ct.(map[string]any); ok && m["type"] == "text" {
								text += toText(m["text"])
							}
						}
					}
				}
				results[cid] = text
			}
		case "effect/intent":
			capMap, ok := data["capability"].(map[string]any)
			if !ok {
				continue
			}
			ops, _ := json.Marshal(capMap["ops"])
			resources, _ := json.Marshal(capMap["resources"])
			if !strings.Contains(string(ops), "\"notebook\"") || !strings.Contains(string(resources), jsonEscapeForTest(target)) {
				continue
			}
			switch data["kind"] {
			case "FsRead":
				if w, _ := capMap["write"].(bool); !w {
					sawReadCap = true
					if eid, ok := data["effectId"].(string); ok {
						readEffectIDs[eid] = true
					}
				}
			case "FsWrite":
				if w, _ := capMap["write"].(bool); w {
					sawWriteCap = true
					if eid, ok := data["effectId"].(string); ok {
						writeEffectIDs[eid] = true
					}
				}
			}
		case "effect/outcome":
			if data["status"] == "ok" {
				eid, _ := data["effectId"].(string)
				if readEffectIDs[eid] {
					sawReadOutcome = true
				}
				if writeEffectIDs[eid] {
					sawWriteOutcome = true
				}
			}
		}
	}
	if len(callNames) != 2 || callNames[0] != "notebook" || callNames[1] != "notebook" {
		t.Fatalf("tool/call names = %v, want [notebook notebook]", callNames)
	}
	if !strings.Contains(results["c1"], "notebook: 2 cell(s)") || !strings.Contains(results["c1"], "[1] code") || !strings.Contains(results["c1"], "print('old')") || !strings.Contains(results["c1"], "output[0]: old") {
		t.Fatalf("notebook read tool result mismatch: %q", results["c1"])
	}
	if !strings.Contains(results["c2"], "replace_cell at cell 1") || !strings.Contains(results["c2"], "2 cells") {
		t.Fatalf("notebook edit tool result mismatch: %q", results["c2"])
	}
	if !sawReadCap || !sawWriteCap {
		t.Fatalf("missing notebook capabilities: read=%v write=%v", sawReadCap, sawWriteCap)
	}
	if !sawReadOutcome || !sawWriteOutcome {
		t.Fatalf("missing notebook effect outcomes: read=%v write=%v", sawReadOutcome, sawWriteOutcome)
	}

	raw, err := os.ReadFile(target)
	if err != nil {
		t.Fatal(err)
	}
	var doc map[string]any
	if err := json.Unmarshal(raw, &doc); err != nil {
		t.Fatalf("updated notebook is not valid JSON: %v", err)
	}
	cells, _ := doc["cells"].([]any)
	if len(cells) != 2 {
		t.Fatalf("notebook cells = %d, want 2", len(cells))
	}
	c1, _ := cells[1].(map[string]any)
	if c1["source"] != "print('updated')\n" {
		t.Fatalf("notebook cell 1 source = %v", c1["source"])
	}
	if outs, ok := c1["outputs"].([]any); !ok || len(outs) != 0 {
		t.Fatalf("notebook cell 1 outputs not cleared: %v", c1["outputs"])
	}
	if ec, ok := c1["execution_count"]; !ok || ec != nil {
		t.Fatalf("notebook cell 1 execution_count = %v, want null", c1["execution_count"])
	}
}

func jsonEscapeForTest(s string) string {
	b, _ := json.Marshal(s)
	return strings.Trim(string(b), "\"")
}

func toText(v any) string {
	if s, ok := v.(string); ok {
		return s
	}
	return ""
}
