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

func TestReleaseSecurityFailClosed(t *testing.T) {
	root := repoRoot(t)

	releaseRaw, err := os.ReadFile(filepath.Join(root, ".github", "workflows", "release.yml"))
	if err != nil {
		t.Fatalf("read release.yml: %v", err)
	}
	release := string(releaseRaw)
	for _, want := range []string{
		"Require signing and notarization for release tags",
		"MACOS_CERT_P12",
		"MACOS_CERT_PASSWORD",
		"CODESIGN_IDENTITY",
		"APPLE_TEAM_ID",
		"APPLE_API_KEY_ID",
		"APPLE_API_ISSUER",
		"REQUIRE_NOTARIZATION: ${{ startsWith(github.ref, 'refs/tags/v') && '1' || '0' }}",
		"needs: [verify-desktop, package-macos]",
	} {
		if !strings.Contains(release, want) {
			t.Errorf(".github/workflows/release.yml is missing %q", want)
		}
	}
	if strings.Contains(release, "secrets.MACOS_CERT_P12 != '' && secrets.APPLE_API_KEY != '' && '1' || '0'") {
		t.Error(".github/workflows/release.yml must not make tag notarization conditional on optional secrets")
	}
	verifyStart := strings.Index(release, "  verify-desktop:")
	packageStart := strings.Index(release, "  package-macos:")
	publishStart := strings.Index(release, "  publish:")
	if verifyStart < 0 || packageStart < 0 || publishStart < 0 || verifyStart >= packageStart || packageStart >= publishStart {
		t.Fatal(".github/workflows/release.yml must define verify-desktop, package-macos, then publish jobs")
	}
	verifyJob := release[verifyStart:packageStart]
	packageJob := release[packageStart:publishStart]
	for _, want := range []string{"flutter pub get", "flutter analyze", "flutter test"} {
		if !strings.Contains(verifyJob, want) {
			t.Errorf("verify-desktop job is missing %q", want)
		}
	}
	for _, banned := range []string{"flutter analyze", "flutter test"} {
		if strings.Contains(packageJob, banned) {
			t.Errorf("package-macos job must not repeat %q on the release critical path", banned)
		}
	}

	swiftRaw, err := os.ReadFile(filepath.Join(root, "clients", "desktop", "macos", "Runner", "MainFlutterWindow.swift"))
	if err != nil {
		t.Fatalf("read MainFlutterWindow.swift: %v", err)
	}
	swift := string(swiftRaw)
	scriptMarker := "let script = \"\"\""
	scriptStart := strings.Index(swift, scriptMarker)
	if scriptStart < 0 {
		t.Fatal("MainFlutterWindow.swift updater script is missing")
	}
	scriptBodyStart := scriptStart + len(scriptMarker)
	scriptEndRel := strings.Index(swift[scriptBodyStart:], "\"\"\"")
	if scriptEndRel < 0 {
		t.Fatal("MainFlutterWindow.swift updater script is unterminated")
	}
	updaterScript := swift[scriptBodyStart : scriptBodyStart+scriptEndRel]
	verifyIdx := strings.Index(updaterScript, "/usr/bin/codesign --verify --deep --strict")
	xattrIdx := strings.Index(updaterScript, "/usr/bin/xattr -cr")
	if verifyIdx < 0 {
		t.Error("updater script must verify the copied app with codesign")
	}
	if xattrIdx < 0 {
		t.Error("updater script is missing quarantine cleanup")
	}
	if verifyIdx >= 0 && xattrIdx >= 0 && verifyIdx > xattrIdx {
		t.Error("updater script must verify the code signature before clearing quarantine")
	}
	for _, want := range []string{"TeamIdentifier=", "CURRENT_TEAM", "NEW_TEAM", "trap cleanup EXIT"} {
		if !strings.Contains(updaterScript, want) {
			t.Errorf("updater script is missing %q", want)
		}
	}
	preflightIdx := strings.Index(swift, "guard Self.verifyCodeSignature(at: sourceAppPath)")
	if preflightIdx < 0 || preflightIdx > scriptStart {
		t.Error("updater must verify the staged app before quitting the running app")
	}
	for _, want := range []string{
		"codeSignTeamIdentifier(at: sourceAppPath)",
		"current_app_unsigned",
		"signature_invalid",
		"team_mismatch",
	} {
		if !strings.Contains(swift, want) {
			t.Errorf("MainFlutterWindow.swift updater is missing %q", want)
		}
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
