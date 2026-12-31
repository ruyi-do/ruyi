package extensions

import "testing"

// Extension manifests now have a hook/skill runtime while subagent manifests
// remain configuration-validation previews. Wording is shared by HTTP, docs, UI.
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
	if SubagentRuntimeEnabled {
		t.Fatal("SubagentRuntimeEnabled must stay false: subagent manifests are preview only")
	}
	if SubagentRuntimeStatus != "config-validation-preview" {
		t.Fatalf("SubagentRuntimeStatus = %q", SubagentRuntimeStatus)
	}
	if SubagentRuntimeNotice != "配置校验预览，运行时暂未启用" {
		t.Fatalf("SubagentRuntimeNotice = %q", SubagentRuntimeNotice)
	}
}
