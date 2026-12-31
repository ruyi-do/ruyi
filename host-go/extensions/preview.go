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

// Subagent manifests are still configuration-validation previews: the host
// does not execute subagent manifest definitions.
const SubagentRuntimeStatus = "config-validation-preview"

// SubagentRuntimeNotice is the preview wording shown by GET /subagents and the
// desktop UI.
const SubagentRuntimeNotice = "配置校验预览，运行时暂未启用"

// SubagentRuntimeEnabled is false in every build.
const SubagentRuntimeEnabled = false
