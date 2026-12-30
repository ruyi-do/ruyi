package tests

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// GAP-11 方案 B：Extensions 与 Subagents 是「配置校验预览，运行时暂未启用」。
// 该守护锁定规范文档与桌面端 UI 的措辞，并拒绝任何扩展已执行 / 已生效的表述。
func TestGap11ExtensionsAreConfigValidationPreviewOnly(t *testing.T) {
	root := repoRoot(t)
	const notice = "配置校验预览，运行时暂未启用"

	docPath := filepath.Join(root, "docs", "user", "features", "extensions-subagents.zh.md")
	doc, err := os.ReadFile(docPath)
	if err != nil {
		t.Fatalf("read %s: %v", docPath, err)
	}
	if !strings.Contains(string(doc), notice) {
		t.Fatalf("%s must state %q", docPath, notice)
	}
	if !strings.Contains(string(doc), "runtimeEnabled: false") {
		t.Fatalf("%s must document the runtimeEnabled: false marker", docPath)
	}

	uiPath := filepath.Join(root, "clients", "desktop", "lib", "features", "plugins", "presentation", "widgets", "plugins_view.dart")
	ui, err := os.ReadFile(uiPath)
	if err != nil {
		t.Fatalf("read %s: %v", uiPath, err)
	}
	if !strings.Contains(string(ui), notice) {
		t.Fatalf("%s must show %q", uiPath, notice)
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
