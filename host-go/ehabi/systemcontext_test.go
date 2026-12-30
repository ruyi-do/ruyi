package ehabi

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"ruyi.local/host/eventstore"
)

// isolateSkillEnv points HOME and RUYI_HOME at empty temp dirs so the
// machine-wide skill roots do not pollute assertions.
func isolateSkillEnv(t *testing.T) {
	t.Helper()
	t.Setenv("HOME", t.TempDir())
	t.Setenv("RUYI_HOME", t.TempDir())
}

func initRespResult(t *testing.T, srv *Server) map[string]any {
	t.Helper()
	resp := srv.Handle(context.Background(), []byte(`{"jsonrpc":"2.0","id":1,"method":"ehabi.initialize","params":{"protocolVersion":"1","sessionId":"ses_sysctx"}}`))
	if resp == nil || resp.Error != nil {
		t.Fatalf("initialize failed: %+v", resp)
	}
	return resp.Result.(map[string]any)
}

func TestBuildSystemContextIncludesAgentsAndSkills(t *testing.T) {
	isolateSkillEnv(t)
	ws := t.TempDir()
	if err := os.WriteFile(filepath.Join(ws, "AGENTS.md"), []byte("# Repo rules\nAlways run tests.\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	skillDir := filepath.Join(ws, ".agents", "skills", "demo")
	if err := os.MkdirAll(skillDir, 0o755); err != nil {
		t.Fatal(err)
	}
	skillBody := "---\nname: demo-skill\ndescription: Demo skill description\n---\n\nbody"
	if err := os.WriteFile(filepath.Join(skillDir, "SKILL.md"), []byte(skillBody), 0o600); err != nil {
		t.Fatal(err)
	}
	ctx := BuildSystemContext(ws)
	for _, want := range []string{
		"workspaceRoot: " + ws,
		"os: ",
		"# Repo rules",
		"Always run tests.",
		"demo-skill: Demo skill description",
		"Enabled skills (load with the skill tool by exact name; users can also type /<name> in a prompt):",
	} {
		if !strings.Contains(ctx, want) {
			t.Fatalf("system context missing %q:\n%s", want, ctx)
		}
	}
	if len(ctx) > SystemContextMaxBytes+len("\n[truncated]") {
		t.Fatalf("system context exceeds budget: %d bytes", len(ctx))
	}
}

func TestBuildSystemContextDegradesWithoutAgentsFile(t *testing.T) {
	isolateSkillEnv(t)
	ws := t.TempDir()
	ctx := BuildSystemContext(ws)
	if !strings.Contains(ctx, "<environment>") {
		t.Fatalf("expected environment block even without AGENTS.md: %s", ctx)
	}
	if strings.Contains(ctx, "<agents_rules") {
		t.Fatalf("expected no agents_rules when file missing: %s", ctx)
	}
}

func TestBuildSystemContextIsDeterministicAndSensitiveFree(t *testing.T) {
	isolateSkillEnv(t)
	ws := t.TempDir()
	_ = os.WriteFile(filepath.Join(ws, "AGENTS.md"), []byte("rules only\n"), 0o600)
	a := BuildSystemContext(ws)
	b := BuildSystemContext(ws)
	if a != b {
		t.Fatal("system context must be byte-identical across calls (prefix-cache friendly)")
	}
	if strings.Contains(a, "auth.json") || strings.Contains(a, "apiKey") {
		t.Fatalf("system context must not leak credentials: %s", a)
	}
}

func TestBuildSystemContextSkipsDisabledSkillsAndTruncates(t *testing.T) {
	isolateSkillEnv(t)
	ws := t.TempDir()
	dir := filepath.Join(ws, ".ruyi", "skills", "off")
	if err := os.MkdirAll(dir, 0o755); err != nil {
		t.Fatal(err)
	}
	_ = os.WriteFile(filepath.Join(dir, "SKILL.md"), []byte("---\nname: off-skill\ndescription: should not appear\ndisabled: true\n---\n"), 0o600)
	ctx := BuildSystemContext(ws)
	if strings.Contains(ctx, "off-skill") {
		t.Fatalf("disabled skill must not be indexed: %s", ctx)
	}
	big := strings.Repeat("x", AgentsFileMaxBytes*3)
	_ = os.WriteFile(filepath.Join(ws, "AGENTS.md"), []byte(big), 0o600)
	long := BuildSystemContext(ws)
	if len(long) > SystemContextMaxBytes+len("\n[truncated]") {
		t.Fatalf("oversized context must be truncated: %d", len(long))
	}
	if !strings.Contains(long, "[truncated]") {
		t.Fatal("expected truncation marker")
	}
}

func TestInitializeReturnsSystemContext(t *testing.T) {
	isolateSkillEnv(t)
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	_ = os.WriteFile(filepath.Join(root, "AGENTS.md"), []byte("Workspace rules marker\n"), 0o600)
	store, err := eventstore.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	srv := NewServer(Options{Store: store, WorkspaceRoots: []string{root}})
	res := initRespResult(t, srv)
	ctx, ok := res["systemContext"].(string)
	if !ok || ctx == "" {
		t.Fatalf("expected non-empty systemContext in initialize result: %+v", res)
	}
	if !strings.Contains(ctx, "Workspace rules marker") {
		t.Fatalf("systemContext missing AGENTS.md content: %s", ctx)
	}
}

func TestBuildSystemContextIncludesAgentsFileLargerThan4300Bytes(t *testing.T) {
	isolateSkillEnv(t)
	ws := t.TempDir()
	head := "# Repo rules\n"
	tail := "\nRULE_TAIL_MARKER preserved to the end.\n"
	rules := head + strings.Repeat("rule line content for padding length\n", 220) + tail
	if len(rules) <= 4300 {
		t.Fatalf("fixture must exceed 4300 bytes: got %d", len(rules))
	}
	if err := os.WriteFile(filepath.Join(ws, "AGENTS.md"), []byte(rules), 0o600); err != nil {
		t.Fatal(err)
	}
	ctx := BuildSystemContext(ws)
	if strings.Contains(ctx, "[truncated]") {
		t.Fatalf("AGENTS.md under AgentsFileMaxBytes must not be truncated:\n%s", ctx)
	}
	if !strings.Contains(ctx, strings.TrimRight(rules, "\n")) {
		t.Fatalf("system context must include the full AGENTS.md content")
	}
	if len(ctx) > SystemContextMaxBytes+len("\n[truncated]") {
		t.Fatalf("system context exceeds budget: %d > %d", len(ctx), SystemContextMaxBytes)
	}
}
