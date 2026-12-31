package tests

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestWorkflowRunnerPolicy(t *testing.T) {
	root := repoRoot(t)

	releaseRaw, err := os.ReadFile(filepath.Join(root, ".github", "workflows", "release.yml"))
	if err != nil {
		t.Fatalf("read release.yml: %v", err)
	}
	release := string(releaseRaw)
	if !strings.Contains(release, "runs-on: macos-latest") {
		t.Fatal(".github/workflows/release.yml must use runs-on: macos-latest")
	}
	for _, banned := range []string{"runs-on: macos-15", "runs-on: macos-14"} {
		if strings.Contains(release, banned) {
			t.Fatalf(".github/workflows/release.yml must not use %s", banned)
		}
	}

	macosRaw, err := os.ReadFile(filepath.Join(root, ".github", "workflows", "macos-ci.yml"))
	if err != nil {
		t.Fatalf("read macos-ci.yml: %v", err)
	}
	macos := string(macosRaw)
	if strings.Contains(macos, "v*.*.*") {
		t.Fatal(".github/workflows/macos-ci.yml must not listen on v*.*.* tags")
	}
}

func TestAgentsRulesHygiene(t *testing.T) {
	root := repoRoot(t)

	claudePath := filepath.Join(root, "CLAUDE.md")
	target, err := os.Readlink(claudePath)
	if err != nil {
		t.Fatalf("CLAUDE.md must be a symlink to AGENTS.md: %v", err)
	}
	if target != "AGENTS.md" {
		t.Fatalf("CLAUDE.md symlink target = %q, want \"AGENTS.md\"", target)
	}

	raw, err := os.ReadFile(filepath.Join(root, "AGENTS.md"))
	if err != nil {
		t.Fatalf("read AGENTS.md: %v", err)
	}
	lines := strings.Split(strings.TrimSuffix(string(raw), "\n"), "\n")
	if len(lines) > 60 {
		t.Fatalf("AGENTS.md has %d lines; keep root rules under 60 lines (move checkable rules to tests/lints)", len(lines))
	}
}
