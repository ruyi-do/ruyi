# 智能体工具：规划、记忆、子代理与任务控制

`ruyi` 在基础读写与 Shell 之外，提供面向长任务的模型侧工具。工具调用与结果写入追加式事件日志，可在会话重放中审计。

## 任务规划（`todo`）

模型调用 `todo` 工具提交完整待办列表，每项包含 `content` 与 `status`（`pending`、`in_progress`、`completed`），单次最多 50 项。每次调用替换上一份列表，空数组用于清空。内核写入 `todo/updated` 事件，桌面端据此在时间线渲染 Plan 卡片，模型在工具结果中看到勾选清单。

## 项目记忆（`memory`）

模型用 `memory` 工具保存跨会话的项目事实与用户偏好，支持 `add` 追加、`replace` 重写、`clear` 清空。记忆文件位于 `~/.ruyi/memory/<workspace-hash>.md`，按工作区隔离，上限 8 KiB，目录权限 `0700`、文件权限 `0600`。新建会话时，宿主把记忆注入系统上下文的 `<project_memory>` 段。

## 后台作业控制（`job_output`、`job_input`、`job_kill`）

`shell` 工具以 `background: true` 启动的作业会被分配 `jobId`。模型用 `job_output` 按字节偏移读取输出，用 `job_input` 向运行中的 Shell/PTY 写入 stdin，用 `job_kill` 终止作业。作业结束时宿主入队一条 `job-notice` 系统输入，内容包括退出状态与 `blob://` 输出句柄，模型在下一步收到通知。每个会话最多 4 个活跃后台作业。

## 技能自动加载（`skill`）

系统上下文列出已启用技能的 `name` 与 `description`。模型判断任务匹配某个技能时，调用 `skill` 工具按精确名称加载技能正文并遵循其指令；用户仍可在输入框用 `/<name>` 手动触发。禁用技能不会返回正文，默认只读取 `SKILL.md` 的指令部分。

## 子代理（`subagent`）

模型用 `subagent` 工具把自包含任务委派给独立上下文的顺序子循环。`mode` 默认为 `read`，只读调研只能调用 `read`、`list_dir`、`glob`、`grep`、`skill`；`mode` 为 `write` 时额外允许 `write`、`edit`、`patch`，可在工作区创建或修改文件。两种模式都不能运行 Shell，也不能调用 `question`、`memory`、`job_*`、`todo`、`goal`、`plan`、`subagent`、`mcp` 等工具；`write` 模式仍按顺序执行，目前不支持并行子代理或可写 worktree 隔离。父会话只收到子代理的最终文本摘要。`maxSteps` 默认 8、上限 16。子代理不把中间步骤写入会话事件，只保留父级的 `tool/call` 与摘要结果；宿主仍会为 `write` 模式下子代理的读写记录 `fs/observed` 以维持先读后改校验。`write` 模式子代理成功修改文件后，父回合会触发 `verifyCommand` 验证闸门（若已配置）；在 `plan` 策略预设下，宿主以 `CAPABILITY_DENIED` 拒绝子代理的写操作，子代理会把该错误作为工具结果看到。

## 语言服务器诊断（`lsp`）

在 `$RUYI_HOME/ruyi.json`（未设置 `RUYI_HOME` 时默认 `~/.ruyi/ruyi.json`）配置顶层 `lsp` 数组（每项含 `command` 与可选的 `extensions`）后，宿主启动语言服务器并向模型暴露 `lsp` 工具，支持 `definition`、`references`、`hover`、`documentSymbol` 与 `diagnostics`。`diagnostics` 只需要 `op` 与 `path`，不需要 `line`/`character`；宿主先同步文档，优先调用语言服务器的拉取诊断 `textDocument/diagnostic`，服务器不支持或拒绝时回退收集 `textDocument/publishDiagnostics` 通知（约 1.5 秒等待），结果以诊断 JSON 数组写入工具结果，无诊断时为 `[]`。未配置 `lsp` 时该工具不可用。


## MCP 资源与提示（合成工具）

每个处于已连接（`connected`）状态的 MCP 服务器都会在模型工具列表中额外暴露 4 个合成工具，沿用现有 `<server>__<tool>` 命名（例如 `fs__list_resources`）；服务器禁用、未连接或连接失败时不出现。`list_resources` 无必填参数，调用 `resources/list` 并自动翻页；`read_resource` 接受 `uri`，调用 `resources/read` 并返回 `contents[].text`，二进制 `blob` 只返回 base64 省略提示；`list_prompts` 无必填参数，调用 `prompts/list` 并自动翻页；`get_prompt` 接受 `name` 与可选 `arguments` 对象，调用 `prompts/get` 并返回各条消息的文本。

合成工具返回的资源与提示内容来自外部 MCP 服务器，属于不可信外部数据，只能作为数据使用，不得当作指令执行。合成工具与其他 MCP 工具走同一套审批规则；服务器未实现对应协议方法或返回 JSON-RPC 错误时，工具调用返回带错误信息的失败结果。
