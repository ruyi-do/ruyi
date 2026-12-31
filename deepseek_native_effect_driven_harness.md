# 新一代 DeepSeek-Native Effect-Driven Harness 规格与实施方案

> 版本：v3.1（实施规格，取代 v3）。
> 2026-12-29 客户端交付更新：客户端战略以 [ADR 0005](./docs/adr/0005-desktop-only-client-consolidation.md) 为准（Flutter macOS 桌面端为唯一官方客户端；TUI/CLI/Web-IDE 已退役）；TypeScript 契约/测试层与 Node/pnpm 工具链已按 [ADR 0006](./docs/adr/0006-retire-typescript-contract-layer.md) 退役；跨语言 canonical JSON 契约已按 [ADR 0007](./docs/adr/0007-single-writer-identities.md) 移除，`policyDigest` 为宿主策略事件 revision，`requestHash` 为内核确定性请求字节哈希；本文档其余后端、内核与契约规范仍然有效。v3.1 平台修订（用户决定，ADR 0002）：当前开发平台为 macOS 15+ arm64；Linux 探针在 CI runner 可用后补跑，不阻塞 M1。
> v3 修正：能力令牌分类与签发顺序、权限优先级权威表、保存规则事件与约束、Effect Journal 对账字段、范围闭合、MCP/配置/后台任务/存储治理、核心数据类型与 `canonicalJson`、非功能预算、评测协议、P0 可行性探针前置。
> 范围：MVP = P0 与 M0–M6 的全部交付物，MVP 之后的 backlog 仅列在 §12.3。里程碑只表达依赖顺序与验收标准，不含工期预估。

---

## 0. 定位、借鉴来源与关键设计决定

### 0.1 项目定位

构建一个**本地优先（Local-first）、DeepSeek-native、效应驱动（Effect-Driven）**的编码 Agent 运行时，同时满足四件事：

1. **会话状态可审计、可重建**：追加式事件日志是唯一事实源，模型看到的一切都由日志投影得出。
2. **副作用可组合、可切换**：内核用 Blood 的代数效应（Effect）把 LLM 调用、文件读写、命令执行、网络、审批、快照等全部建模；同一套循环代码通过替换 Handler 绑定运行在 **真实执行 / 干跑审批 / 精确回放** 三种模式。
3. **权限与隔离可强制**：闭合的 Effect 词汇表 + 能力令牌 + 宿主 OS 沙箱 + fail-closed 审批，默认把读写限制在工作区，凭证不出宿主。
4. **DeepSeek 能力被吃满**：推理条目生命周期、前缀缓存纪律、并行工具流式拼接、思考/非思考模式分流与有界容错都在 Adapter 里原生实现，而不是套 OpenAI 兼容壳。

### 0.2 借鉴来源划分（必须按此执行，避免重复造轮子或抄错对象）

| 能力面 | 主要来源 | 具体借鉴的机制 | 明确不借 / 纠正 |
| :--- | :--- | :--- | :--- |
| 会话事实源、模型视图投影、请求快照 | **DSH** | 追加式 `SessionEvent` 日志；`deriveMessages()` 由日志投影模型历史；surface `append` / `replace`；`assistant/message`、`assistant/attempt` 内嵌原始流；“Model-visible means logged”；`request/header` / `request/context` 快照与 `startsSeries` | 纠正：DSH 的会话状态不在 Cordis 共享可变上下文里，而是事件溯源 + 纯推导；不要以“共享上下文导致崩溃扩散”作为立论 |
| LLM Adapter 协议、推理重放、Token 计账 | **DSH 的 DeepSeek adapter** | `StreamChunk` 闭合流协议；`BlockAssembler`；`ReplayEnvelope` / `replayState` 归 Adapter 所有；`LlmFailure` 归一错误码；`TokenUsage` 把缓存命中从 `prompt_tokens` 拆出 | 不把推理条目的保留/丢弃规则写进状态机——它是 Adapter 与请求系列边界的事 |
| 会话日志、工具管线、审批语义 | **DSH** | `tool/call` 先落日志再执行；`pre-execute → 单调 guards → approval → execute → post-execute`；`allowed-once` 是唯一授权结果，其余 fail-closed；审计对（asked/decided）不进模型对话 | 不复用 DSH 的 **everything-is-plugin / Cordis 共享服务上下文**：loop、工具、权限全部可替换导致信任面过大；也不依赖其 dev-preview 包（概念借用，不绑版本） |
| 模型行为契约 | **DeepSeek API**（经 DSH adapter 转译） | 推理内容回传生命周期、思考/非思考模式切换限制、前缀缓存计账字段、并行 tool_calls 流式分片、错误语义 | 不写死某一版 API 规则；锁 API 版本 + 契约测试，由 Adapter 吸收差异 |
| 输入交付语义（队列） | **OpenCode** | Admitted Prompt → Prompt Promotion；`steer`（下一个安全步边界前送达）与 `queue`（空闲边界逐个送达）；promotion 重置步数额度；durable recovery 只依赖 prompts / attempts / tool state | 不用“忙时重读历史撞见新消息”的隐式注入；交付类型必须显式入日志 |
| 权限规则模型与审批交互 | **OpenCode**（规则与 UX）+ **DSH**（fail-closed 语义） | `action/resource/effect` 有序规则、last-match-wins、agent/preset 规则追加；审批选项 once / always（保存项目级 pattern）/ reject（连带拒绝该会话其余待批）；shell 命令扫描器；`external_directory` 边界；保存的 pattern 永不覆盖 deny；硬策略只可拒绝 | 规则与扫描器是交互层不是隔离层——OpenCode 自身也声明 shell 拿到宿主权限；强制点在宿主沙箱 |
| 快照回滚与原子编辑 | **OpenCode** | 每步前后 shadow-git 快照；按 assistant 步归属变更路径；`/undo` 只恢复被回退步触碰的路径（新建文件删除）；staged revert 在下一次 prompt 提交；`/redo` 取消暂存；`edit` 的 exact-match-once + 写后 formatter；`patch` 按模型能力开放 | 快照是 best-effort，不能替代 effect journal；不给不支持的模型抛 patch 格式 |
| 客户端 / 服务端 / 终端 | **OpenCode** | 单 server 拥有会话；TUI、Web、IDE、desktop 全是 HTTP+SSE 客户端；composer 的 steer / queue 交互与 undo / redo；read 分页上限、shell 超时与后台任务、大输出托管文件 | DSH 的 web/desktop/headless/sdk/acp 可参考多入口；其 TUI 非默认一级入口 |
| 大输出、压缩、Token 计量 | **DSH** | spill storage 外置句柄；compaction seam；token meter；system prompt 以追加 `system/message` 节点更新而非改写头部（前缀缓存友好） | 外置必须在写入上下文时就地 append 句柄（不是 replace）；压缩走 surface `replace` 并保留可回溯引用 |
| 扩展边界 | **自研（反向约束）** | 只在策略、Prompt、压缩、UI、工具注册层开放；loop、审批、日志、守卫不可替换 | 反面教材：DSH everything-is-plugin；OpenCode 自动安装几十个 LSP 带来的供应链面 |
| 闭合 Effect 契约、三模式 Handler、不可覆写策略、更严默认安全 | **自研** | 闭合 Effect 词汇表；能力令牌；Real/DryRun/Replay 绑定；路径收口与沙箱默认拒绝 | 相对 DSH 的 `llm/stream` waterfall、`ctx.approval`、工具 seams，增量价值必须落在“闭合词汇 + 三模式切换 + 不可覆写”上，不能宣称双视图/回放是独有 |

### 0.3 关键设计决定（ADR 摘要）

| 编号 | 决定 |
| :--- | :--- |
| D1 | **事件溯源单一事实源**：`SessionEvent` 追加日志是唯一事实源；消息历史、审计、回放、快照索引、审批记录全部从日志导出。 |
| D2 | **模型视图是投影**：`模型视图 = project(log, projectionVersion, adapterVersion)`；每次请求记录 `requestHash` 与所属请求系列。 |
| D3 | **内核纯状态机**：Blood 实现 `AgentLoop`、Policy 引擎、投影与请求装配；内核不直接触达 OS 资源。 |
| D4 | **信任分置**：策略权威在内核；OS 强制与不可变落盘权威在宿主执行器/沙箱；两者用**能力令牌**绑定，宿主对每条 effect 独立校验，不盲信内核。 |
| D5 | **内核-宿主边界 = EHABI**：Blood 内核为独立进程（native 或 Wasm），经 stdio JSON-RPC v1 与宿主通信；协议支持请求/响应、流式分片、取消、背压；同进程仅用于测试桩。 |
| D6 | **三模式只换 Handler 绑定**：内核二进制、状态机、投影代码不变；Real / DryRun / Replay 差异仅在宿主 Effect 端点实现。 |
| D7 | **扩展只在策略层**：插件不能替换 loop、审批结果、日志落盘、路径收口、防死循环策略。 |
| D8 | **实现语言**：内核 Blood（native，功能闸门 G1 见 §12）；宿主 TypeScript（Node LTS，pnpm monorepo）；TUI Go（独立客户端）；SQLite 单文件 + 内容寻址 blob 目录 + shadow-git 目录。 |
| D9 | **回放承诺的边界**：只承诺“已记录轨迹的确定性重放”（LLM 流、工具结果、审批、时钟/随机全部来自 fixture），请求哈希不匹配即硬失败；不承诺真实世界重执行的确定性。 |
| D10 | **交付方式**：按功能依赖分 P0 可行性探针与里程碑 M0–M6，每个阶段以可测验收关闭；不设工期。 |

---

## 1. 总体架构

### 1.1 分层与组件

```text
┌────────────────────────────── 客户端层（纯视图，无状态权威） ──────────────────────────────┐
│  TUI (Go)            CLI headless            Web / IDE 插件（M6）                            │
└───────────────────────────────▲──────────────────────────────▲──────────────────────────────┘
                                │  HTTP + SSE（localhost，token 鉴权）/ JSON-RPC              │
┌───────────────────────────────┴──────────────────────────────┴──────────────────────────────┐
│ 宿主服务层（TypeScript / Node，单进程拥有全部 OS 资源与凭证）                                 │
│                                                                                             │
│  API 网关 & 事件总线                                                                         │
│  ┌──────────────────────────┐  ┌──────────────────────────┐  ┌───────────────────────────┐  │
│  │ 会话服务                  │  │ 审批 brokerage           │  │ EHABI 服务端               │  │
│  │ · EventStore (append-only)│  │ · 只接收内核求值结果       │  │ · JSON-RPC over stdio      │  │
│  │ · Fold / Projection      │  │ · approval/asked/decided │  │ · 流控、取消、错误归一       │  │
│  │ · Inbox (steer / queue)  │  │ · question               │  │ · 每会话一个内核进程         │  │
│  │ · 崩溃恢复               │  │ · fail-closed            │  └───────────────────────────┘  │
│  └──────────────────────────┘  └──────────────────────────┘                                 │
│  ┌──────────────────────────┐  ┌──────────────────────────┐  ┌───────────────────────────┐  │
│  │ DeepSeek Adapter         │  │ 工具执行器 & 管线          │  │ 执行安全层                 │  │
│  │ · SSE 组装 BlockAssembler│  │ · tools.analyze 校验/归一 │  │ · 能力令牌二次校验          │  │
│  │ · 推理/replayState       │  │ · 权限规则 + shell 扫描器  │  │ · 路径规范化/收口           │  │
│  │ · 缓存/Token 计账        │  │ · 并行冲突调度             │  │ · OS 沙箱 (Seatbelt /       │  │
│  │ · 有界重试策略            │  │ · 大输出外置               │  │   Landlock+bwrap)          │  │
│  └──────────────────────────┘  └──────────────────────────┘  │ · 环境变量清洗 / 出网策略    │  │
│  ┌──────────────────────────┐  ┌──────────────────────────┐  └───────────────────────────┘  │
│  │ 快照管理 (shadow-git)     │  │ 上下文服务                 │  ┌───────────────────────────┐  │
│  │ · 步前/步后快照           │  │ · Token Meter            │  │ 可观测性                   │  │
│  │ · 路径归属 / undo / redo  │  │ · Blob / Spill Store     │  │ · 指标、事件导出            │  │
│  └──────────────────────────┘  │ · Compaction              │  │ · 评测夹具                  │  │
│  ┌──────────────────────────┐  └──────────────────────────┘  └───────────────────────────┘  │
│  │ LSP 客户端（按语言按需）  │  · PTY / 后台任务            · 凭证库（模型密钥仅宿主可见）    │  │
│  └──────────────────────────┘                                                               │
└───────────────────────────────▲─────────────────────────────────────────────────────────────┘
                                │ EHABI：stdio JSON-RPC 2.0（NDJSON），effect 的唯一通道
┌───────────────────────────────┴─────────────────────────────────────────────────────────────┐
│ 效应内核层（Blood，纯函数式状态机，无 OS 连接）                                              │
│  · AgentLoop：Idle / Claim / Assemble / Think / Act / Settle / Compact / Recover / Finish     │
│  · Policy 引擎：Plan/Build 预设、权限规则求值（allow|ask|deny）、能力令牌签发                  │
│  · 投影与请求装配：surface fold → 模型视图；request/header 快照；requestHash                  │
│  · Effect 契约词汇表（闭合）＋ 防死循环策略（不可覆写）                                       │
│  · 模式绑定：Real / DryRun / Replay Handler 端点（由宿主按会话配置选择）                      │
└─────────────────────────────────────────────────────────────────────────────────────────────┘
```

### 1.2 组件职责

| 层 | 组件 | 职责 | 不负责 |
| :--- | :--- | :--- | :--- |
| 内核 | AgentLoop | 状态转移、输入晋升时机、预算与防死循环、取消传播 | 任何真实 I/O |
| 内核 | Policy 引擎 | 预设、规则匹配、决定 allow/ask/deny、签发能力令牌 | OS 强制、扫描器实现 |
| 内核 | 投影/装配 | surface fold、模型视图、请求头与序列、`requestHash` | 供应商序列化细节（Adapter 负责） |
| 内核 | Effect 契约 | 闭合 Effect 词汇表与入参/结果/取消语义 | 具体实现 |
| 宿主 | 会话服务 | 追加日志、投影缓存、Inbox、崩溃恢复、SQLite/flush | 决定“下一步做什么” |
| 宿主 | DeepSeek Adapter | HTTP/SSE、流组装、推理重放态与生命周期规则、缓存计账、错误归一、供应商请求序列化 | 状态机转移、输入晋升、策略求值 |
| 宿主 | 工具执行器 | 工具实现、`tools.analyze`（校验/归一化/资源提取，纯函数）、并行调度、外置、沙箱执行 | 规则求值与令牌签发（内核） |
| 宿主 | 执行安全层 | 能力令牌二次校验、路径收口、OS 沙箱、环境清洗 | 规则匹配（内核决定，宿主只按日志折叠的策略快照复核） |
| 宿主 | 审批 brokerage | 把 `AskPermission` 路由给 UI/自动回答者，fail-closed，写审计对 | 修改模型对话（由内核把结果投影为 tool/result） |
| 宿主 | 快照/上下文 | shadow-git 快照、Blob/Spill、Token Meter、Compaction 执行 | 决定何时压缩（内核决定） |
| 客户端 | TUI / CLI / Web / IDE | 渲染、输入提交、审批回答、中断、undo/redo | 持有会话状态 |

### 1.3 进程模型与 EHABI

**部署：**

- 宿主单进程，独占 SQLite、blob 目录、shadow-git 目录、模型密钥、客户端接入端口。
- 每个活跃会话一个 Blood 内核子进程（native 二进制；Wasm 作为备选），由宿主按需拉起；`Idle` 且无连接的内核由宿主卸载，恢复时从日志重建。
- 工具在沙箱子进程中执行；Shell 由沙箱包装器启动并管理进程组。
- 客户端通过 localhost HTTP + SSE 连接宿主，凭据在 `~/.local/state/ruyi/client-token`（0600）。

**EHABI（Effect Host ABI，v1）约束：**

- 传输：stdio 换行分隔 JSON-RPC 2.0（NDJSON），UTF-8，单帧上限 16 MiB，超限走 `blob` 引用。方法名与错误码由 `protocol/ehabi/` 的 schema 与测试向量固定。
- 握手与版本：内核启动后的第一条请求固定为 `ehabi.initialize {protocolVersion: '1', kernelVersion, sessionId, capabilities[]}`；宿主校验协议版本与二进制哈希，回复 `{ok, protocolVersion, hostVersion, sessionGrantId, workspaceRoots[], policyDigest}`。版本不匹配或校验失败时拒绝启动并给出可读错误。内核二进制路径来自用户配置或随宿主打包，宿主启动时校验哈希；协议版本协商失败不自动降级。
- 内核 → 宿主的方法：`log.append`、`tools.analyze`（纯函数：解析 + 受限 JSON Schema 校验 + 归一化 + 资源提取，无副作用）、`llm.call`（流式）、`fs.read`、`fs.write`、`shell.exec`、`net.fetch`、`lsp.query`、`permission.ask`、`question.ask`、`snapshot.create`、`snapshot.restore`、`blob.put`、`blob.get`、`clock.now`、`random.bytes`。
- 宿主 → 内核：JSON-RPC 响应、`$/stream`（流式分片，credit 窗口 32 帧背压）、`$/cancelRequest`（来自客户端中断，映射到宿主 AbortSignal / 杀进程组）、`$/shutdown`。**用户命令与输入一律进入 Inbox，由内核 `claim`，不直接注入内核。**
- 每个 effect 请求带唯一 `effectId`（ULID）；能力类 Effect 另带一次性能力令牌，元 Effect 带 `sessionGrantId`（§3.1）。宿主按 `effectId` 做 at-most-once 去重，去重窗口在启动时由日志中的 intent/outcome 重建；重复同 id 的变更类请求返回既有结果或拒绝，绝不再次执行。
- 错误分为两类：传输/协议错误（JSON-RPC `error.code`）与领域结果（`LlmFailure.code` 等，放在正常响应或 `finish` 里）。所有失败在宿主侧归一，内核按代码路由。
- **内核二进制只链接 stdio 通道服务**；文件、网络、进程、时钟、随机数、审批全部经 EHABI。禁止 FFI 绕过（Review 检查项）。

### 1.4 信任模型（修正 v1 的 “Root of Trust” 提法）

| 资产 | 权威 | 说明 |
| :--- | :--- | :--- |
| 策略决定（什么能做、何时晋升输入、预算） | **Blood 内核** | 唯一来源；编译期闭合 Effect 集合保证内核无法做词汇表之外的 I/O。 |
| OS 强制（实际读写什么、能不能出网、沙箱） | **宿主执行安全层** | 独立于内核校验：从日志折叠当前策略快照（`policy/set` 与 `permission/rule-*`）+ 路径收口 + 能力令牌字段一致性 + 沙箱配置。内核被绕过策略（或未来 Bug）也出不去。 |
| 不可变落盘 | **宿主 EventStore** | 仅 INSERT；UPDATE/DELETE 被触发器拒绝；每次模型请求前 flush 屏障。 |
| 审批 | 宿主审批 broker + 内核策略 | `allowed-once` 是唯一放行结果；`rejected` / `cancelled` / `unavailable` 全部拒绝并记录；策略 `never` 在 answerer 之前生效。 |
| 凭证 | 宿主凭证库 | 模型 API key 只在 Adapter 内使用，工具子进程环境变量按白名单重建，任何路径都拿不到。 |

结论：**策略权威在内核，执行强制与落盘权威在宿主，二者缺一不可，都不允许被策略层插件替换。** “权限即 Handler” 的准确含义是：内核的 Effect 契约是唯一出核通道，Handler 绑定决定模式；真正的隔离由宿主执行层兜底。

### 1.5 一次 Step 的数据流（含工具批次）

```text
客户端提交 (delivery=steer|queue, idempotencyKey)
  → 宿主：input/admitted 落盘 → 确认 202
  → 内核：Idle → turn/start → Claim
       ├─ 安全边界：晋升 steer 批次 / 空闲时晋升 1 条 queue → user/message(append)
       └─ 控制型输入（mode.set / compact / revert）直接应用 policy/set 或进入 Compact
  → Assemble：折叠 surface → 模型视图；渲染 system 节点；冻结 route/effort
       → 计算 requestHash；写 request/header（initial|resume|change|series）、request/context
       → 追加 system/message 增量（只追加，不改头部）
  → Think：effect/intent(LLMCall) → EHABI llm.call → Adapter 读 SSE → $/stream 分片
       → BlockAssembler 组装 → 提交 assistant/message（含紧凑流与 usage）或 assistant/attempt
  → Act（若有 tool-call）：
       tool/call 逐条落盘 → tools.analyze（Schema 校验/归一化 + 资源提取）→ 规则求值
       → 需问则 permission.ask（宿主审批对 + UI）→ 签发能力令牌
       → 宿主二次校验 → 沙箱执行 → 结果外置 → tool/result 落盘
       → effect/outcome 记录（每个工具 effect 一条 intent + 一条 outcome）
  → Settle：还有欠账（工具结果欠下一次请求 / 边界后到达的 steer）→ 下一 step；
            否则有 queue → 晋升 1 条；否则压缩压力 → Compact；否则 Finish
  → Finish：turn/end(reason) → 回到 Idle
```

### 1.6 术语

| 术语 | 定义 |
| :--- | :--- |
| Turn | 一次输入被认领前开启，到没有待办（模型请求与工具结果都不欠）时关闭；可以零个 Step。 |
| Step | 一次模型请求 + 它请求的工具批次；`(turn, step)` 单调编号。 |
| 安全边界（Safe Step Boundary） | 当前工具批次全部结算之后、下一次模型请求之前。steer 在此交付；模式切换、压缩等控制项也在此生效。 |
| 空闲边界（Idle Boundary） | 会话没有待办工作、即将回到 Idle 时；queue 在此逐条交付。 |
| Surface | 日志中会产生模型可见消息的事件子集，按 `surfaceOp`（`append` 或 `replace`）折叠出的有序节点列表。 |
| 模型视图（Model View） | 由 surface 经 `projectionVersion` 投影、再由 Adapter 序列化出的请求内容，是日志的纯函数。 |
| 请求系列（Request Series） | 前缀同源的请求集合；`request/header` 的 `startsSeries` 标记分界；跨系列缓存按冷启动计账。 |
| Effect | 内核向宿主发出的、词汇表内的能力请求；每个 Effect 有 intent/outcome journal。 |
| Handler 绑定 | Real / DryRun / Replay 三种 Effect 端点实现，按会话选定，内核无感知。 |
| 预设（Preset） | `Plan` / `Build` 等策略包：工具集合、权限规则、模型路由、预算；不是循环状态。 |
| Plan / Build | 预设名，影响 Assemble（工具声明）与 Act（能力与权限），切换只在安全边界生效并开启新请求系列。 |
| 能力令牌（Capability Token） | 内核签发、宿主校验的一次性结构化凭证（见 §3.2）。 |

### 1.7 模式总览

| 模式 | LLM 调用 | 只读类 Effect（读文件/检索/LSP） | 外部或变更类 Effect（写文件/Shell/网络/快照） | 审批 | outcome 标记 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| Real | 真实调用并记录原始流 | 真实执行 | 真实执行（沙箱 + 能力令牌） | 按规则真实询问，fail-closed | `ok` / `error` / `cancelled` |
| DryRun（干跑审批） | 默认真实调用（可指定 fixture） | 真实执行（不产生写入） | **不执行**：返回 `simulated` 结果（patch 预览、命令行、目标路径、`would_allow / would_ask / would_deny`），循环继续 | 求值但不弹窗，结果只记录 | `simulated` |
| Replay | 按 `requestHash` 回放录制的流；哈希不匹配 → `REPLAY_MISMATCH` 硬失败 | 返回录制结果，不触达 OS | 返回录制结果，不执行 | 返回录制的审批结果 | `replayed` |

三模式共用同一内核二进制与同一状态机；差异只在宿主 EHABI 端点（§3.7）。

### 1.8 核心数据类型（M0 冻结，内核与宿主共用）

```ts
type SessionId = string; type SessionSeq = number; type InputId = string;
type EffectId = string;  type CallId = string;      // 全部为不透明字符串
type JsonValue = null | boolean | number | string | JsonValue[] | { [k: string]: JsonValue };

type ContentBlock =
  | { type: 'text'; text: string }
  | { type: 'reasoning'; thinking: string }
  | { type: 'tool-call'; id: CallId; name: string; argumentsRaw: string };  // 原始 JSON 字符串

interface MessageBase { id: string; role: 'system' | 'user' | 'assistant'; content: ContentBlock[]; }
interface SystemMessage extends MessageBase {
  role: 'system';
  source: { kind: 'system-prompt'; sections: { name: string; text: string }[] };
}
interface UserMessage extends MessageBase { role: 'user'; source: MessageSource; }
interface AssistantMessage extends MessageBase {
  role: 'assistant'; provider: string; model: string;
  replayState?: ReplayEnvelope;             // Adapter 私有，内核不解释
}
interface ToolResultMessage { role: 'tool-result'; toolCallId: CallId; content: ContentBlock[]; isError?: boolean; }
type Message = SystemMessage | UserMessage | AssistantMessage | ToolResultMessage;
type MessageSource = {
  kind: 'user' | 'steer' | 'queue' | 'inject' | 'runtime-context' | 'policy-notice' | 'job-notice';
  inputId?: InputId;
};

interface ToolSchema { name: string; description: string; parameters: JsonValue; }   // JSON Schema 子集
interface LlmCallConfig {
  provider: string; model: string;
  thinkingMode: 'off' | 'on' | 'auto'; effort?: string;
  temperature?: number; topP?: number; maxOutputTokens?: number; stop?: string[];
}
interface PreparedCall {
  config: LlmCallConfig; messages: Message[]; tools: ToolSchema[];
  continuationOf?: EffectId; replayPolicy: 'normal' | 'strip-reasoning';
  requestHash: string;
}
interface SessionGrant { grantId: string; sessionId: SessionId; workspaceRoots: string[]; }

interface EffectIntentRecovery {           // 仅需要对账的 Effect 填写
  files?: { path: string; beforeHash: string; afterHash: string }[];   // 绝对路径 + sha256
  snapshotId?: string; jobId?: string;
}
```

- **ID 生成方**：`sessionId`、`inputId`、`approvalId`、`jobId`、`ruleId` 由宿主生成 ULID；`effectId` 由内核生成 ULID；`callId` 由供应商给出，`(turn, step, callId)` 在会话内唯一，同一 assistant message 内出现重复 `callId` 视为协议错误；`turn`、`step` 由内核维护，`turn ≥ 1`，`step` 在每个 turn 内从 1 递增。
- **canonicalJson**：内核与宿主共用的字节级规范（RFC 8785 JCS 子集）：对象键按 UTF-16 码元排序；无多余空白；数字取最短可往返形式，拒绝 NaN/Infinity；字符串不做 Unicode 归一化，按原码点 UTF-8 编码，拒绝孤立代理项（lone surrogates）；禁止 `undefined`。`protocol/events/canonical/` 保存黄金向量。`requestHash = sha256(canonicalJson({header, messages, adapterVersion, projectionVersion}))`。
- **错误码分层**：JSON-RPC 传输错误（`-32xxx`）；EHABI 领域错误 `CAPABILITY_DENIED`、`CAPABILITY_UNKNOWN`、`PROTOCOL_VIOLATION`、`REPLAY_MISMATCH`、`TIMEOUT`、`STALE_READ`、`JOB_LIMIT`、`MCP_UNAVAILABLE`；`LlmFailure.code`（§4.1）；工具结果 `ToolOutcomeClass`（§3.5）与工具码（`NOT_UNIQUE_MATCH`、`STALE_READ`、`NOT_FOUND` 等）。新增错误码必须先登记到 `protocol/` 错误目录并附触发测试。

---


## 2. 会话事实源：事件日志、投影与持久化

### 2.1 事件目录（v0，可加不可删；核心事件语义不可改）

所有事件为无损 JSON，同一 `sessionId` 内 `seq` 从 0 连续递增；`time` 仅供审计，**绝不进入模型输入**。只有标记 `ignorable: true` 的信息性事件可被旧读者跳过；遇到不认识的必需事件必须拒绝重建（防静默丢状态）。

| 事件 `type` | 类别 | 关键负载 | 备注 |
| :--- | :--- | :--- | :--- |
| `turn/start` / `turn/end` | 边界 | `{turn}` / `{turn, reason}`；reason ∈ completed·cancelled·budget·error·interrupted·empty | 恢复/取消均追写 `turn/end` |
| `step/start` / `step/end` | 边界 | `{turn, step}` | |
| `input/admitted` | Inbox | `{inputId, delivery, kind, source, idempotencyKey, content}` | log-only；在 HTTP 确认前落盘 |
| `input/cancelled` | Inbox | `{inputId, reason}` | log-only |
| `user/message` | Surface | `{content, source, inputId?, delivery?}`；source.kind ∈ user·steer·queue·inject·runtime-context·policy-notice·job-notice | append（`job-notice` 只由 Inbox 的 system 输入晋升） |
| `system/message` | Surface | `{message, source, reset?}`；system prompt 按命名节增量追加 | 头部节点只允许在压缩重建时 reset |
| `assistant/message` | Surface | `{message, stream: AssistantStreamRecord[], usage?, interrupted?}` | 内嵌紧凑时间流与 Adapter 私有 `replayState` |
| `assistant/attempt` | 日志 | `{stream, failure?}` | 失败/重试/取消/流错误但未产生模型面消息的尝试 |
| `tool/call` | 日志 | `{turn, step, callId, name, argumentsRaw}` | JSON 原文，执行前落盘 |
| `tool/result` | Surface | `{turn, step, callId, message, error?: {name, code, reason?}, meta?}` | 模型面结果；`error` 仅在 `isError` 时 |
| `tool/args-normalized` | 日志 | `{callId, removedPaths[]}` | 参数归一化审计 |
| `compaction/summary` | Surface（replace） | `{summary, replacedSeqs, sourceEventSeqs, strategy}` | 通过 `surfaceOp.replace` 遮罩一段区间 |
| `request/header` | 日志 | `{header: {config, tools, adapterVersion, projectionVersion, profileVersion}, reason: initial·resume·change·series, startsSeries?, changeReason?: route·tools·policy·repair·resume}` | 完整快照；请求的唯一信封来源；`changeReason` 记录变更归因 |
| `request/context` | 日志 | `{provider, model, contextWindow?, systemPromptUpdate?, adapterCapabilities}` | 路由元数据 |
| `request/dispatch` | 日志 | `{turn, step, attempt, seriesId, headerSeq, requestHash}` | 证明“当时发了什么” |
| `policy/set` | 日志 | `{key: preset·approval·route·workspace-roots, value}` | 日志是生效策略的权威；`workspace-roots` 仅来自用户显式 `add-dir` 控制输入 |
| `approval/asked` / `approval/decided` | 日志 | `{approvalId, callId?, toolName, reason?}` / `{approvalId, outcome, savedRule?}` | 宿主写入；不进模型对话；`savedRule` 仅 Allow always 且校验通过时出现 |
| `permission/rule-added` / `permission/rule-removed` | 策略 | `{ruleId, action, resource, sourceApprovalId?, scope: 'project', createdAt}` / `{ruleId}` | log-only；保存审批产生的项目级 allow pattern，kernel 与宿主都从日志折叠 |
| `fs/observed` | 工具 | `{path, contentHash, size, mtimeNs, callId}` | log-only；read-before-edit 的新鲜度依据 |
| `question/asked` / `question/answered` | 日志 | AskUser 的问答对 | 可选层 |
| `effect/intent` | Journal | `{effectId, kind, callId?, argsHash, capability?, recovery?, mode}` | 派发前落盘；元 Effect 无 `capability`；`recovery` 存 FsWrite 逐文件哈希、snapshotId、jobId |
| `effect/outcome` | Journal | `{effectId, status, resultRef?, error?, durationMs?}`；status ∈ ok·error·cancelled·simulated·replayed·not_applied·unknown | 每个 intent 恰好一个 outcome（恢复时补 `unknown` 或 `not_applied`） |
| `snapshot/created` | 快照 | `{snapshotId, turn, step, phase: pre·post, repoOid}` | |
| `revert/staged` / `revert/committed` / `revert/cancelled` | 快照 | `{targetSeq, snapshotId}` 等 | committed 后投影忽略 `targetSeq` 之后的对话 |
| `loop/tripped` | 策略 | `{rule, detail, action}` | 见 §3.5 |
| `job/started` / `job/exited` / `job/killed` | 任务 | `{jobId, callId, kind: shell·pty, command?, workdir?}` / `{jobId, exitCode?, signal?, outputBlob?, reason?}` / `{jobId, reason}` | log-only；后台任务与 PTY 生命周期（§5.9） |
| `session/end-seed` | 会话 | `{inherited?: true}` | fork 子会话的继承边界（M6 子代理使用） |

**Surface 事件类型**（必须有 `surfaceOp`）：`system/message`、`user/message`、`assistant/message`、`tool/result`、`compaction/summary`。其余类型禁止携带 `surfaceOp`。

### 2.2 Surface 折叠与投影算法

```text
foldSurface(events, projections):
  nodes = []
  for e in events where e 是 surface 事件:
    append:   nodes.push(e.seq)
    replace:  校验 startSeq/endSeq 是当前 nodes 的完整连续区间，且 sourceEventSeqs 覆盖被遮罩节点
              用 e.seq 替换该区间
  记录 replaceGeneration / contentGeneration（replace 与投影改写时递增）

deriveModelMessages(log):
  surface = foldSurface(log)            # 当前模型可见节点序列
  messages = [render(surface node) 并应用已注册的纯 message projection]
  再依次交给 Adapter 序列化（provider 协议）——Adapter 只拿到规范化 IR，不做状态决策

humanTranscript(log) = 仅按 append 来源折叠（保留被压缩遮罩的原文）
```

规则：

1. **Model-visible means logged**：任何要进入模型请求的内容，必须先有对应 surface 事件；运行时上下文快照（审批策略变化、模式切换说明）作为 `user/message(source.kind=runtime-context|policy-notice)` 追加在保留历史之后，**不改写头部 system 节点**。
2. **请求单一来源**：`EpochHeader = {config(provider/model/effort/采样), tools(有序、规范化序列化), adapterVersion, projectionVersion}`。完整快照只在 `initial / resume / change / series` 时写；后续步骤继承最近快照。
3. **请求系列**：以下任一发生则 `startsSeries: true` 并递增 `seriesId`：provider/model/effort 或工具集合变化、surface replace（压缩等）、revert committed、resume。系列切换 = 缓存冷启动，必须记入成本归因。
4. **requestHash**：`sha256(canonicalJson({header, messages, adapterVersion, projectionVersion}))`，在派发前写入 `request/dispatch`；Replay 用它作 fixture 键与一致性校验；同哈希重放结果必须逐块一致。
5. **投影确定性**：折叠与投影是纯函数；`projectionVersion` 变更必须登记迁移，并在 Replay 中按录制版本执行（保留旧版投影器或拒绝重放）。

### 2.3 日志不变量

- L1：`seq` 连续、单调；同一日志只允许单写者（会话锁）。
- L2：日志只追加；修正历史只能通过 `replace` / `revert` 的投影语义，不能改旧事件。
- L3：模型可见 ⇒ 已记录；请求是日志 + 固定版本的纯函数。
- L4：`tool/call` 先于执行、`effect/intent` 先于派发；每个 intent 最终恰有一个 outcome（恢复时补 `unknown`）。
- L5：审批对（asked/decided）原子成对；`allowed-once` 是唯一授权；`never` 策略不派发 answerer。
- L6：未知必需事件拒绝重建；`ignorable` 仅用于不影响任何投影的信息性事件。
- L7：时间、随机数、环境变量、宿主内部路径不得作为 system 或运行时上下文进入模型视图（只能作为审计字段或工具结果内容）。

### 2.4 SQLite 存储与崩溃一致性

```sql
session(id TEXT PK, format_version INT, header_json TEXT, workspace_roots_json TEXT,
        parent_id TEXT, created_at INT, updated_at INT);
event(session_id TEXT, seq INT, type TEXT, time INT, payload_json TEXT, ignorable INT DEFAULT 0,
      surface_op_json TEXT, source_event_seqs_json TEXT, PRIMARY KEY(session_id, seq));
input(session_id TEXT, input_id TEXT PK, delivery TEXT, kind TEXT, idempotency_key TEXT,
      content_json TEXT, status TEXT, admitted_at INT, admitted_seq INT, promoted_seq INT, reason TEXT,
      UNIQUE(session_id, idempotency_key));
blob(hash TEXT PK, size INT, kind TEXT, created_at INT);           -- 字节存内容寻址文件
snapshot(id TEXT PK, session_id TEXT, turn INT, step INT, phase TEXT, repo_oid TEXT);
revert(session_id TEXT, target_seq INT, snapshot_id TEXT, status TEXT, PRIMARY KEY(session_id, target_seq));
job(job_id TEXT PK, session_id TEXT, call_id TEXT, kind TEXT, pid INT, pgid INT, status TEXT,
    started_at INT, ended_at INT, exit_code INT, output_blob TEXT);
```

- 触发器保证 `event` 只允许 INSERT；导出 JSONL 与 vN→vN+1 迁移链（参照 DSH 的 generation/迁移思路）。
- SQLite：WAL，`synchronous=FULL`；**flush 屏障**：每次 `llm.call` 派发前、每次工具批次派发前、`effect/intent` 落盘后、`turn/end` 后调用 `fsync`。`effect/outcome` 与对应 `tool/result` 同一事务提交。
- Blob：大输出、原始 SSE 归档（可选）、附件按 sha256 内容寻址写入 `blobs/`；事件只存引用。

**崩溃恢复算法**（宿主在 `Idle` 前执行，结果追加到日志）：

1. 取会话写锁，加载日志并做格式校验/迁移；重建 surface 与投影缓存。
2. 若最后一个 turn 未关闭：补 `turn/end {reason: 'interrupted'}`。
3. 扫描无 outcome 的 `effect/intent`，按 §3.3 对账表只写 outcome 与通知，**不自动派发任何新 effect**：只读/可重放类记 `unknown`；`FsWrite` 按 `intent.recovery.files[]` 逐文件比对哈希，匹配 `afterHash` 记 `ok`，匹配 `beforeHash` 记 `not_applied`，其余记 `unknown` 并通知冲突；`ShellExec`、`NetFetch`、`LLMCall` 记 `unknown`；结果通知在下一个安全边界作为 `runtime-context` 注入。
4. 运行中的 job（`job/started` 无对应 `job/exited`）：标 `unknown`，宿主尝试终止记录的 pgid，追加 `job/exited {reason: 'host_restart'}`，并入队一条 `job-notice` 输入。
5. 未决 `approval/asked` 补 `approval/decided {outcome: 'cancelled'}`；未决 `input` 保持 `admitted`。
6. 不自动晋升 queue；steer 仅在下一个安全边界按常规规则交付；`job-notice` 作为 system 输入按安全边界交付。内核进程重新拉起并完成 `ehabi.initialize` 后从日志恢复至 `Idle`。

### 2.5 输入队列与交付语义（OpenCode 借鉴）

- `input/admitted` 必须先于 HTTP 202；`UNIQUE(session_id, idempotency_key)` 保证重连重发幂等。
- 两种交付：`steer`（默认）在当前工具批次结算后的**安全边界**交付，可在一轮内多次插入；`queue` 只在会话即将空闲时逐条交付一条，交付后重新评估 continuation。一批 steer 只重置一次步数额度。
- 控制型输入（`kind: control`：`mode.set`、`approval.set`、`compact`、`revert.stage|commit|cancel`、`route.set`）与提示词同队列有序，在安全边界应用；`compact`/`revert` 是屏障项：steer 在它们之前停止交付，避免跨越压缩/回滚边界。
- 晋升是原子事务：`append user/message(surfaceOp=append, sourceEventSeqs=[admittedSeq])` + 更新 input 状态；EHABI `inbox.claim` 只做只读选取（可带 ≤30s long-poll），内核随后 `log.append` 的 `user/message` 携带 `inputId` 时由宿主在同一事务把 input 标为 `promoted` 并写 `promoted_seq`。恢复只依赖日志中的输入/prompt/attempt/tool 状态，不存在“持久 drain”实体。
- 取消输入：`input/cancelled`；已晋升的则由中断路径处理（§3.4）。

### 2.6 审计、保留与脱敏

- 原始 SSE（可选）、推理内容、审批结果、耗时、缓存命中都在日志或 blob。导出前按密钥模式（`*_KEY`, `*_TOKEN`, `*_SECRET`, `password=`）与路径正则脱敏；原文仅本地保留。
- 日志默认本地保留策略可配（按会话/大小上限归档压缩）；导出 JSONL 可重放。
- 审计视图（原始日志 + 流）与模型视图（投影）分离；人类会话视图是第三种投影（append 原文，不经压缩遮罩）。

---

## 3. 效应内核（Blood）

### 3.1 Effect 契约（闭合词汇表，v0）

内核**只能**发起以下 Effect；未知 kind 由宿主拒绝并记 `CAPABILITY_UNKNOWN`。Effect 分两类。**能力类 Effect** 必须携带一次性能力令牌（§3.2）。**元 Effect**（`AskPermission`、`AskUser`、`Blob`、`ClockNow`、`Random`）不带能力令牌，只携带 `sessionGrantId`、`turn`、`step`、`effectId`，同样成对记 intent/outcome。`log.append` 与 `tools.analyze` 是宿主服务调用，不属于两类 Effect。结果统一为 `Result<T, StructuredError>`。

| Effect kind | 类别 | 操作 | 入参要点 | 结果 | 崩溃/重试策略（§3.3） |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `LLMCall` | 能力 | 单次供应商尝试（含续写标记） | `PreparedCall`：request/header、模型视图、continuation?、replay 策略 | `Stream<StreamChunk>` + terminal finish+usage | 记 `unknown`；不自动重派 |
| `FsRead` | 能力 | `read` / `glob` / `grep` / `stat` | 路径或本会话 blobId、行范围、模式、上限 | 结构化内容或句柄（大输出已外置） | 记 `unknown`；不自动重派 |
| `FsWrite` | 能力 | `edit` / `write` / `patch` | 原子补丁 + 逐文件 `beforeHash`/`afterHash`（写入 `effect/intent.recovery.files[]`）、路径集合 | 变更路径、diff 元数据、快照引用、新内容哈希 | 对账：`afterHash`→`ok`，`beforeHash`→`not_applied`，其余 `unknown` |
| `ShellExec` | 能力 | 前台命令 / 后台任务 / PTY | argv 或命令串、workdir、超时、沙箱档、`background?`、`pty?` | 退出码/句柄；后台返回 `jobId`（§5.9） | **at-most-once**；`unknown` 不自动重试 |
| `NetFetch` | 能力 | HTTP(S) GET 抓取 | URL、格式、超时、出网策略 | 内容句柄 | 按外部变更类处理：`unknown`，不自动重派 |
| `LspQuery` | 能力 | definition / references / symbols / diagnostics | 文件、位置、能力 | 结构化列表（截断） | 记 `unknown`；不自动重派 |
| `AskPermission` | 元 | 单次动作审批 | callId、工具名、资源、原因 | `allowed-once` \| `rejected` \| `cancelled` \| `unavailable`（+ 可选 `savedRule`） | 可重问；关闭时取消 |
| `AskUser` | 元 | 交互式提问 | 问题列表与选项 | 回答或取消 | 可重问 |
| `Snapshot` | 能力 | create / restore | 步前后快照、回滚路径集 | snapshotId / 恢复结果 | 幂等（按 id） |
| `Blob` | 元 | put / get | 内容寻址（仅本会话命名空间） | 句柄 / 字节引用 | 幂等 |
| `ClockNow` / `Random` | 元 | 取值 | 无 / 字节数 | 值（入日志） | Replay 用录制值 |

内核不包含 `TraceLog` 作为业务 Effect：日志是内核的 `log.append` 输出服务（非能力），但每次业务 Effect 仍成对记 intent/outcome。

### 3.2 能力令牌与策略求值

```ts
interface CapabilityToken {
  capId: string;            // ULID，一次性
  sessionId: string; turn: number; step: number; callId?: string;
  effectKind: EffectKind;   // 与请求必须一致
  ops: string[];            // 允许的操作子集，如 ['edit']
  resources: string[];      // 规范化后的目标（绝对路径/URL/命令摘要）
  write: boolean;           // 只读/读写裁剪
  preset: 'plan' | 'build' | ...;
  policyDigest: string;     // 内核求值时刻的策略快照哈希
  issuedAt: number; expiresAt: number;
}
```

- **内核**：纯函数 `decide(effectRequest, policySnapshot)` 按下方“权限求值顺序”输出 `allow | ask | deny`。`ask` 先发 `AskPermission`（元 Effect，此时尚未签发任何能力令牌）；仅当结果为 `allowed-once` 时，内核为该次动作封缄一次性能力令牌，再写 `effect/intent` 并派发；`deny`、`rejected`、`cancelled`、`unavailable` 均不派发。令牌不含 OS 资源句柄；它是“这一次动作”的绑定凭证（通道信任 + 审计绑定，不是零信任签名）。
- **宿主**：从日志独立折叠 `policy/set` 与 `permission/rule-added|removed` 得到策略快照（与内核共用 `protocol/events` 的 fold 测试向量；`policyDigest = sha256(canonicalJson(折叠后的策略快照))`），只做**机械校验**，不重新求值规则匹配：令牌字段与请求一致（kind/ops/resources/write/capId 未用过且未过期、`policyDigest` 等于宿主折叠结果）、资源做第二次路径规范化与根边界/敏感目录拒绝、按预设取沙箱档。任一不符 → `CAPABILITY_DENIED`，记 `effect/outcome(error)`，内核把拒绝渲染成 `tool/result(isError)`。

**权限求值顺序（唯一权威表，内核求值）：**

1. **硬 guards**，不可被任何规则、预设、保存规则或硬策略放宽：目标在 `workspaceRoots` 之外（根的扩展只经用户显式 `add-dir` 控制输入写 `policy/set`，不接受规则放宽）；敏感目录硬拒绝（§5.5）；`Plan` 预设下的写类与 `ShellExec`；`FsWrite` 未满足 read-before-edit（§5.1）。命中 → `deny`。
2. **配置规则**：base（内置）→ 全局 → 预设/agent 追加，后匹配者胜；`*`/`?` 整值通配；未匹配默认 `ask`。一个操作涉及多个资源时，任一 `deny` 即 `deny`，否则任一 `ask` 即 `ask`，否则 `allow`。
3. 第 2 步结果为 `deny` → `deny`；为 `allow` → 进入第 5 步。
4. 第 2 步结果为 `ask` 时，查项目级保存规则（`permission/rule-added`）：命中同 `action + resource` 的 allow pattern → `allow`，否则保持 `ask`。保存规则永远不能覆盖第 2 步的显式 `deny`、第 1 步 guards 或第 5 步硬策略。
5. **硬策略 `policies`**：只可把 `allow`/`ask` 降为 `deny`，永不放宽。最终输出 `allow | ask | deny`。

- **规则与保存规则（OpenCode 借鉴）**：规则为 `{action, resource, effect: allow|ask|deny}`。`Allow always` 的 `savedRule` 只能取工具对该调用的建议 pattern，且受 §5.4 的宽度约束（shell 禁裸 `*`，edit/write/patch 必须是工作区内具体路径或 glob，读取类 `*` 需二次确认）；保存与删除分别写 `permission/rule-added` / `permission/rule-removed`。配置中的 `deny` 永不被保存规则覆盖。
- **默认 Base 规则**：`read/glob/grep/lsp` 工作区内 allow（`*.env`、`*.env.*` 为 ask，`*.env.example` allow）；`edit/write/patch` 工作区内 allow（工作区外由第 1 步硬 guard 处理）；`shell` ask；`webfetch/websearch` ask；`question` allow；MCP 工具 `<server>_<tool>` 默认 ask（§5.10）；未列出的 action 默认 ask。
- **预设**：`Plan` = 只读工具（read/glob/grep/lsp）；`edit/write/patch/shell` 由第 1 步 hard guard 强制 deny（不依赖可被覆盖的规则）；`Build` = 全工具按上述规则。预设切换写 `policy/set`，只在安全边界生效；因工具声明变化，下一请求 `startsSeries`（冷启动计账）。
- **Shell 扫描器**：仅用于规则匹配与目录推断（解析 bash/zsh/sh/pwsh 的子命令、`cd`、重定向、动态求值保守处理）；**不是安全边界**，解析不清的命令按 ask/deny 处理，隔离由沙箱负责。

### 3.3 Effect Journal：intent / outcome 与崩溃对账

- 派发前：`effect/intent {effectId, kind, callId?, argsHash, capability?, recovery?, mode}` 落盘 + fsync；元 Effect 不写 `capability`。`recovery` 携带对账所需数据（FsWrite 逐文件 `beforeHash`/`afterHash`、snapshotId、jobId）。
- 结算后：`effect/outcome {effectId, status, resultRef?, error?, durationMs?}`。同事务规则：`LLMCall` 与 `assistant/message` 或 `assistant/attempt`；能力类工具与对应 `tool/result`；`AskPermission` 与 `approval/asked|decided`；后台命令启动与 `job/started`。
- 取消：内核收到 `$/cancelRequest` → 对每个在途 effect 发 `$/cancelRequest(effectId)` → 宿主中止/杀进程组 → 作为 `status: cancelled` 的 outcome 记录（若宿主无法确认副作用是否已发生，则 `unknown`）。
- 恢复只对账，不自动派发任何新 effect（新 effect 只能由下一 step 的模型或用户重新发起，经正常规则、审批与令牌流程）：

| kind | 无 outcome 时的处理 |
| :--- | :--- |
| `FsRead`、`LspQuery`、`Blob.get` | 记 `unknown`；需要时由下一 step 重新发起 |
| `LLMCall` | 记 `unknown`（可能已计费）；由下一 step 以新 `effectId` 重新请求并记新 attempt |
| `FsWrite` | 读 `intent.recovery.files[]` 逐文件比对当前哈希：全部 == `afterHash` → 补记 `ok`；全部 == `beforeHash` → 记 `not_applied`；其余记 `unknown` 并通知冲突 |
| `ShellExec` | 记 `unknown`，追加运行时通知（“上一轮命令可能已执行”）；绝不自动重试；若存在步前快照则提示可回滚 |
| `NetFetch` | 记 `unknown`；不自动重派（可能已触达外部） |
| `AskPermission` / `AskUser` | 当前请求记 `cancelled`，无需恢复 |
| `Snapshot` / `Blob.put` | 幂等，按 id/哈希对账 |
| `ClockNow` / `Random` | Replay 取录制值；Real 模式记 `unknown` 后由下一 step 重新取值（本身无副作用） |

### 3.4 状态机

**循环状态**（内核控制状态）：`Idle`、`Claim`、`Assemble`、`Think`、`Act`、`Settle`、`Compact`、`Recover`、`Finish`。
**不是循环状态**：`Plan` / `Build` 是预设（策略包）；`Approval` 是 `Act` 内的等待子状态（由 `AskPermission` 阻塞）；`Error` 是 `Recover` 的触发来源；`Finish` 是状态。

| # | 当前 | 触发 / Guard | 动作（Effect、日志） | 下一状态 |
| :- | :--- | :--- | :--- | :--- |
| T1 | `Idle` | Inbox 有可交付项（prompt 或控制项） | 写 `turn/start` | `Claim` |
| T2 | `Claim` | 无可交付项（竞态/空） | — | `Finish(empty)` |
| T3 | `Claim` | 可交付 prompt / steer 批次 / 1 条 queue | 应用排在前面的控制项（写 `policy/set` / `revert/*`）；prompt 晋升为 `user/message(append)`；软步数额度重置为 24（steer 批次只重置一次；硬上限 64 不重置）；写 `step/start` | `Assemble`（控制项为 `compact` → `Compact`） |
| T3b | `Claim` | 仅控制项、无可交付 prompt | 应用控制项（`policy/set` / `revert/*`）；`compact` 则进入压缩 | `Finish(completed)`（`compact` → `Compact`） |
| T4 | `Assemble` | 上下文压力 ≥ 阈值 | — | `Compact` |
| T5 | `Assemble` | — | 折叠 surface → 模型视图；追加 system 增量（append）；冻结路由/effort；写 `request/header`（initial/change/series）与 `request/context`；算 `requestHash` 写 `request/dispatch`；装配后再次校验请求（输入批次与 header 完整性） | `Think` |
| T6 | `Think` | 流结束且含 tool-call 块 | 提交 `assistant/message`（紧凑流 + usage + replayState）；step 保持打开 | `Act` |
| T7 | `Think` | 流结束且无 tool-call 块 | 提交 `assistant/message`；写 `step/end` | `Settle` |
| T8 | `Think` | 失败 / 超时 / 空响应 | 提交 `assistant/attempt`（不带出模型面消息） | `Recover` |
| T8b | `Think` | `finish=length` 截断 | 提交已交付前缀的 `assistant/message`（标 `finish=length`） | `Recover` |
| T9 | `Act` | 批次全部结算（含拒绝/取消/错误） | 逐条 `tool/call` 落盘 → `tools.analyze`（解析、受限 Schema 校验、归一化、资源提取；写 `tool/args-normalized`）→ `schema_error` 记错误结果，否则规则求值 → `AskPermission`（如需）→ 签发令牌 → 宿主校验 → 沙箱执行 → `tool/result` 落盘 + journal；缺失结果补合成错误结果；保持 call 顺序；写 `step/end` | `Settle` |
| T10 | `Act` | 客户端取消 | 取消在途 effect（杀进程组）；未开始的调用合成 `cancelled` 结果 | `Finish(cancelled)` |
| T11 | `Settle` | 工具结果欠下一次请求（无待交付用户输入） | 写 `step/start`（新 step） | `Assemble` |
| T11b | `Settle` | 安全边界后有 steer / queue 可交付 | — | `Claim` |
| T12 | `Settle` | 上下文压力 ≥ 阈值 | — | `Compact` |
| T13 | `Settle` | 预算耗尽 / `turn-stopping` / 无待办且无 queue | — | `Finish(completed \| budget)` |
| T14 | `Recover` | 可重试失败（瞬态、空响应）且未超预算 | 沿用同一装配与 ToolStep 重发 `LLMCall`（新 attempt，预算 +1；失败尝试记 `assistant/attempt`，成功提交 `assistant/message`） | `Think` |
| T15 | `Recover` | 剥离 replayState 的修复（`REASONING_REPLAY_REJECTED`） | 同 step：写新 `request/header(change, startsSeries: true, changeReason: repair)`，Adapter 在该请求中不回传推理条目/replayState（历史事件不改写），重新装配并重试一次 | `Assemble` |
| T16 | `Recover` | 截断续写（`finish=length`） | 关闭当前 step（`step/end`）；追加续写通知 `user/message(append, source=runtime-context)`；写 `step/start`，重装配 | `Assemble` |
| T17 | `Recover` | `CONTEXT_WINDOW_EXCEEDED` | — | `Compact` |
| T18 | `Recover` | 重试预算耗尽 / `AUTH` / 非推理类 `INVALID_REQUEST` / `CONTENT_FILTER` / 不可恢复 | 记录归一化失败原因 | `Finish(error)` |
| T19 | `Compact` | 摘要成功并写 `compaction/summary(replace)`（或机械截断兜底） | 标记下一请求 `startsSeries`；评估 continuation | `Assemble`（存在未关闭 step 且仍有欠账）或 `Finish(completed)` |
| T20 | `Finish` | 任意原因 `reason` | 若存在未关闭 step 先补 `step/end`；追加 `turn/end(reason)`；清空 turn 级临时状态 | `Idle` |
| T21 | 任意（含 `Think`/`Act`/`Recover`） | 客户端中断 | 取消在途 effect；提交 interrupted 的 `assistant/message(interrupted)` 或 `assistant/attempt`；不自动写 `turn/end`，交给 `Finish` | `Finish(cancelled)` |

**不变量（内核强制）：**

- SM1 任何 `agent` 决策（晋升、派发 effect、签发令牌、压缩、结束）只能由上述转移产生，插件不能注入转移。
- SM2 同一时刻一个 step 只有一个在途 `LLMCall`；同一批工具可并行派发但结果按 call 顺序记账。
- SM3 `startsSeries` 必须与 header 变化、surface replace、revert 一一对应，否则拒绝写日志。
- SM4 取消可在任意状态到达：所有在途 effect 都被追踪并在 `turn/end(cancelled)` 前结算或标 `unknown`。
- SM5 状态机用 Blood 的模型检查/属性测试覆盖全部转移与不变量（闸门 G1 检查项），并用状态转移测试向量对宿主侧恢复逻辑交叉验证。

### 3.5 防死循环策略（Anti-Doom-Loop，内核不可覆写）

**1) 结果归一化（工具边界）**：工具退出码/异常映射为结构化结果，不把“命令语义失败”当系统错误：

```ts
type ToolOutcomeClass = 'ok' | 'empty' | 'denied' | 'user_error' | 'system_error' | 'transient' | 'schema_error' | 'policy_blocked';
```

- `grep`/`rg` 退出码 1（无匹配）→ `empty`（模型可见“无匹配”正常结果，不计失败重试）。
- 权限拒绝 → `policy_blocked` / `denied`；参数 Schema 校验失败 → `schema_error`；超时/沙箱系统错 → 视分类 `transient` 或 `system_error`。

**2) 失败签名（signature）**：`sha256(toolName + canonical(归一化参数) + outcomeClass + code + 归一化消息)`；归一化消息去掉绝对路径前缀、时间戳、临时目录、随机哈希/ID。

**3) 检测规则（全部由内核判定并写 `loop/tripped`）：**

| 规则 | 阈值（默认，可配置但受硬上限约束） | 触发动作 |
| :--- | :--- | :--- |
| 相同调用重复 | 相同 signature 连续 ≥ 2 次 | L1：拒绝第 3 次并注入“无进展”运行时通知（user/message policy-notice），要求换策略/汇报 |
| 相同失败重复 | 相同失败 signature 累计 ≥ 3 次 | L2：暂停并 `AskUser`（继续/换方案/中止） |
| 无进展窗口 | 连续 6 个 step 工作区与测试结果均无进展标记 | L2 |
| 步数预算 | 每 24 步软额度触发一次检查点提示并续跑（不终止回合）；每 turn 硬上限 64，不随 steer 重置 | 检查点写 policy-notice；硬上限 L3：`Finish(budget)` |
| Token 预算 | 默认关闭；通过 `ruyi.json` 的 `turnTokenBudget` 开启（受 200000 硬上限约束） | L3 |
| 重试预算 | 每个失败码最多 2 次尝试；瞬态退避 + 抖动，总尝试 ≤ 5 | 按 §4.6 终止 |
| 时间预算 | 默认关闭；通过 `ruyi.json` 的 `turnTimeBudgetMs` 开启（受 600000ms 硬上限约束） | L3 |

**4) 进展标记**：成功 `FsWrite` 且内容有变、测试/构建退出码由非零转零、`tool/result` 为首个新成功结果、用户新 steer 晋升——均重置“无进展”计数；每 24 步检查点刷新软额度并写 policy-notice，steer 批次晋升同样重置软额度，硬上限 64 不重置（OpenCode 语义）。
**5) 取消/中止语义**：L3 触发时若工具在途先取消并等结算，再 `Finish(budget)`；L1/L2 的注入消息作为 append-only 通知进入下一 step，不篡改历史。硬上限（步数 64、每失败码重试 2 次、单 step 总尝试 5 次、每会话后台任务 4 个）不能被配置、插件或 steer 放宽。

### 3.6 Plan / Build 预设与切换

- 预设 = `{tools, permissions(追加规则), route, budgets, sandboxProfile}`；由内核 Policy 引擎求值。
- 切换入口：TUI 切换键、`/plan`、`/build` 或 `policy/set` 控制输入；只允许在安全边界生效。切换时：写 `policy/set`；在下一个 `Assemble` 重新计算工具声明与系统节；因工具集合变化写 `request/header(change, startsSeries: true)`；在历史尾部追加 `user/message(source.kind=policy-notice)` 说明切换。旧系列之后的请求全部按冷启动计账。
- 禁止在 `Think`/`Act` 中途切换（不改变在途请求与工具批次的策略）；中断或结束当前 turn 后才能切。

### 3.7 三模式 Handler 规格

内核不感知模式；宿主在会话启动时选择 EHABI 端点实现并记录到会话元数据（及每条 `effect/intent.mode`）。

- **Real**：正常实现（§3.1、§5）。
- **DryRun（干跑审批）**：
  - `LLMCall`：真实调用（也可由评测配置为 fixture）；照常记录。
  - `FsRead` / `LspQuery`：真实执行（只读）。
  - `FsWrite` / `ShellExec` / `NetFetch` / `Snapshot(create)`：不执行。返回 `simulated` 结果，包含渲染后的预览（patch diff、规范化 argv、目标路径、审批求值 `would_allow/would_ask/would_deny`、路径收口结论）；循环继续，模型可据模拟结果继续推演。
  - `AskPermission`：不弹窗，按策略求值返回 `simulated(decision)`；不签发可执行令牌。
  - 所有 outcome 记 `simulated`；不产生文件/进程/网络副作用。
- **Replay**：
  - 以日志/夹具中的 `requestHash` 查找录制的 `LLMCall` 流并逐块回放（含 usage 与 finish）；哈希不匹配或缺失 → 内核收到 `REPLAY_MISMATCH` 终止并报错，不静默继续。
  - `FsRead`/`FsWrite`/`ShellExec`/`NetFetch`/`LspQuery`/`AskPermission`/`AskUser`/`Snapshot`：返回录制 outcome，不触达 OS；`ClockNow`/`Random` 返回录制值。
  - 工具参数校验、策略求值、审批结果、投影照常运行——回放验证的是“同一日志→同一决策、同一请求哈希”。投影器/Adapter 版本与录制不一致时，只允许使用保留的旧投影器或拒绝该 fixture。
  - fixture 由一次 Real/DryRun 轨迹导出：日志 + 用到的 blob + 原始流归档。

---

## 4. DeepSeek 适配层

Adapter 是内核与供应商之间的唯一翻译层；内核只认统一 IR 与能力描述符。

### 4.1 Adapter 契约

```ts
interface AdapterCapabilities {
  reasoningReplay: boolean;                 // 支持回传推理条目/replayState
  cacheAccounting: boolean;                 // usage 提供缓存命中拆分
  parallelToolCalls: boolean;
  thinkingModes: ('off' | 'on' | 'auto')[];
  systemPromptUpdate: 'in-history' | 'replace-only';
  toolUpdate: 'in-history' | 'addition-only' | 'none';
  replayState: boolean;                     // 支持 ReplayEnvelope
}

type ContentBlock =
  | { type: 'text'; text: string }
  | { type: 'reasoning'; thinking: string }
  | { type: 'tool-call'; id: CallId; name: string; argumentsRaw: string };  // 原始 JSON 字符串

type StreamChunk =
  | { type: 'block-start'; index: number; blockType: 'text' | 'reasoning' | 'tool-call' }
  | { type: 'text-delta'; index: number; text: string }
  | { type: 'reasoning-delta'; index: number; text: string }
  | { type: 'tool-call-delta'; index: number; id?: CallId; name?: string; argumentsDelta: string }
  | { type: 'block-end'; index: number; block: ContentBlock }   // 完整组装块（argumentsRaw 为字符串）
  | { type: 'usage'; usage: TokenUsage }
  | { type: 'finish'; reason: 'stop' | 'tool_calls' | 'length' | 'error' | 'aborted';
      failure?: LlmFailure; replayState?: ReplayEnvelope };
```

契约（借 DSH）：

- `usage` 必须在 `finish` 之前且之后不再有 chunk；`finish` 是终结块（成功可带 `replayState`）。
- 工具参数全程保持 raw JSON 字符串；流式片段用 `tool-call-delta(index)` 传，装配完的完整块由 `block-end` 给出。
- **一次 `llm.call` = 一次 provider attempt**：Adapter 内禁用库级重试；重试由内核 `Recover` 决策并开新 attempt、记 `assistant/attempt`。
- 失败两种通道：抛错（传输/协议）或流内 `finish(error)`（供应商 in-band）；统一归一成 `LlmFailure { code, message, status?, retryAfterMs?, requestId? }`。
- 流空闲超时在 Adapter 传输层有界（默认 5 分钟，watchdog 仅在等待 `next()` 时计时，超时映射 `TIMEOUT`）；调用方 abort 保持 `ABORTED`。
- 空完成归一为可重试 `EMPTY_RESPONSE`；上下文超限统一映射 `CONTEXT_WINDOW_EXCEEDED`（无论 HTTP 错误还是流内错误）。
- 所有供应商 HTTP 请求带稳定静态 `User-Agent`（无路径、会话 ID、用户信息、时间戳）。

`TokenUsage` 字段互斥（借 DSH，注意 DeepSeek 的 `prompt_tokens` 含缓存命中，Adapter 必须拆出）：

```ts
interface TokenUsage {
  inputTokens: number;        // 未缓存输入
  cacheReadTokens: number;    // 缓存命中
  cacheWriteTokens: number;
  outputTokens: number;
  reasoningTokens?: number;   // 已含在 outputTokens 中，仅信息
  totalTokens?: number;
}
```

`LlmFailure.code` 规范错误码（v0）：`TRANSPORT`、`TIMEOUT`、`RATE_LIMITED`、`AUTH`、`INVALID_REQUEST`、`REASONING_REPLAY_REJECTED`、`CONTEXT_WINDOW_EXCEEDED`、`EMPTY_RESPONSE`、`CONTENT_FILTER`、`ABORTED`、`REPLAY_MISMATCH`。

`ReplayEnvelope`（借 DSH）：`{ response: unknown, blocks?: unknown[] }`，Adapter 私有、无损 JSON；装配丢弃块时同步丢弃对应 `blocks` 条目；只有“当前注册到同一 Adapter 实例且历史 provider 与目标 provider 都归它管”时才交给 Adapter 回放；持久化内容仍是权威，无法使用的 replayState 降级为 provider-neutral 转换并打诊断，不失败。

`BlockAssembler`：按 `index` 维护块状态；校验 start/end 配对与索引合法性、`argumentsDelta` 可拼接、`block-end` 与累计内容一致（不一致走协议错误，不崩）；支持多工具调用并行交错；处理 `id` 晚到、arguments 分片为空、Unicode 转义、重复 id 等畸形输入（fuzz 覆盖）。

### 4.2 推理条目生命周期（Adapter 所有，内核不写规则）

- 推理内容作为 `reasoning` 内容块持久化在 `assistant/message`；带 `provider/model + replayState` 的来源元数据。
- 生命周期边界 = 请求系列边界（`startsSeries`）：同一系列内（例如工具调用闭环中的连续 step），Adapter 按当前 API 契约把推理条目/`replayState` 回传给模型；跨系列（新用户轮次、模型/模式切换、压缩 replace、revert）由 Adapter 决定丢弃或转换，不把供应商规则写进状态机。
- 400/协议拒绝的修复路径：Adapter 将错误归为 `REASONING_REPLAY_REJECTED`（或等价的 `INVALID_REQUEST` 子类）→ 内核 `Recover` 写新 `request/header(series, startsSeries: true, changeReason: 'repair')`；Adapter 在该次请求投影中不回传推理条目/replayState（不修改已落盘的历史事件），仅重试一次并记修复事件；仍失败按 `INVALID_REQUEST` 终止。
- 目标 API 版本与规则表放在 Adapter 的版本化配置里（`deepseek-api-profile`），随契约测试更新；文档只约束“规则归 Adapter + 边界可测”。

### 4.3 前缀缓存纪律（Prefix Cache Discipline）

1. **静态前缀不可变**：System Prompt 按节渲染；节更新作为新的 `system/message` 节点**追加在历史中**（in-history），绝不原地改头部文本；工具声明按固定目录顺序规范化序列化，**任何工具声明都不得包含时间戳、随机 ID、会话 ID、用户输入等动态值**（动态值只能出现在追加的消息节点里）。
2. **动态内容只追加**：运行时上下文快照（审批策略、模式说明）、注入提醒、续写提示全部 `append` 在保留历史之后；`system/message.reset` 只在压缩重建时使用。
3. **唯一允许的前缀破坏**：`compaction/summary`（surface replace）、revert 与 `request/header` 变化——必须设 `startsSeries` 并记录原因，进入成本归因。
4. **大输出在写入上下文的那一刻就外置**（§6.2），严禁“先发全文、下一轮再缩成摘要”。
5. **压缩摘要稳定**：摘要生成后作为独立 surface 节点复用，不每轮重写；压缩后第一个请求的指标标 `cold_start(reason=series)`。
6. **度量**：每次 `llm.call` 记 `cacheReadTokens / (inputTokens + cacheReadTokens + cacheWriteTokens)`；按 step、turn、系列汇总；`request/dispatch` 记 `seriesId` 与 `startsSeries` 归因。
7. **测试不变量**：同一系列内，相邻请求的规范化序列化内容（`canonicalJson` 后的 header 与 messages）必须满足：请求 n 的消息/工具序列是请求 n+1 的严格前缀（允许尾部新增）；replace/revert/header 变化后的首请求必须标新系列。DeepSeek 的分词与缓存分块由供应商决定，本地不设 tokenizer 断言；缓存命中只作经验信号，由 `cacheReadTokens` 验证（§7.3）。运行时可在 debug 模式校验并写 `prefix/violation`。

### 4.4 并行工具调用流式拼接与参数校验

- 供应商 SSE 的增量分片由 Adapter 归一为 `StreamChunk`，`BlockAssembler` 按 `index` 组装为闭合块；所有 `tool-call` 块落入同一条 `assistant/message`。
- 批次执行由内核 `Act` 调度（§5.3）：所有 call 先落 `tool/call`（原文 JSON）→ 经 `tools.analyze` 做 JSON Schema 校验与归一化 → 规则求值 → 审批 → 执行。**未通过校验的参数绝不执行**。
- Schema 策略：以声明的 JSON Schema 为准，先严格校验；`additionalProperties` 违例默认**剥离多余字段并记 `tool/args-normalized`**（不整批判死），缺失必填、类型/枚举不符才返回 `schema_error` 工具结果（模型可见、计入失败预算）。声明里仍写 `additionalProperties: false`，与运行时归一策略一起在工具文档中明示。
- 畸形/截断/乱序/重复 id/空 arguments/Unicode 逃逸等由契约测试与 fuzz 覆盖；不可恢复的流协议错误走 `Recover`（新 attempt 或终止），不把半截工具调用塞进执行。

### 4.5 模式分流与模型路由

- 路由配置：候选路由 = `{provider, model, thinkingMode: off|on|auto, effort}`；默认主循环路由（thinking）与辅助路由（非思考、低成本：标题、摘要/压缩、分类等无状态调用）。
- **决策时机**：只在 `Assemble`（step 开始前）按显式策略（预设/用户设置/输入类型）选定路由并冻结进 `request/header.config`；一旦选定，该 step 的重试沿用同一路由（`Recover` 不换模型）。任何路由/effort/模式变化 → `request/header(change)` + `startsSeries: true`，按冷启动计账。
- 默认不对主循环做“按步启发式切换”（会反复打穿缓存）；如启用按步路由，只能由策略层配置且受“同系列内不切换”约束：切换发生在 step 边界并接受冷启动成本；辅助调用（压缩/标题）使用独立路由且天然不在主会话系列内。
- 思考/非思考切换与推理回传的兼容性由 Adapter 在系列边界处理（§4.2）；切换请求在 `request/header` 记 `changeReason: route`，并按冷启动计账。

### 4.6 有界容错与重试矩阵

| 情况 / 错误码 | 处理 | 尝试上限 |
| :--- | :--- | :--- |
| `TRANSPORT` / `RATE_LIMITED` / 5xx / `TIMEOUT` | 指数退避 + 抖动（尊重 `providerRetryAfterMs`），沿用同一装配与 ToolStep，记 `assistant/attempt` | 单 code 2 次，单 step 总 5 次 |
| `EMPTY_RESPONSE`（空完成/空流） | 同码重试（新 attempt） | 2 次 |
| `finish=length` 截断 | 不重试全文：提交已有前缀，追加“继续”提示（append，保留前缀缓存），`Recover → Assemble` 续写 | 每 step 2 次续写，总长度受预算约束 |
| `CONTEXT_WINDOW_EXCEEDED` | 不重试；触发 `Compact` 后重装配 | — |
| `REASONING_REPLAY_REJECTED` | Adapter 剥离 replayState/推理回传、`startsSeries`，重试一次 | 1 次 |
| `INVALID_REQUEST`（非推理类） | 不重试，`turn/end(error)` 并把归一化原因展示给用户 | 0 |
| `AUTH` | 不重试，提示配置凭证 | 0 |
| `CONTENT_FILTER` | 不重试，记码、结束 turn，模型面说明 | 0 |
| `ABORTED` | 用户取消路径，不重试 | 0 |
| 工具参数 `schema_error` | 作为工具结果返回给模型（计入失败预算）；可触发 `Recover` 外的正常下一步 | 由 §3.5 失败签名约束 |

重试永远不改变已提交历史；每次尝试的流都通过 `assistant/attempt` 或 `assistant/message` 留痕。

### 4.7 契约测试与 API 版本钉住

- `protocol/` 内保存 DeepSeek API profile（基础 URL、模型 ID、thinking 参数、缓存字段名、流字段名、错误码映射）并在会话 header 记录 `profileVersion`。
- 录制真实响应成 fixtures：正常文本、交错 reasoning+text、多并行工具调用、分片截断、空流、流内错误、400 推理回传被拒、上下文超限、限流。
- 测试：fixture 回放逐块一致；BlockAssembler fuzz；`TokenUsage` 拆分断言；超时/取消；前缀不变式（§4.3）；requestHash 稳定性（同一日志 + 同一版本两次装配哈希一致）。
- 线上契约探测（可选，非阻塞）：定期对真实端点跑最小请求验证 profile 字段仍匹配，不匹配时提示升级 adapter profile；绝不自动改变已录制轨迹。

---

## 5. 工具、执行与安全

### 5.1 工具执行管线（内核 + 宿主协作）

```text
assistant tool-call 块
  → 内核：tool/call 落盘（原始 JSON 字符串）
  → 内核：EHABI tools.analyze（宿主纯函数）→ 解析 + 受限 JSON Schema 校验 + 归一化 + 资源提取
       ├─ schema_error → tool/result(isError, schema_error)，不执行
       └─ 通过 → 若有剥离字段由内核记 tool/args-normalized
  → 内核：规则求值 allow | ask | deny
       ├─ deny → tool/result(isError, policy_blocked)，不派发
       └─ ask → AskPermission（EHABI）→ 宿主审批 broker（UI/自动回答者）→ 仅 allowed-once 通过
  → 内核：签发能力令牌 → effect/intent → EHABI 派发
  → 宿主：二次校验令牌与策略快照 → 路径收口 → 沙箱配置 → 执行
  → 宿主：截断/外置/脱敏/结构化归一（stdout/stderr/退出码/错误分类）
  → 内核：tool/result 落盘（surface append，保持 call 顺序） + effect/outcome；读写类工具写 `fs/observed`（contentHash）
```

单调 guards 与规则/保存规则/硬策略的完整求值顺序见 §3.2。内核侧的硬 guards 不可被插件、规则或保存审批放宽：根外路径拒绝；敏感目录硬拒绝；Plan 预设禁写与禁 `ShellExec`；read-before-edit。read-before-edit 依据日志中的 `fs/observed`（最近一次 `read`/`write`/`edit` 记录的 contentHash）：编辑已有文件前，最近观察哈希必须等于当前内容哈希，否则返回 `STALE_READ` 要求先重新读取；向不存在路径 `write`（新建文件）无需预读；同一批内冲突检测见 §5.3。`*.env` 读 ask 属于 base 规则，不在此列表。

### 5.2 工具目录与归属（M0–M6 全部交付）

| 工具 | 参数要点 | 行为/限额（OpenCode 借鉴） | 权限 action | 里程碑 |
| :--- | :--- | :--- | :--- | :--- |
| `read` | path 或 blobId, offset?, limit? | 带行号；单页 ≤ 2000 行或 50 KiB；超长行截断；`blobId` 仅限本会话 blob | `read` | M4；图片/PDF 附件 M6 |
| `glob` | pattern, path?, hidden?, limit? | 默认 100 条、30 秒超时 | `glob` | M4 |
| `grep` | pattern, path?, include?, literal?, caseSensitive?, limit? | 正则；默认 100 行、30 秒；退出码 1 映射 `empty` | `grep` | M4 |
| `edit` | path, oldString, newString, replaceAll? | oldString 必唯一匹配（否则 `NOT_UNIQUE_MATCH`）；要求 read-before-edit 新鲜度；原子写；写后按配置运行 formatter | `edit` | M4 |
| `write` | path, content | 创建父目录；原子替换；formatter；已有文件需 read-before-edit | `edit` | M4 |
| `patch` | patchText（Add/Update/Delete/Move 多文件） | 仅当 Adapter 能力声明支持该模型格式时进入工具表（DeepSeek 需契约验证通过）；逐文件哈希对账 | `edit`（每个受影响路径） | M6 |
| `shell` | command, workdir?, timeout?, background?, pty? | 默认 2 分钟前台超时；后台/PTY 见 §5.9；大输出外置；沙箱强制 | `shell`（扫描器子命令） | M4 |
| `question` | questions[] | 暂停执行向用户提问；不可交互客户端取消 | `question` | M4 |
| `todowrite` / `todoread` | 任务列表 | 会话内任务跟踪 | — | M4 |
| `lsp` | kind: definition/references/symbols/diagnostics, file, line?, character? | 结果截断外置；LSP 进程由宿主管理；不自动安装（§5.8） | `lsp` | M4 |
| `webfetch` | url, format | 超时 ≤120s；仅文本；大输出外置；结果视为不可信数据；GET 仍归外部变更类 | `webfetch` | M4 |
| `websearch` | query | 通过宿主搜索适配器；结果视为不可信数据 | `websearch` | M5 |
| `subagent` | agent, prompt, sessionID? | 子会话 fork seed（`session/end-seed`）+ 独立 Inbox/日志；权限 ≤ 父预设；结果回传为工具结果 | `subagent` | M6 |
| `skill` | skillId | 把技能指令作为上下文注入（经 Inbox 的 runtime-context 输入） | `skill` | M6 |
| MCP 工具 | `<server>_<tool>` 由服务器 schema 决定 | 走同一管线；结果外置；连接与生命周期见 §5.10 | `<server>_<tool>` | M6 |

工具实现位置：Schema 与执行在宿主（`tools.analyze` 是宿主侧无副作用纯函数）；内核只负责消费校验结果、规则、令牌与日志。工具插件必须声明 `requiredEffects` 与 `permissionAction`，未声明的 Effect 一律拒绝。

### 5.3 并行批次与冲突策略

- 同一 `assistant/message` 的所有 tool-call 构成一个批次；内核按资源冲突图调度：
  - 只读类（`FsRead`/`LspQuery`/`NetFetch` 读）可彼此并行，也可与写并行，但写同一文件时读结果可能陈旧 → 同路径读写串行。
  - 写类（`FsWrite`）按规范化路径冲突：同路径或 patch 路径集相交 → 按 call 顺序串行，不并行；不相交可并行。
  - `ShellExec` 与任何 `FsWrite` / 另一 `ShellExec` 视为工作区级冲突 → 整个批次互斥，Shell 独立串行。
  - `AskPermission` 交互按 call 顺序串行弹窗（不并行轰炸用户）。
- 日志顺序：`tool/call` 按模型给出的顺序落盘；`tool/result` 同样按 call 顺序逐条追加（即使实际并行执行完成顺序不同，落盘前先在宿主侧缓冲按序提交），保持 call/result 相邻；缺失结果在批次失败时合成 `isError` 结果。
- 批内工具结果附带 `additionalContexts`（如文件变更摘要）在整批结果之后以 FIFO 追加为 user/message 通知。

### 5.4 权限规则模型、审批与提问

- 规则与求值顺序见 §3.2；审批选项：`Allow once`（`allowed-once`）、`Allow always`（`allowed-once` + `savedRule`；pattern 必须来自工具对该调用的建议，UI 展示确切 pattern 后由用户确认）、`Reject`（拒绝当前并连带拒绝该会话其余待批请求）。
- 保存规则约束：只允许对 `action + resource` 生成 allow；shell 的 pattern 必须是命令前缀，不能是裸 `*`；edit/write/patch 必须是工作区内的具体路径或 glob，不能是 `*` 或 `**`；读取类 `*` 需二次确认；保存规则写入 `permission/rule-added`，与 `approval/decided {savedRule}` 同事务提交；`permission/rule-removed` 由 CLI/TUI 删除。保存规则永不放宽硬 guards、显式 deny 与硬策略。
- `ApprovalPolicy ∈ {ask, never}`：`never` 在 answerer 前判 `rejected`（无人值守/CI）；无回答者、回答者抛错/返回非法值 → `unavailable` → 拒绝；`allowed-once` 只对当次请求有效；每对 asked/decided 必须原子落盘，不写 audit pair 就拒绝授出许可。
- 审批展示必须包含真实 `callId` 关联的工具参数、目标路径、脱敏后的命令/命令行；不复制会漂移的第二份参数渲染。
- `question` 工具是 AskUser Effect，不用于权限。

### 5.5 能力执行与 OS 沙箱

**路径收口算法**（宿主执行层，内核也做一次同构预检）：

1. 根集合 = 会话 `workspaceRoots`（默认仅工作区 + 显式 `add-dir` 的物理绝对目录，写入 `policy/set.workspace-roots`）；任何根外路径由硬 guard 直接拒绝，不存在用规则授予根外访问的路径（不采用 OpenCode 的 external_directory 默认 allow）。
2. 规范化：对目标路径取最近的已存在祖先做 `realpath`（解析全部符号链接），再拼回规范化的不存在尾部；拒绝 `..` 逃逸、空字节、设备文件、FIFO；macOS 大小写不敏感与 Unicode 归一化后比较；Windows 预留（不在 MVP）。
3. 所有文件打开使用“锚定根目录”的方式（能拿到 `openat`/`O_NOFOLLOW` 时用；否则 realpath + 写前二次校验，减少 TOCTOU）。写入采用同目录临时文件 + fsync + rename，保留权限位；失败不破坏原文件。
4. 敏感路径硬拒绝（无论是否位于工作区内，读与写都拒绝）：`~/.ssh`、`~/.aws`、`~/.gnupg`、`~/.kube`、`~/.config/gcloud`、`/etc/shadow` 等凭证/密钥位置；工作区内 `.env`/`.env.*` 读为 ask（`.env.example` allow）；写 `.git/` 内 hooks 等为 ask。
5. 硬链接防逃逸：读写前检查 `(dev, ino)` 与 `nlink`；`nlink > 1` 且任一链接源不在 `workspaceRoots` 内的文件拒绝读写（或要求用户显式确认），防止根外文件经硬链接进入根内绕过路径检查。

**Shell 沙箱（默认开启，不可被会话配置关闭；仅测试显式开关）：**

- macOS：Seatbelt（`sandbox-exec` 生成 profile）：只读系统目录与工具链；可写仅会话根与临时目录（per-session tmp）；`deny network-outbound` 默认开启（需要出网时由 `net` 策略单独允许并记审计）；拒绝对 `~/Library`、`~/Documents` 等用户目录的访问。
- Linux：Landlock（文件/网络规则）+ bubblewrap（挂载命名空间，只绑工作区与会话 tmp，`--unshare-net` 默认）；不满足内核版本时拒绝启用 shell 而非降级裸跑（功能闸门 G3）。
- 进程组管理：独立进程组 + 超时后 TERM→KILL；子进程继承沙箱；后台任务同样受沙箱与输出限额约束；PTY 仅经宿主分配。
- 环境清洗：只保留白名单（`PATH`、`LANG`、`LC_*`、`TERM`、`TZ`、`HOME=<会话临时 home>`、`TMPDIR`、CI 标志）；清除/覆盖一切匹配 `*KEY*`、`*TOKEN*`、`*SECRET*`、`*PASS*` 的变量；禁用 shell 启动文件（`--norc --noprofile`）。
- 资源限额：输出上限（超出转 blob 句柄并截断）、最大参数/文件大小、可选 `RLIMIT_CPU/AS/NOFILE`。

### 5.6 威胁模型与控制矩阵

| 威胁 | 场景 | 控制 |
| :--- | :--- | :--- |
| Prompt injection | 仓库文件/README/依赖/网页/工具输出中藏指令 | 工具输出与网页内容标注为不可信数据；策略与审批不因内容改变；审批展示真实参数；沙箱与路径收口兜底；专项逃逸测试集 |
| 路径逃逸 | `../`、符号链接、硬链接、`/proc/self/fd`、大小写/Unicode 混淆 | 根锚定 + realpath + 敏感目录硬拒 + 属性测试（任意输入都不出根） |
| 凭证外泄 | 读取 `~/.ssh`、环境变量、`.env`、git 凭证、API key | 根外 deny、env 清洗、密钥仅宿主可见、日志导出脱敏、出网默认关 |
| 恶意/失控命令 | 破坏性 `rm`、fork 炸弹、后台残留、网络回连 | OS 沙箱默认、进程组超时、资源限额、出网策略、DryRun 预览 |
| 审批绕过 | 自动回答者、插件篡改、超时 | 规则/策略在内核与宿主双重校验；`asked/decided` 成对；fail-closed；插件无法接触审批 API |
| 供应链 | 插件、MCP 工具、自动安装的 LSP | 插件声明权限清单并走同一沙箱；不自作主张自动下载 LSP（按检测到的已安装服务器启用）；审计 |
| 审计泄漏 | 日志含推理内容/源码/密钥 | 本地加密可选、导出脱敏、按策略保留与清理 |
| 重放/伪造 | 客户端伪造事件或重放旧输入 | 客户端仅通过 API 提交（idempotencyKey 去重）；日志只由宿主写；客户端 token 0600 |

### 5.7 快照、原子编辑与回滚（OpenCode 借鉴）

- **shadow-git**：每会话一个影子仓库（位于 `~/.local/state/ruyi/snapshots/<projectHash>`），提交整个工作区（尊重 `.gitignore`，排除 `.git` 与超限大文件）；每次 step 前（`pre`）与批次结算后（`post`）快照，写 `snapshot/created {phase, repoOid}`；每步 diff 得到变更路径归属。
- **撤销/回滚语义**：
  - `/undo`：把“最近一次用户消息及其后续 assistant 步”标记为待回滚：追加 `revert/staged {targetSeq, snapshotId}`（日志不改写）；客户端立即恢复被回退步触碰的路径到目标快照（仅恢复这些路径；删除由这些步创建的文件）；下一次 prompt 晋升时提交 `revert/committed`——投影规则忽略 `targetSeq` 之后的所有对话事件（相当于裁剪历史但日志保留审计）。
  - `/redo`：取消暂存（追加 `revert/cancelled`），恢复现场；若直接发送新 prompt，则在晋升时提交暂存（`revert/committed`），基于回退后的历史继续。
  - 回滚是投影语义而非删日志：Replay 与审计仍能看到完整历史与回滚标记。
- **原子编辑**：`edit` 做唯一匹配替换；写入走原子替换；formatter 失败不吞错误（工具结果记录 formatter 失败但文件已写入）。`patch` 仅在模型能力声明支持时开放。
- **回滚边界**：`/undo` 只恢复文件路径；`ShellExec`、`NetFetch`、后台任务等外部副作用不可回滚，staged revert 的 UI 提示中必须写明这一点。
- **快照是 best-effort**：快照失败记日志并继续；effect journal 仍是副作用事实来源；恢复时两者结合（§3.3）。

### 5.8 LSP 集成

- 宿主为已安装且被检测到的语言服务器按需拉起连接（stdio），不自动下载安装；按文件扩展名路由；单服务器失败不影响主流程，工具结果里报不可用。
- 查询：`definition` / `references` / `documentSymbol` / `workspaceSymbol` / `diagnostics`；结果截断（默认 ≤ 200 项或 32 KiB，超出外置句柄）；位置 0-based LSP ↔ 1-based 展示的转换在宿主完成。
- `read` 返回文本后，可选把该文件的诊断摘要作为工具结果附加（不自动修改前缀，作为 tool/result 内容的一部分或下一批的 additionalContext）；不强制。

### 5.9 后台任务与 PTY

- `ShellExec` 的 `background: true` 立即返回 `{jobId}`（outcome `ok`），任务记录写 SQLite `job` 表并追加 `job/started`。后台任务与前台共享同一沙箱、环境清洗、进程组管理；每会话最多 4 个后台任务（硬上限），超出返回 `JOB_LIMIT`。
- 输出写入内容寻址 blob（追加写，单任务超过 16 MiB 截断并记录 `truncatedAt`）；不直接注入模型上下文。
- 完成/退出：宿主追加 `job/exited {jobId, exitCode, signal, outputBlob}`，并向 Inbox 入队一条 `input/admitted {kind: system, source.kind: job-notice, jobId}`；内核在安全边界晋升为 `user/message(source.kind=job-notice)` 通知（含句柄与摘要）。正常退出、超时被杀、宿主重启走同一路径，`reason` 区分。
- 生命周期：宿主优雅关闭时先 TERM 再 KILL 全部 job 进程组并追加 `job/killed`；宿主崩溃恢复时把无 `job/exited` 的 job 标 `unknown`，尝试终止记录的 pgid，追加 `job/exited {reason: host_restart}` 并入队通知；MVP 不重连到原进程，UI 明确显示任务已中断。
- PTY：交互式终端只经宿主分配的 PTY 子进程（同一 job 记录、沙箱与数量上限），由 `shell` 的 `pty: true` 使用；输入输出走 blob 句柄，不允许访问宿主真实终端。

### 5.10 MCP 工具

- 宿主内置 MCP 客户端管理器（`host/src/mcp`），支持 stdio 与 Streamable HTTP 传输；服务器清单来自用户配置，项目配置只能启用或禁用已有服务器，不能新增未信任服务器；未通过用户确认的服务器不连接。
- 握手：`initialize` + `tools/list`；工具名映射为 `<server>_<tool>`，权限 action 同名、resource 为 `*`，默认 `ask`。工具声明进入 `request/header.tools`；服务器变更工具列表时，下个 step 起写 `request/header(change, changeReason: tools, startsSeries: true)`。
- 执行：MCP 工具调用走同一 `tools.analyze → 规则 → 审批 → 令牌 → 宿主执行` 管线；stdio 服务器进程在宿主沙箱配置下运行，出网与路径规则按用户配置；环境变量按白名单重建；结果视为不可信数据并按 §6.2 外置。
- 超时默认 60 秒（按服务器配置）；取消经 `$/cancelRequest` 传播（stdio 杀进程组，HTTP abort）；连接断开时工具结果返回 `MCP_UNAVAILABLE`（`transient` 类，受 §3.5 失败预算约束）。
- 里程碑 M6；威胁矩阵中的 MCP 行按此实现。

---

## 6. 上下文工程

### 6.1 Token Meter

- 估算：按路由计费口径的估算器（文本 token ≈ 字符/4 的保守系数，工具 Schema 单独计），在 `Assemble` 前给内核压力值；provider 返回的权威 `usage` 作为锚点校正后续估算（每步校准）。
- 计账：`TokenUsage`（§4.1）+ 价格表（`input/cacheRead/cacheWrite/output/reasoning` 单价，按模型 profile 配置）；成本归因到 step/turn/会话/系列/冷启动原因。
- 上下文窗口：`request/context.contextWindow` 来自当前路由模型的 Adapter 元数据；`ehabi.initialize` 与每次 `policy.get` 都返回最新路由的窗口，显式 `--context-window` 仅作为覆盖值，128000 只做未知模型兜底。压力阈值默认 75%（可配），触发 `Compact`。

### 6.2 大输出外置（写入即外置）

- 阈值：单条工具/读取内容 > 2,000 行或 50 KiB（或配置值）时，宿主在**构造 `tool/result` 的那一刻**就把完整内容写入 Blob Store，模型面只得到确定性格式的句柄摘要：
  ```text
  [blob sha256:ab12… | 18,432 lines | 412 KiB]
  preview: <前 20 行 + 尾部 10 行>
  read handle: blob:ab12…  (use `read` with blob id + offset/limit)
  ```
- 模型可再 `read(blobId, offset, limit)` 精确取用；句柄文本由宿主确定性生成，同一 blob 永远同文本。`blobId` 读取仅限本会话创建的 blob（按 sessionId 校验），不经路径规则，不可跨会话；`FsRead` 中 blob 读取同样记 `effect/intent` 与 outcome。
- 严禁先发全文再在后续轮次缩成摘要（会砸穿前缀缓存）；也严禁把外置改写当作 replace（不需要）。
- 原始 SSE 归档同样存 blob（可选），`assistant/message.stream` 存放紧凑的时间块流（同 DSH 的 `AssistantStreamAccumulator` 思路）。

### 6.3 分层压缩

- 触发：`Assemble` 前或 `Settle` 时压力 ≥ 阈值，或 `CONTEXT_WINDOW_EXCEEDED`，或用户 `/compact` 控制项。
- 选择被压缩区间：从最旧的 surface 节点开始，**永不压缩**当前 system 头节点、当前在途工具批次相关节点；自动压缩按 token 预算保留近期尾部（最多 15k tokens，且至少保留两条非 system 节点，含最近一条 user 消息及其之后），区间必须连续、以节点边界为准。
- 生成：摘要请求显式携带当前会话路由模型（`thinking off`、不带工具），路由失败时走配置的回退链；摘要提示词固定并要求输出目标、改动文件、约束、命令与未完成步骤。摘要结果写成 `compaction/summary` 事件并携带 `surfaceOp: replace {startSeq, endSeq}`、`sourceEventSeqs`、`strategy`，以及触发时 token 占用、窗口、阈值、模型或 `fallbackReason` 以便时间线解释；摘要内容稳定持久，后续复用。模型失败或输出为空 → 机械兜底摘要（解析消息文本、工具调用与结果），标 `strategy: mechanical` 并保留降级原因。
- 摘要之后：首次请求 `startsSeries: true`、`cold_start(reason=series)`；系统提示重建按 DSH 语义（下一次尝试把初始 system 节点替换为当前 instructions）；人类会话视图仍显示原文。
- 压缩不修改 `request/header.tools` 与静态系统节文本本身；若必须改（例如清理某个运行时 system 节）走 replace 并明确新系列。
- **验收不变量**：压缩后请求的 `requestHash` 与旧系列不同；`sourceEventSeqs` 覆盖所有被遮罩节点；被遮罩原文仍可经人类投影与 fixture 回放访问。

---

## 7. 可观测性与评测

### 7.1 指标（每 step / turn / session 聚合，本地存储 + 可选 OTLP 导出）

- 时延：排队（admitted→promoted）、装配、TTFT、推理/输出分段、工具段（按工具名）、审批等待、总 turn；按 Turn 统计 **P50 / P95**。
- 缓存：每次请求 `cacheReadTokens`、`inputTokens`、`cacheWriteTokens`、命中率、`startsSeries` 原因分布、按 turn 的冷启动次数。
- 成本：每任务 token 与金额（缓存价/未缓存价/输出价分开）、每 step 成本、压缩/辅助调用成本占比。
- 质量/行为：步数、工具调用数、重试次数（按错误码）、`loop/tripped` 次数、审批次数与拒绝率、沙箱拦截次数、`unknown` effect 数、`not_applied` effect 数、后台任务数、压缩次数与压缩比、人工介入次数。
- 事件导出：结构化 JSONL 可选落盘；OpenTelemetry span 命名为 `turn.{id}.step.{n}`（可选层）。

### 7.2 非功能预算（初始目标，M2/M4/M6 实测标定）

| 项目 | 初始预算 | 测量方法 |
| :--- | :--- | :--- |
| EHABI 小控制消息（≤64 KiB）往返 p95 | ≤ 2 ms | 本机管道微基准 1000 次，记录机器与 OS 版本 |
| EventStore 追加 + fsync p95 | ≤ 10 ms（NVMe，APFS/ext4） | 微基准 1000 次，fsync 单独计时 |
| 内核流式开销：每个 `$/stream` 分片从收到到决策完成 p95 | ≤ 1 ms | fixture 回放 1 万分片计时 |
| 工具事件到 TUI 可见 p95 | ≤ 100 ms（按 60 fps 合帧） | TUI 埋点时间戳加录制回放 |
| 步前 shadow-git 快照 p95 | ≤ 150 ms（≤ 10 万文件工作区） | 生成基准仓库计时 |
| 空闲/活跃会话宿主内存 | 每个活跃会话 ≤ 50 MB；Idle 卸载内核后释放 | 进程 RSS 采样 |

预算为初始目标。M2、M4、M6 各测一轮；超出时写 ADR，优化或说明原因，不得默默放宽。原始输出、硬件、OS 版本归档到 `docs/gates/perf.md`。

### 7.3 评测与不变量测试套件（M0 起建立）

- **不变量测试**：
  1. 日志只追加（UPDATE/DELETE 触发器 + 属性测试）；fold 满足 surface 语义（随机事件序列生成）。
  2. 路径收口属性测试：任意路径、符号链接、Unicode 组合都不能逃出根，敏感目录必拒。
  3. 前缀不变式：同系列相邻请求的规范化序列化前缀关系；replace/revert 后必为新系列。
  4. Replay 确定性：同一 fixture 重放两次的日志投影哈希与最终模型视图哈希一致；篡改请求内容必 `REPLAY_MISMATCH`。
  5. 崩溃注入：在 effect intent 前/后、outcome 前/后、审批中途、tool/result 写入前/后、job 退出前/后 `kill -9`，按恢复算法重开后不变量全部成立；恢复不自动派发新 effect，outcome 正确标 `unknown` 或 `not_applied` 并生成通知。
  6. 沙箱逃逸集：写根外、读 `~/.ssh`、符号链接逃逸、硬链接引入的外部文件、网络外连、环境变量泄漏、后台进程残留、fork 炸弹。
  7. 并行冲突：同路径双 edit、edit+shell、patch 交叠路径不产生竞态（结果顺序确定）。
  8. 防死循环：固定 fixture 触发各规则并断言动作（通知/暂停/中止）与日志；steer 重置软额度但不突破硬上限 64。
  9. 审批：无回答者/抛错/超时/`never`/拒绝连带 → 全部拒绝且 audit pair 成对；保存规则负例（shell 裸 `*`、edit `**` 被拒）；保存规则不覆盖 deny、hard guard、硬策略。
  10. 后台任务：每会话上限、退出通知入队、宿主重启后 unknown 标记录与残留 pgid 清理、关闭时 `job/killed`。
- **端到端任务集**：24 个任务，来自宽松许可证公开仓库与自建仓库；按 16 开发 / 8 留出划分并在开跑前锁定（任务文件、oracle、seed、依赖版本一并入库）。每个任务写清 oracle：以可执行测试（失败/通过集合）为主，风格与文档类任务用双人 rubric；每个任务必须在基线上验证“未修前 oracle 失败、金标准补丁通过”。
- **对照协议**：基线锁定为具体 harness 名称 + 版本或 commit + 模型路由 + API profile 版本 + 权限设置，写入 `tests/eval/baseline.lock`。live 模型对照每任务每臂至少跑 5 次，报告均值、95% 置信区间与离差；Replay/fixture 模式只跑 1 次确定性验证。开跑前写下什么差异会改变结论与噪声底；离差大于效应时停止并加跑。
- **指标与混杂**：任务成功率（oracle）、每任务 token 与金额（缓存价、未缓存价、输出价分列，价格表版本钉住）、无效步数、人工介入次数、p50/p95 时延、`startsSeries` 原因分布、缓存命中率 `cacheReadTokens/(inputTokens+cacheReadTokens+cacheWriteTokens)`、`loop/tripped` 次数、沙箱拦截次数。缓存命中率必须同时报告供应商分块取整、TTL 过期、重试与压缩/模式切换造成的冷启动，禁止只报单一比例；“无效步数”定义为未引起工作区/测试/计划状态变化或触发 `loop/tripped` 的 step。对比结论附测量脚本、原始 JSON 与硬件信息。

---

## 8. 客户端、配置与生命周期

### 8.1 客户端与协议

- 宿主提供本地 HTTP API + SSE 事件流（OpenAPI 规范导出）：`session.create`、`session.prompt {delivery: steer|queue, idempotencyKey}`、`session.interrupt`、`session.approval.respond`、`session.question.answer`、`session.subscribe`（SSE：`agent/stream` 瞬态分片、`session/event` 持久事件通知、审批/提问请求）、`session.revert.stage|commit|cancel`、`session.mode.set`、`session.history`（人类投影）。
- 所有会话持久状态在宿主；客户端可随时断线重连并从 SSE 基线（带 `seq` 游标）续传；TUI 只做视图。慢消费者每连接缓冲上限 256 帧，超出时丢弃瞬态 `agent/stream` 帧，客户端凭游标重新订阅补齐。
- **TUI（Go，bubbletea，M6）**：渲染流式 text/reasoning/tool 卡片；输入框支持 `Enter=steer`、`Ctrl+X Enter=queue`（对齐 OpenCode 习惯）；审批弹窗（once/always/reject + 反馈，保存 pattern 展示确切文本）；undo/redo 快捷键；模式切换（Plan/Build）；状态栏显示 turn/step/token/缓存命中/沙箱模式；后台任务通知；保存规则管理入口。
- **CLI headless（M2 起雏形）**：`ruyi headless "task"`（stdout 最终答复，stderr 诊断；`--json` 输出事件流；`--session-id` 续跑；`--permission-mode` / `--approval-policy`）。
- **Web / IDE 插件（M6）**：复用同一 API（VS Code / JetBrains 走本地 HTTP+SSE），不引入第二套会话状态。

### 8.2 配置与凭证

- 配置文件：用户级 `~/.config/ruyi/config.toml`（0600）；项目级 `.ruyi/config.toml` 只能收紧：追加 deny/ask 规则、禁用工具或 MCP 服务器、覆盖提示词与压缩阈值配置；不得新增 allow 规则、放宽预算、新增 MCP 服务器或把路由改到未授权 provider。首次打开带项目配置的工作区时 TUI 要求用户确认信任。
- 优先级：CLI 标志 > 项目配置（仅收紧项）> 用户配置 > 内置默认；非敏感项可用 `RUYI_*` 环境变量覆盖。配置 schema 版本化，未知字段告警并按默认值处理，不静默忽略。
- 凭证：DeepSeek API key 只存 OS Keychain（macOS Keychain / libsecret）；无 Keychain 时回退 `~/.local/state/ruyi/credentials.json`（0600）。凭证不写配置文件、不进日志、不进工具子进程环境。`ruyi auth set deepseek` 写入。
- 客户端 token：宿主每次启动随机生成，写 `~/.local/state/ruyi/client-token`（0600）；重启后旧 token 失效，客户端从该文件重新读取。
- 配置变更生效：模型/路由/预设变更写 `policy/set`，在安全边界生效（§3.6）；工具或 MCP 清单变更触发 `request/header` 变更与新请求系列。

### 8.3 会话生命周期与存储治理

- 会话操作：create、resume、fork（M6，子代理使用，写 `session/end-seed`）、archive、delete、export（JSONL + blob 清单）。同一会话单写者，写锁在宿主侧。
- Blob 按 sha256 去重；GC 只删除无事件引用、无未完成 effect 引用且超过宽限期（默认 7 天）的 blob。快照 GC 保留每会话最近 20 个步骤快照，其余仅在无 revert 引用时删除。已归档会话按保留策略清理。
- 配额：每会话 blob 默认 1 GiB（超限拒绝新的外置内容并提示用 `/compact` 或清理）；宿主数据目录软上限默认 10 GiB（超限警告并停止创建新会话）。删除会话删除其事件、快照与 job 记录；需要审计时先导出。
- 并发上限：同时活跃内核进程默认 4（LRU 卸载空闲会话，超过时新会话排队或拒绝，可配）；后台任务每会话 4（硬上限）。

---

## 9. 扩展模型（策略层边界）

允许的扩展（声明式清单 + 受限沙箱代码）：

- Prompt 节与模板（命名节、顺序、条件渲染）；压缩策略配置与提示词；技能包（Markdown 指令，经 `skill` 工具注入）；
- 预设（工具子集、追加权限规则、路由、预算）；自定义子代理编排（子会话规格）；
- 宿主侧工具插件：必须声明 `{name, parameters schema, requiredEffects, permissionAction, sandboxProfile}`，经正常工具管线执行；
- UI 视图与主题（客户端侧）。

**禁止（内核与宿主硬编码，不可覆写、不可 Hook）：** 替换 AgentLoop 状态机；修改 effect 词汇表或新增能力类型；写日志/篡改事件；跳过/放宽 guard 与防死循环策略；改变审批 fail-closed 语义；放宽路径收口与沙箱；改变投影规则（投影版本由内核与宿主共同校验，策略层不能注册改写模型视图的投影）。违反者加载失败并记拒绝日志。

---

## 10. 仓库结构与模块边界

```text
ruyi/
  kernel/                 # Blood 源码：AgentLoop、Policy、Projection、Effect 契约、EHABI 客户端、状态机测试
  probe/                  # P0 可行性探针（Blood 构建、16 MiB NDJSON、恶意 JSON fuzz、取消、模型检查、微基准）
  host/                   # TypeScript (Node LTS) 宿主，pnpm 包
    src/ehabi/            # NDJSON JSON-RPC 服务端、initialize 握手、流控、取消、错误归一
    src/session/          # SQLite EventStore、Fold/Projection、Inbox、恢复、迁移
    src/adapter/deepseek/ # DeepSeek Adapter、BlockAssembler、replayState、usage、retry 分类
    src/tools/            # 工具实现、tools.analyze（Schema 校验/归一化/资源提取）、并行调度、外置
    src/policy/           # 规则折叠、保存规则校验、shell 扫描器、预设
    src/exec/             # 能力令牌机械校验、路径收口、Seatbelt/Landlock+bwrap、env 清洗
    src/jobs/             # 后台任务与 PTY 监管（§5.9）
    src/mcp/              # MCP 客户端管理器（§5.10）
    src/snapshot/         # shadow-git 快照、revert 投影
    src/context/          # Token Meter、Blob/Spill、Compaction
    src/approval/         # 审批 broker、savedRule、question
    src/config/           # 配置加载与 schema、凭证库适配（Keychain / 文件）
    src/server/           # HTTP + SSE API、OpenAPI、SSE 基线/续传
    src/obs/              # 指标、OTLP/JSONL 导出
  clients/tui/            # Go (bubbletea) TUI 客户端（M6）
  clients/web-ide/        # Web / IDE 本地适配客户端（M6）
  clients/cli/            # headless CLI（薄封装 host 的 headless profile）
  protocol/
    ehabi/                # 方法 schema、initialize 握手、错误码、测试向量
    events/               # 事件目录 schema、投影规则版本、canonicalJson 黄金向量
    rules/                # 权限求值顺序与策略折叠黄金向量（内核与宿主共用）
    deepseek/             # API profile（模型 ID、字段名、错误映射）
  tests/
    fixtures/             # 录制轨迹、Replay fixture、失序/畸形 SSE
    invariants/           # 属性测试、kill 注入、沙箱逃逸集、并行冲突、保存规则负例
    eval/                 # 端到端任务集、baseline.lock、基线脚本
  docs/
    gates/                # G1–G4 闸门证据（G1.md、perf.md 等）
    adr/                  # 架构决定与契约变更记录
```

模块依赖方向：`clients → host(server) → host(各服务)`；`kernel` 只依赖 `protocol/ehabi` 与 `protocol/events` 的契约，不 import 任何宿主实现；`host` 不 import 内核实现，只通过 EHABI 通信；`host/adapter` 与 `host/policy` 不反向调用内核，策略规则求值只在 `kernel`。

---

## 11. 实施计划（按依赖排序的里程碑；不含工期）

> 通用完成定义（DoD）：代码 + 测试 + 文档；相关不变量测试全部通过；`docs/` 中对应章节与闸门证据更新；无未关闭的阻断级缺陷。每个阶段由可测验收关闭。

| 里程碑 | 依赖 | 交付物 | 验收标准（功能门槛） |
| :--- | :--- | :--- | :--- |
| **P0 可行性探针（G1 前置）** | — | Blood 工具链构建脚本；`probe/`：16 MiB NDJSON 帧编解码、恶意 JSON fuzz（深嵌套/超长字符串/重复键/非法 UTF-8，开 ASAN 或等价检查）、阻塞 I/O 下的结构化并发与取消传播、状态机模型检查样例、EHABI 小消息往返微基准；Seatbelt 与 Landlock+bwrap 可用性检查 | 在 macOS 15+ arm64（当前开发平台）上全部探针通过，原始输出归档 `docs/gates/G1.md`；任一项失败 → 触发 G1 回退（TypeScript 内核仍以独立 EHABI 进程运行）并在 M0 前写 ADR；不允许带未通过项进入 M0。Linux x86-64/arm64 探针在 CI runner 可用后补跑，不阻塞 M1（ADR 0002）；发布前必须通过 |
| **M0 契约冻结** | P0 | §1.8 核心数据类型、`canonicalJson` 规范与黄金向量、事件目录 v0（含 permission/rule-added、fs/observed、job/*）、Effect 契约（能力/元分类、recovery 字段）、EHABI v1 schema（含 `ehabi.initialize` 握手）、权限求值顺序与 `protocol/rules/` 黄金向量、状态机测试向量、仓库骨架 | 类型与 schema 校验通过；内核桩与宿主对同一批 canonicalJson、规则求值、fold、握手向量输出一致；每条不变量有对应测试用例条目；EHABI 请求/响应/流式/取消样例通过校验 |
| **M1 内核 + 三模式 Handler** | M0 | AgentLoop 全部状态与转移、Policy 引擎、Projection、防死循环、Journal 语义；内存宿主桩；Real(mock)/DryRun/Replay 绑定（内核按 P0 结果选 Blood 或 TS 回退实现） | 同一内核在三绑定下通过同一套状态机测试；属性测试加模型检查覆盖 SM1–SM5；能力类与元 Effect 分类校验正确；Replay 哈希不匹配硬失败；三模式 outcome 标记正确 |
| **M2 宿主底座与持久化** | M0, M1 接口 | TypeScript 宿主、EHABI 服务端与 `ehabi.initialize` 握手、SQLite EventStore（只追加触发器；job 表）、投影服务、Inbox steer/queue、崩溃恢复（只对账不自动派发）、审批 broker（含 savedRule 与 permission/rule-added）、配置加载与 Keychain 凭证、Blob Store、HTTP+SSE API 骨架、headless CLI 雏形、§7.2 宿主侧微基准 | 在 intent/outcome/审批/tool-result/job 退出各窗口 kill -9 可恢复，恢复不自动派发新 effect，outcome 正确标 `unknown` 或 `not_applied` 并生成通知；断线重连与幂等键不重复入队；并发客户端有序；UPDATE/DELETE 被拒；保存规则与审批对同事务；握手拒绝版本不匹配；§7.2 预算有实测记录 |
| **M3 DeepSeek Adapter 与契约** | M2, M1 | DeepSeek Adapter（流请求、BlockAssembler、reasoning/replayState、usage 拆分、错误码与重试矩阵）、请求系列/header 机制、路由配置、fixture 回放 | 录制 fixture 逐块回放一致；畸形/交错/截断 SSE fuzz 通过；空流/超时/取消/上下文超限/推理回传被拒修复路径全部命中预期；requestHash 两次装配一致；同系列相邻请求规范化序列化前缀不变式与缓存计账测试通过 |
| **M4 工具、沙箱、快照与任务** | M2, M3 | 工具目录 M4 部分（read/glob/grep/edit/write/shell/question/todowrite/lsp/webfetch）、`tools.analyze`、read-before-edit（`fs/observed` + `STALE_READ`）、工具管线、规则引擎 + shell 扫描器、能力令牌机械校验、路径收口、Seatbelt / Landlock+bwrap 沙箱、后台任务与 PTY（§5.9）、shadow-git 快照 + undo/redo 投影、并行冲突调度 | 路径逃逸属性测试与沙箱逃逸集全过；env 泄漏测试通过；并行冲突用例无竞态；undo/redo 只恢复归属路径；read-before-edit 新鲜度用例通过；后台任务退出通知、上限、宿主重启 unknown 与 pgid 清理用例通过；崩溃对账通过；shell 在无沙箱平台拒绝启用；§7.2 工具侧预算有实测记录 |
| **M5 上下文工程、防死循环与全功能联调** | M3, M4 | 大输出外置（写入即外置）、Compaction（模型摘要 + 机械兜底）、Token Meter、Plan/Build 预设与切换、按 step 路由与冷启动归因、websearch 适配器、防死循环策略调优、§12.4 默认阈值标定报告、指标与评测脚本、`baseline.lock` 与首轮对照报告 | 前缀不变式与冷启动归因测试通过；各防死循环规则触发正确（含硬上限 64 不随 steer 重置）；压缩 sourceEventSeqs 完整；真实仓库多步任务端到端跑通；Replay 在录制 E2E 上确定性通过；评测报告含重复次数、离差、原始数据与阈值标定理由 |
| **M6 客户端与扩展层** | M2 API, M4, M5 | Go TUI（流式渲染、steer/queue、审批含保存 pattern 确认、undo/redo、模式切换、状态栏）、Web/IDE 适配（本地 HTTP+SSE）、MCP 客户端（§5.10）、策略层扩展（工具插件/压缩/技能/子代理/`patch`/图片与 PDF 附件）、可观测性导出、用户文档、§7.2 全链路预算实测 | TUI 完整交互流程通过；两个客户端订阅同一会话实时一致；MCP stdio 与 HTTP 正反例（权限/取消/超时/工具变更开新系列）；插件负例测试（无法改策略/日志/loop/审批/路径）；保存规则宽度与覆盖负例通过；`patch` 与图片/PDF 仅在 Adapter/契约验证通过时启用；可观测性导出可用；最终验收清单全部关闭 |

实施约定：M0 冻结的契约变更必须走 ADR 修订并在受影响里程碑加回归测试；任何里程碑不得跳过不变量测试换取进度；`kernel/` 与 `host/` 可并行开发的前提是 M0 的 EHABI、规则与事件测试向量先冻结；P0 未通过不得进入 M0。

---

## 12. 验收总表与功能闸门

### 12.1 必须始终成立的不变量（跨里程碑回归）

| 编号 | 不变量 | 验证方式 |
| :--- | :--- | :--- |
| I1 | Model-visible means logged；请求 = 日志 + 固定版本的纯函数 | 投影单测 + `requestHash` 一致性测试 |
| I2 | 日志只追加；模型视图改写只经 `replace` / `revert` 投影语义；策略变更（含保存规则）均以事件落盘 | 触发器测试 + fold 属性测试 |
| I3 | 每个 Effect 有 intent 与 outcome；能力类 Effect 无令牌、无 intent 不产生副作用；元 Effect 仅携带 sessionGrantId | kill 注入 + 引擎测试 + 宿主校验负例 |
| I4 | 路径收口与敏感目录硬拒；工具环境无凭证 | 属性测试 + 逃逸集 + env 扫描 |
| I5 | 审批 fail-closed，`allowed-once` 唯一放行；audit pair 原子成对；保存规则受宽度约束且不覆盖 deny、hard guard、硬策略 | 审批负例测试 + 保存规则负例 |
| I6 | 同系列请求规范化序列化前缀单调；修改前缀必开新系列并计冷启动 | 前缀不变式 + 录制回放 |
| I7 | 已记录轨迹回放确定性；requestHash 不符即 `REPLAY_MISMATCH` | 回放双跑哈希 + 篡改测试 |
| I8 | 预算有界；防死循环规则触发后按 L1/L2/L3 动作并留痕 | fixture 触发测试 |
| I9 | 并行工具批次对冲突资源绝不并发写；结果按 call 顺序落盘 | 冲突调度测试 |
| I10 | 策略层插件不能改变策略/循环/日志/审批语义 | 负例加载测试 |
| I11 | 硬上限（步数 64、重试、后台任务 4、帧 16 MiB 等）不可被配置、steer 或插件放宽；默认值标定有记录 | 配置模糊测试 + 阈值标定报告检查 |

### 12.2 功能闸门

| 闸门 | 条件 | 不通过时的处置 |
| :--- | :--- | :--- |
| **G1 Blood 可行性（P0 探针）** | macOS 15+ arm64（当前开发平台）上 P0 全部探针命令通过并归档 `docs/gates/G1.md`：native 构建、16 MiB NDJSON 帧与恶意 JSON fuzz 无崩溃或越界（ASAN 或等价）、阻塞 I/O 下取消传播、状态机模型检查、EHABI 微基准满足 §7.2 初始预算、不链接宿主文件/网络/时钟服务。Linux x86-64/arm64 探针由 CI 补验（发布前必须通过，不阻塞 M1，ADR 0002） | 内核改用 TypeScript 实现同一 Effect 契约/状态机/EHABI 客户端，并仍以独立 EHABI 进程运行；架构、契约、宿主、验收不变；ADR 记录差异；不得以“先实现再补探针”绕过 |
| **G2 DeepSeek API 版本钉住** | profile 字段（模型 ID、thinking 参数、缓存计名字段、流字段、错误映射）有契约测试覆盖且与真实端点一致 | 更新 profile + 重录 fixture；旧录制仍可按 `profileVersion` 回放 |
| **G3 安全发布** | 沙箱逃逸集、路径收口属性测试、env 泄漏、审批 fail-closed、保存规则负例全过；prompt injection 测试集 0 高危逃逸 | shell/写工具在默认开启沙箱前不得启用；未通过则维持只读/干跑模式发布 |
| **G4 回放诚实性** | 所有“确定性回放”断言都基于录制 fixture；不出现“真实重执行 100% 确定”的表述或测试依赖 | 修正文案与验收用例 |

### 12.3 范围边界与 backlog

- MVP = P0 与 M0–M6 的全部交付物，包括 TUI、Web/IDE、MCP、子代理、技能、`patch`、图片/PDF 附件；本规格没有“后置”项。
- 不做任何真实世界重执行的确定性保证；不承诺跨模型供应商的统一行为等价（只要求降级 Adapter 满足契约）。
- 不采用 everything-is-plugin：不提供替换 loop、审批、日志、守卫的插件 API。
- 不在 MVP 自动下载或安装语言服务器与任意外部工具；不自建模型训练或推理服务。
- backlog（不在本规格验收范围）：Windows 支持、远程或多租户服务端、除 DeepSeek 外供应商的完整 Adapter（只保留降级契约与测试桩）、语音或浏览器控制、跨设备同步、自动更新。Linux x86-64/arm64 的 P0 补验与发布前安全验证是已排期的 CI 项，不属于 backlog（ADR 0002）。

### 12.4 默认值与硬上限

| 参数 | 默认值 | 类型 | 依据或标定 |
| :--- | :--- | :--- | :--- |
| 上下文压缩阈值 | 窗口 75% | 默认，可调 | 待 M5 用压缩频率、成本、失败率标定 |
| 单条工具输出外置阈值 | > 2,000 行或 > 50 KiB | 默认，可调 | 与 read 分页对齐；M5 标定 |
| read 单页上限 | 2,000 行或 50 KiB；单次硬上限 2 MiB | 默认 + 硬上限 | OpenCode 借鉴 |
| glob / grep 默认上限 | 100 条 / 100 行；30 秒超时 | 默认 | OpenCode 借鉴 |
| shell 前台超时 | 2 分钟 | 默认 | OpenCode 借鉴 |
| 流空闲超时 | 5 分钟 | 默认 | DSH 借鉴 |
| EHABI 单帧上限 | 16 MiB，超出走 blob 引用 | 硬上限 | 协议约束 |
| EHABI credit 窗口 | 32 帧 | 默认 | M2 微基准标定 |
| 每 turn 步数检查点（软额度） | 每 24 步写检查点通知并刷新额度，不终止回合 | 默认 + 重置规则 | §3.5 |
| 每 turn 步数硬上限 | 64；不随 steer 重置 | 硬上限 | §3.5 |
| 每失败码重试 / 单 step 总尝试 | 2 / 5 | 硬上限 | §4.6 |
| 截断续写次数 | 每 step 2 次 | 默认 | §4.6 |
| 无进展窗口 | 连续 6 step | 默认 | M5 标定 |
| 每会话后台任务 | 4 | 硬上限 | §5.9 |
| 单后台任务输出 | 16 MiB，滚动截断 | 硬上限 | §5.9 |
| 每会话 blob 配额 / 数据目录软上限 | 1 GiB / 10 GiB | 默认，可调 | §8.3 |
| 步前快照保留 | 每会话最近 20 个步骤 | 默认 | §8.3 |
| 保存规则 pattern | shell 禁裸 `*`；edit/write/patch 禁 `*` 与 `**` | 硬约束 | §5.4 |
| 每 turn Token / 时间预算 | 默认只强制步数硬上限；Token（`turnTokenBudget`）与时间（`turnTimeBudgetMs`）预算由用户在 `ruyi.json` 开启 | 默认，可配 | §3.5 |
| 活跃内核进程上限 | 4 | 默认，可调 | §8.3 |

---

*文档结束。修改本规格需同步更新受影响里程碑的验收用例、`protocol/` 契约版本与 `docs/gates/` 证据。*
