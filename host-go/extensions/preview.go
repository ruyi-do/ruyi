package extensions

// RuntimeStatus is the machine-readable status returned by the /extensions and
// /subagents list endpoints. Extension and subagent manifests are configuration
// validation previews only: the host has no runtime that executes them.
const RuntimeStatus = "config-validation-preview"

// RuntimeNotice is the user-facing wording shared by the HTTP responses, the
// docs, and the desktop UI. Keep the exact wording in one place.
const RuntimeNotice = "配置校验预览，运行时暂未启用"

// RuntimeEnabled is false in every build: extension and subagent manifests are
// never executed or injected into a session.
const RuntimeEnabled = false
