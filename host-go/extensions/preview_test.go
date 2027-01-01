package extensions

import "testing"

// Extension manifests have hook/skill and host parallel-subagent runtimes.
// Wording is shared by HTTP, docs, UI.
func TestRuntimePreviewContract(t *testing.T) {
	if !RuntimeEnabled {
		t.Fatal("RuntimeEnabled must be true: hook/skill extensions have a runtime")
	}
	if RuntimeStatus != "hook-skill-runtime" {
		t.Fatalf("RuntimeStatus = %q, want hook-skill-runtime", RuntimeStatus)
	}
	if RuntimeNotice != "扩展运行时已启用：已启用的 hook 扩展在工具调用前后执行，skill 扩展进入技能索引；tool / agent 扩展仍为配置校验预览" {
		t.Fatalf("RuntimeNotice = %q", RuntimeNotice)
	}
	if !SubagentRuntimeEnabled {
		t.Fatal("SubagentRuntimeEnabled must be true: subagent.parallel resolves manifests")
	}
	if SubagentRuntimeStatus != "parallel-runtime" {
		t.Fatalf("SubagentRuntimeStatus = %q", SubagentRuntimeStatus)
	}
	if SubagentRuntimeNotice != "子代理清单已接入 subagent.parallel 运行时；内核内置 subagent 工具仍使用固定模板" {
		t.Fatalf("SubagentRuntimeNotice = %q", SubagentRuntimeNotice)
	}
}
