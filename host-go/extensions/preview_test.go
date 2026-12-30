package extensions

import "testing"

// GAP-11 方案 B: extension and subagent manifests are configuration-validation
// previews only. This wording is shared by HTTP responses, docs, and desktop UI.
func TestRuntimePreviewContract(t *testing.T) {
	if RuntimeEnabled {
		t.Fatal("RuntimeEnabled must stay false: the host has no extension or subagent runtime")
	}
	if RuntimeStatus != "config-validation-preview" {
		t.Fatalf("RuntimeStatus = %q, want config-validation-preview", RuntimeStatus)
	}
	if RuntimeNotice != "配置校验预览，运行时暂未启用" {
		t.Fatalf("RuntimeNotice = %q", RuntimeNotice)
	}
}
