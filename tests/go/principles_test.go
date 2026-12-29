package tests

import (
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
)

func TestPrincipleMinimalDependencies(t *testing.T) {
	root := repoRoot(t)
	goModRaw, err := os.ReadFile(filepath.Join(root, "host-go", "go.mod"))
	if err != nil {
		t.Fatalf("read go.mod: %v", err)
	}
	depRe := regexp.MustCompile(`(?m)^\s*(?:require\s+)?([a-z0-9.\-_/]+\.[a-z0-9.\-_/]+)\s+v`)
	var direct []string
	for _, line := range strings.Split(string(goModRaw), "\n") {
		trimmed := strings.TrimSpace(line)
		if strings.Contains(trimmed, "// indirect") || !strings.Contains(trimmed, " v") {
			continue
		}
		if m := depRe.FindStringSubmatch(trimmed); m != nil {
			direct = append(direct, m[1])
		}
	}
	if fmt.Sprint(direct) != fmt.Sprint([]string{"modernc.org/sqlite"}) {
		t.Fatalf("host-go direct dependencies must stay minimal (only modernc.org/sqlite), got %v", direct)
	}
	protocolFiles := walkFiles(t, filepath.Join(root, "protocol"), func(f string) bool { return true })
	for _, file := range protocolFiles {
		if !strings.HasSuffix(file, ".json") && !strings.HasSuffix(file, ".md") {
			t.Fatalf("protocol/ must contain only language-neutral JSON artifacts (found %s)", file)
		}
	}
}

func TestPrincipleKernelIsolation(t *testing.T) {
	root := repoRoot(t)
	files := walkFiles(t, filepath.Join(root, "kernel"), func(f string) bool {
		return strings.HasSuffix(f, ".blood") && !strings.HasSuffix(f, "_tests.blood")
	})
	if len(files) == 0 {
		t.Fatal("expected non-test .blood files in kernel/")
	}
	for _, file := range files {
		raw, err := os.ReadFile(file)
		if err != nil {
			t.Fatalf("read %s: %v", file, err)
		}
		for _, forbidden := range []string{"ModeDryRun", "ModeReplay", "dry-run", "httpapi", "clients/desktop", "modernc.org/sqlite"} {
			if strings.Contains(string(raw), forbidden) {
				t.Fatalf("kernel file %s must stay independent of %s", file, forbidden)
			}
		}
	}
}

func TestPrincipleModesAndEffects(t *testing.T) {
	root := repoRoot(t)
	var effects struct {
		Capability []string `json:"capability"`
		Meta       []string `json:"meta"`
	}
	readJSONFile(t, filepath.Join(root, "protocol", "rules", "effects.json"), &effects)
	if fmt.Sprint(effects.Capability) != fmt.Sprint([]string{"LLMCall", "FsRead", "FsWrite", "ShellExec", "NetFetch", "LspQuery", "Snapshot"}) {
		t.Fatalf("capability effects mismatch: %v", effects.Capability)
	}
	if fmt.Sprint(effects.Meta) != fmt.Sprint([]string{"AskPermission", "AskUser", "Blob", "ClockNow", "Random"}) {
		t.Fatalf("meta effects mismatch: %v", effects.Meta)
	}
	modesRaw, err := os.ReadFile(filepath.Join(root, "host-go", "ehabi", "modes.go"))
	if err != nil {
		t.Fatalf("read modes.go: %v", err)
	}
	for _, want := range []string{`ModeReal   = "real"`, `ModeDryRun = "dry-run"`, `ModeReplay = "replay"`} {
		if !strings.Contains(string(modesRaw), want) {
			t.Fatalf("host-go/ehabi/modes.go must declare %s", want)
		}
	}
	files := walkFiles(t, filepath.Join(root, "host-go", "ehabi"), func(f string) bool {
		return strings.HasSuffix(f, ".go") && !strings.HasSuffix(f, "_test.go")
	})
	found := false
	for _, file := range files {
		raw, _ := os.ReadFile(file)
		if strings.Contains(string(raw), `"REPLAY_MISMATCH"`) {
			found = true
			break
		}
	}
	if !found {
		t.Fatal("host-go/ehabi must enforce REPLAY_MISMATCH in replay handlers")
	}
}

func TestPrincipleDesktopStatelessAndDecoupled(t *testing.T) {
	root := repoRoot(t)
	pubspecRaw, err := os.ReadFile(filepath.Join(root, "clients", "desktop", "pubspec.yaml"))
	if err != nil {
		t.Fatalf("read pubspec: %v", err)
	}
	pubspec := string(pubspecRaw)
	if !regexp.MustCompile(`(?m)^publish_to:\s*['"]?none['"]?`).MatchString(pubspec) {
		t.Fatal("clients/desktop/pubspec.yaml must stay private (publish_to: none)")
	}
	for _, dbPkg := range []string{"sqflite", "sqlite3", "drift", "isar", "hive"} {
		if regexp.MustCompile(`(?m)^\s*` + dbPkg + `\s*:`).MatchString(pubspec) {
			t.Fatalf("desktop client must not declare local DB package %s", dbPkg)
		}
	}
	libDir := filepath.Join(root, "clients", "desktop", "lib")
	if !dirExists(libDir) {
		t.Fatal("clients/desktop/lib must exist")
	}
	for _, file := range walkFiles(t, libDir, func(f string) bool { return strings.HasSuffix(f, ".dart") }) {
		raw, err := os.ReadFile(file)
		if err != nil {
			t.Fatalf("read %s: %v", file, err)
		}
		for _, forbidden := range []string{"clients/tui", "clients/cli", "clients/web-ide", "CREATE TABLE"} {
			if strings.Contains(string(raw), forbidden) {
				t.Fatalf("desktop client %s must not reference %s", file, forbidden)
			}
		}
	}
}

func TestPrincipleTypeScriptToolchainRetired(t *testing.T) {
	root := repoRoot(t)
	for _, rel := range []string{"package.json", "pnpm-workspace.yaml", "pnpm-lock.yaml", "tsconfig.base.json", "tsconfig.build.json", "protocol/package.json", "protocol/tsconfig.json"} {
		if _, err := os.Stat(filepath.Join(root, rel)); err == nil {
			t.Fatalf("%s must remain removed (ADR 0006)", rel)
		}
	}
	for _, ext := range []string{".ts", ".mjs"} {
		found := walkFiles(t, root, func(f string) bool { return strings.HasSuffix(f, ext) })
		if len(found) > 0 {
			t.Fatalf("TypeScript/Node sources must stay retired (found %v)", found)
		}
	}
}
