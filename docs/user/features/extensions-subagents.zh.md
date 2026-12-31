# 扩展与子代理（配置校验预览）

> 状态：**配置校验预览，运行时暂未启用**。

Ruyi 会读取并校验 `~/.ruyi/extensions`、`~/.ruyi/subagents` 以及工作区 `.ruyi/extensions`、`.ruyi/subagents` 下的 JSON 清单，但当前**没有执行这些清单的运行时**：清单不会注入提示词、工具或会话事件，也不会产生任何实际效果。模型侧另有一个内置 `subagent` 工具（默认只读，可显式启用 write 模式），不读取这些清单，见 [智能体工具](./agent-tools.zh.md)。

## 接口

- `GET /extensions`：返回通过校验的扩展清单。
- `GET /subagents`：返回通过校验的子代理清单。

两个响应都带 `runtimeEnabled: false`、`runtimeStatus: "config-validation-preview"`、`runtimeNotice: "配置校验预览，运行时暂未启用"`。

## 扩展清单

`~/.ruyi/extensions/*.json` 可用字段：`id`、`name`、`version`、`description`、`kind`、`capabilities`、`enabled`、`limits`（`maxSteps` / `maxJobs` / `maxFrameBytes`）。

校验规则：`id` 需匹配 `^[a-zA-Z0-9][a-zA-Z0-9._-]{0,63}$`；`name` 必填；`kind` 只能是 `skill` / `tool` / `agent` / `hook`；`capabilities` 只能取 `fs.read`、`fs.write`、`shell.exec`、`lsp.query`、`mcp.call`、`question.ask`（禁止通配）；`limits` 超过硬上限（`maxSteps` 64、`maxJobs` 4、`maxFrameBytes` 16 MiB）会被拒绝。

## 子代理清单

`~/.ruyi/subagents/*.json` 可用字段：`id`、`name`、`description`、`model`、`maxSteps`、`readonly`、`systemPrompt`、`allowedTools`。

校验规则：`systemPrompt` 必填；`maxSteps` 取值 0..64；`allowedTools` 只能是 `read`、`write`、`edit`、`patch`、`shell`、`lsp`、`question`；`readonly: true` 时只允许 `read`、`lsp`、`question`。

## 桌面端

桌面端插件页会固定显示状态提示「配置校验预览，运行时暂未启用」。扩展与子代理当前没有可运行入口，请不要依赖这些清单改变会话行为。
