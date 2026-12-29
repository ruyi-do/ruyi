# Ruyi Desktop 深度竞品对比与架构差距分析

> **定位**：这不是一份简单的功能打勾表，而是结合 `clients/desktop/`、`host-go/`、`kernel/` 实际源码审计，对比 **OpenAI Codex Desktop**、**DeepSeek Harness (DSH)**、**Claude Desktop (Code & Cowork)**、**ZCode (Z.ai)**、**Qoder (Alibaba)** 五款竞品后，拆解出的**产品范式差距、现有架构病灶、未被产品化的内核护城河，以及可落地的跨端补齐方案**。
>
> **审计基线**：2026-12-29；关联文档 [desktop-roadmap.md](../desktop-roadmap.md)、[remaining-deliverables.md](./remaining-deliverables.md)、[project-goals.md](../governance/project-goals.md)；视觉与交互专项差距及补齐方案见 [desktop-visual-interaction-gap-analysis.md](./desktop-visual-interaction-gap-analysis.md)。

---

## 一、核心诊断：为什么 Ruyi Desktop 目前「看起来像半成品」

把源码通读一遍后，问题的本质不是「少了几个按钮」，而是三个结构性错位：

1. **「内核极强，表层极薄」**
   Ruyi 拥有这六款产品里最严谨的确定性底座（Blood T1–T21 状态机、Capability Token、只追加 EventStore、Shadow-Git 步前后快照、DryRun/Replay 三模式、前缀缓存冷启动归因），但桌面端把它渲染成了一个**单线程的简陋聊天壳**：
   - `EventProjector` 把 `tool/call` 和 `tool/result` 拆成两条松散文本卡片，不按 `callId` 聚合，不展示耗时、状态、退出码或文件变更摘要。
   - `fs/observed`、`request/header`、`effect/intent`、`effect/outcome`、`control/applied` 等最体现 Ruyi 差异化的事件在 UI 层被直接丢弃。
2. **「多会话界面，单会话状态机」**
   侧栏按工作区组织了多会话列表，但 [`WorkbenchBloc`](../../clients/desktop/lib/features/workbench/presentation/bloc/workbench_bloc.dart) 本质上是**单焦点状态机**（仅持有一个 `_sseSub`）：
   - 切走后后台会话失明（无运行态、无待审批提醒、Dock 角标归零）。
   - 切回时重新全量拉取 `afterSeq: -1` 重放历史，且每条事件触发 7 路并发辅助 HTTP 请求。
3. **「UI 先行，后端断链」**
   部分已经上线的页面存在明显的「假闭环」：
   - [`PluginsView`](../../clients/desktop/lib/features/plugins/presentation/widgets/plugins_view.dart) 可增删改 `~/.ruyi/mcp.json` 与 `SKILL.md`，但 `host-go/cmd/ruyi-host` 和 [`httpapi/server.go`](../../host-go/httpapi/server.go) 并未接入 MCP 传输层与 Skill 注入。
   - 路线图规划的 `xterm` 终端在 [`inspector_pane.dart`](../../clients/desktop/lib/features/workbench/presentation/widgets/inspector_pane.dart) 中实际仍是 `SelectableText` + `1200ms` 轮询，遇到 ANSI 颜色码直接显示乱码。

---

## 二、五大竞品的产品范式拆解（各自靠什么赢，弱点在哪）

| 竞品 | 真正优化的核心闭环 | 标志性杀手锏 | 弱点 / Ruyi 可反击点 |
| :--- | :--- | :--- | :--- |
| **OpenAI Codex Desktop** | **多 Agent 并行指挥台**（同时开 5 个任务互不踩踏） | 原生 **Git Worktrees**（每线程独立 checkout + Handoff）、**Background Automations**（定时巡检 → Review Queue）、Skills Library | 强绑定 OpenAI 生态与订阅；Electron 体积/内存重；缺少零副作用预演（`dry-run`）与确定性回放审计 |
| **Claude Desktop (Code & Cowork)** | **统一工作空间 + 交付物出口**（聊完即用、写完即跑） | **Code / Cowork 双模式**、CLI `/desktop` 无缝接管、成熟本地 MCP 插件生态、**Artifacts「Install as App」**、Git Worktree 并行 | Electron 架构重；对 DeepSeek 等第三方/BYOK 模型支持弱；本地副作用与回滚粒度不如 Shadow-Git + Capability Token 透明 |
| **DSH (DeepSeek Harness)** | **极致可组合的开源 Harness**（「一切皆插件」） | 基于 **Cordis** 的全插件热插拔（Loop/Tool/Sandbox/UI 皆可换）、**Creator Mode** 对话内自造插件、MIT 开源 + Desktop/Web/CLI/SDK 多形态 | 插件自由度高带来安全边界松散、运行时复杂度高；没有像 Ruyi 一样用独立强类型确定性内核硬约束不变量 |
| **ZCode (Z.ai)** | **长程自治与离席操控**（把目标丢给它过夜跑完） | **`/goal` 目标闭环**、1M 长上下文、多模态截图理解、**Reasoning Effort 档位**、**Telegram/微信/飞书远程操控**、闲时任务 | 深度绑定 GLM 模型节奏；桌面端体验相对新；缺少 Ruyi 级别的 `DryRun`/`Replay` 与本地成本/缓存归因面板 |
| **Qoder (Alibaba)** | **团队级异步软件工程委托**（从 Spec 到交付） | **Quest Mode (Spec-First)**、**Experts Mode** 多代理协作、**RepoWiki** 大仓知识结构、多模型 BYOK（Qwen/DeepSeek/GLM/Kimi）、QoderWake/Bots | 重平台化与大仓索引开销；对追求极简轻量、低延迟、本地可控、无黑盒云端索引的开发者偏重 |

### Ruyi 的正确差异化定位
Ruyi 不应该抄成一个「更弱的 Electron 编辑器」，而应该把自己的独特基因翻译成用户**看得见、摸得着的体验**：
- **可信赖的本地自主性（Trustworthy Autonomy）**：`dry-run` 预演 → 明确的能力边界审批 → 自动步前后快照 → 一键回滚 → 可回放审计。
- **极致轻量原生（Native Speed）**：Flutter ARM64 AOT + Go Host + Blood 内核，冷启动与常驻内存碾压 Electron 家族。
- **DeepSeek / BYOK 成本透明（Cost & Cache First）**：把前缀缓存命中率、冷启动原因（`startsSeriesByReason`）、单步成本做到业内最清晰。

---

## 三、源码级审计发现：现有 Desktop 的真实病灶与硬缺口

以下每一条均来自本次对 `clients/desktop/` 与 `host-go/` 的直接源码审查：

### 3.1 状态机、并发与性能（`workbench_bloc.dart` / `ruyi_api_client.dart`）

| 病灶 / 缺口 | 代码位置 | 实际后果 |
| :--- | :--- | :--- |
| **单 `_sseSub` 架构，切会话即断流** | `workbench_bloc.dart#L57`、`#L149-L176`、`#L243` | 无法同时监听多个会话；非激活会话的 `turnRunning` 永远为 `false`（`sessions_sidebar.dart#L490`）；切会话时其他会话发出的审批/提问**既不响通知也不计入 Dock 角标**（`workbench_bloc.dart#L417`）。 |
| **切回会话全量重放，无本地缓存** | `workbench_bloc.dart#L176` | 每次切会话都清空 `cards` 并以 `afterSeq: -1` 重新拉取全部事件与投影，长会话切换有明显白屏闪烁和网络开销。 |
| **辅助数据刷新风暴（7 路并发 HTTP）** | `workbench_bloc.dart#L180-L240`、`#L414` | 每收到 `assistant/message`、`turn/end`、`snapshot/created`、`job/*`、`approval/*`、`question/*`、`policy/set` 就并发打 7 个接口（policy/approvals/questions/snapshots/reverts/jobs/metrics）+ diff，多步工具调用时产生无意义的请求尖峰。 |
| **默认 Diff 永远对比 `first` 与 `last`** | `workbench_bloc.dart#L225-L234` | `fromSnapshotId: snapshots.first.snapshotId, toSnapshotId: snapshots.last.snapshotId`。会话变长或发生回滚后，底部 `files changed` 浮条和默认 Diff 失去「当前轮次改动」语义，也无法对比 Git `HEAD`。 |
| **Job 输出靠 `1200ms` 轮询且可能停滞** | `workbench_bloc.dart#L789-L819` | 非 SSE 推送；状态依赖 `state.jobs` 刷新，如果任务退出时没有同步触发列表刷新，UI 状态会滞后。 |
| **未接通 `RuyiApiClient.subscribeRaw` 的全局事件流** | `ruyi_api_client.dart#L89` | 只有单会话 `/sessions/{id}/stream`，缺全局 `/events` 或 `/sessions/summary` 推送通道。 |

### 3.2 事件投影与内核优势浪费（`event_projector.dart`）

| 缺口 | 代码位置 | 对用户体验的影响 |
| :--- | :--- | :--- |
| **`tool/call` 与 `tool/result` 未按 `callId` 聚合** | `event_projector.dart#L140-L162` | 一个工具调用在时间线上裂成两条孤立卡片，用户无法一眼看出「这个工具还在跑 / 已成功 / 失败了 / 花了多久」，也看不到针对 `fs.edit` 的行内 diff、`shell.exec` 的退出码与耗时。 |
| **关键差异化事件被静默丢弃** | `event_projector.dart#L69-L250` | `fs/observed`（读前新鲜度）、`request/header`（缓存系列切换原因）、`effect/intent` / `effect/outcome`（能力令牌与副作用对账）、`control/applied` 全部无视觉呈现。用户根本感受不到 Ruyi 与普通套壳 Agent 的本质区别。 |
| **`assistant/attempt` 错误信息裸露** | `event_projector.dart#L132-L138` | 无重试按钮、无「打开 Key 配置」快捷动作、无区分限流/鉴权/网络/Replay 哈希不匹配的引导卡片。 |
| **不支持「从某条消息/某步回滚」** | `event_projector.dart` + `timeline_pane.dart` | 用户只能去右侧 Diff 栏点击 `lastPreSnapId` 撤销最后一步，无法像 Codex / Claude 那样在时间线任意轮次点「Fork 从这里分叉」或「回滚到此步」。 |

### 3.3 Composer 与交互效率（`composer_bar.dart` / `workbench_page.dart`）

| 缺口 | 代码位置 | 竞品对比差距 |
| :--- | :--- | :--- |
| **无 `/` 斜杠命令补全浮层** | `workbench_page.dart#L103-L130` | 硬编码 5 条字符串匹配（`/new`、`/dry-run`、`/compact`、`/plan`、`/build`），用户不知道有哪些命令，也无法触发 Skills。 |
| **无 `@` 文件/目录/符号引用** | `composer_bar.dart#L117-L139` | 纯 `TextField`，开发者必须手打完整相对路径。五款竞品全部标配模糊搜索 `@` 引用。 |
| **无文件/图片拖拽与剪贴板粘贴** | `composer_bar.dart` | 无法截图粘贴报 UI Bug、无法拖入日志或文件作为上下文。 |
| **无 Reasoning Effort / Thinking 开关** | `composer_bar.dart` | 对 DeepSeek / 推理模型用户非常关键，竞品（尤其 ZCode、Codex、Claude）已将其作为 Composer 一级控件。 |
| **输入交互细节缺失** | `composer_bar.dart#L114` | 写死 `⌘Enter` 发送（无 `Enter`/`⌘Enter` 切换）、无草稿按会话保存、无 `↑`/`↓` 历史输入回溯、无语音输入。 |

### 3.4 渲染层：时间线、Diff 与终端（`timeline_pane.dart` / `inspector_pane.dart`）

| 模块 | 现状（代码证据） | 真正缺什么 |
| :--- | :--- | :--- |
| **Markdown 渲染** | 手写正则 `_MarkdownProse`（`timeline_pane.dart#L897-L1089`） | **无表格、无可点击外链、无图片、无删除线、无任务列表（checkbox）、无嵌套引用/列表、无 LaTeX/Mermaid**。代码块只有纯色背景纯文本，**无语法高亮**（`#L868-L876`）。 |
| **Diff 审查** | `_DiffInspector`（`inspector_pane.dart#L801-L931`） | 有 Unified/Split 切换，但**无行号、无语法高亮、无未修改上下文折叠、无单文件/单 hunk 接受或回滚、无对比 Git `HEAD`、无一键在 VS Code / Cursor / Zed 打开**。 |
| **PTY / Jobs 终端** | `_JobsInspector`（`inspector_pane.dart#L995-L1086`） | **不是真终端**：用 `SelectableText` 渲染输出、用单行 `TextField` 发 stdin，**无 ANSI 颜色与光标控制、无交互式按键（Ctrl+C/Tab/方向键）、无独立自由 Shell 标签页**。 |
| **长对话选区与滚动** | `SelectionArea` + `ListView.builder` | 路线图已明确标注节点回收导致跨屏选区断裂的风险；目前仍缺乏针对已完成 Turn 的缓存冻结与稳定的锚定策略。 |

### 3.5 插件、MCP 与 Skills（「UI 已做、后端没接」的断链）

| 能力 | 桌面端现状 | 宿主端现状 | 断链影响 |
| :--- | :--- | :--- | :--- |
| **MCP Server** | `plugins_view.dart` 可增删改启停 `~/.ruyi/mcp.json` | `host-go/ehabi/mcp.go` 有接口边界，但 `cmd/ruyi-host` 与 `httpapi/server.go` **未接入 stdio/Streamable-HTTP 传输** | 用户配了 MCP Server 后重启也没任何工具生效，也没有连接状态、错误日志、重连按钮。 |
| **Skills (`SKILL.md`)** | `local_plugins_service.dart` 会扫描 `.ruyi`/`.agents`/`.claude`/`.gemini` 下的 `SKILL.md` 并支持新建 | `host-go/` **尚未迁移 `ExtensionRegistry` 与 Skills 注入** | 桌面端能看能建，但 Agent 会话根本读不到这些 Skill，也不能在 `/` 菜单里调用。 |
| **Subagent / Hooks** | 无 UI | 未迁入 `host-go/` | 无法对齐 DSH 的插件组合、Claude/Codex 的 Hooks 或 Qoder 的 Experts 团队。 |

### 3.6 macOS 原生集成、安全与分发（`MainFlutterWindow.swift` / `auth_local_datasource.dart` / `daemon_manager.dart`）

| 缺口 | 代码位置 | 差距与风险 |
| :--- | :--- | :--- |
| **通知无点击回跳与前后台判断** | `MainFlutterWindow.swift#L112-L138` | 没有实现 `UNUserNotificationCenterDelegate`：应用在前台也弹窗、点击通知**不能跳转到对应等待审批的会话**。 |
| **无窗口状态持久化 / 多窗口** | `MainFlutterWindow.swift#L8-L10` | 每次启动重置为 `1360×860` 居中，不支持 tear-off 独立会话窗口或记住侧栏/Inspector 宽度。 |
| **无全局热键 / 菜单栏常驻 / URL Scheme** | `MainFlutterWindow.swift` | 缺少类似 Spotlight 的快捷唤起、菜单栏快速状态、以及 `ruyi://` 或「Open with Ruyi」集成。 |
| **凭证仍为明文 JSON** | `auth_local_datasource.dart#L16-L58` | 虽然写了 `chmod 600`，但相比 macOS **Keychain** 仍有明文落盘风险，也缺乏 OAuth / 登录态或「测试连接」按钮。 |
| **分发仍卡在 Gatekeeper 提示** | `daemon_manager.dart#L244` | 报错文案仍提示用户手动执行 `xattr -cr /Applications/Ruyi.app`，缺少正式 Developer ID 签名与 Apple Notarization 流水线。 |

---

## 四、跨层补齐蓝图（明确标注 `host-go` / `kernel` / `clients/desktop` 分工）

按 **Experience First**（先打通核心闭环和消除假功能）与 **Laziness Protocol**（复用已有快照/协议、用成熟组件、不做伪造的「全功能 IDE」），分为四个阶段推进：

### Phase A · 修补断链与状态机地基（最高优先级 · P0）

> **验收标准**：用户在桌面端做的每个配置都真实生效；切走会话不丢审批、不丢运行态、不卡顿。

1. **接通 MCP 与 Skills 真实闭环**
   - `host-go/`：在 `cmd/ruyi-host` 接入 MCP stdio / Streamable-HTTP 传输；暴露 `GET /mcp/servers`、`POST /mcp/reload`、`POST /mcp/servers/{name}/test`；实现最小 `SKILL.md` 加载器并注入会话上下文。
   - `clients/desktop/`：`PluginsView` 显示每个 MCP Server 的真实状态（连接中/已连接工具数/失败日志）与一键重连；标注当前会话已激活的 Skills。
2. **升级为多会话感知状态架构**
   - `host-go/`：新增轻量全局事件/摘要通道（例如 `GET /sessions/summary/stream` SSE，仅推 `sessionId`、`turnRunning`、`pendingApprovals`、`pendingQuestions`、`lastError`、`updatedAt`）。
   - `clients/desktop/`：将 `WorkbenchBloc` 拆为「全局会话状态索引」+「按会话 LRU 缓存的时间线投影」；切会话优先渲染缓存并从 `lastSeq` 增量续传；Dock 角标与系统通知覆盖**所有**会话的待审批/待提问，并实现 `UNUserNotificationCenterDelegate` 点击跳转对应会话。
3. **消除辅助数据请求风暴**
   - `clients/desktop/`：用节流/事件定向刷新替代每次 `refreshAux` 全打 7 个接口；修正默认 Diff 对比逻辑（提供「最新一轮 / 累计会话 / 任意两快照」切换）。

### Phase B · 打磨核心编码工作台体验（追平 Codex / Claude Code Desktop 核心手感 · P0–P1）

> **验收标准**：单人日常编码任务无需再切回 CLI 或嫌弃 UI 简陋。

1. **Composer 现代化**
   - `host-go/`：提供轻量的工作区文件搜索接口（尊重 `.gitignore`）。
   - `clients/desktop/`：`/` 命令自动补全浮层（内置命令 + 已加载 Skills）、`@` 文件引用模糊弹窗、拖拽/粘贴文件（及后续多模态图片附件）、`Enter`/`⌘Enter` 切换、草稿持久化与 `↑`/`↓` 历史回溯。
2. **时间线与 Ruyi 差异化可视化**
   - `clients/desktop/`：
     - 在 `EventProjector` 中按 `callId` 聚合 `tool/call` + `tool/result`，渲染统一的可折叠工具执行卡（状态灯、耗时、命令/路径摘要、`fs.edit` 迷你 diff、`shell.exec` 退出码）。
     - 替换手写 `_MarkdownProse`，支持表格、可点击链接、图片、删除线、任务列表与代码块语法高亮。
     - 将 Ruyi 独有信号产品化：在每轮 Turn 尾部折叠芯片展示 `cache hit` / `series reset` 原因 / `snapshotId` / 「回滚到此」与「从此处 Fork」快捷操作；在 `assistant/attempt` 卡片提供「重试」与「检查 Key」。
3. **Diff 与真终端（`xterm`）**
   - `clients/desktop/`：
     - Diff 面板增加行号、语法高亮、上下文折叠、**单文件级回滚**，以及「在 Cursor / VS Code / Zed 中打开」按钮。
     - 用纯 Dart `xterm` 替换 `_JobsInspector` 的 `SelectableText`，支持 ANSI 颜色、真实按键与 resize；条件允许时加一个独立的自由 Terminal 标签。

### Phase C · 多任务并发与原生信任感（P1）

1. **Git Worktree 隔离与分支状态**：
   - `host-go/`：封装 `git worktree add/list/remove` 与 `git status` 摘要。
   - `clients/desktop/`：新建会话可选「当前目录 / 新建 Worktree」；侧栏与顶栏显示分支名与 dirty 标识；支持一键 Handoff 回主目录。
2. **macOS 原生收口**：
   - `MainFlutterWindow.swift`：窗口尺寸位置持久化、前台抑制系统通知、点击通知聚焦对应会话、基础 `ruyi://` 深链。
   - 凭证安全：macOS 支持 Keychain 存储 API Key（与 `auth.json` 兼容迁移），并增加 Provider「测试连通性」按钮。
   - 打包分发：在 `macos-ci.yml` / `release.yml` 补齐 Developer ID 签名 + Notarization，彻底移除 `xattr -cr` 的用户手动步骤。

### Phase D · 高阶自治与生态扩展（P2，按需求验证后投入）

1. **Plan / Spec-First 审阅卡片**：将 `plan` 模式产出结构化为可批注、可一键转 `build` 的独立卡片（对齐 Qoder Quest / Codex Plan）。
2. **Reasoning Effort 控制**：对接 DeepSeek / 推理模型档位参数（`off` / `low` / `high`），在 Composer 提供简洁开关（对齐 ZCode / Codex）。
3. **轻量 Automations（定时巡检）**：利用本地 `ruyi-host` 跑周期任务，结果进入统一 Review Queue（对齐 Codex Automations）。
4. **Subagent 树状进度视图**：待 `host-go/` 与 `kernel/` 补齐只读并发工具和子代理协议后再做可视化（对齐 DSH / Qoder Experts）。

---

## 五、明确的「不做清单」（Scope Guard）

为了保住 Ruyi 相比 Electron 家族的轻量原生优势，以下方向现阶段明确不投入：

- **不做全功能代码编辑器**（多光标、完整 LSP 补全、断点调试）：遵守 ADR 0004 非目标。
- **不嵌入 Chromium / WebView 浏览器壳**：会直接摧毁冷启动速度与内存优势。
- **暂不做 RepoWiki 大仓全量图谱与微信/飞书/Telegram 机器人**：在单机与远程 Host 核心工作台体验尚未闭环前，属于分散精力的外围功能。
- **暂不做云端账号体系与插件市场后端**：保持 Local-first、BYOK、无强制登录的开发者友好定位。

---

## 六、建议的下一步最小行动（可直接开干）

如果只能先选 **3 件投入产出比最高的事**：

1. **做多会话全局状态摘要 + 通知回跳**（改 `host-go` 1 个小接口 + `WorkbenchBloc` + `MainFlutterWindow.swift`）：立刻解决「多会话切走就失明」的最大痛点。
2. **把 `EventProjector` 的 `tool/call` + `tool/result` 按 `callId` 聚合 + 替换 Markdown/代码高亮**：无需改内核，桌面端质感立刻提升一个代际。
3. **真接通 MCP（stdio/HTTP）或在 UI 上诚实标注「仅配置预览」**：消灭「配了不生效」的最伤信任问题。
