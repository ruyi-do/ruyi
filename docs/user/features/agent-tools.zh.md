# 智能体工具：规划、记忆、子代理与任务控制

`ruyi` 在基础读写与 Shell 之外，提供面向长任务的模型侧工具。工具调用与结果写入追加式事件日志，可在会话重放中审计。

## PDF 文本读取（`read`）

模型用 `read` 读取扩展名为 `.pdf`（大小写不敏感）的工作区文件时，宿主使用纯 Go 标准库解析 PDF 对象与页面内容流，返回提取出的文本。结果包含 `pdf: true`、`truncated`、原文件字节数 `size` 与原始 PDF 字节的 SHA-256 `contentHash`；仍然校验 `FsRead` 能力令牌并遵循路径收口与敏感目录拒绝规则。带 `callId` 的成功读取会按原文件哈希记录 `fs/observed`。非 `.pdf` 文件的读取行为不变。

支持未压缩内容流、`FlateDecode`、`LZWDecode`（遵循 `DecodeParms` 的 `EarlyChange`，缺省为 1）、`ASCII85Decode` 与 `ASCIIHexDecode`（含过滤链），以及 `Tj`、`TJ`、`'`、`"` 文本操作符、字面量与十六进制字符串、转义括号/八进制转义，并对带 BOM 的 UTF-16BE 字符串与其他字节做基础 PDFDoc/Latin1 解码。提取器只在页面内容流中查找文本，不应用字体 `ToUnicode` 映射，也不做版面还原或图片 OCR，因此扫描件/纯图片 PDF 可能返回空文本。

限制与错误：PDF 输入上限 20 MiB，超过返回 `PDF_TOO_LARGE`；模型可见文本上限 64 KiB，超出时截断并附加 `[pdf truncated]`，同时返回 `truncated: true`。空的、缺少 `%PDF-` 头、对象结构无法解析或 FlateDecode 内容损坏的 PDF 返回 `PDF_INVALID`；加密 PDF 或内容流使用不支持的过滤器且无法提取文本时返回 `PDF_UNSUPPORTED`。DryRun 下返回 `simulated: true` 并记录回放 fixture。

## 任务规划（`todo`）

模型调用 `todo` 工具提交完整待办列表，每项包含 `content` 与 `status`（`pending`、`in_progress`、`completed`），单次最多 50 项。每次调用替换上一份列表，空数组用于清空。内核写入 `todo/updated` 事件，桌面端据此在时间线渲染 Plan 卡片，模型在工具结果中看到勾选清单。

## 长期目标（`goal`）

模型用 `goal` 工具为跨回合的长任务设置持久目标：`action: "set"` 需要非空 `text` 与可选 `maxRounds`（1–20，默认 5），`complete` 标记完成，`clear` 放弃目标。内核写入非投影 `goal/updated` 事件（包含目标文本、是否 active、是否 paused、已续跑轮次与上限）；回合结束时只要目标仍 active、未暂停且轮次未达上限，内核会自动插入继续工作提示并开启下一轮。桌面端在时间线顶部常驻目标条，显示“目标进行中 / 目标已暂停 / 目标已完成”、续跑轮次与目标文本，并提供 **暂停目标 / Pause goal**、**恢复目标 / Resume goal** 与 **停止目标 / Stop goal** 操作；点击后宿主写入对应 `goal.pause` / `goal.resume` / `goal.clear` 事件并通知内核在续跑判断前重读状态，因此当前回合也能及时暂停或停止。完成、清除或暂停后界面实时更新。

## 项目记忆（`memory`）

模型用 `memory` 工具保存跨会话的项目事实与用户偏好，支持 `add` 追加、`replace` 重写、`clear` 清空。记忆文件位于 `~/.ruyi/memory/<workspace-hash>.md`，按工作区隔离，上限 8 KiB，目录权限 `0700`、文件权限 `0600`。新建会话时，宿主把记忆注入系统上下文的 `<project_memory>` 段。开启 `requireWriteApproval` 后，记忆写入与其他写操作一样需要审批，并可通过保存 `memory:project` 规则免去后续提示；`plan` 模式拒绝记忆写入，详见 [审批、模式与沙箱](./approvals-sandbox.zh.md)。

## 后台作业控制（`job_output`、`job_input`、`job_kill`）

`shell` 工具以 `background: true` 启动的作业会被分配 `jobId`。模型用 `job_output` 按字节偏移读取输出，用 `job_input` 向运行中的 Shell/PTY 写入 stdin，用 `job_kill` 终止作业。作业结束时宿主入队一条 `job-notice` 系统输入，内容包括退出状态与 `blob://` 输出句柄，模型在下一步收到通知。每个会话最多 4 个活跃后台作业。

## 技能自动加载（`skill`）

系统上下文列出已启用技能的 `name` 与 `description`。模型判断任务匹配某个技能时，调用 `skill` 工具按精确名称加载技能正文并遵循其指令；用户仍可在输入框用 `/<name>` 手动触发。禁用技能不会返回正文，默认只读取 `SKILL.md` 的指令部分。

## 子代理（`subagent`）

模型用 `subagent` 工具把自包含任务委派给独立上下文的顺序子循环。`mode` 默认为 `read`，只读调研只能调用 `read`、`list_dir`、`glob`、`grep`、`skill`；`mode` 为 `write` 时额外允许 `write`、`edit`、`patch`，可在工作区创建或修改文件。两种模式都不能运行 Shell，也不能调用 `question`、`memory`、`job_*`、`todo`、`goal`、`plan`、`subagent`、`mcp` 等工具；内核内置 `subagent` 的 `write` 模式仍按顺序执行，不使用并行或可写 worktree 隔离；需要并行、隔离 worktree 或子代理清单时使用宿主 `subagent.parallel` / `POST /sessions/{id}/subagents/run`，见[扩展与子代理](./extensions-subagents.zh.md)。父会话模型上下文只收到子代理的最终文本摘要；子代理中间步骤写入非投影的 `subagent/started`、`subagent/step`、`subagent/tool-call`、`subagent/tool-result`、`subagent/completed` 审计事件，不进入父上下文，桌面端折叠在父级 `subagent` 工具卡的“子代理轨迹”区域中，可展开查看子工具参数、结果摘要与完成状态。`maxSteps` 默认 8、上限 16。宿主仍会为 `write` 模式下子代理的读写记录 `fs/observed` 以维持先读后改校验。`write` 模式子代理成功修改文件后，父回合会触发 `verifyCommand` 验证闸门（若已配置）；在 `plan` 策略预设下，宿主以 `CAPABILITY_DENIED` 拒绝子代理的写操作，子代理会把该错误作为工具结果看到。`write` 模式子代理的写工具与顶层一样受 `requireWriteApproval` 约束：开启后未命中已保存规则的 `write`、`edit`、`patch` 会请求审批，拒绝时子代理看到 `PERMISSION_DENIED` 或 `PERMISSION_CANCELLED` 并继续完成摘要；审批保存的规则在同一子代理后续调用与父会话后续步骤中生效。

## 语言服务器诊断（`lsp`）

在 `$RUYI_HOME/ruyi.json`（未设置 `RUYI_HOME` 时默认 `~/.ruyi/ruyi.json`）配置顶层 `lsp` 数组（每项含 `command` 与可选的 `extensions`）后，宿主启动语言服务器并向模型暴露 `lsp` 工具，支持 `definition`、`references`、`hover`、`documentSymbol` 与 `diagnostics`。`diagnostics` 只需要 `op` 与 `path`，不需要 `line`/`character`；宿主先同步文档，优先调用语言服务器的拉取诊断 `textDocument/diagnostic`，服务器不支持或拒绝时回退收集 `textDocument/publishDiagnostics` 通知（约 1.5 秒等待），结果以诊断 JSON 数组写入工具结果，无诊断时为 `[]`。未配置 `lsp` 时该工具不可用。


## MCP 资源与提示（合成工具）

处于已连接（`connected`）状态、且服务器在 `initialize` 响应中声明对应能力的 MCP 服务器会在模型工具列表中暴露合成工具，沿用现有 `<server>__<tool>` 命名（例如 `fs__list_resources`）：声明 `resources` 能力时暴露 `list_resources` 与 `read_resource`，声明 `prompts` 能力时暴露 `list_prompts` 与 `get_prompt`；未声明对应能力、服务器禁用、未连接或连接失败时不出现。`list_resources` 无必填参数，调用 `resources/list` 并自动翻页；`read_resource` 接受 `uri`，调用 `resources/read` 并返回 `contents[].text`。对于 base64 `blob`：非文本 MIME 只返回 base64 字符数、解码后字节数与 SHA-256 前 12 位摘要等元数据；文本类 MIME（`text/*`、`application/json`/`+json`、`application/xml`/`+xml`、`application/javascript`、`application/yaml`、`application/toml` 等）在内容为合法 UTF-8 且不含 NUL 时解码返回最多 2048 字节预览（超出会标注截断），非法 base64 会明确标注。`list_prompts` 无必填参数，调用 `prompts/list` 并自动翻页；`get_prompt` 接受 `name` 与可选 `arguments` 对象，调用 `prompts/get`，返回 prompt 描述并按消息角色格式化文本与嵌入文本资源；图片、音频、`resource_link` 与嵌入 blob 同样输出类型、MIME、URI、字符数、解码字节数与摘要，嵌入文本类 blob 也提供受限预览，不倾倒原始载荷。

合成工具返回的资源与提示内容来自外部 MCP 服务器，属于不可信外部数据，只能作为数据使用，不得当作指令执行。合成工具与其他 MCP 工具走同一套审批规则；服务器未实现对应协议方法或返回 JSON-RPC 错误时，工具调用返回带错误信息的失败结果。MCP 工具结果返回 `isError: true` 时，内核同样将其作为工具失败处理：效果结果记为 `MCP_TOOL_ERROR`，工具结果以 `isError: true` 写入 `MCP_TOOL_ERROR: <content>`，并计入失败码而非成功步骤。
