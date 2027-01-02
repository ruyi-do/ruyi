# Ruyi 能力对标与 90% 覆盖计分卡

更新时间：2027-01-02。数据源：[capability-parity.json](./capability-parity.json)，由 `scripts/capability_parity.py --write` 生成，请修改 JSON 而不是本文件。

**加权覆盖度：97.7%**（107.5 / 110 权重），目标 90%。对标对象：Claude Desktop (Code)、OpenAI Codex、DeepSeek Harness。

清单是对三者公开核心工作流的并集抽象，不是逐像素功能对照；每项按权重计分，implemented=1，partial=0.5，missing=0。

## 分类得分
| 分类 | 权重 | 得分 | 覆盖率 |
| :--- | ---: | ---: | ---: |
| 任务循环与规划 | 15 | 15.0 | 100.0% |
| 委派、并行与后台作业 | 12 | 12.0 | 100.0% |
| 工具面与执行 | 15 | 14.0 | 93.3% |
| 扩展与自动化 | 10 | 10.0 | 100.0% |
| 上下文与记忆 | 10 | 10.0 | 100.0% |
| 模型与 provider | 10 | 10.0 | 100.0% |
| 权限与安全 | 10 | 10.0 | 100.0% |
| 工作区与会话 | 8 | 8.0 | 100.0% |
| 桌面体验与集成 | 10 | 8.5 | 85.0% |
| 评测与可观测 | 10 | 10.0 | 100.0% |

## 能力清单
| ID | 能力 | 权重 | 状态 | 证据 / 缺口 |
| :--- | :--- | ---: | :--- | :--- |
| `loop.batch` | 基础工具循环、只读批处理与多工具结算 | 3 | 已实现 | kernel/runtime.blood; kernel/effects.blood |
| `loop.recovery` | LLM 错误分类、重试、reasoning 修复与上下文超限自动压缩 | 3 | 已实现 | host-go/adapter/adapter.go; host-go/ehabi/llm.go; kernel/effects.blood |
| `loop.compact` | 上下文压缩与关键状态保留 | 2 | 已实现 | host-go/ehabi/compact.go 按模型窗口分配摘要输入预算（头尾保留）+ 当前路由模型结构化提示 + 可观测机械兜底；kernel 按真实窗口 token 尾部压缩；runtime/projection 摘要统一 role=user；回归与 live kernel 测试覆盖 |
| `loop.plan` | Plan 模式、计划审批与只读调研 | 2 | 已实现 | kernel plan 工具 + plan/updated 事件 + 独立 exit_plan 内核工具（planning_tools.blood：permission.ask 原生审批，批准时宿主 RespondApproval 原子写 policy/set 切 build，内核 policy.get 刷新后在同一回合续跑；非 plan 返回 NOT_IN_PLAN_MODE，拒绝返回 PLAN_APPROVAL_REJECTED 留 plan 改计划）+ 回合结束后宿主 plan.approve control（typed source.kind=plan-approve 内部输入，桌面渲染系统提示）；桌面 Dock 专属审批卡与 Plan 卡互斥保护；live_kernel_exit_plan_test.go + brokers_exit_plan_test.go + plan_approve_control_test.go |
| `loop.todo` | todo/任务清单工具与持久化 | 2 | 已实现 | kernel/runtime.blood todo tool; protocol/events/catalog.json todo/updated; live_kernel_todo_test.go; desktop EventProjector Plan card |
| `loop.goal` | 应用内 goal 持久化与自动续跑 | 1 | 已实现 | kernel goal 工具(set/complete/clear) + goal/updated 事件与投影；到 stop 自动续跑(maxRounds 1..20)且每次续跑前重读目标，maxRounds 耗尽后停止续跑并完成回合；桌面目标条提供暂停/恢复/停止入口 + goal.pause/goal.resume/goal.clear control，paused 状态参与续跑判断；live_kernel_goal_test.go 覆盖续跑、中途取消与暂停后恢复，live_kernel_goal_restart_test.go 覆盖 file-backed SQLite 关闭重开后的跨进程状态保留与续跑完成，live_kernel_reliability_test.go 覆盖 maxRounds 耗尽 |
| `loop.verify` | 编辑后验证门与自检 hook | 2 | 已实现 | host-go/ehabi/verify.go + ruyi.json verifyCommand; kernel/verify.blood 完成前验证门最多2次重试并在耗尽时记录 notice 收尾; live_kernel_verify_test.go + live_kernel_reliability_test.go（连续失败达到上限） |
| `delegate.subagent` | 只读子代理与上下文隔离委派 | 3 | 已实现 | kernel/runtime.blood subagent tool + run_subagent 子循环（read 只读，write 可写/编辑/patch）; live_kernel_subagent_test.go + live_kernel_subagent_write_test.go + live_kernel_subagent_coverage_test.go（搜索/技能派发、读模式拒绝写入、写模式 patch、plan 拒绝写、maxSteps 耗尽父循环续跑）+ live_kernel_subagent_cancel_test.go（子请求取消传播到父回合并终止而不续跑） |
| `delegate.writer` | 并行可写子代理与工作树隔离 | 2 | 已实现 | host-go/snapshot/subagent_worktree.go + host-go/ehabi/subagent_parallel.go（并行执行、独立 git worktree/分支、串行合并与失败清理、继承 preset/approval/savedRule；tasks[].agent 解析用户/工作区子代理清单，应用 systemPrompt、allowedTools 双重过滤、model、maxSteps 上限与 readonly 拒绝写）；POST /sessions/{id}/subagents/run + subagent.parallel EHABI 契约；subagent_parallel_test.go（含部分失败隔离、成功兄弟合并与清单运行时）+ subagents_run_test.go |
| `delegate.teams` | 多代理团队、跨会话消息与任务协调 | 2 | 已实现 | host-go/teams/teams.go 基于追加式 eventstore 的团队/成员/跨会话消息（含接收方审计事件）与原子认领任务板；host-go/httpapi/teams.go 完整 REST API（team_* 内部流已从会话列表/摘要隔离）；桌面左侧 IconRail Teams 面板（clients/desktop/lib/features/teams/，支持团队/成员/消息/任务板与轮询，teams_view_test.dart 7 例覆盖）+ teams_test.go + httpapi/teams_test.go |
| `jobs.notice` | 后台作业完成通知与输出句柄 | 2 | 已实现 | host-go/ehabi/job_hooks.go; host-go/eventstore/store.go AdmitInputWithSource |
| `jobs.control` | 模型侧作业轮询、stdin 输入与终止工具 | 2 | 已实现 | kernel/runtime.blood job_output/job_input/job_kill tools; host-go/ehabi/job_control.go shell.exec op=job_*; live_kernel_job_test.go |
| `parallel.read` | 只读工具并发批处理 | 1 | 已实现 | kernel/effects.blood is_parallel_read_call |
| `tools.fs` | 文件读取、写入、编辑、patch 与新鲜度校验 | 2 | 已实现 | host-go/ehabi/tools.go; host-go/ehabi/patch.go STALE_READ |
| `tools.search` | 目录列举、glob 与 grep 检索 | 1 | 已实现 | host-go/ehabi/search.go |
| `tools.shell` | 沙箱 shell、PTY 与后台作业 | 2 | 已实现 | host-go/ehabi/tools.go; host-go/jobs; host-go/executil |
| `tools.lsp` | LSP 定义、引用、悬停、符号与诊断 | 1 | 已实现 | host-go/lsp diagnostics op（pull + publishDiagnostics 回退）；kernel lsp 工具 enum 含 diagnostics；methods.json 契约同步；fake LSP 测试 |
| `tools.mcp` | MCP 工具接入、stdio/HTTP 与审批持久化 | 1 | 已实现 | host-go/mcpclient/synthetic.go 四个合成工具按 initialize 声明的 resources/prompts 能力暴露：list/read resources、list/get prompts，分页、命名冲突处理与错误映射；get_prompt 返回描述并结构化格式化文本/嵌入资源，图片/音频/blob 输出元数据摘要（字节数 + SHA-256 前缀），文本类 blob 解码返回 ≤2048 字节受限预览；synthetic_test.go 覆盖能力过滤、结构化 prompt 与 live_kernel_mcp_test.go 测试覆盖 |
| `tools.skills` | 模型自动发现并调用 Skill | 2 | 已实现 | kernel/runtime.blood skill tool; host-go/ehabi/skill.go fs.read op=skill; host-go/skills ReadBody |
| `tools.websearch` | 内置 Web 搜索 | 1 | 已实现 | host-go/ehabi/websearch.go fs.read op=websearch; kernel websearch tool + approval saved rule; live_kernel_websearch_test.go |
| `tools.webfetch` | 受控网页抓取与 SSRF 校验 | 1 | 已实现 | host-go/ehabi/webfetch.go；默认关闭 |
| `tools.media` | 图片附件与多模态输入 | 1 | 已实现 | host-go/ehabi/attachments.go; provider vision |
| `tools.browser` | 浏览器自动化与 computer use | 2 | 部分 | host-go/browser/controller.go 控制器与 URL/SSRF 边界；GET /sessions/{id}/browser/status + POST /sessions/{id}/browser/action（plan preset 写拦截 + browser/action 审计事件）；host-go/browser/cdp.go 纯标准库 WebSocket/CDP 后端与懒启动无头 Chromium，真实页面端到端测试通过；剩余 macOS computer use 安全评估 |
| `tools.notebook` | Jupyter Notebook 与 PDF 读写 | 1 | 已实现 | kernel notebook 工具（read/replace/insert/delete cell）+ host fs.read 支持 PDF 文本抽取（Flate/LZW/ASCII85/ASCIIHex，限 20MiB/64KiB，非 OCR） |
| `ext.skills` | 技能发现、启停与系统上下文索引 | 2 | 已实现 | host-go/skills; host-go/ehabi/systemcontext.go |
| `ext.skilltool` | 模型自动技能调用（Skill 工具） | 2 | 已实现 | kernel skill tool; host-go/ehabi/skill.go; live_kernel_skill_test.go |
| `ext.hooks` | 生命周期 hooks 与命令拦截 | 2 | 已实现 | host-go/ehabi/hooks.go 生命周期事件 preTool/postTool/userPromptSubmit/stop/preLLM/postLLM：preTool/postTool 覆盖 write/edit/patch/shell/read/list_dir/glob/grep/skill（只读工具仅模型调用带 callId 触发，含只读子代理且不污染父会话 fs/observed），priority 排序，patch 多路径 paths；userPromptSubmit 支持阻断（422 HOOK_BLOCKED/HOOK_FAILED）与 <hook-context> 注入并保留 displayText；stop 在 completed 回合结束时支持非零退出触发 stop-hook 续跑，传递 stopHookActive 且连续续跑上限 3 次；preLLM/postLLM 统一接入 streamWithRouting，覆盖 llm.call、compact.summarize 与子代理循环，preLLM 可阻断（HOOK_BLOCKED/HOOK_FAILED），postLLM 观测 usedModel/finishReason/ok/usage/durationMs 且不影响结果；GET/PUT /hooks 校验并原子写入 hooks.json，GET /hooks 暴露宿主内存级 runtime 统计（total/ok/nonZero/errors/timeouts + lastError/lastFailedEvent/lastFailedAtUnixMs + byEvent，extensions/hook_runtime.go）；GET /extensions 返回 editable 标记，桌面 Hooks 页列出 hook 扩展并支持用户级条目启停（工作区只读）并展示运行统计与最近失败摘要；kernel append hookOutput/映射 stop-hook source；live_kernel_hooks_test.go + live_kernel_subagent_hooks_test.go + live_kernel_lifecycle_hooks_test.go；httpapi/prompt_hooks_test.go + extensions_api_test.go + hooks_test.go；ehabi/llm_hooks_test.go + hook_runtime_test.go；extensions/hook_runtime_test.go；桌面设置 Hooks 与扩展编辑页支持六类事件；docs/user/features/hooks.zh.md |
| `ext.plugins` | 扩展/插件运行时与分发 | 2 | 已实现 | extensions hook/skill 运行时（hooks loader + skills Roots）与 PUT/enabled/DELETE /extensions API；子代理清单由宿主 subagent.parallel 消费（GET /subagents runtimeEnabled=true / parallel-runtime，支持 agent 引用、systemPrompt、allowedTools、model、maxSteps、readonly）；桌面设置扩展管理页（新增/编辑/启停/删除、字段与 limits 校验、按 kind 筛选与批量启停可编辑条目、工作区只读展示，并只读列出子代理清单与运行时提示；subagents 加载失败不遮挡扩展管理）；tool/agent 扩展 manifest 仍预留；docs/user/features/extensions-subagents.zh.md |
| `ext.schedule` | 定时任务与自动化触发 | 1 | 已实现 | host-go/scheduler cron + JSON store（支持按任务 IANA timezone 计算并处理 DST）; httpapi /schedules CRUD/run-now + StartScheduler; 桌面设置定时任务管理页（创建/编辑含时区/启停/立即运行/删除）; httpapi/schedules_test.go 覆盖到期触发经 StartSession 启动真实内核并完成模型回复与时区触发; docs/user/features/scheduled-tasks.zh.md |
| `ext.sdk` | 对外 SDK、headless CLI 或集成 API 文档 | 1 | 已实现 | docs/user/guide/api-integration.zh.md + GET /openapi.json; 会话/提示词/SSE/审批/作业/定时任务端点与 Python 示例 |
| `ctx.prompt` | 系统提示词与行为规范 | 2 | 已实现 | kernel/runtime.blood base_system_prompt 101 词 |
| `ctx.agents` | AGENTS.md/CLAUDE.md 项目规则注入 | 2 | 已实现 | host-go/ehabi/systemcontext.go 16KiB 上限 |
| `ctx.rules` | 分层/子目录 AGENTS.md 与路径级规则 | 1 | 已实现 | host-go/ehabi/systemcontext.go 分层规则 + rules.go 路径级 .ruyi/rules/*.md 匹配并附加到 fs.read 结果 |
| `ctx.memory` | 跨会话自动记忆与用户偏好学习 | 2 | 已实现 | host-go/ehabi/memory.go project memory; systemcontext project_memory injection; kernel memory tool; live_kernel_memory_test.go |
| `ctx.compact` | 压缩摘要质量与消息位置规范 | 1 | 已实现 | host-go/ehabi/compact.go 当前路由模型摘要+结构化提示+头尾保留；kernel/runtime.blood + projection.blood 摘要改 role=user；timeline 展示占用/窗口/降级原因，并提供压缩摘要两行预览、展开全文与复制（event_projector_policy_test + timeline_ux_test） |
| `ctx.skills` | 技能名称与描述索引注入 | 1 | 已实现 | host-go/ehabi/systemcontext.go buildSkillIndex |
| `ctx.cache` | 前缀缓存、token 与成本归因 | 1 | 已实现 | host-go/httpapi/server.go 按实际模型计价；host-go/adapter/adapter.go 与 responses.go 带 prompt_cache_key；host-go/adapter/anthropic.go system + 最近 3 条消息滚动 ephemeral cache_control 断点（总上限 4，单发无 system/工具请求不写入缓存） |
| `model.deepseek` | DeepSeek 协议、thinking 档位与视觉 | 2 | 已实现 | host-go/adapter; host-go/provider/registry.go |
| `model.compat` | OpenAI 兼容 provider 与模型发现 | 2 | 已实现 | host-go/adapter /chat/completions; provider discovery 按协议访问 OpenAI/Responses /models（根地址 404 回退 /v1/models）、Anthropic /v1/models（x-api-key + after_id 分页）、Gemini /v1beta/models（x-goog-api-key + pageToken 分页并过滤 generateContent）；provider/registry_test.go 与 httpapi/providers_custom_test.go 覆盖 |
| `model.anthropic` | 原生 Anthropic Messages API | 1 | 已实现 | host-go/adapter/anthropic.go /v1/messages streaming（经本机 Magpie 网关 /v1/messages 真实会话冒烟通过，官方直连待密钥冒烟）; provider.Protocol anthropic; builtin claude-opus-5-6/claude-sonnet-5-6; thinkingFormat anthropic-budget 下发 thinking.budget_tokens，流式捕获 signature 并在开启思考时回放签名 thinking 块；协议级测试覆盖请求/回放/签名；自定义 gateway 保存时按 /v1/models 自动发现模型 |
| `model.responses` | 原生 OpenAI Responses API | 1 | 已实现 | host-go/adapter/responses.go /responses streaming（经本机 Magpie 网关 /v1/responses 真实会话冒烟通过，官方直连待密钥冒烟）; custom provider protocol=responses; ehabi/protocol_llm_test.go |
| `model.gemini` | 原生 Gemini API | 1 | 已实现 | host-go/adapter/gemini.go streamGenerateContent SSE; custom provider protocol=gemini; ehabi/protocol_llm_test.go；自定义 gateway 保存时按 /v1beta/models 自动发现并过滤仅支持 generateContent 的模型 |
| `model.custom` | 自定义 provider 配置与桌面管理界面 | 1 | 已实现 | host-go/provider/custom.go ruyi.json 原子持久化；PUT/DELETE /providers/{id} + POST /providers/test；桌面端 CustomProviderDialog 支持增删改与测试连接；保存时发现的模型写回 ruyi.json，重启后仍可用 |
| `model.routing` | 多模型路由、fallback 与限流退避 | 1 | 已实现 | host-go/provider/routing.go HealthTracker 熔断与 Retry-After/指数退避；ehabi/llm.go fallback 链切换；GET /providers/health 并在桌面端设置数据诊断展示熔断/路由摘要；provider/routing_test.go + ehabi/llm_routing_test.go + settings_diagnostics_test.dart |
| `model.errors` | 错误分类、SSE 空闲超时与空响应归一 | 1 | 已实现 | host-go/adapter/adapter.go StreamError; host-go/ehabi/llm.go |
| `sec.approval` | 审批 fail-closed 与一次性 Capability Token | 2 | 已实现 | host-go/capability; kernel/policy.blood |
| `sec.sandbox` | 路径、凭据文件与断网沙箱 | 2 | 已实现 | host-go/executil/exec.go |
| `sec.rules` | 可保存审批规则（shell/webfetch/MCP） | 2 | 已实现 | kernel permission_ask savedRule; host validateSavedRule |
| `sec.write` | 写操作审批语义与规则编辑体验 | 1 | 已实现 | ruyi.json requireWriteApproval 开关；write/edit/patch 与 memory 可选审批与 savedRule（路径通配/memory:project），write 模式子代理同样受控；plan preset 跳过弹窗仍拒绝写；live_kernel_write_approval_test.go；live_kernel_memory_test.go；live_kernel_subagent_write_approval_test.go |
| `sec.injection` | Prompt injection 标注与不可信内容处理 | 1 | 已实现 | kernel webfetch/websearch 结果统一 <untrusted_external_content> 包裹+警示；基础提示要求将外部内容视为数据 |
| `sec.secrets` | 密钥存储 0600、敏感目录与导出脱敏 | 2 | 已实现 | host-go/httpapi/export_redact.go; README 安全约束 |
| `ws.session` | 会话创建、归档、删除与导出 | 1 | 已实现 | host-go/httpapi/server.go |
| `ws.resume` | 会话恢复、分叉与中断 | 1 | 已实现 | host-go/httpapi handleResumeSession/ForkSession/Interrupt |
| `ws.log` | 追加式 SQLite 事件日志与崩溃恢复 | 1 | 已实现 | host-go/eventstore/store.go（含 ReadTail/ReadPage）; host-go/ehabi/recovery.go; GET /sessions/{id}/events?tail=200 与桌面端最近 200 事件窗口 + 加载更早消息（保持阅读锚点不跳动） |
| `ws.worktree` | Worktree 隔离、提交与合并 | 1 | 已实现 | host-go/httpapi worktree routes; clients/desktop |
| `ws.diff` | Shadow-Git 快照、Diff、Hunk 回滚与两段式 Revert | 1 | 已实现 | host-go/snapshot; host-go/httpapi hunk_revert.go |
| `ws.search` | 全局与会话内搜索 | 1 | 已实现 | GET /sessions/search（eventstore SearchSessionMessagesPage 全文匹配用户/助手/工具结果与会话标题，支持 limit/offset 分页与 user/assistant/tool/title 过滤）+ 侧栏会话过滤 + 命令面板会话/工作区文件/消息全文搜索与按类型筛选加载更多；选择消息命中跳转并高亮时间线事件，超出已加载窗口时自动补载更早事件页；会话内 ⌘F 搜索过滤与命中计数、上一个/下一个循环导航并滚动高亮 |
| `ws.concurrent` | 多会话并发运行与后台焦点保持 | 1 | 已实现 | desktop sessionSummaries SSE 为所有会话跟踪 turnRunning/pendingApprovals/pendingQuestions/lastError；unread 与 Dock 角标；多会话后台状态可见 |
| `ws.git` | Git 状态、Commit 与分支操作 | 1 | 已实现 | host-go/httpapi git_commit.go |
| `ui.desktop` | 原生 macOS Flutter 工作台 | 1 | 已实现 | clients/desktop |
| `ui.approval` | 审批/提问 Dock 与快捷键 | 1 | 已实现 | clients/desktop interaction_dock; docs approvals |
| `ui.terminal` | 终端与 Jobs 面板 | 1 | 已实现 | clients/desktop inspector_terminal_tab |
| `ui.diff` | Diff、检查器与文件预览 | 1 | 已实现 | clients/desktop inspector_pane; diff_parser |
| `ui.settings` | Provider/Skills/MCP 设置与本地化 | 1 | 已实现 | Provider Keys/Settings 对话框（含 CustomProviderDialog 自定义 provider 增删改与测试连接）、Plugins 视图管理 Skills/MCP、中英本地化 |
| `ui.search` | 命令面板与全局搜索 | 1 | 已实现 | clients/desktop command palette (_CommandPaletteDialog: actions/sessions/workspace files，消息搜索分页与类型筛选) + sidebar search/filter; Cmd+K |
| `ui.notify` | 通知、Dock、菜单栏与系统集成 | 1 | 已实现 | macOS UNUserNotificationCenter postNotification + Dock badge (setDockBadge) + flashDock wired in workbench_bloc |
| `ui.dist` | 签名、公证、自动更新与分发 | 1 | 已实现 | clients/desktop/lib/features/updater GitHub Release 更新检查/下载/.sha256 校验; 正式 release tag 强制 Developer ID 签名与公证，缺凭据失败; 打包脚本签名/公证/staple/spctl; 更新器替换前校验 codesign 与 Team ID |
| `ui.multi` | 多窗口、项目分组与多任务视图 | 1 | 部分 | 侧栏按工作区分组并常驻会话数，分组折叠状态经 SharedPreferences 持久化；会话 pin/unread/drafts 与多会话摘要流；sidebar_project_view_test.dart；缺独立多窗口与项目级排序/设置 |
| `ui.platform` | 跨平台客户端、IDE 插件、Web/移动与远程 | 1 | 缺失 | 仅 macOS 15+ arm64 桌面端 |
| `eval.local` | 离线 24 项 oracle 评测 | 2 | 已实现 | tests/eval/tasks.json; make eval |
| `eval.live` | 在线 LLM 评测、红队与防篡改 | 2 | 已实现 | tests/eval/live; README 在线评测表 |
| `eval.external` | 公开外部基准（SWE-bench/Terminal-Bench 等） | 2 | 已实现 | tests/eval/external/import_external.py 转换 SWE-bench/Terminal-Bench JSONL 为 live task；24 项 unittest + README |
| `eval.metrics` | 会话指标、成本、缓存与延迟 | 1 | 已实现 | host-go/httpapi/server.go handleSessionMetrics |
| `eval.otel` | 实时 OTel/追踪持续上报 | 1 | 已实现 | host-go/httpapi/otel_export.go StartOTelExporter/ExportPendingOTel；ruyi.json otelEndpoint/otelIntervalSeconds/otelHeaders；按完成回合重发完整 OTLP trace；水位持久化至 RUYI_HOME/otel_export_watermarks.json（0600，已修复 cmd/ruyi-host 漏传 OTelWatermarkPath 并附单测）；已在真实官方 OpenTelemetry Collector（Docker）完成接收、重启去重与新回合增量导出冒烟（docs/gates/real-smoke-magpie-mcp-otel.md）；docs/user/features/otel-export.zh.md |
| `eval.gate` | 对比门禁 compare_bench 与回归基线 | 1 | 已实现 | tests/eval/live/compare_bench.py |
| `eval.parity` | 能力对标清单与 90% 覆盖计分卡 | 1 | 已实现 | docs/governance/capability-parity.json; scripts/capability_parity.py |

## 计分规则
每项按权重计分：已实现 = 1，部分 = 0.5，缺失 = 0。覆盖度 = 加权得分 / 总权重。清单只收录可在仓库内验证的能力，证据或缺口写在每行最后一列。
