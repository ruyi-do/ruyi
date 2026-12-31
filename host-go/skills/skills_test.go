package skills

import (
	"errors"
	"os"
	"path/filepath"
	"strconv"
	"strings"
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

func writeSkill(t *testing.T, root, relDir, raw string) {
	t.Helper()
	dir := filepath.Join(root, relDir)
	if err := os.MkdirAll(dir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "SKILL.md"), []byte(raw), 0o600); err != nil {
		t.Fatal(err)
	}
}

func TestBodyStripsFrontmatterAndTrims(t *testing.T) {
	if got := Body("---\nname: demo\ndescription: Demo\n---\n\n# Heading\n\nBody\n"); got != "# Heading\n\nBody" {
		t.Fatalf("Body stripped frontmatter = %q", got)
	}
	if got := Body("---\r\nname: demo\r\n---\r\n\r\nBody\r\n"); got != "Body" {
		t.Fatalf("Body with CRLF = %q", got)
	}
	if got := Body("plain text\n"); got != "plain text" {
		t.Fatalf("Body without frontmatter = %q", got)
	}
	if got := Body("---\nunterminated"); got != "---\nunterminated" {
		t.Fatalf("Body with unterminated frontmatter = %q", got)
	}
}

func TestReadBodyReturnsEnabledSkillWithoutFrontmatter(t *testing.T) {
	isolateHome(t)
	ws := t.TempDir()
	writeSkill(t, ws, filepath.Join(".agents", "skills", "demo"),
		"---\nname: demo\ndescription: Demo skill\n---\n\n# Demo\n\nDo the thing.\n")

	summary, body, err := ReadBody(ws, "demo")
	if err != nil {
		t.Fatalf("ReadBody: %v", err)
	}
	if summary.Name != "demo" || summary.Description != "Demo skill" || !summary.Enabled || summary.Source != "workspace" {
		t.Fatalf("unexpected summary: %+v", summary)
	}
	if body != "# Demo\n\nDo the thing." {
		t.Fatalf("unexpected body: %q", body)
	}
	if strings.Contains(body, "description:") || strings.Contains(body, "---") {
		t.Fatalf("body leaked frontmatter: %q", body)
	}
}

func TestReadBodyRejectsDisabledMissingAndNonExactNames(t *testing.T) {
	isolateHome(t)
	ws := t.TempDir()
	writeSkill(t, ws, filepath.Join(".agents", "skills", "off"),
		"---\nname: off\ndescription: Disabled\ndisabled: true\n---\n\nsecret body\n")
	writeSkill(t, ws, filepath.Join(".agents", "skills", "demo"),
		"---\nname: demo\ndescription: Demo\n---\n\ndemo body\n")

	summary, body, err := ReadBody(ws, "off")
	if !errors.Is(err, ErrDisabled) {
		t.Fatalf("disabled skill err = %v, want ErrDisabled", err)
	}
	if body != "" {
		t.Fatalf("disabled skill leaked body: %q", body)
	}
	if summary.Enabled {
		t.Fatalf("disabled summary marked enabled: %+v", summary)
	}

	if _, body, err := ReadBody(ws, "missing"); !errors.Is(err, ErrNotFound) || body != "" {
		t.Fatalf("missing skill = (%q, %v), want ErrNotFound", body, err)
	}
	if _, _, err := ReadBody(ws, ""); !errors.Is(err, ErrNotFound) {
		t.Fatalf("empty name err = %v, want ErrNotFound", err)
	}
	if _, _, err := ReadBody(ws, "dem"); !errors.Is(err, ErrNotFound) {
		t.Fatalf("partial name must not match: %v", err)
	}
}

func TestReadBodyPrefersWorkspaceOverUserRoots(t *testing.T) {
	home := t.TempDir()
	ruyiHome := t.TempDir()
	t.Setenv("HOME", home)
	t.Setenv("RUYI_HOME", ruyiHome)
	ws := t.TempDir()

	writeSkill(t, ws, filepath.Join(".ruyi", "skills", "shared"),
		"---\nname: shared\ndescription: workspace copy\n---\n\nworkspace body\n")
	writeSkill(t, ruyiHome, filepath.Join("skills", "shared"),
		"---\nname: shared\ndescription: user copy\n---\n\nuser body\n")

	summary, body, err := ReadBody(ws, "shared")
	if err != nil {
		t.Fatalf("ReadBody workspace copy: %v", err)
	}
	if body != "workspace body" || summary.Description != "workspace copy" || summary.Source != "workspace" {
		t.Fatalf("workspace skill must win: summary=%+v body=%q", summary, body)
	}

	// Removing the workspace copy falls through to the user-level root.
	if err := os.RemoveAll(filepath.Join(ws, ".ruyi", "skills", "shared")); err != nil {
		t.Fatal(err)
	}
	summary, body, err = ReadBody(ws, "shared")
	if err != nil {
		t.Fatalf("ReadBody user copy: %v", err)
	}
	if body != "user body" || summary.Description != "user copy" || summary.Source != "~/.ruyi" {
		t.Fatalf("user skill fallback unexpected: summary=%+v body=%q", summary, body)
	}

	writeSkill(t, ruyiHome, filepath.Join("skills", "useronly"),
		"---\nname: useronly\ndescription: user only\n---\n\nuser only body\n")
	summary, body, err = ReadBody(ws, "useronly")
	if err != nil || body != "user only body" || summary.Source != "~/.ruyi" {
		t.Fatalf("user-only skill unexpected: summary=%+v body=%q err=%v", summary, body, err)
	}
}

func writeExtensionManifest(t *testing.T, dir, filename, raw string) {
	t.Helper()
	if err := os.MkdirAll(dir, 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, filename+".json"), []byte(raw), 0o600); err != nil {
		t.Fatal(err)
	}
}

func TestExtensionSkillManifestsEnterRootsListAndReadBody(t *testing.T) {
	isolateHome(t)
	ruyiHome := os.Getenv("RUYI_HOME")
	ws := t.TempDir()

	userExtDir := filepath.Join(ruyiHome, "extensions")
	writeSkill(t, userExtDir, "demo-dir", "---\nname: ext-demo\ndescription: Extension demo skill\n---\n\next demo body\n")
	writeExtensionManifest(t, userExtDir, "ext-demo", `{"id":"ext-demo","name":"Ext Demo","kind":"skill","enabled":true,"skillPath":"demo-dir"}`)

	wsExtDir := filepath.Join(ws, ".ruyi", "extensions")
	writeSkill(t, wsExtDir, "ws-dir", "---\nname: ext-ws\ndescription: Workspace extension skill\n---\n\nworkspace ext body\n")
	writeExtensionManifest(t, wsExtDir, "ws-skill", `{"id":"ws-skill","name":"WS Skill","kind":"skill","enabled":true,"skillPath":"ws-dir"}`)

	// Disabled, escaping, wrong-kind and incomplete manifests must be skipped.
	writeSkill(t, userExtDir, "off-dir", "---\nname: ext-off\ndescription: Disabled\n---\n\noff body\n")
	writeExtensionManifest(t, userExtDir, "ext-off", `{"id":"ext-off","name":"Off","kind":"skill","enabled":false,"skillPath":"off-dir"}`)
	writeSkill(t, ruyiHome, "outside-skill", "---\nname: ext-outside\ndescription: Outside\n---\n\noutside body\n")
	writeExtensionManifest(t, userExtDir, "ext-outside", `{"id":"ext-outside","name":"Outside","kind":"skill","enabled":true,"skillPath":"../outside-skill"}`)
	absOutside := t.TempDir()
	writeSkill(t, absOutside, "abs-skill", "---\nname: ext-abs\ndescription: Absolute outside\n---\n\nabs body\n")
	writeExtensionManifest(t, userExtDir, "ext-abs", `{"id":"ext-abs","name":"Abs","kind":"skill","enabled":true,"skillPath":`+strconv.Quote(filepath.Join(absOutside, "abs-skill"))+`}`)
	writeExtensionManifest(t, userExtDir, "tool-skill", `{"id":"tool-skill","name":"Tool","kind":"tool","enabled":true,"skillPath":"demo-dir"}`)
	writeExtensionManifest(t, userExtDir, "missing-skill", `{"id":"missing-skill","name":"Missing","kind":"skill","enabled":true,"skillPath":"does-not-exist"}`)

	roots := Roots(ws)
	var labels []string
	for _, r := range roots {
		if strings.HasPrefix(r.Label, "extension:") {
			labels = append(labels, r.Label)
		}
	}
	if len(labels) != 2 || labels[0] != "extension:ws-skill" || labels[1] != "extension:ext-demo" {
		t.Fatalf("extension roots = %v, want workspace then user sorted by id", labels)
	}

	list := List(ws)
	byName := map[string]Summary{}
	for _, s := range list {
		byName[s.Name] = s
	}
	if got, ok := byName["ext-demo"]; !ok || got.Source != "extension:ext-demo" || got.Description != "Extension demo skill" || !got.Enabled {
		t.Fatalf("ext-demo summary = %+v (ok=%v)", got, ok)
	}
	if got, ok := byName["ext-ws"]; !ok || got.Source != "extension:ws-skill" {
		t.Fatalf("ext-ws summary = %+v (ok=%v)", got, ok)
	}
	for _, skipped := range []string{"ext-off", "ext-outside", "ext-abs"} {
		if _, ok := byName[skipped]; ok {
			t.Fatalf("skipped extension skill %q appeared in list: %+v", skipped, list)
		}
	}

	summary, body, err := ReadBody(ws, "ext-demo")
	if err != nil {
		t.Fatalf("ReadBody ext-demo: %v", err)
	}
	if summary.Source != "extension:ext-demo" || body != "ext demo body" {
		t.Fatalf("ReadBody ext-demo = (%+v, %q)", summary, body)
	}
	if _, _, err := ReadBody(ws, "ext-off"); !errors.Is(err, ErrNotFound) {
		t.Fatalf("disabled extension skill must not be readable, err=%v", err)
	}
	if _, _, err := ReadBody(ws, "ext-outside"); !errors.Is(err, ErrNotFound) {
		t.Fatalf("escaping extension skill must not be readable, err=%v", err)
	}
}
