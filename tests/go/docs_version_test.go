package tests

import (
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
)

func TestDocsVersionMatchesVERSION(t *testing.T) {
	root := repoRoot(t)
	rawVersion, err := os.ReadFile(filepath.Join(root, "VERSION"))
	if err != nil {
		t.Fatalf("read VERSION: %v", err)
	}
	version := strings.TrimSpace(string(rawVersion))
	if version == "" {
		t.Fatal("VERSION is empty")
	}

	for _, name := range []string{"README.md", "README.zh-CN.md"} {
		raw, err := os.ReadFile(filepath.Join(root, name))
		if err != nil {
			t.Fatalf("read %s: %v", name, err)
		}
		body := string(raw)
		for _, want := range []string{
			"version-v" + version,
			"Ruyi-" + version + "-darwin-arm64.dmg",
			"scripts/package-macos-desktop.sh " + version,
		} {
			if !strings.Contains(body, want) {
				t.Errorf("%s is missing %q; update it to match VERSION %s", name, want, version)
			}
		}
	}

	llmsRaw, err := os.ReadFile(filepath.Join(root, "docs", "llms.txt"))
	if err != nil {
		t.Fatalf("read docs/llms.txt: %v", err)
	}
	if want := "- Version: " + version; !strings.Contains(string(llmsRaw), want) {
		t.Errorf("docs/llms.txt is missing %q", want)
	}

	checks := []struct {
		rel     string
		pattern string
	}{
		{"docs/README.md", regexp.QuoteMeta("v" + version)},
		{"docs/index.html", regexp.QuoteMeta("v" + version)},
		{"docs/user-guide.md", regexp.QuoteMeta("v" + version)},
		{"docs/user/guide/installation.en.md", regexp.QuoteMeta("Ruyi-" + version + "-darwin-arm64.dmg")},
		{"docs/user/guide/screenshots.zh.md", regexp.QuoteMeta("v" + version)},
		{"docs/user/index.zh.md", regexp.QuoteMeta("v" + version)},
		{"clients/desktop/pubspec.yaml", regexp.QuoteMeta("version: " + version + "+")},
		{"clients/desktop/test/fixtures/openapi.json", regexp.QuoteMeta(`"version":"` + version + `"`)},
		{"host-go/adapter/adapter.go", regexp.QuoteMeta("ruyi-host-go/" + version)},
		{"host-go/ehabi/server.go", `HostVersion\s*=\s*"` + regexp.QuoteMeta(version) + `"`},
		{"host-go/httpapi/server.go", `HostVersion\s*=\s*"` + regexp.QuoteMeta(version) + `"`},
	}
	for _, c := range checks {
		raw, err := os.ReadFile(filepath.Join(root, c.rel))
		if err != nil {
			t.Fatalf("read %s: %v", c.rel, err)
		}
		if !regexp.MustCompile(c.pattern).Match(raw) {
			t.Errorf("%s is missing match for %q; update it to match VERSION %s", c.rel, c.pattern, version)
		}
	}
}
