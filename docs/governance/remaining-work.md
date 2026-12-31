# Ruyi 未完成项与待修复清单

> 更新时间：2026-12-31。来源：[能力对标与 90% 覆盖计分卡](./capability-parity.md)（数据源 [capability-parity.json](./capability-parity.json)）、本轮源码审查与测试结果。本文只记录**尚未完成或已实现但仍有已知限制/待补测试**的事项；关闭一项时同步更新计分卡并删除对应行。

当前计分：**93.2%**（102.5 / 110 权重）。剩余未满项权重合计 7.5，另有若干已实现但需要补测/补强的工程质量项。

## 一、加权能力缺口

| ID | 能力 | 权重 / 状态 | 缺口 | 下一步与验收 |
| :--- | :--- | :--- | :--- | :--- |
| `delegate.writer` | 并行可写子代理与工作树隔离 | 2 / 部分 | `subagent mode=write` 仅顺序执行，允许 `write`/`edit`/`patch`，无 shell；无并行子代理、无独立 worktree 或分支合并；`patch` 子路径、plan preset 拒绝未做实时覆盖 | 增加子代理工作树/分支隔离与并行调度；验收：两个写模式子代理并行修改不同文件互不覆盖，失败可清理工作树，审批与 savedRule 继承父会话，补实时内核测试 |
| `delegate.teams` | 多代理团队、跨会话消息与任务协调 | 2 / 缺失 | 无团队、跨会话消息、共享任务板或角色协调；仅有单会话内的 `subagent` 工具 | 设计主机/内核级消息通道与任务所有权，复用追加式日志与权限模型；验收：两会话互发消息、任务可认领/完成、权限与审计可查 |
| `tools.browser` | 浏览器自动化与 computer use | 2 / 缺失 | 无浏览器工具、DOM/截图/点击/输入或桌面控制（`webfetch`/`websearch` 只返回文本） | 先做受控无头浏览器工具并纳入现有审批、能力令牌与网络边界；验收：真实页面任务端到端通过且可审计；macOS computer use 另行安全评估 |
| `model.custom` | 自定义 provider 配置与桌面管理界面 | 1 / 部分 | 自定义 provider 仍需手改 `~/.ruyi/ruyi.json`；桌面端 Provider Keys 只维护内置 provider 的密钥，不能新增/编辑/测试 custom provider | 在桌面设置增加自定义 provider/model 增删改、连接测试与错误提示；验收：不手改 JSON 即可完成配置、持久化与切换 |
| `model.routing` | 多模型路由、fallback 与限流退避 | 1 / 部分 | 会话可切 route，但无自动 fallback、无 Retry-After/指数退避、无模型健康与熔断；仅内核最多 2 次重试 | 增加 provider/model 健康统计、fallback 链与退避策略；验收：主模型 429/503 时按配置切换备用模型并在失败预算内结束，补退避与熔断测试 |
| `ui.multi` | 多窗口、项目分组与多任务视图 | 1 / 部分 | 有工作区分组、pin/unread/drafts、多会话摘要流与 Dock 角标；缺独立多窗口、项目级视图与项目级排序/设置 | 评估 Flutter 多窗口能力；验收：至少 2 个独立窗口可并行使用且会话状态互不串扰，项目可分组折叠 |
| `ui.platform` | 跨平台客户端、IDE 插件、Web/移动与远程 | 1 / 缺失 | 唯一官方客户端 macOS 15+ arm64；无 Windows/Linux 桌面、IDE 插件、Web/移动端或远程控制 | 先评估 Linux host（已有 `bwrap`）与桌面构建/签名成本；验收：Linux 桌面完成会话、审批、回滚并通过契约测试；遵守 ADR 0005，不擅自恢复旧 TUI/CLI/Web-IDE |

## 二、已实现能力的已知限制与待修复/待测项

### 模型与联网

- **模型原生协议未做真实 API 冒烟**：Anthropic Messages、OpenAI Responses、Gemini 只用 httptest 验证；Anthropic 未启用 extended thinking 请求/回放，`http(s)` 图片在 Anthropic 走 base64 限制、Gemini 降级为文本提示，Responses assistant history 使用 `output_text`。上线前需用真实密钥跑三家的文本、工具调用、缓存与错误映射冒烟，并核对成本。
- **websearch 依赖默认 DuckDuckGo HTML**：解析仅覆盖 fixture 与 fake endpoint，未对真实网络/页面改版验证；默认 parser 失效时需要 `webSearchEndpoint` 指向自建网关，补真实冒烟与解析失败告警。
- **webfetch/websearch 注入防护是标注**：内容被 `<untrusted_external_content>` 包裹并附警示，但未转义正文中伪造的闭合标签，也没有独立的 prompt-injection 分类器；涉及不可信网页时仍依赖模型遵守警示与人工审查。
- **自定义 provider 与路由缺口**：见上表 `model.custom`、`model.routing`；provider 模型发现只对 OpenAI 兼容协议实现，Anthropic/Gemini 需在 `ruyi.json` 手写 models。

### 子代理、规划、验证与目标

- **子代理审计缺口**：`subagent` 子循环不把中间 `tool/call`、`tool/result`、assistant 消息与子 LLM 调用写入会话事件，只保留父级 `tool/call` 与最终摘要；`fs/observed` 仍会由宿主写入。若需要完整可追溯子代理轨迹，应设计可折叠的事件或子会话日志。
- **子代理覆盖不均**：写模式 `patch` 路径、plan preset 的 `CAPABILITY_DENIED`、读模式拒绝写入仅有纯函数或单测；`list_dir`/`glob`/`grep`/`skill` 子派发未逐一直跑；`maxSteps` 耗尽与子错误续跑仅部分覆盖。
- **plan 模式审批不独立**：`plan` 工具只发布 `plan/updated` 事件并渲染 Plan 卡片；进入执行依赖用户手动切换 preset，没有独立 `ExitPlanMode` 审批事件或 UI；plan preset 禁止全部 shell（包括只读查询命令），如需只读 shell 需命令白名单与安全评审。
- **goal 与验证门**：`goal` 的 `maxRounds` 耗尽收尾、跨进程恢复状态仅由纯函数/投影测试覆盖，无桌面 goal UI；`verifyCommand` 最多 2 次失败后收尾也只有纯函数测试，验证门仅在 macOS Seatbelt 验证过，Linux `bwrap` 未跑；`verifyCommand` 改配置需重启宿主。

### 上下文、扩展与 hooks

- **hooks 生命周期有限**：仅支持 `preTool`/`postTool` 作用于 `write`/`edit`/`patch`/`shell`，未接 UserPromptSubmit、Stop、LLM 调用前后或只读工具；多文件 patch 的 hook payload 只展示首个目标路径；无桌面 hook 配置页；hook 顺序为固定加载顺序，无优先级。
- **extensions 仅 hook/skill 有运行时**：`tool` 与 `agent` 类型 manifest 仍只做校验预留；`/subagents` 仍是配置校验预览，`subagent` 工具不读取子代理 manifest；扩展安装/启停/删除只有 HTTP API，无桌面安装 UI、市场或签名分发；`skillPath` 仅允许 manifest 目录内。
- **压缩摘要已改为 user 角色**（详见 [capability-parity.json](./capability-parity.json)），但压缩仍使用 `bytes/4` 估算 token，未接 `calibrate_chars_per_token_x100`；压缩摘要内容质量与真实长会话表现未做在线 eval 校准。

### 工具与协议

- **MCP resources/prompts 合成工具**：未连接真实 MCP 服务器的端到端测试（仅 fake HTTP MCP）；`read_resource` 对 blob 只返回省略提示、不返回二进制；`get_prompt` 以纯文本格式化消息；服务器能力未探测，四个合成工具始终对已连接服务器暴露，不支持时返回工具错误；审批复用工具级规则而非独立资源级规则。
- **MCP `isError` 修复**与**子代理写审批**已补 live kernel 测试（fake MCP/LLM），但未测真实外部服务器与桌面审批卡片；memory 等非 write/edit/patch 路径不纳入 `requireWriteApproval`。
- **LSP diagnostics** 未对真实 gopls/pyright 等服务器验证；publishDiagnostics 回退为约 1.5 秒收集窗口，慢服务器可能返回空诊断；pull diagnostics 未做版本协商细节。
- **Notebook** 不执行 cell、不生成 outputs（替换 code cell 时清空 outputs/execution_count），只做源码级读写；**PDF** 仅支持基础文本抽取，无 OCR（扫描件不可读）、无 CID/ToUnicode 字体映射、无 LZW 等滤镜、无版面重建；PDF 只读不可编辑。
- **Session 搜索**：只搜用户消息、助手消息、工具结果与会话标题，不含 tool-call 参数/命令正文；桌面命令面板最多显示 8 条，无高亮、翻页或过滤器；SQL 预筛 + Go 解码扫描在大库上的性能未测，无独立全文索引。

### 可观测性、评测与定时任务

- **OTLP 导出**只用 httptest，未接真实 OpenTelemetry Collector/Jaeger/Tempo；水位保存在内存，宿主重启后会重发完整 trace（依赖确定性 span ID 去重）；持久化水位与真实 Collector 冒烟待补。
- **在线评测基线滞后**：README 在线评测数据仍基于 0.8.0，本轮大量新能力（goal/verify/plan/subagent/hooks/notebook/PDF/MCP synthetic/extensions runtime 等）未纳入 0.9.x 在线校准；外部 benchmark converter 需用户提供 repo/image/test runner，未真正运行 SWE-bench/Terminal-Bench，也没有公开成绩。
- **定时任务**无桌面 UI；宿主停机期间错过的触发不重放（最多补一次到期触发）；`StartSession` 的真实内核路径未端到端测试；cron 使用本地时区，无时区字段。
- **OTLP/scheduled/子代理等后台循环**的崩溃恢复与长时间运行资源占用未做专项测试。

### 桌面与平台

- **多会话后台状态已实现但活动会话仍单 SSE**：摘要流跟踪所有会话运行/待审批/待提问，但活动会话详情仍是单订阅；未做独立多窗口、项目级视图或跨平台客户端（见 `ui.multi`/`ui.platform`）。
- **桌面设置**：自定义 provider 无可视化编辑；hooks/extensions/schedules 管理仍有部分只能走 HTTP/文件；桌面审批 UI 对新增写审批流程、plan 行动、goal 续跑提示没有专门的视觉回归。
- **macOS 权限/分发**：Release 签名/公证依赖 CI Secrets；未在 Linux/Windows 验证沙箱与构建。

### 工程质量

- **`kernel/runtime.blood` 体积过大**（已超过 5,000 行量级）：工具分支、审批、验证门、goal/plan/todo、子代理循环、MCP 与压缩逻辑集中在一文件，建议按领域抽取 Blood 模块并补等价测试；否则后续修复容易产生重复或遗漏。
- **性能基线未覆盖新功能**：session 全文搜索、子代理循环、PDF 抽取、扩展 skill 扫描与大库 hooks 未纳入 benchmark；`docs/gates/perf.md` 仍以旧基线为主。
- **文档漂移风险**：README 版本号/测试数/在线基线、docs 下多个用户页与治理页需要每次版本发布前用契约测试与人工清单核对；计分卡为生成文件，更新时改 `capability-parity.json` 后运行 `python3 scripts/capability_parity.py --write`。

## 三、建议优先级

1. **P0（真实环境与可靠性）**：三家模型真实 API 冒烟；真实 OpenTelemetry Collector；真实 MCP server（tools/resources/prompts）端到端；真实 websearch/PDF 样本回归；补齐 goal/verify/plan/subagent 关键分支 live 测试；子代理中间步骤审计方案；`requireWriteApproval` 对 memory 等分支的策略确认。
2. **P1（补齐高权重能力与体验）**：`delegate.writer` 并行与 worktree 隔离；`model.routing` fallback/退避与健康统计；`model.custom` 桌面管理 UI；session 搜索索引/展示增强；按需把 `runtime.blood` 拆分并接入新功能 benchmark。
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
