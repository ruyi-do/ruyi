# 生命周期钩子（Hooks）

`ruyi` 支持用户级的生命周期钩子：在模型调用文件写入、文件编辑、补丁、Shell、只读读取与搜索、Skill 工具的前后，以及用户提交提示词之前与回合完成时，执行 `$RUYI_HOME/hooks.json` 中配置的 Shell 命令。配置路径遵循统一规则：默认 `~/.ruyi/hooks.json`，设置环境变量 `RUYI_HOME` 后使用该目录下的 `hooks.json`。钩子对该用户的全部会话生效，不按会话区分；每次生命周期事件都会重新读取配置，修改后无需重启宿主。

此外，已启用的 `kind: "hook"` 扩展清单也会作为钩子运行（先于用户扩展与工作区扩展的执行顺序见[扩展与子代理](./extensions-subagents.zh.md)）。

## 桌面与 HTTP 管理

桌面端 **设置 → Hooks** 可以直接查看、添加、编辑与删除 `~/.ruyi/hooks.json` 中的条目（事件、工具、优先级、命令），保存后立即生效，无需重启宿主；页面顶部的运行统计展示宿主启动以来的总执行次数、成功 / 非零退出 / 错误计数、最近一次失败的事件与摘要（如 `exit code 3` 或超时/启动错误），以及按事件拆分的小计，便于确认 hook 是否真的被触发以及最近为何失败。页面下方的 **扩展 hooks** 区域同时列出 `kind: "hook"` 扩展清单，可对用户级 `~/.ruyi/extensions` 清单直接启停（工作区 `.ruyi/extensions` 条目标记为只读），清单内容本身仍在 **设置 → 扩展** 中编辑。

同一份配置也可通过宿主 HTTP API 管理：

- `GET /hooks`：返回 `{"hooks":[...],"runtime":{...}}`；配置文件不存在时返回空数组与当前运行统计，文件损坏或包含非法条目时返回 `422 INVALID_HOOKS_CONFIG`。`runtime` 包含 `sinceUnixMs`、聚合计数（`total`、`ok`、`nonZero`、`errors`、`timeouts`、`totalDurationMs`、`lastDurationMs`、`lastRunAtUnixMs`、`lastExitCode`）、最近失败摘要（`lastError`、`lastFailedEvent`、`lastFailedAtUnixMs`，错误文本截断为 200 字符并折叠空白）以及按事件拆分的 `byEvent`。计数仅驻留宿主内存，覆盖 `hooks.json` 与 hook 扩展命令，宿主重启后清零；不会记录命令正文、stdout/stderr 或 stdin 载荷。
- `PUT /hooks`：请求体 `{"hooks":[...]}`，校验事件、工具名（九种支持工具）、命令非空且不超过 32 KiB、最多 100 条后，以 `0600` 权限原子写入 `hooks.json`；校验失败返回 `400 INVALID_HOOKS_CONFIG` 且不改动现有文件。

## 配置格式

```json
{
  "hooks": [
    {
      "event": "preTool",
      "tools": ["shell"],
      "priority": 100,
      "command": "if grep -q 'rm -rf'; then echo 'rm -rf is blocked by preTool hook' >&2; exit 1; fi"
    },
    {
      "event": "postTool",
      "tools": ["write", "edit", "patch"],
      "command": "gofmt -l . 2>/dev/null || true"
    },
    {
      "event": "postTool",
      "tools": ["shell"],
      "command": "echo 'shell command finished'"
    },
    {
      "event": "userPromptSubmit",
      "command": "printf '项目约定：修改后运行 go test ./...'"
    },
    {
      "event": "stop",
      "command": "if grep -q '\"stopHookActive\":true' .ruyi-stop-log; then exit 0; fi; echo 'verify before stopping'; exit 1"
    }
  ]
}
```

字段说明：

- `event`：支持 `preTool`、`postTool`、`userPromptSubmit`、`stop`、`preLLM` 与 `postLLM`；未知事件会被忽略。
- `tools`：仅作用于 `preTool` / `postTool`，支持 `write`、`edit`、`patch`、`shell`、`read`、`list_dir`、`glob`、`grep`、`skill`；省略或为空数组表示对全部九种工具生效。`userPromptSubmit` / `stop` 不接受 `tools`。
- `command`：交给 `/bin/sh -c` 执行的命令字符串；为空的条目会被忽略。
- `priority`：可选整数，默认 `0`；数值越大越先执行。同优先级保持配置加载顺序（`hooks.json` → 用户扩展（按 id）→ 工作区扩展（按 id））。`kind: "hook"` 扩展清单的优先级固定为 `0`。
- 配置文件缺失、不是合法 JSON 或包含未知事件时都会被安全忽略，不影响工具正常执行。

支持的工具与模型侧工具名的对应关系为：`write` 对应 `fs.write`（仅文件写入，不含 `op=memory` 的项目记忆写入）、`edit` 对应 `fs.edit`、`patch` 对应 `fs.patch`、`shell` 对应 `shell.exec` 的普通命令执行、`read` 对应 `fs.read` 的普通文件读取（含 PDF 与 blob 读取）、`list_dir`/`glob`/`grep` 对应 `fs.read` 的同名 `op`、`skill` 对应 `skill` 工具；`job_output`、`job_input`、`job_kill` 与 `memory` 不触发钩子。

只读工具（`read`、`list_dir`、`glob`、`grep`、`skill`）仅在**模型发起的调用**（请求带 `callId`）时触发钩子；宿主内部的预读、恢复读取、上下文注入等不带 `callId` 的调用不会触发。只读子代理中由子模型发起的上述工具调用同样带 `callId` 并触发钩子。

## 输入：stdin 与环境变量

钩子命令通过 stdin 收到一个确定性的 JSON 载荷，字段只包含与当前工具相关的部分：

```json
{"event":"preTool","tool":"patch","sessionId":"ses_...","path":"/abs/first.go","paths":["/abs/first.go","/abs/second.go"]}
```

- 文件类工具（`write`、`edit`、`patch`、`read`）携带 `path`，即解析后的绝对路径；`patch` 涉及多个目标文件时额外携带 `paths` 列出全部目标，`path` 仍为第一个目标。
- `list_dir` 携带目录绝对路径 `path`；`glob`/`grep` 携带解析后的搜索根目录 `path`（未指定时为主工作区根目录）。
- `skill` 携带 `path`，格式为 `skill:<name>`。
- `shell` 携带 `command`，即本次要执行的 Shell 命令字符串。
- `postTool` 载荷形状相同，并额外包含 `"ok":true`。
- `userPromptSubmit` 载荷为 `{"event":"userPromptSubmit","sessionId":"ses_...","prompt":"用户原始输入"}`。
- `stop` 载荷为 `{"event":"stop","sessionId":"ses_...","turn":3,"reason":"completed","stopHookActive":false}`；`stopHookActive` 为 `true` 表示当前回合本身就是由 stop 钩子续跑触发的，钩子可据此避免无限续跑。
- `preLLM` 载荷为 `{"event":"preLLM","sessionId":"ses_...","effectId":"eff_...","model":"provider/model","messageCount":12,"toolCount":8}`。
- `postLLM` 载荷额外包含 `usedModel`、`finishReason`、`ok`、`failureCode`、`inputTokens`、`outputTokens`、`cacheReadTokens`、`cacheWriteTokens` 与 `durationMs`（为 0 的字段省略）。

同时设置环境变量 `RUYI_HOOK_EVENT`（上述六类事件之一）与 `RUYI_HOOK_TOOL`（工具事件时为上述九种工具名之一，其余事件为空），其余环境变量沿用 Shell 工具的精简沙箱环境。

## preTool：执行前阻断

`preTool` 在参数、路径与能力校验通过之后、真正产生文件或进程副作用之前执行：

- 退出码为 `0`：放行本次工具调用，stdout 会被忽略。
- 退出码非 `0`：阻断工具调用，工具结果为 `ok:false`，错误码为 `HOOK_BLOCKED`，错误信息形如 `preTool hook blocked <tool>: <钩子输出>`；此时不会写入、修改文件，也不会启动 Shell 进程。
- 钩子执行失败（例如沙箱不可用）或超过 30 秒超时：同样阻断，错误码为 `HOOK_FAILED`。

多个匹配的 `preTool` 钩子按 `priority` 从高到低（同优先级按加载顺序）依次执行，遇到第一个阻断即停止。只读工具被阻断时同样返回 `ok:false` 与 `HOOK_BLOCKED`/`HOOK_FAILED`，不会读取内容。

## postTool：执行后反馈

`postTool` 在动作成功后执行（Shell 命令执行完成后；后台 Shell 在作业注册并启动后执行）。退出码不会撤销已经完成的动作，也不会让工具结果本身失败：

- 钩子的标准输出与标准错误合并收集为工具结果的 `hookOutput` 字段，并追加到发送给模型的工具结果文本末尾，以空行和 `[hooks]` 标记分隔：

```text
<工具结果文本>

[hooks]
<hookOutput>
```

- 退出码非 `0` 时不会失败，但输出末尾会附加 `[hook exit N]` 标记；钩子超时或执行失败时会附加 `[hook failed: <原因>]`。
- 多个匹配的 `postTool` 钩子按 `priority` 从高到低（同优先级按加载顺序）执行，输出按顺序拼接。只读工具的 `postTool` 输出挂在结果的 `hookOutput` 字段。

## userPromptSubmit：提示词提交前

`userPromptSubmit` 在 `POST /sessions/{id}/prompt` 校验会话、内核可用与附件之后、入队之前执行：

- 退出码为 `0`：放行。钩子的标准输出与标准错误会作为额外上下文写入模型可见的提示词，形如 `<hook-context>…</hook-context>`；界面与时间线仍展示用户原始输入（`displayText`），输入记录额外保存 `hookContext` 字段。
- 退出码非 `0`：拒绝本次提交，HTTP 返回 `422`，错误码 `HOOK_BLOCKED`，消息包含钩子输出；输入不会入队，也不会启动内核。
- 钩子执行失败或超过 30 秒超时：同样拒绝，错误码 `HOOK_FAILED`。

多个匹配的 `userPromptSubmit` 钩子按 `priority` 依次执行，全部通过时按顺序拼接上下文，遇到第一个阻断即停止。

## stop：回合结束与续跑

`stop` 在内核追加 `turn/end` 且 `reason` 为 `completed` 时执行：

- 退出码为 `0`：正常结束回合，stdout/stderr 不进入对话。
- 退出码非 `0`：阻止本回合就此停止，宿主写入一条 `kind: "system"`、`delivery: "queue"`、来源 `source.kind: "stop-hook"` 的输入，文本为钩子输出（为空时使用默认续跑提示），内核下一轮继续执行；续跑回合的 `user/message` 来源记为 `stop-hook`。
- 为避免失控循环，宿主最多连续接受 3 次由 stop 钩子触发的续跑；达到上限后会放行回合结束。钩子应检查载荷中的 `stopHookActive` 字段决定是否继续。
- 钩子执行失败或超时不会阻止回合结束。

## preLLM / postLLM：模型调用前后

`preLLM` 在每次真实路由模型调用向服务商发起请求前执行，覆盖 `llm.call`、`compact.summarize` 模型摘要与子代理循环的每一步；`llm.call` 在能力校验完成后触发，`compact.summarize` 与子代理分别使用 `compact.summarize:<hash>` 与 `subagent-<taskId>-step-<n>` 作为 `effectId`：

- 退出码为 `0`：放行，stdout/stderr 忽略。
- 退出码非 `0`：阻断本次模型调用，返回 `finishReason: "error"` 与 `failure.code: "HOOK_BLOCKED"`，不会请求服务商；执行失败或超时为 `HOOK_FAILED`。

`postLLM` 在模型调用（含重试与 fallback）结束后执行，用于日志、成本或审计观测；无论退出码如何都不会改变模型结果，stdout/stderr 不会进入对话。`compact.summarize` 被 `preLLM` 阻断时会回退为机械摘要并在 `fallbackReason` 中记录 `HOOK_BLOCKED`，子代理会以 `HOOK_BLOCKED` 失败返回。dry-run 与 replay 路径不执行 `preLLM` / `postLLM`。

## 沙箱与限制

钩子与 Shell 工具使用同一套工作区沙箱（macOS Seatbelt / Linux bwrap）：默认拒绝网络出站，只允许写入工作区根目录与临时钩子目录，敏感目录不可读，环境变量经过精简。工作目录为主工作区根目录；每次执行都会创建独立的临时 `HOME`/`TMPDIR` 并在钩子退出后删除。宿主直接通过沙箱执行钩子命令，不经过内核循环，因此钩子内部不会再递归触发钩子。

- 每个钩子超时上限为 30 秒。
- 单个钩子的标准输出与标准错误合并后上限为 8 KiB，超出部分被截断并附加 `[hook output truncated]` 标记。
- dry-run 与 replay 等模拟路径不执行 stop 钩子。

## 示例

写文件或改文件后运行格式化/检查并把结果反馈给模型：

```json
{
  "hooks": [
    {
      "event": "postTool",
      "tools": ["write", "edit", "patch"],
      "command": "gofmt -l . 2>/dev/null || true"
    }
  ]
}
```

在 Shell 命令执行前拦截危险命令：

```json
{
  "hooks": [
    {
      "event": "preTool",
      "tools": ["shell"],
      "command": "if grep -q 'rm -rf'; then echo 'rm -rf is blocked by preTool hook' >&2; exit 1; fi"
    }
  ]
}
```

写入前校验目标路径（载荷位于 stdin，可用 `grep` 等命令检查 `path` 字段）：

```json
{
  "hooks": [
    {
      "event": "preTool",
      "tools": ["write", "edit"],
      "command": "if grep -q '\.env' ; then echo 'refusing to write env files' >&2; exit 1; fi"
    }
  ]
}
```
