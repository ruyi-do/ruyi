package ehabi

import (
	"context"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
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
	if strings.Contains(ctx, "<user_rules") {
		t.Fatalf("expected no user_rules when file missing: %s", ctx)
	}
	if strings.Contains(ctx, "<workspace_rules") {
		t.Fatalf("expected no workspace_rules when no nested rules exist: %s", ctx)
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

func writeRuleFile(t *testing.T, path, content string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte(content), 0o600); err != nil {
		t.Fatal(err)
	}
}

func TestBuildSystemContextIncludesUserRulesBeforeWorkspaceRules(t *testing.T) {
	isolateSkillEnv(t)
	ruyiHome := t.TempDir()
	t.Setenv("RUYI_HOME", ruyiHome)
	writeRuleFile(t, filepath.Join(ruyiHome, "AGENTS.md"), "USER_RULES_MARKER: prefer small commits.\n")
	ws := t.TempDir()
	writeRuleFile(t, filepath.Join(ws, "AGENTS.md"), "ROOT_RULES_MARKER: run tests.\n")

	ctx := BuildSystemContext(ws)
	userSection := "<user_rules source=\"~/.ruyi/AGENTS.md\">\nUSER_RULES_MARKER: prefer small commits.\n</user_rules>"
	if !strings.Contains(ctx, userSection) {
		t.Fatalf("system context missing user rules section %q:\n%s", userSection, ctx)
	}
	userIdx := strings.Index(ctx, "<user_rules")
	rootIdx := strings.Index(ctx, "<agents_rules")
	if userIdx < 0 || rootIdx < 0 || userIdx > rootIdx {
		t.Fatalf("user rules must appear before workspace root rules (user=%d root=%d):\n%s", userIdx, rootIdx, ctx)
	}
}

func TestBuildSystemContextUserRulesAbsentIsSkipped(t *testing.T) {
	isolateSkillEnv(t)
	t.Setenv("RUYI_HOME", t.TempDir())
	ws := t.TempDir()
	writeRuleFile(t, filepath.Join(ws, "AGENTS.md"), "root only\n")
	ctx := BuildSystemContext(ws)
	if strings.Contains(ctx, "<user_rules") {
		t.Fatalf("expected no user_rules when file missing: %s", ctx)
	}
}

func TestBuildSystemContextUserRulesFallBackToHomeRuyiDir(t *testing.T) {
	isolateSkillEnv(t)
	home := t.TempDir()
	t.Setenv("HOME", home)
	t.Setenv("RUYI_HOME", "")
	writeRuleFile(t, filepath.Join(home, ".ruyi", "AGENTS.md"), "HOME_USER_RULE_MARKER\n")
	ctx := BuildSystemContext(t.TempDir())
	if !strings.Contains(ctx, "<user_rules source=\"~/.ruyi/AGENTS.md\">\nHOME_USER_RULE_MARKER\n</user_rules>") {
		t.Fatalf("expected user rules from HOME/.ruyi when RUYI_HOME is unset:\n%s", ctx)
	}
}

func TestBuildSystemContextSkipsSymlinkedUserRules(t *testing.T) {
	isolateSkillEnv(t)
	ruyiHome := t.TempDir()
	t.Setenv("RUYI_HOME", ruyiHome)
	outside := filepath.Join(t.TempDir(), "outside.md")
	writeRuleFile(t, outside, "USER_SYMLINK_MARKER\n")
	if err := os.Symlink(outside, filepath.Join(ruyiHome, "AGENTS.md")); err != nil {
		t.Fatal(err)
	}
	ctx := BuildSystemContext(t.TempDir())
	if strings.Contains(ctx, "USER_SYMLINK_MARKER") || strings.Contains(ctx, "<user_rules") {
		t.Fatalf("symlinked user rule file must be skipped: %s", ctx)
	}
}

func TestBuildSystemContextCapsUserRulesAt8KiB(t *testing.T) {
	isolateSkillEnv(t)
	ruyiHome := t.TempDir()
	t.Setenv("RUYI_HOME", ruyiHome)
	head := "USER_HEAD_MARKER\n"
	tail := "\nUSER_TAIL_MUST_NOT_APPEAR\n"
	writeRuleFile(t, filepath.Join(ruyiHome, "AGENTS.md"), head+strings.Repeat("u", UserRulesMaxBytes*2)+tail)
	ctx := BuildSystemContext(t.TempDir())
	if !strings.Contains(ctx, "USER_HEAD_MARKER") {
		t.Fatalf("user rules head must be included: %s", ctx)
	}
	if strings.Contains(ctx, "USER_TAIL_MUST_NOT_APPEAR") {
		t.Fatalf("user rules tail must be truncated: %s", ctx)
	}
	if !strings.Contains(ctx, "<user_rules source=\"~/.ruyi/AGENTS.md\">") || !strings.Contains(ctx, "[truncated]") {
		t.Fatalf("expected truncated user rules section: %s", ctx)
	}
}

func TestBuildSystemContextIncludesNestedWorkspaceRulesDeterministically(t *testing.T) {
	isolateSkillEnv(t)
	ws := t.TempDir()
	writeRuleFile(t, filepath.Join(ws, "AGENTS.md"), "ROOT_MARKER\n")
	// Created deliberately out of lexical order to prove explicit sorting.
	writeRuleFile(t, filepath.Join(ws, "z", "AGENTS.md"), "Z_MARKER\n")
	writeRuleFile(t, filepath.Join(ws, "a", "nested", "AGENTS.md"), "A_NESTED_MARKER\n")
	writeRuleFile(t, filepath.Join(ws, "a", "AGENTS.md"), "A_MARKER\n")
	writeRuleFile(t, filepath.Join(ws, "m", "AGENTS.md"), "M_MARKER\n")

	ctx := BuildSystemContext(ws)
	if strings.Contains(ctx, `<workspace_rules path="AGENTS.md">`) {
		t.Fatalf("root AGENTS.md must not be repeated as nested rules:\n%s", ctx)
	}
	order := []string{
		`<agents_rules file="AGENTS.md">`,
		`<workspace_rules path="a/AGENTS.md">`,
		`<workspace_rules path="a/nested/AGENTS.md">`,
		`<workspace_rules path="m/AGENTS.md">`,
		`<workspace_rules path="z/AGENTS.md">`,
		`<environment>`,
	}
	last := -1
	for _, want := range order {
		idx := strings.Index(ctx, want)
		if idx < 0 {
			t.Fatalf("system context missing %q:\n%s", want, ctx)
		}
		if idx <= last {
			t.Fatalf("%q out of order (got index %d after %d):\n%s", want, idx, last, ctx)
		}
		last = idx
	}
	if !strings.Contains(ctx, "<workspace_rules path=\"a/AGENTS.md\">\nA_MARKER\n</workspace_rules>") {
		t.Fatalf("nested rule section must carry its relative path and content:\n%s", ctx)
	}
	if again := BuildSystemContext(ws); again != ctx {
		t.Fatal("system context with nested rules must be byte-identical across calls")
	}
}

func TestBuildSystemContextSkipsNestedRulesInIgnoredDirs(t *testing.T) {
	isolateSkillEnv(t)
	ws := t.TempDir()
	for _, dir := range []string{".hidden", "node_modules", "vendor", ".git", "build", "dist", "keep"} {
		writeRuleFile(t, filepath.Join(ws, dir, "AGENTS.md"), dir+"_MARKER\n")
	}
	ctx := BuildSystemContext(ws)
	for _, dir := range []string{".hidden", "node_modules", "vendor", ".git", "build", "dist"} {
		if strings.Contains(ctx, dir+"_MARKER") {
			t.Fatalf("ignored dir %s must not be walked: %s", dir, ctx)
		}
	}
	if !strings.Contains(ctx, "keep_MARKER") {
		t.Fatalf("non-ignored nested rules must be included: %s", ctx)
	}
}

func TestBuildSystemContextNestedRulesDepthLimit(t *testing.T) {
	isolateSkillEnv(t)
	ws := t.TempDir()
	writeRuleFile(t, filepath.Join(ws, "d1", "AGENTS.md"), "D1_MARKER\n")
	writeRuleFile(t, filepath.Join(ws, "d1", "d2", "AGENTS.md"), "D2_MARKER\n")
	writeRuleFile(t, filepath.Join(ws, "d1", "d2", "d3", "AGENTS.md"), "D3_MARKER\n")
	writeRuleFile(t, filepath.Join(ws, "d1", "d2", "d3", "d4", "AGENTS.md"), "D4_MARKER\n")
	ctx := BuildSystemContext(ws)
	for _, want := range []string{"D1_MARKER", "D2_MARKER", "D3_MARKER"} {
		if !strings.Contains(ctx, want) {
			t.Fatalf("nested rules up to depth 3 must be included, missing %q:\n%s", want, ctx)
		}
	}
	if strings.Contains(ctx, "D4_MARKER") {
		t.Fatalf("nested rules deeper than depth 3 must be skipped: %s", ctx)
	}
}

func TestBuildSystemContextSkipsSymlinkedNestedRules(t *testing.T) {
	isolateSkillEnv(t)
	ws := t.TempDir()
	outside := t.TempDir()
	writeRuleFile(t, filepath.Join(outside, "AGENTS.md"), "SYMLINK_DIR_MARKER\n")
	if err := os.Symlink(outside, filepath.Join(ws, "linked")); err != nil {
		t.Fatal(err)
	}
	target := filepath.Join(t.TempDir(), "target.md")
	writeRuleFile(t, target, "SYMLINK_FILE_MARKER\n")
	if err := os.MkdirAll(filepath.Join(ws, "sub"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(target, filepath.Join(ws, "sub", "AGENTS.md")); err != nil {
		t.Fatal(err)
	}
	writeRuleFile(t, filepath.Join(ws, "ok", "AGENTS.md"), "OK_MARKER\n")

	ctx := BuildSystemContext(ws)
	if strings.Contains(ctx, "SYMLINK_DIR_MARKER") || strings.Contains(ctx, "SYMLINK_FILE_MARKER") {
		t.Fatalf("symlinked nested rules must be skipped: %s", ctx)
	}
	if !strings.Contains(ctx, "OK_MARKER") {
		t.Fatalf("regular nested rules must still be included: %s", ctx)
	}
}

func TestBuildSystemContextTruncatesNestedRuleFile(t *testing.T) {
	isolateSkillEnv(t)
	ws := t.TempDir()
	head := "NESTED_HEAD_MARKER\n"
	tail := "\nNESTED_TAIL_MARKER\n"
	writeRuleFile(t, filepath.Join(ws, "sub", "AGENTS.md"), head+strings.Repeat("n", NestedRuleFileMaxBytes*2)+tail)
	ctx := BuildSystemContext(ws)
	if !strings.Contains(ctx, "NESTED_HEAD_MARKER") {
		t.Fatalf("nested rule head must be included: %s", ctx)
	}
	if strings.Contains(ctx, "NESTED_TAIL_MARKER") {
		t.Fatalf("nested rule tail must be truncated: %s", ctx)
	}
	re := regexp.MustCompile(`(?s)<workspace_rules path="sub/AGENTS.md">\n(.*?)\n</workspace_rules>`)
	m := re.FindStringSubmatch(ctx)
	if m == nil {
		t.Fatalf("missing nested workspace_rules section:\n%s", ctx)
	}
	content := m[1]
	if !strings.HasSuffix(content, "\n[truncated]") {
		t.Fatalf("expected per-file truncation marker in nested section:\n%s", content)
	}
	core := strings.TrimSuffix(content, "\n[truncated]")
	if len(core) > NestedRuleFileMaxBytes {
		t.Fatalf("nested rule content exceeds per-file cap: %d > %d", len(core), NestedRuleFileMaxBytes)
	}
}

func TestBuildSystemContextLimitsNestedRuleFiles(t *testing.T) {
	isolateSkillEnv(t)
	ws := t.TempDir()
	for i := 1; i <= 10; i++ {
		name := fmt.Sprintf("a%02d", i)
		writeRuleFile(t, filepath.Join(ws, name, "AGENTS.md"), name+"_MARKER\n")
	}
	ctx := BuildSystemContext(ws)
	re := regexp.MustCompile(`<workspace_rules path="([^"]+)">`)
	if got := len(re.FindAllStringSubmatch(ctx, -1)); got != NestedRuleMaxFiles {
		t.Fatalf("expected %d nested rule sections, got %d:\n%s", NestedRuleMaxFiles, got, ctx)
	}
	for i := 1; i <= NestedRuleMaxFiles; i++ {
		name := fmt.Sprintf("a%02d", i)
		if !strings.Contains(ctx, name+"_MARKER") {
			t.Fatalf("expected nested rule %s in the first %d files:\n%s", name, NestedRuleMaxFiles, ctx)
		}
	}
	for _, name := range []string{"a09", "a10"} {
		if strings.Contains(ctx, name+"_MARKER") {
			t.Fatalf("nested rule %s must be skipped beyond %d files: %s", name, NestedRuleMaxFiles, ctx)
		}
	}
}

func TestBuildSystemContextCapsCombinedNestedRules(t *testing.T) {
	isolateSkillEnv(t)
	ws := t.TempDir()
	for i, name := range []string{"a", "b", "c", "d"} {
		writeRuleFile(t, filepath.Join(ws, name, "AGENTS.md"), strings.Repeat(string(rune('A'+i)), 3*1024))
	}
	ctx := BuildSystemContext(ws)
	re := regexp.MustCompile(`(?s)<workspace_rules path="([^"]+)">\n(.*?)\n</workspace_rules>`)
	matches := re.FindAllStringSubmatch(ctx, -1)
	if len(matches) == 0 {
		t.Fatalf("expected nested workspace_rules sections:\n%s", ctx)
	}
	total := 0
	truncatedSeen := false
	for _, m := range matches {
		content := m[2]
		if strings.HasSuffix(content, "\n[truncated]") {
			truncatedSeen = true
			content = strings.TrimSuffix(content, "\n[truncated]")
		}
		if len(content) > NestedRuleFileMaxBytes {
			t.Fatalf("nested rule %s exceeds per-file cap: %d", m[1], len(content))
		}
		total += len(content)
	}
	if total > NestedRulesContentMaxBytes {
		t.Fatalf("combined nested rule content exceeds cap: %d > %d", total, NestedRulesContentMaxBytes)
	}
	if !truncatedSeen {
		t.Fatalf("expected [truncated] marker when combined nested budget is exceeded:\n%s", ctx)
	}
}

func TestBuildSystemContextStaysWithinBudgetWithAllRuleLayers(t *testing.T) {
	isolateSkillEnv(t)
	ruyiHome := t.TempDir()
	t.Setenv("RUYI_HOME", ruyiHome)
	writeRuleFile(t, filepath.Join(ruyiHome, "AGENTS.md"), strings.Repeat("u", UserRulesMaxBytes*2))
	ws := t.TempDir()
	writeRuleFile(t, filepath.Join(ws, "AGENTS.md"), strings.Repeat("r", AgentsFileMaxBytes*2))
	for _, dir := range []string{"p", "q", "s"} {
		writeRuleFile(t, filepath.Join(ws, dir, "AGENTS.md"), strings.Repeat("n", NestedRuleFileMaxBytes*2))
	}
	ctx := BuildSystemContext(ws)
	if len(ctx) > SystemContextMaxBytes+len("\n[truncated]") {
		t.Fatalf("system context exceeds hard cap: %d > %d", len(ctx), SystemContextMaxBytes)
	}
	if !strings.Contains(ctx, "[truncated]") {
		t.Fatalf("expected truncation marker on oversized layered context")
	}
	if again := BuildSystemContext(ws); again != ctx {
		t.Fatal("oversized context must still be deterministic")
	}
}

func TestBuildSystemContextInjectsProjectMemory(t *testing.T) {
	isolateSkillEnv(t)
	ruyiHome := t.TempDir()
	t.Setenv("RUYI_HOME", ruyiHome)
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	writeRuleFile(t, filepath.Join(root, "AGENTS.md"), "ROOT_RULE_MARKER\n")
	writeRuleFile(t, MemoryPath(root), "- prefers small PRs\n")
	ctx := BuildSystemContext(root)
	want := "<project_memory source=\"~/.ruyi/memory/" + MemoryHash(root) + ".md\">\n- prefers small PRs\n</project_memory>"
	if !strings.Contains(ctx, want) {
		t.Fatalf("system context missing memory section %q:\n%s", want, ctx)
	}
	memIdx := strings.Index(ctx, "<project_memory")
	if memIdx < strings.Index(ctx, "</agents_rules>") || memIdx > strings.Index(ctx, "<environment>") {
		t.Fatalf("memory section must appear after workspace rules and before environment:\n%s", ctx)
	}
	if again := BuildSystemContext(root); again != ctx {
		t.Fatal("system context with memory must be deterministic")
	}
}

func TestBuildSystemContextMemoryAbsentIsSkipped(t *testing.T) {
	isolateSkillEnv(t)
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	ctx := BuildSystemContext(root)
	if strings.Contains(ctx, "<project_memory") {
		t.Fatalf("expected no project_memory when memory file is missing: %s", ctx)
	}
}

func TestBuildSystemContextMemoryFallsBackToHomeRuyiDir(t *testing.T) {
	isolateSkillEnv(t)
	home := t.TempDir()
	t.Setenv("HOME", home)
	t.Setenv("RUYI_HOME", "")
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	writeRuleFile(t, filepath.Join(home, ".ruyi", "memory", MemoryHash(root)+".md"), "- HOME_MEMORY_MARKER\n")
	ctx := BuildSystemContext(root)
	if !strings.Contains(ctx, "- HOME_MEMORY_MARKER") || !strings.Contains(ctx, "<project_memory") {
		t.Fatalf("expected memory from HOME/.ruyi when RUYI_HOME is unset:\n%s", ctx)
	}
}

func TestBuildSystemContextSkipsSymlinkedAndNonRegularMemory(t *testing.T) {
	isolateSkillEnv(t)
	ruyiHome := t.TempDir()
	t.Setenv("RUYI_HOME", ruyiHome)
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	outside := filepath.Join(t.TempDir(), "outside.md")
	writeRuleFile(t, outside, "MEMORY_SYMLINK_TARGET\n")
	memPath := MemoryPath(root)
	if err := os.MkdirAll(filepath.Dir(memPath), 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(outside, memPath); err != nil {
		t.Fatal(err)
	}
	ctx := BuildSystemContext(root)
	if strings.Contains(ctx, "MEMORY_SYMLINK_TARGET") || strings.Contains(ctx, "<project_memory") {
		t.Fatalf("symlinked memory file must be skipped: %s", ctx)
	}
	// A directory at the memory path is a non-regular file and must be skipped too.
	_ = os.Remove(memPath)
	if err := os.MkdirAll(memPath, 0o700); err != nil {
		t.Fatal(err)
	}
	if ctx2 := BuildSystemContext(root); strings.Contains(ctx2, "<project_memory") {
		t.Fatalf("non-regular memory path must be skipped: %s", ctx2)
	}
}

func TestBuildSystemContextCapsMemoryAt8KiB(t *testing.T) {
	isolateSkillEnv(t)
	ruyiHome := t.TempDir()
	t.Setenv("RUYI_HOME", ruyiHome)
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	head := "MEMORY_HEAD_MARKER\n"
	tail := "\nMEMORY_TAIL_MUST_NOT_APPEAR\n"
	writeRuleFile(t, MemoryPath(root), head+strings.Repeat("m", MemoryMaxBytes*2)+tail)
	ctx := BuildSystemContext(root)
	if !strings.Contains(ctx, "MEMORY_HEAD_MARKER") {
		t.Fatalf("memory head must be included: %s", ctx)
	}
	if strings.Contains(ctx, "MEMORY_TAIL_MUST_NOT_APPEAR") {
		t.Fatalf("memory tail must be truncated: %s", ctx)
	}
	want := "<project_memory source=\"~/.ruyi/memory/" + MemoryHash(root) + ".md\">"
	if !strings.Contains(ctx, want) || !strings.Contains(ctx, "[truncated]") {
		t.Fatalf("expected truncated project_memory section: %s", ctx)
	}
	if len(ctx) > SystemContextMaxBytes+len("\n[truncated]") {
		t.Fatalf("system context exceeds hard cap: %d > %d", len(ctx), SystemContextMaxBytes)
	}
}

func TestBuildSystemContextMemoryStaysWithinBudgetWithAllRuleLayers(t *testing.T) {
	isolateSkillEnv(t)
	ruyiHome := t.TempDir()
	t.Setenv("RUYI_HOME", ruyiHome)
	writeRuleFile(t, filepath.Join(ruyiHome, "AGENTS.md"), strings.Repeat("u", UserRulesMaxBytes*2))
	ws := t.TempDir()
	root, _ := filepath.EvalSymlinks(ws)
	writeRuleFile(t, filepath.Join(root, "AGENTS.md"), strings.Repeat("r", AgentsFileMaxBytes*2))
	for _, dir := range []string{"p", "q", "s"} {
		writeRuleFile(t, filepath.Join(root, dir, "AGENTS.md"), strings.Repeat("n", NestedRuleFileMaxBytes*2))
	}
	writeRuleFile(t, MemoryPath(root), "MEMORY_BUDGET_HEAD\n"+strings.Repeat("m", MemoryMaxBytes*2))
	ctx := BuildSystemContext(root)
	if len(ctx) > SystemContextMaxBytes+len("\n[truncated]") {
		t.Fatalf("system context exceeds hard cap: %d > %d", len(ctx), SystemContextMaxBytes)
	}
	if !strings.Contains(ctx, "[truncated]") {
		t.Fatalf("expected truncation marker on oversized layered context")
	}
	if again := BuildSystemContext(root); again != ctx {
		t.Fatal("context with memory must stay deterministic under budget pressure")
	}
}
