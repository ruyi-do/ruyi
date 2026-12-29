package extensions

import (
	"errors"
	"os"
	"path/filepath"
	"testing"
)

func TestRegistryAndManifestValidation(t *testing.T) {
	reg := NewRegistry()
	good := Manifest{
		ID:           "ext-lint",
		Name:         "Linter Hook",
		Version:      "1.0.0",
		Kind:         "hook",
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
