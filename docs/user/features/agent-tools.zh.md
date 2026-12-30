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

## 只读子代理（`subagent`）

模型用 `subagent` 工具把自包含的调研任务委派给独立上下文子循环。子代理只能调用 `read`、`list_dir`、`glob`、`grep`、`skill`，不能写文件、运行 Shell 或修改其他状态；父会话只收到子代理的最终文本摘要。`maxSteps` 默认 8、上限 16。子代理目前不把中间步骤写入会话事件，只保留父级的 `tool/call` 与摘要结果。
