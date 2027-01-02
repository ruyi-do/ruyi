package tests

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// Extensions have a hook/skill runtime and subagent manifests run through
// subagent.parallel; tool/agent extension manifests remain validation-only.
// This guard keeps the docs and desktop UI truthful about what runs.
func TestExtensionRuntimeAndSubagentPreviewTruthfulness(t *testing.T) {
	root := repoRoot(t)
	const subagentNotice = "子代理清单已接入 subagent.parallel 运行时；内核内置 subagent 工具仍使用固定模板"

	docPath := filepath.Join(root, "docs", "user", "features", "extensions-subagents.zh.md")
	doc, err := os.ReadFile(docPath)
	if err != nil {
		t.Fatalf("read %s: %v", docPath, err)
	}
	for _, want := range []string{
		"hook-skill-runtime",
		"runtimeEnabled: true",
		subagentNotice,
		"parallel-runtime",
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
	const noticeKey = "pluginsViewExtensionsHookSkillRuntimeEnabled"
	if !strings.Contains(string(ui), subagentNotice) && !strings.Contains(string(ui), noticeKey) {
		t.Fatalf("%s must show subagent preview notice %q (or l10n key %q)", uiPath, subagentNotice, noticeKey)
	}
	zhArbPath := filepath.Join(root, "clients", "desktop", "lib", "l10n", "app_zh.arb")
	zhArb, err := os.ReadFile(zhArbPath)
	if err != nil {
		t.Fatalf("read %s: %v", zhArbPath, err)
	}
	if !strings.Contains(string(zhArb), subagentNotice) {
		t.Fatalf("%s must define subagent preview notice %q", zhArbPath, subagentNotice)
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
