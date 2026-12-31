package tests

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// Extensions now have a hook/skill runtime while tool/agent extension
// manifests and subagent manifests remain configuration-validation previews.
// This guard keeps the docs and desktop UI truthful about what runs.
func TestExtensionRuntimeAndSubagentPreviewTruthfulness(t *testing.T) {
	root := repoRoot(t)
	const subagentNotice = "配置校验预览，运行时暂未启用"

	docPath := filepath.Join(root, "docs", "user", "features", "extensions-subagents.zh.md")
	doc, err := os.ReadFile(docPath)
	if err != nil {
		t.Fatalf("read %s: %v", docPath, err)
	}
	for _, want := range []string{
		"hook-skill-runtime",
		"runtimeEnabled: false",
		subagentNotice,
		"kind: \"skill\"",
		"kind: \"hook\"",
	} {
		if !strings.Contains(string(doc), want) {
			t.Fatalf("%s must state %q", docPath, want)
		}
	}

	uiPath := filepath.Join(root, "clients", "desktop", "lib", "features", "plugins", "presentation", "widgets", "plugins_view.dart")
	ui, err := os.ReadFile(uiPath)
	if err != nil {
		t.Fatalf("read %s: %v", uiPath, err)
	}
	if !strings.Contains(string(ui), subagentNotice) {
		t.Fatalf("%s must show subagent preview notice %q", uiPath, subagentNotice)
	}

	// Audit docs quote the acceptance wording ("无任何暗示扩展已执行的表述"), so only
	// scan the user-facing docs for affirmative execution claims.
	for _, f := range walkFiles(t, filepath.Join(root, "docs", "user"), func(p string) bool { return strings.HasSuffix(p, ".md") }) {
		raw, err := os.ReadFile(f)
		if err != nil {
			continue
		}
		for _, banned := range []string{"扩展已执行", "子代理已执行", "扩展已生效", "子代理已生效", "扩展会自动执行", "子代理会自动执行"} {
			if strings.Contains(string(raw), banned) {
				t.Fatalf("%s contains an execution claim %q", f, banned)
			}
		}
	}
}
