package ehabi

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"ruyi.local/host/eventstore"
	"ruyi.local/host/provider"
	"ruyi.local/host/snapshot"
)

// TestRealBloodKernelVerifyGate pins the verify gate end to end: after a
// successful write the kernel runs the host-configured verifyCommand through
// shell.exec op=verify before letting a stop turn finish. A failing command
// injects a [verify] policy notice back to the model and opens a new step; the
// model fixes the file, verify passes, and the turn completes.
func TestRealBloodKernelVerifyGate(t *testing.T) {
	kernelBin := filepath.Join("..", "..", ".probe-out", "ruyi_kernel")
	if _, err := os.Stat(kernelBin); err != nil {
		t.Skipf("ruyi_kernel not built at %s; skipping live verify-gate test", kernelBin)
	}
	ws := t.TempDir()
	root, err := filepath.EvalSymlinks(ws)
	if err != nil {
		t.Fatal(err)
	}

	var mu sync.Mutex
	round := 0
	bodies := []string{}
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		raw, _ := io.ReadAll(r.Body)
		mu.Lock()
		n := round
		round++
		bodies = append(bodies, string(raw))
		mu.Unlock()
		w.Header().Set("Content-Type", "text/event-stream")
		flusher, _ := w.(http.Flusher)
		var chunks []string
		switch n {
		case 0:
			args, _ := json.Marshal(map[string]any{"path": "verify.txt", "content": "BROKEN\n"})
			chunks = sseToolCallChunks([][3]string{{"c1", "write", string(args)}})
		case 1:
			chunks = []string{
				"data: {\"choices\":[{\"delta\":{\"content\":\"done\"}}]}\n\n",
				"data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}],\"usage\":{\"prompt_tokens\":5,\"completion_tokens\":2}}\n\n",
				"data: [DONE]\n\n",
			}
		case 2:
			args, _ := json.Marshal(map[string]any{"path": "verify.txt", "oldString": "BROKEN", "newString": "VERIFY_OK"})
			chunks = sseToolCallChunks([][3]string{{"c2", "edit", string(args)}})
		default:
			chunks = []string{
				"data: {\"choices\":[{\"delta\":{\"content\":\"fixed\"}}]}\n\n",
				"data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}],\"usage\":{\"prompt_tokens\":5,\"completion_tokens\":2}}\n\n",
				"data: [DONE]\n\n",
			}
		}
		for _, c := range chunks {
			fmt.Fprint(w, c)
			flusher.Flush()
		}
	}))
	defer ts.Close()

	cfgPath := filepath.Join(t.TempDir(), "ruyi.json")
	cfgJSON, _ := json.Marshal(map[string]any{
		"providers": map[string]any{
			"local": map[string]any{
				"name":         "Local Mock",
				"baseUrl":      ts.URL,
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
	if _, err := store.OpenSession("ses_verify_live", []string{root}, ModeReal); err != nil {
		t.Fatal(err)
	}
	sm := NewSessionManager(store, reg, snapshot.New(t.TempDir()), kernelBin, "local/mock-1")
	sm.VerifyCommand = `if grep -q VERIFY_OK verify.txt; then echo verify-passed; else echo verify-missing-marker; exit 3; fi`
	if err := sm.StartSession(context.Background(), "ses_verify_live", []string{root}, "local/mock-1"); err != nil {
		t.Fatal(err)
	}
	defer sm.StopAll()

	if _, _, err := store.AdmitInput("ses_verify_live", "steer", "prompt", "verify1", map[string]string{"text": "write then fix the verifier failure"}); err != nil {
		t.Fatal(err)
	}
	deadline := time.Now().Add(20 * time.Second)
	for time.Now().Before(deadline) {
		evs, _ := store.ReadAfter("ses_verify_live", -1)
		ended := 0
		for _, ev := range evs {
			if ev.Type == "turn/end" {
				ended++
			}
		}
		if ended >= 1 {
			break
		}
		time.Sleep(25 * time.Millisecond)
	}
	evs, _ := store.ReadAfter("ses_verify_live", -1)

	mu.Lock()
	gotRound := round
	gotBodies := append([]string(nil), bodies...)
	mu.Unlock()
	if gotRound != 4 {
		t.Fatalf("LLM rounds = %d, want 4 (write, stop, edit, stop): %d bodies", gotRound, len(gotBodies))
	}
	retryBody := gotBodies[2]
	for _, want := range []string{
		"[verify] command failed (exit 3):",
		"verify-missing-marker",
		"Fix the failures before finishing.",
	} {
		if !strings.Contains(retryBody, want) {
			t.Fatalf("round 2 request missing %q: %s", want, retryBody)
		}
	}

	if raw, err := os.ReadFile(filepath.Join(root, "verify.txt")); err != nil || string(raw) != "VERIFY_OK\n" {
		t.Fatalf("workspace verify.txt = %q (err=%v), want VERIFY_OK", string(raw), err)
	}

	verifyIntentIDs := []string{}
	outcomes := map[string]map[string]any{}
	notices := []string{}
	stepStarts, stepEnds := 0, 0
	turnEndReason := ""
	for _, ev := range evs {
		var data map[string]any
		_ = json.Unmarshal(ev.Data, &data)
		switch ev.Type {
		case "effect/intent":
			if data["kind"] != "ShellExec" {
				continue
			}
			capMap, _ := data["capability"].(map[string]any)
			if capMap == nil {
				continue
			}
			ops, _ := json.Marshal(capMap["ops"])
			resources, _ := json.Marshal(capMap["resources"])
			if !strings.Contains(string(ops), "\"verify\"") || !strings.Contains(string(resources), "\"verify\"") {
				continue
			}
			if capMap["write"] != false || capMap["effectKind"] != "ShellExec" {
				t.Fatalf("verify capability mismatch: %+v", capMap)
			}
			eid, _ := data["effectId"].(string)
			if !strings.HasPrefix(eid, "eff_verify_") {
				t.Fatalf("verify effectId = %q, want eff_verify_*", eid)
			}
			verifyIntentIDs = append(verifyIntentIDs, eid)
		case "effect/outcome":
			eid, _ := data["effectId"].(string)
			if strings.HasPrefix(eid, "eff_verify_") {
				outcomes[eid] = data
			}
		case "user/message":
			src, _ := data["source"].(map[string]any)
			if src == nil || src["kind"] != "policy-notice" {
				continue
			}
			content, _ := data["content"].([]any)
			for _, item := range content {
				if m, ok := item.(map[string]any); ok && m["type"] == "text" {
					if text, _ := m["text"].(string); strings.Contains(text, "[verify]") {
						notices = append(notices, text)
					}
				}
			}
		case "step/start":
			stepStarts++
		case "step/end":
			stepEnds++
		case "turn/end":
			if reason, ok := data["reason"].(string); ok {
				turnEndReason = reason
			}
		}
	}
	if len(verifyIntentIDs) != 2 {
		t.Fatalf("verify effect/intent count = %d, want 2: %v", len(verifyIntentIDs), verifyIntentIDs)
	}
	first, ok := outcomes[verifyIntentIDs[0]]
	if !ok || first["status"] != "error" {
		t.Fatalf("first verify outcome = %+v, want error", first)
	}
	if errObj, _ := first["error"].(map[string]any); errObj == nil || errObj["code"] != "VERIFY_FAILED" {
		t.Fatalf("first verify outcome error = %+v, want VERIFY_FAILED", first["error"])
	}
	second, ok := outcomes[verifyIntentIDs[1]]
	if !ok || second["status"] != "ok" {
		t.Fatalf("second verify outcome = %+v, want ok", second)
	}
	if len(notices) != 1 || !strings.Contains(notices[0], "[verify] command failed (exit 3):") || !strings.Contains(notices[0], "verify-missing-marker") {
		t.Fatalf("verify notices = %q", notices)
	}
	if turnEndReason != "completed" {
		t.Fatalf("turn/end reason = %q, want completed", turnEndReason)
	}
	if stepStarts != 4 || stepEnds != 4 {
		t.Fatalf("step pairs = %d/%d, want 4/4", stepStarts, stepEnds)
	}
}

// TestRealBloodKernelVerifyHotReloadEnablesGateMidSession pins config hot
// reload: verifyCommand is empty at session start, then the resolver starts
// returning a command. The kernel re-reads verifyEnabled from policy.get at the
// turn boundary and runs the gate without restarting host or kernel.
func TestRealBloodKernelVerifyHotReloadEnablesGateMidSession(t *testing.T) {
	kernelBin := filepath.Join("..", "..", ".probe-out", "ruyi_kernel")
	if _, err := os.Stat(kernelBin); err != nil {
		t.Skipf("ruyi_kernel not built at %s; skipping live verify reload test", kernelBin)
	}
	ws := t.TempDir()
	root, err := filepath.EvalSymlinks(ws)
	if err != nil {
		t.Fatal(err)
	}

	var mu sync.Mutex
	round := 0
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, _ = io.ReadAll(r.Body)
		mu.Lock()
		n := round
		round++
		mu.Unlock()
		w.Header().Set("Content-Type", "text/event-stream")
		flusher, _ := w.(http.Flusher)
		var chunks []string
		if n == 0 {
			args, _ := json.Marshal(map[string]any{"path": "verify.txt", "content": "LIVE_OK\n"})
			chunks = sseToolCallChunks([][3]string{{"c1", "write", string(args)}})
		} else {
			chunks = []string{
				"data: {\"choices\":[{\"delta\":{\"content\":\"done\"}}]}\n\n",
				"data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}],\"usage\":{\"prompt_tokens\":5,\"completion_tokens\":2}}\n\n",
				"data: [DONE]\n\n",
			}
		}
		for _, c := range chunks {
			fmt.Fprint(w, c)
			flusher.Flush()
		}
	}))
	defer ts.Close()

	cfgPath := filepath.Join(t.TempDir(), "ruyi.json")
	cfgJSON, _ := json.Marshal(map[string]any{
		"providers": map[string]any{
			"local": map[string]any{
				"name":         "Local Mock",
				"baseUrl":      ts.URL,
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
	const sid = "ses_verify_hot_live"
	if _, err := store.OpenSession(sid, []string{root}, ModeReal); err != nil {
		t.Fatal(err)
	}
	sm := NewSessionManager(store, reg, snapshot.New(t.TempDir()), kernelBin, "local/mock-1")
	var cmdMu sync.Mutex
	verifyCmd := ""
	sm.VerifyCommandResolver = func() string {
		cmdMu.Lock()
		defer cmdMu.Unlock()
		return verifyCmd
	}
	if err := sm.StartSession(context.Background(), sid, []string{root}, "local/mock-1"); err != nil {
		t.Fatal(err)
	}
	defer sm.StopAll()

	cmdMu.Lock()
	verifyCmd = `if grep -q LIVE_OK verify.txt; then echo hot-verify-passed; else exit 3; fi`
	cmdMu.Unlock()

	if _, _, err := store.AdmitInput(sid, "steer", "prompt", "verify-hot-1", map[string]string{"text": "write the verified file"}); err != nil {
		t.Fatal(err)
	}
	deadline := time.Now().Add(20 * time.Second)
	ended := false
	for time.Now().Before(deadline) {
		evs, _ := store.ReadAfter(sid, -1)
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
		t.Fatal("turn did not end")
	}
	mu.Lock()
	gotRound := round
	mu.Unlock()
	if gotRound != 2 {
		t.Fatalf("LLM rounds = %d, want 2 (write + stop)", gotRound)
	}
	evs, _ := store.ReadAfter(sid, -1)
	verifyIDs := map[string]bool{}
	verifyOK := 0
	for _, ev := range evs {
		var data map[string]any
		_ = json.Unmarshal(ev.Data, &data)
		switch ev.Type {
		case "effect/intent":
			if data["kind"] != "ShellExec" {
				continue
			}
			capMap, _ := data["capability"].(map[string]any)
			if capMap == nil {
				continue
			}
			ops, _ := json.Marshal(capMap["ops"])
			if strings.Contains(string(ops), "\"verify\"") {
				if eid, _ := data["effectId"].(string); eid != "" {
					verifyIDs[eid] = true
				}
			}
		case "effect/outcome":
			if eid, _ := data["effectId"].(string); verifyIDs[eid] && data["status"] == "ok" {
				verifyOK++
			}
		}
	}
	if len(verifyIDs) != 1 {
		t.Fatalf("verify ShellExec intents = %d, want 1 (hot-reloaded gate did not run)", len(verifyIDs))
	}
	if verifyOK != 1 {
		t.Fatalf("successful verify outcomes = %d, want 1", verifyOK)
	}
}
