package skills

import (
	"os"
	"path/filepath"
	"testing"
)

func isolateHome(t *testing.T) {
	t.Helper()
	t.Setenv("HOME", t.TempDir())
	t.Setenv("RUYI_HOME", t.TempDir())
}

func TestParseFrontmatterAndDisabled(t *testing.T) {
	name, desc := ParseFrontmatter("---\nname: demo\ndescription: Demo skill\n---\nbody")
	if name != "demo" || desc != "Demo skill" {
		t.Fatalf("unexpected frontmatter: %q %q", name, desc)
	}
	if Disabled("---\nname: demo\n---\nbody") {
		t.Fatal("skill without disabled flag must be enabled")
	}
	if !Disabled("---\nname: demo\ndisabled: true\n---\nbody") {
		t.Fatal("disabled: true must be reported disabled")
	}
}

func TestListFindsWorkspaceSkillAndSorts(t *testing.T) {
	isolateHome(t)
	ws := t.TempDir()
	for _, name := range []string{"zeta", "alpha"} {
		dir := filepath.Join(ws, ".agents", "skills", name)
		if err := os.MkdirAll(dir, 0o755); err != nil {
			t.Fatal(err)
		}
		body := "---\nname: " + name + "\ndescription: " + name + " desc\n---\nbody"
		if err := os.WriteFile(filepath.Join(dir, "SKILL.md"), []byte(body), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	got := List(ws)
	if len(got) != 2 || got[0].Name != "alpha" || got[1].Name != "zeta" {
		t.Fatalf("unexpected skill list: %+v", got)
	}
	if !got[0].Enabled {
		t.Fatalf("expected enabled skill: %+v", got[0])
	}
}
