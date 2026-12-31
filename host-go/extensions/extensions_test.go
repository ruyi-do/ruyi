package extensions

import (
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestRegistryAndManifestValidation(t *testing.T) {
	reg := NewRegistry()
	good := Manifest{
		ID:           "ext-lint",
		Name:         "Linter Hook",
		Version:      "1.0.0",
		Kind:         "tool",
		Capabilities: []string{"fs.read"},
		Enabled:      true,
		Limits:       LimitsOverride{MaxSteps: 32, MaxJobs: 2},
	}
	if err := reg.Register(good); err != nil {
		t.Fatalf("expected valid manifest accepted: %v", err)
	}
	if got, ok := reg.Get("ext-lint"); !ok || got.Name != "Linter Hook" {
		t.Fatalf("unexpected Get result: ok=%v got=%+v", ok, got)
	}
	if len(reg.List()) != 1 {
		t.Fatalf("expected 1 registered extension, got %d", len(reg.List()))
	}

	// Hard limit overrides must be rejected.
	badSteps := good
	badSteps.ID = "bad-steps"
	badSteps.Limits.MaxSteps = HardMaxSteps + 1
	if err := reg.Register(badSteps); !errors.Is(err, ErrLimitExceeds) {
		t.Fatalf("expected ErrLimitExceeds for maxSteps, got %v", err)
	}
	badCap := good
	badCap.ID = "bad-cap"
	badCap.Capabilities = []string{"*"}
	if err := reg.Register(badCap); !errors.Is(err, ErrInvalidSpec) {
		t.Fatalf("expected ErrInvalidSpec for wildcard capability, got %v", err)
	}

	// LoadFromDir registers valid manifests and reports invalid ones.
	dir := t.TempDir()
	_ = os.WriteFile(filepath.Join(dir, "ok.json"), []byte(`{"id":"ok-tool","name":"OK","version":"0.1.0","kind":"tool","enabled":true}`), 0o600)
	_ = os.WriteFile(filepath.Join(dir, "bad.json"), []byte(`{"id":"../evil","name":"Evil","kind":"tool"}`), 0o600)
	loaded, errs := reg.LoadFromDir(dir)
	if loaded != 1 || len(errs) != 1 {
		t.Fatalf("expected loaded=1 errs=1, got loaded=%d errs=%v", loaded, errs)
	}
}

func TestHookAndSkillManifestValidation(t *testing.T) {
	validHook := Manifest{ID: "hook-lint", Name: "Lint", Kind: "hook", Enabled: true, Event: "preTool", Tools: []string{"write", "shell"}, Command: "exit 1"}
	if err := ValidateManifest(validHook); err != nil {
		t.Fatalf("valid hook manifest rejected: %v", err)
	}
	allToolsHook := validHook
	allToolsHook.Tools = []string{"write", "edit", "patch", "shell", "read", "list_dir", "glob", "grep", "skill"}
	if err := ValidateManifest(allToolsHook); err != nil {
		t.Fatalf("hook manifest with all supported tools rejected: %v", err)
	}
	validPost := validHook
	validPost.Event = "postTool"
	validPost.Tools = nil
	if err := ValidateManifest(validPost); err != nil {
		t.Fatalf("valid postTool hook manifest rejected: %v", err)
	}
	for _, event := range []string{"userPromptSubmit", "stop", "preLLM", "postLLM"} {
		validLifecycle := Manifest{ID: "hook-" + strings.ToLower(event), Name: "Lifecycle", Kind: "hook", Enabled: true, Event: event, Command: "exit 0"}
		if err := ValidateManifest(validLifecycle); err != nil {
			t.Fatalf("valid %s hook manifest rejected: %v", event, err)
		}
	}
	for name, tc := range map[string]struct {
		m    Manifest
		want error
	}{
		"hook_missing_event":  {Manifest{ID: "h1", Name: "H", Kind: "hook", Command: "exit 1"}, ErrInvalidSpec},
		"hook_bad_event":      {Manifest{ID: "h2", Name: "H", Kind: "hook", Event: "bogus", Command: "exit 1"}, ErrInvalidSpec},
		"hook_bad_tool":       {Manifest{ID: "h3", Name: "H", Kind: "hook", Event: "preTool", Tools: []string{"teleport"}, Command: "exit 1"}, ErrInvalidSpec},
		"hook_wildcard_tool":  {Manifest{ID: "h4", Name: "H", Kind: "hook", Event: "preTool", Tools: []string{"*"}, Command: "exit 1"}, ErrInvalidSpec},
		"hook_empty_command":  {Manifest{ID: "h5", Name: "H", Kind: "hook", Event: "preTool", Command: "   "}, ErrInvalidSpec},
		"hook_stop_tools":     {Manifest{ID: "h7", Name: "H", Kind: "hook", Event: "stop", Tools: []string{"shell"}, Command: "exit 0"}, ErrInvalidSpec},
		"hook_prellm_tools":   {Manifest{ID: "h8", Name: "H", Kind: "hook", Event: "preLLM", Tools: []string{"write"}, Command: "exit 0"}, ErrInvalidSpec},
		"skill_missing_path":  {Manifest{ID: "s1", Name: "S", Kind: "skill"}, ErrInvalidSpec},
		"skill_blank_path":    {Manifest{ID: "s2", Name: "S", Kind: "skill", SkillPath: "  "}, ErrInvalidSpec},
		"skill_nul_path":      {Manifest{ID: "s3", Name: "S", Kind: "skill", SkillPath: "a\x00b"}, ErrInvalidSpec},
		"hook_missing_fields": {Manifest{ID: "h6", Name: "H", Kind: "hook", Enabled: true}, ErrInvalidSpec},
	} {
		t.Run(name, func(t *testing.T) {
			if err := ValidateManifest(tc.m); !errors.Is(err, tc.want) {
				t.Fatalf("ValidateManifest(%+v) = %v, want %v", tc.m, err, tc.want)
			}
		})
	}
	validSkill := Manifest{ID: "skill-demo", Name: "Skill", Kind: "skill", Enabled: true, SkillPath: "demo"}
	if err := ValidateManifest(validSkill); err != nil {
		t.Fatalf("valid skill manifest rejected: %v", err)
	}
	// tool and agent remain reserved validation-only kinds without kind-specific config.
	for _, kind := range []string{"tool", "agent"} {
		if err := ValidateManifest(Manifest{ID: "ext-" + kind, Name: "N", Kind: kind}); err != nil {
			t.Fatalf("reserved kind %q rejected: %v", kind, err)
		}
	}
}

func TestLoadFromDirSetsSourceDirForKinds(t *testing.T) {
	dir := t.TempDir()
	_ = os.WriteFile(filepath.Join(dir, "hook.json"), []byte(`{"id":"hook-ok","name":"Hook","kind":"hook","enabled":true,"event":"postTool","tools":["edit"],"command":"printf ok"}`), 0o600)
	_ = os.WriteFile(filepath.Join(dir, "skill.json"), []byte(`{"id":"skill-ok","name":"Skill","kind":"skill","enabled":true,"skillPath":"demo"}`), 0o600)
	_ = os.WriteFile(filepath.Join(dir, "bad-hook.json"), []byte(`{"id":"hook-bad","name":"Bad","kind":"hook","enabled":true}`), 0o600)
	reg := NewRegistry()
	loaded, errs := reg.LoadFromDir(dir)
	if loaded != 2 || len(errs) != 1 {
		t.Fatalf("loaded=%d errs=%v, want loaded=2 errs=1", loaded, errs)
	}
	wantDir, err := filepath.Abs(dir)
	if err != nil {
		t.Fatal(err)
	}
	for _, id := range []string{"hook-ok", "skill-ok"} {
		m, ok := reg.Get(id)
		if !ok {
			t.Fatalf("manifest %s missing", id)
		}
		if m.SourceDir != wantDir {
			t.Fatalf("manifest %s SourceDir = %q, want %q", id, m.SourceDir, wantDir)
		}
	}
	hook, _ := reg.Get("hook-ok")
	if hook.Event != "postTool" || len(hook.Tools) != 1 || hook.Tools[0] != "edit" || hook.Command != "printf ok" {
		t.Fatalf("hook fields not decoded: %+v", hook)
	}
}

func TestResolveSkillDirConfinesToManifestDirectory(t *testing.T) {
	dir := t.TempDir()
	skillDir := filepath.Join(dir, "demo")
	if err := os.MkdirAll(skillDir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(skillDir, "SKILL.md"), []byte("---\nname: demo\n---\nbody"), 0o600); err != nil {
		t.Fatal(err)
	}
	outside := t.TempDir()
	if err := os.WriteFile(filepath.Join(outside, "SKILL.md"), []byte("---\nname: outside\n---\nbody"), 0o600); err != nil {
		t.Fatal(err)
	}
	base := Manifest{ID: "skill-demo", Name: "Skill", Kind: "skill", Enabled: true, SourceDir: dir}
	rel := base
	rel.SkillPath = "demo"
	realSkillDir, err := filepath.EvalSymlinks(skillDir)
	if err != nil {
		t.Fatal(err)
	}
	if got, err := ResolveSkillDir(rel); err != nil || got != realSkillDir {
		t.Fatalf("relative skillPath = (%q, %v), want %q", got, err, realSkillDir)
	}
	abs := base
	abs.SkillPath = skillDir
	if got, err := ResolveSkillDir(abs); err != nil || got != realSkillDir {
		t.Fatalf("absolute skillPath inside manifest dir = (%q, %v), want %q", got, err, realSkillDir)
	}
	for name, tc := range map[string]Manifest{
		"relative_escape": {ID: "e1", Name: "E", Kind: "skill", SkillPath: "../" + filepath.Base(outside), SourceDir: dir},
		"absolute_escape": {ID: "e2", Name: "E", Kind: "skill", SkillPath: outside, SourceDir: dir},
		"missing_skill":   {ID: "e3", Name: "E", Kind: "skill", SkillPath: "nope", SourceDir: dir},
		"no_source_dir":   {ID: "e4", Name: "E", Kind: "skill", SkillPath: "demo"},
		"sensitive_seg":   {ID: "e5", Name: "E", Kind: "skill", SkillPath: ".git", SourceDir: dir},
	} {
		t.Run(name, func(t *testing.T) {
			if _, err := ResolveSkillDir(tc); !errors.Is(err, ErrInvalidSpec) {
				t.Fatalf("ResolveSkillDir(%s) = %v, want ErrInvalidSpec", name, err)
			}
		})
	}
	// A symlink inside the manifest directory pointing outside must be rejected.
	link := filepath.Join(dir, "link-out")
	if err := os.Symlink(outside, link); err != nil {
		t.Skipf("symlink unsupported: %v", err)
	}
	sym := base
	sym.SkillPath = "link-out"
	if _, err := ResolveSkillDir(sym); !errors.Is(err, ErrInvalidSpec) {
		t.Fatalf("symlink escape = %v, want ErrInvalidSpec", err)
	}
}

func TestSubagentValidationAndLoader(t *testing.T) {
	good := SubagentSpec{
		ID:           "reviewer",
		Name:         "Code Reviewer",
		MaxSteps:     16,
		ReadOnly:     true,
		SystemPrompt: "Review carefully.",
		AllowedTools: []string{"read", "lsp"},
	}
	if err := ValidateSubagent(good); err != nil {
		t.Fatalf("expected valid readonly subagent: %v", err)
	}
	esc := good
	esc.AllowedTools = []string{"read", "write"}
	if err := ValidateSubagent(esc); !errors.Is(err, ErrInvalidSpec) {
		t.Fatalf("expected readonly escalation rejected, got %v", err)
	}
	tooMany := good
	tooMany.MaxSteps = HardMaxSteps + 5
	if err := ValidateSubagent(tooMany); !errors.Is(err, ErrLimitExceeds) {
		t.Fatalf("expected ErrLimitExceeds, got %v", err)
	}

	dir := t.TempDir()
	_ = os.WriteFile(filepath.Join(dir, "r.json"), []byte(`{"id":"researcher","name":"Researcher","readonly":true,"systemPrompt":"Investigate.","allowedTools":["read"]}`), 0o600)
	_ = os.WriteFile(filepath.Join(dir, "bad.json"), []byte(`{"id":"bad","name":"Bad","readonly":true,"systemPrompt":"X","allowedTools":["shell"]}`), 0o600)
	loaded := LoadSubagentsFromDirs([]string{dir})
	if len(loaded) != 1 || loaded[0].ID != "researcher" {
		t.Fatalf("expected only valid researcher loaded, got %+v", loaded)
	}
}

func TestAttachmentValidation(t *testing.T) {
	root := t.TempDir()
	good := Attachment{
		Name:      "notes.txt",
		MimeType:  "text/plain; charset=utf-8",
		SizeBytes: 128,
		Path:      filepath.Join(root, "notes.txt"),
	}
	if err := ValidateAttachment(good, []string{root}); err != nil {
		t.Fatalf("expected valid attachment: %v", err)
	}
	for name, tc := range map[string]Attachment{
		"traversal_name": {Name: "../secret.txt", MimeType: "text/plain", SizeBytes: 10},
		"oversize":       {Name: "big.bin", MimeType: "text/plain", SizeBytes: MaxAttachmentBytes + 1},
		"bad_mime":       {Name: "run.sh", MimeType: "application/x-sh", SizeBytes: 10},
		"sensitive_dir":  {Name: "id_rsa", MimeType: "text/plain", SizeBytes: 10, Path: filepath.Join(root, ".ssh", "id_rsa")},
		"outside_root":   {Name: "a.txt", MimeType: "text/plain", SizeBytes: 10, Path: "/etc/passwd"},
	} {
		t.Run(name, func(t *testing.T) {
			if err := ValidateAttachment(tc, []string{root}); !errors.Is(err, ErrInvalidAttachment) {
				t.Fatalf("expected ErrInvalidAttachment for %s, got %v", name, err)
			}
		})
	}
}
