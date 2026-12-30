package tests

import (
	"os"
	"path/filepath"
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
}
