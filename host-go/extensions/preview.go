package extensions

// RuntimeStatus is the machine-readable status returned by GET /extensions.
// Enabled hook and skill extensions run; tool and agent extensions remain
// configuration-validation previews only.
const RuntimeStatus = "hook-skill-runtime"

// RuntimeNotice is the user-facing wording shared by the HTTP responses, the
// docs, and the desktop UI. Keep the exact wording in one place.
const RuntimeNotice = "扩展运行时已启用：已启用的 hook 扩展在工具调用前后执行，skill 扩展进入技能索引；tool / agent 扩展仍为配置校验预览"

// RuntimeEnabled reports that the extension runtime is active for hook and
// skill kinds (tool and agent kinds remain validation-only).
const RuntimeEnabled = true

// Subagent manifests are honored by the host parallel subagent runtime.
// The kernel's built-in sequential subagent tool still uses its fixed template.
const SubagentRuntimeStatus = "parallel-runtime"

// SubagentRuntimeNotice is the runtime wording shown by GET /subagents and the
// desktop UI.
const SubagentRuntimeNotice = "子代理清单已接入 subagent.parallel 运行时；内核内置 subagent 工具仍使用固定模板"

// SubagentRuntimeEnabled reports that subagent.parallel resolves agent manifests.
const SubagentRuntimeEnabled = true
