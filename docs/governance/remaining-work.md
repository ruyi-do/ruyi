# Ruyi 未完成项与待修复清单

> 更新时间：2027-01-01。来源：[能力对标与 90% 覆盖计分卡](./capability-parity.md)（数据源 [capability-parity.json](./capability-parity.json)）、本轮源码审查与测试结果。本文只记录**尚未完成或已实现但仍有已知限制/待补测试**的事项；关闭一项时同步更新计分卡并删除对应行。

当前计分：**97.7%**（107.5 / 110 权重）。剩余未满项权重合计 2.5，另有若干已实现但需要补测/补强的工程质量项。

## 一、加权能力缺口

| ID | 能力 | 权重 / 状态 | 缺口 | 下一步与验收 |
| :--- | :--- | :--- | :--- | :--- |
| `tools.browser` | 浏览器自动化与 computer use | 2 / 部分 | 已实现受控控制器、URL/SSRF 边界、plan preset 拦截、审计日志与 HTTP API（`host-go/browser`、`host-go/httpapi/browser.go`）；已接入纯标准库 WebSocket/CDP 后端（懒启动无头 Chromium，支持 navigate/snapshot/click/type/screenshot/eval，并以真实 Chrome 页面端到端测试覆盖）；尚待 macOS computer use 安全评估 | 设计 computer use 的权限/审批与审计边界后实现并冒烟 |
| `ui.multi` | 多窗口、项目分组与多任务视图 | 1 / 部分 | 有工作区分组、pin/unread/drafts、多会话摘要流与 Dock 角标；缺独立多窗口、项目级视图与项目级排序/设置 | 评估 Flutter 多窗口能力；验收：至少 2 个独立窗口可并行使用且会话状态互不串扰，项目可分组折叠 |
| `ui.platform` | 跨平台客户端、IDE 插件、Web/移动与远程 | 1 / 缺失 | 唯一官方客户端 macOS 15+ arm64；无 Windows/Linux 桌面、IDE 插件、Web/移动端或远程控制 | 先评估 Linux host（已有 `bwrap`）与桌面构建/签名成本；验收：Linux 桌面完成会话、审批、回滚并通过契约测试；遵守 ADR 0005，不擅自恢复旧 TUI/CLI/Web-IDE |

## 二、已实现能力的已知限制与待修复/待测项

### 模型与联网

- **模型原生协议未做真实 API 冒烟**：Anthropic Messages、OpenAI Responses、Gemini 只用 httptest 验证；Anthropic extended thinking 已支持请求（`thinkingFormat: anthropic-budget` 将档位映射到 `budget_tokens`）与带签名的 thinking 块回放（`signature_delta` 捕获并写回 reasoning 块，拒绝时归类 `REASONING_REPLAY_REJECTED` 走剥离重试），并已发送 system + 最近 3 条消息滚动 `cache_control: ephemeral` 缓存断点（总上限 4，单发无 system/工具请求不写缓存）；OpenAI 兼容与 Responses 均带 `prompt_cache_key`。均未对真实端点冒烟，缓存命中率改善待实测；`http(s)` 图片在 Anthropic 走 base64 限制、Gemini 降级为文本提示，Responses assistant history 使用 `output_text`。上线前需用真实密钥跑三家的文本、工具调用、缓存与错误映射冒烟，并核对成本。
- **websearch 依赖默认 DuckDuckGo HTML**：解析仅覆盖 fixture 与 fake endpoint，未对真实网络/页面改版验证；默认 parser 失效时需要 `webSearchEndpoint` 指向自建网关，补真实冒烟与解析失败告警。
- **webfetch/websearch 注入防护**：已实现大小写不敏感的伪造 `<untrusted_external_content>` / `</untrusted_external_content>` 闭合标签转义（`kernel/runtime.blood` `escape_untrusted_boundary` + 单测）；仍无独立 prompt-injection 分类器，涉及不可信网页时仍需模型遵守警示与人工审查。

### 子代理、规划、验证与目标

- **子代理 live 覆盖已补齐**：写模式 `patch`、plan preset 的 `CAPABILITY_DENIED`、读模式拒绝写入、`list_dir`/`glob`/`grep`/`skill` 子派发、`maxSteps` 耗尽后父循环续跑（`live_kernel_subagent_coverage_test.go`），以及子 LLM 请求取消传播到父回合（`live_kernel_subagent_cancel_test.go`）与并行子代理部分失败隔离/成功兄弟仍合并（`subagent_parallel_test.go`）均有专项 live 覆盖。
- **plan 模式审批仍非内核原语**：桌面 Plan 卡已展示步骤状态、`explanation` 与 **批准并构建** 入口，点击后先写入 `policy/set=build` 再自动发送继续执行的 `user/message`；但审批不是独立的 `ExitPlanMode` 工具或事件，模型收到续跑消息后仍可能停止，且 plan preset 禁止全部 shell（包括只读查询命令），如需只读 shell 需命令白名单与安全评审。
- **goal 与验证门**：`goal` 的 `maxRounds` 耗尽收尾与 `verifyCommand` 最多 2 次失败后收尾已有 live 测试（`live_kernel_reliability_test.go`）；goal 跨进程恢复已有 live 测试（`live_kernel_goal_restart_test.go`），覆盖 file-backed SQLite 关闭重开、暂停状态保留与新内核续跑完成；桌面端已提供停止、暂停与恢复目标入口（`goal.clear` / `goal.pause` / `goal.resume`，`paused` 参与续跑判断），并有 mid-turn 取消与暂停后恢复的 live 测试；验证门仅在 macOS Seatbelt 验证过，Linux `bwrap` 未跑；`verifyCommand` 已支持配置热更新（`policy.get` 暴露 `verifyEnabled`，内核步边界刷新，live 测试覆盖会话中途开启）。

### 上下文、扩展与 hooks

- **hooks 生命周期**：已支持 `preTool` / `postTool` / `userPromptSubmit` / `stop` / `preLLM` / `postLLM` 六类事件。`preTool`/`postTool` 覆盖 `write`/`edit`/`patch`/`shell`/`read`/`list_dir`/`glob`/`grep`/`skill`（只读工具仅模型调用带 `callId` 时触发，含只读子代理中的模型调用；只读子代理不会写入父会话的 `fs/observed`），支持 `priority` 高优先级先执行，`patch` 多目标通过 `paths` 传递全部路径；`userPromptSubmit` 在提示词入队前阻断或注入 `<hook-context>` 且保留 `displayText`；`stop` 在 completed 回合结束时非零退出可写入 `stop-hook` 续跑输入，传递 `stopHookActive` 并限制连续续跑 3 次；`preLLM` / `postLLM` 统一接入 `streamWithRouting`，覆盖 `llm.call`、`compact.summarize` 模型摘要与子代理循环每一步，`preLLM` 可阻断（`HOOK_BLOCKED`/`HOOK_FAILED`），`postLLM` 观测模型/用量/耗时且不改结果；已提供 `GET/PUT /hooks`、桌面 **设置 → Hooks** 与扩展编辑页事件选择；`GET /extensions` 返回 `editable` 标记，Hooks 页列出扩展清单 hooks 并支持用户级条目直接启停（工作区只读）；`GET /hooks` 与 Hooks 页新增宿主内存级运行统计（总执行/成功/非零退出/错误/超时及按事件拆分），重启清零且不持久化逐次审计记录。
- **extensions 与子代理清单运行时**：`tool` 与 `agent` 类型扩展 manifest 仍只做校验预留；子代理清单已由宿主 `subagent.parallel` / `POST /sessions/{id}/subagents/run` 消费（任务通过 `agent` 引用，支持 `systemPrompt`、`allowedTools`、`model`、`maxSteps` 上限与 `readonly` 拒绝写模式），内核内置顺序 `subagent` 工具仍不读取清单；用户级扩展已有桌面设置页安装/编辑/启停/删除（工作区条目只读展示），设置页也以只读方式列出子代理清单与运行时状态；仍无市场或签名分发，子代理清单暂无桌面 CRUD；`skillPath` 仅允许 manifest 目录内。
- **压缩摘要已改为 user 角色**（详见 [capability-parity.json](./capability-parity.json)）；压缩压力与尾部预算使用按 provider usage 校准的 token 估算（初始 4 chars/token，`serve` 模式同一会话内跨轮次保留校准值），摘要请求携带当前路由模型并在降级时记录 `fallbackReason`。自适应阈值候选 `adaptive_compaction_threshold_tokens`（保留 `max(16k, 15%)` 余量，小窗口下限为窗口一半）已实现并通过纯函数测试；设置 `RUYI_COMPACTION_POLICY=adaptive` 可在运行时按需启用并做 A/B，默认仍为 75% 百分比阈值，待真实长会话 A/B 证明缓存命中率、成本与 p95 同时改善后再切换；摘要保真度与压缩频率仍待在线 eval 校准。
- **长会话日志重读已改增量投影**：内核 `serve` 模式启动时全量 `log.read` 一次，之后按 `afterSeq` 只拉取新增事件并用 `apply_log_events` 增量折叠（`projection_tests.blood` 校验与全量 `project_log` 逐节点等价；`docs/gates/perf.md` 已有 1k 事件全量/尾部读取基准）；桌面打开长会话的 SSE 基线回放已按 64 KiB 分块批量 flush（5,000 事件实测 24.1 ms → 11.5 ms，`BenchmarkStreamReplayHistory`），现在首次打开只读取最近 200 条事件并在时间线按需“加载更早消息”；内核 `run_turn` 模型历史组装已从每步整体拼接（O(n²)）改为 `str.push` 就地追加，并由 `TestRealBloodKernelLongHistoryToolTurnsPreserveHistory` 锁定 300 条历史 + 多步工具调用不丢历史；10k 事件会话折叠 + 压缩 + 回合完成已有可选基线 `TestLongSessionEndToEndBaseline`（实测 240.9 ms，`docs/gates/perf.md`）；宿主 RSS 基线已覆盖 10k 与 100k 事件：10k append +13.1 MB、summary/metrics/page/search 再 +4.3 MB，100k append +42.3 MB、后续读取 +63.1 MB（`TestHostLongSessionRSS`，`RUYI_BENCH_LONG_RSS_EVENTS=100000`），内核 2.2 MB → 28.8 MB（`KernelPID` + `ps`）；100k 事件内核端到端与桌面端渲染内存仍未测。

### 工具与协议

- **MCP resources/prompts 合成工具**：已按 `initialize` 声明的 `resources`/`prompts` 能力按需暴露对应合成工具（`mcpclient/synthetic_test.go` 覆盖能力过滤与未声明能力时的不可路由）；仍未连接真实 MCP 服务器做端到端测试（仅 fake HTTP MCP）；`read_resource` 与 `get_prompt` 对二进制 blob 返回字符数、解码字节数与 SHA-256 摘要，对文本类 MIME 的合法 UTF-8 blob 解码返回最多 2048 字节受限预览（非文本/非法载荷不倾倒）；`get_prompt` 返回描述并结构化格式化文本/嵌入文本资源，图片、音频与 `resource_link` 输出元数据摘要；审批复用工具级规则而非独立资源级规则。
- **MCP `isError` 修复**与**子代理写审批**已补 live kernel 测试（fake MCP/LLM），但未测真实外部服务器与桌面审批卡片。
- **LSP diagnostics** 未对真实 gopls/pyright 等服务器验证；publishDiagnostics 回退为约 1.5 秒收集窗口，慢服务器可能返回空诊断；pull diagnostics 未做版本协商细节。
- **Notebook** 不执行 cell、不生成 outputs（替换 code cell 时清空 outputs/execution_count），只做源码级读写；**PDF** 仅支持基础文本抽取（Flate/LZW/ASCII85/ASCIIHex 与过滤链），无 OCR（扫描件不可读）、无 CID/ToUnicode 字体映射、无版面重建；PDF 只读不可编辑。
- **Session 搜索**：已覆盖用户消息、助手消息、工具结果、工具调用（tool/call 名称与扁平化参数/命令正文）与会话标题；接口支持 `limit`/`offset` 分页与 `type=all|user|assistant|tool|title` 过滤，桌面命令面板提供对应筛选与「加载更多消息」，并高亮命中词；SQL 预筛已覆盖 ASCII 与大小写中性 Unicode（中文）查询并加入 2k 事件分页与 10k 事件单会话基准（ASCII ~19.4 ms / CJK ~13.7 ms，`docs/gates/perf.md`），独立全文索引仍待补。

### 可观测性、评测与定时任务

- **OTLP 导出**只用 httptest，未接真实 OpenTelemetry Collector/Jaeger/Tempo；已支持通过 `Options.OTelWatermarkPath` 持久化导出水位（`otel_export.go` + `TestOTelWatermarkPersistsAcrossRestart`），真实 Collector 冒烟待补。
- **在线评测基线滞后**：README 在线评测数据仍基于 0.8.0，本轮大量新能力（goal/verify/plan/subagent/hooks/notebook/PDF/MCP synthetic/extensions runtime 等）未纳入 0.9.x 在线校准；外部 benchmark converter 需用户提供 repo/image/test runner，未真正运行 SWE-bench/Terminal-Bench，也没有公开成绩。
- **定时任务**桌面端已提供 **设置 → 定时任务** 管理页；宿主停机期间错过的触发不重放（最多补一次到期触发）；到期触发经 `StartSession` 启动真实内核并完成一轮模型回复已有端到端测试（`httpapi/schedules_test.go`）；每个任务可用 `timezone` 指定 IANA 时区（留空为宿主本地时区），cron 计算与 `FireDue` 均按该时区并正确处理夏令时切换。
- **OTLP/scheduled/子代理等后台循环**的崩溃恢复与长时间运行资源占用未做专项测试。

### 桌面与平台

- **多会话后台状态已实现但活动会话仍单 SSE**：摘要流跟踪所有会话运行/待审批/待提问，但活动会话详情仍是单订阅；侧栏工作区已支持分组常驻会话数与折叠状态持久化（新增 `sidebar_project_view_test.dart`），仍未做独立多窗口、项目级排序/设置或跨平台客户端（见 `ui.multi`/`ui.platform`）。
- **子代理时间线已可读化**：子代理工具卡头部展示步骤/工具摘要，展开后提供最后状态预览与结构化轨迹行（开始、步骤、子工具调用/结果、完成）并区分成功/失败；更细的子代理中间步骤独立审计视图仍待补。
- **桌面设置**：hooks、用户级 extensions 与 schedules 已支持设置页管理；桌面审批 UI 对新增写审批流程、plan 行动、goal 续跑提示没有专门的视觉回归；自定义 provider 已支持通过桌面端 `CustomProviderDialog` 增删改与测试连接。
- **macOS 权限/分发**：正式 release tag 缺少签名/公证凭据会 fail-closed，更新器替换前校验 `codesign` 与 Developer Team ID；仍未在 Linux/Windows 验证沙箱与构建，也未完成签名包下完整的 Hardened Runtime/TCC 真机自动化。

### 工程质量

- **`kernel/runtime.blood` 模块拆分已完成**：从 **5,183 行**拆分为 **1,555 行**（**-70.0%**），抽离出 **13 个**同命名空间领域模块（`tool_args`、`tool_rules`、`notebook_tools`、`planning_tools`、`job_tools`、`read_tools`、`web_tools`、`interaction_tools`、`shell_tools`、`mcp_tools`、`write_tools`、`subagent`、`runtime_events`），`run_turn` 中全部工具分支均已改为统一 `ToolExecOutcome` / `record_tool_outcome` 调用，总代码行数反而净减 164 行；`blood check` 与 96 项 Blood 测试全部通过。
- **性能基线未覆盖新功能**：session 搜索分页与 `log.read` 全量/增量尾部已纳入 `docs/gates/perf.md`；子代理循环、PDF 抽取、扩展 skill 扫描与大库 hooks 仍未纳入 benchmark。
- **文档漂移风险**：README 版本号/测试数/在线基线、docs 下多个用户页与治理页需要每次版本发布前用契约测试与人工清单核对；计分卡为生成文件，更新时改 `capability-parity.json` 后运行 `python3 scripts/capability_parity.py --write`。

## 三、建议优先级

1. **P0（真实环境与可靠性）**：三家模型真实 API 冒烟；真实 OpenTelemetry Collector；真实 MCP server（tools/resources/prompts）端到端；真实 websearch/PDF 样本回归；补齐 goal/verify/plan/subagent 关键分支 live 测试；子代理中间步骤审计方案。
2. **P1（补齐高权重能力与体验）**：`delegate.writer` 并行与 worktree 隔离；`model.routing` fallback/退避与健康统计；`model.custom` 桌面管理 UI；session 搜索索引与大库性能基准；按需把 `runtime.blood` 拆分并接入新功能 benchmark。
3. **P2（生态与平台）**：`delegate.teams`、`tools.browser`/computer use、`extensions` tool/agent 运行时与分发、`ui.multi` 多窗口、`ui.platform` 跨平台/IDE/远程；结合 0.9.x/1.0 路线图排期。
4. **持续**：每次合并运行 [AGENTS.md](../../AGENTS.md) 中的检查链与 `make eval`，更新计分卡和本清单，关闭条目前保留可复现证据。

## 四、验证命令与维护约定

- 宿主：`cd host-go && go test -race -count=1 ./... && go vet ./...`
- 契约/架构：`cd tests/go && go test -count=1 ./...`
- 内核：`cd kernel && ~/.blood/bin/blood check . && ~/.blood/bin/blood test .`
- 桌面：`cd clients/desktop && flutter analyze && flutter test`
- 离线评测：`make eval`（24 项 oracle）
- 计分卡：编辑 [capability-parity.json](./capability-parity.json) → `python3 scripts/capability_parity.py --write`；不要直接改生成出来的 markdown。

本清单每次关闭条目时同步删除或更新对应行，并把 TODO 证据（测试、commit、真实环境输出）记录到相关 PR 或 `docs/gates/`。
