package ehabi

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"ruyi.local/host/eventstore"
	"ruyi.local/host/provider"
	"ruyi.local/host/snapshot"
)

// TestRealBloodKernelSystemContextInjected verifies GAP-06 end to end: the
// host's ehabi.initialize returns a bounded static context (AGENTS.md + skills)
// and the kernel writes it into the first system/message exactly once.
func TestRealBloodKernelSystemContextInjected(t *testing.T) {
	kernelBin := filepath.Join("..", "..", ".probe-out", "ruyi_kernel")
	if _, err := os.Stat(kernelBin); err != nil {
		t.Skipf("ruyi_kernel not built at %s; skipping live system-context test", kernelBin)
	}
	isolateSkillEnv(t)
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	if err := os.WriteFile(filepath.Join(root, "AGENTS.md"), []byte("AGENTS-RULES-MARKER: always run the tests.\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	skillDir := filepath.Join(root, ".ruyi", "skills", "ctxdemo")
	if err := os.MkdirAll(skillDir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(skillDir, "SKILL.md"), []byte("---\nname: ctxdemo\ndescription: Context demo skill\n---\n\nbody\n"), 0o600); err != nil {
		t.Fatal(err)
	}

	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "text/event-stream")
		flusher, _ := w.(http.Flusher)
		chunks := []string{
			`data: {"choices":[{"delta":{"content":"ok"}}]}`,
			`data: {"choices":[{"delta":{},"finish_reason":"stop"}],"usage":{"prompt_tokens":5,"completion_tokens":2}}`,
			`data: [DONE]`,
		}
		for _, c := range chunks {
			fmt.Fprintf(w, "%s\n\n", c)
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
	if _, err := store.OpenSession("ses_sysctx_live", []string{root}, ModeReal); err != nil {
		t.Fatal(err)
	}
	sm := NewSessionManager(store, reg, snapshot.New(t.TempDir()), kernelBin, "local/mock-1")
	if err := sm.StartSession(context.Background(), "ses_sysctx_live", []string{root}, "local/mock-1"); err != nil {
		t.Fatal(err)
	}
	defer sm.StopAll()

	count := func(evType string) int {
		evs, _ := store.ReadAfter("ses_sysctx_live", -1)
		n := 0
		for _, ev := range evs {
			if ev.Type == evType {
				n++
			}
		}
		return n
	}
	waitFor := func(desc string, cond func() bool) {
		deadline := time.Now().Add(8 * time.Second)
		for time.Now().Before(deadline) {
			if cond() {
				return
			}
			time.Sleep(25 * time.Millisecond)
		}
		t.Fatalf("timed out waiting for %s", desc)
	}

	if _, _, err := store.AdmitInput("ses_sysctx_live", "steer", "prompt", "s1", map[string]string{"text": "hello"}); err != nil {
		t.Fatal(err)
	}
	waitFor("turn 1 end", func() bool { return count("turn/end") >= 1 })

	evs, _ := store.ReadAfter("ses_sysctx_live", -1)
	systemCount := 0
	systemText := ""
	for _, ev := range evs {
		if ev.Type != "system/message" {
			continue
		}
		systemCount++
		systemText = string(ev.Data)
	}
	if systemCount != 1 {
		t.Fatalf("expected exactly one system/message, got %d", systemCount)
	}
	for _, want := range []string{"AGENTS-RULES-MARKER", "ctxdemo", "Context demo skill"} {
		if !strings.Contains(systemText, want) {
			t.Fatalf("system/message missing %q: %s", want, systemText)
		}
	}

	// A second turn must not rewrite the system message or reset the series.
	if _, _, err := store.AdmitInput("ses_sysctx_live", "steer", "prompt", "s2", map[string]string{"text": "again"}); err != nil {
		t.Fatal(err)
	}
	waitFor("turn 2 end", func() bool { return count("turn/end") >= 2 })
	if count("system/message") != 1 {
		t.Fatalf("system/message must be written once across turns, got %d", count("system/message"))
	}
	if count("request/header") != 1 {
		t.Fatalf("expected one inherited header across turns, got %d", count("request/header"))
	}
}
