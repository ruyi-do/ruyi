# 新一代 DeepSeek-Native Effect-Driven Harness 规格与实施方案

> 版本：v2（实施规格，取代 v1 需求规格书）
> 范围：MVP = 本文全部功能。里程碑只表达依赖顺序与验收标准，不含工期预估。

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
| D10 | **交付方式**：按功能依赖分里程碑（M0–M6），每个里程碑以可测验收关闭；不设工期。 |

---

## 1. 总体架构

### 1.1 分层与组件

```text
┌────────────────────────────── 客户端层（纯视图，无状态权威） ──────────────────────────────┐
│  TUI (Go)            CLI headless            Web / IDE 插件（后续层）                        │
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
- 内核 → 宿主的方法：`log.append`、`tools.analyze`（纯函数：解析 + 受限 JSON Schema 校验 + 归一化 + 资源提取，无副作用）、`llm.call`（流式）、`fs.read`、`fs.write`、`shell.exec`、`net.fetch`、`lsp.query`、`permission.ask`、`question.ask`、`snapshot.create`、`snapshot.restore`、`blob.put`、`blob.get`、`clock.now`、`random.bytes`。
- 宿主 → 内核：JSON-RPC 响应、`$/stream`（流式分片，credit 窗口 32 帧背压）、`$/cancelRequest`（来自客户端中断，映射到宿主 AbortSignal / 杀进程组）、`$/shutdown`。**用户命令与输入一律进入 Inbox，由内核 `claim`，不直接注入内核。**
- 每个 effect 请求带唯一 `effectId`（ULID）与能力令牌；宿主按 `effectId` 做 at-most-once 去重，重复同 id 的变更类请求返回同一结果或拒绝，绝不再次执行。
- 错误分为两类：传输/协议错误（JSON-RPC `error.code`）与领域结果（`LlmFailure.code` 等，放在正常响应或 `finish` 里）。所有失败在宿主侧归一，内核按代码路由。
- **内核二进制只链接 stdio 通道服务**；文件、网络、进程、时钟、随机数、审批全部经 EHABI。禁止 FFI 绕过（Review 检查项）。

### 1.4 信任模型（修正 v1 的 “Root of Trust” 提法）

| 资产 | 权威 | 说明 |
| :--- | :--- | :--- |
| 策略决定（什么能做、何时晋升输入、预算） | **Blood 内核** | 唯一来源；编译期闭合 Effect 集合保证内核无法做词汇表之外的 I/O。 |
| OS 强制（实际读写什么、能不能出网、沙箱） | **宿主执行安全层** | 独立于内核校验：从日志折叠当前 `policy/set` 快照 + 路径收口 + 能力令牌字段一致性 + 沙箱配置。内核被绕过策略（或未来 Bug）也出不去。 |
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

| 模式 | LLM 调用 | 只读类 Effect（读文件/检索/LSP） | 变更类 Effect（写文件/Shell/网络/快照） | 审批 | outcome 标记 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| Real | 真实调用并记录原始流 | 真实执行 | 真实执行（沙箱 + 能力令牌） | 按规则真实询问，fail-closed | `ok` / `error` / `cancelled` |
| DryRun（干跑审批） | 默认真实调用（可指定 fixture） | 真实执行（不产生写入） | **不执行**：返回 `simulated` 结果（patch 预览、命令行、目标路径、`would_allow / would_ask / would_deny`），循环继续 | 求值但不弹窗，结果只记录 | `simulated` |
| Replay | 按 `requestHash` 回放录制的流；哈希不匹配 → `REPLAY_MISMATCH` 硬失败 | 返回录制结果，不触达 OS | 返回录制结果，不执行 | 返回录制的审批结果 | `replayed` |

三模式共用同一内核二进制与同一状态机；差异只在宿主 EHABI 端点（§3.7）。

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
| `user/message` | Surface | `{content, source, inputId?, delivery?}`；source.kind ∈ user·steer·queue·inject·runtime-context·policy-notice | append |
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
| `policy/set` | 日志 | `{key: preset·approval·route, value}` | 日志是生效策略的权威 |
| `approval/asked` / `approval/decided` | 日志 | `{approvalId, callId?, toolName, reason?}` / `{approvalId, outcome}` | 宿主写入；不进模型对话 |
| `question/asked` / `question/answered` | 日志 | AskUser 的问答对 | 可选层 |
| `effect/intent` | Journal | `{effectId, kind, callId?, argsHash, capability, mode}` | 派发前落盘 |
| `effect/outcome` | Journal | `{effectId, status, resultRef?, error?, durationMs?}`；status ∈ ok·error·cancelled·simulated·replayed·unknown | 每个 intent 恰好一个 outcome（恢复时补齐 unknown） |
| `snapshot/created` | 快照 | `{snapshotId, turn, step, phase: pre·post, repoOid}` | |
| `revert/staged` / `revert/committed` / `revert/cancelled` | 快照 | `{targetSeq, snapshotId}` 等 | committed 后投影忽略 `targetSeq` 之后的对话 |
| `loop/tripped` | 策略 | `{rule, detail, action}` | 见 §3.5 |
| `session/end-seed` | 会话 | `{inherited?: true}` | fork 子会话的继承边界（后置） |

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
      PRIMARY KEY(session_id, seq));
input(session_id TEXT, input_id TEXT PK, delivery TEXT, kind TEXT, idempotency_key TEXT,
      content_json TEXT, status TEXT, admitted_at INT, promoted_seq INT, reason TEXT,
      UNIQUE(session_id, idempotency_key));
blob(hash TEXT PK, size INT, kind TEXT, created_at INT);           -- 字节存内容寻址文件
snapshot(id TEXT PK, session_id TEXT, turn INT, step INT, phase TEXT, repo_oid TEXT);
revert(session_id TEXT, target_seq INT, snapshot_id TEXT, status TEXT, PRIMARY KEY(session_id, target_seq));
```

- 触发器保证 `event` 只允许 INSERT；导出 JSONL 与 vN→vN+1 迁移链（参照 DSH 的 generation/迁移思路）。
- SQLite：WAL，`synchronous=FULL`；**flush 屏障**：每次 `llm.call` 派发前、每次工具批次派发前、`effect/intent` 落盘后、`turn/end` 后调用 `fsync`。`effect/outcome` 与对应 `tool/result` 同一事务提交。
- Blob：大输出、原始 SSE 归档（可选）、附件按 sha256 内容寻址写入 `blobs/`；事件只存引用。

**崩溃恢复算法**（宿主在 `Idle` 前执行，结果追加到日志）：

1. 取会话写锁，加载日志并做格式校验/迁移；重建 surface 与投影缓存。
2. 若最后一个 turn 未关闭：补 `turn/end {reason: 'interrupted'}`。
3. 扫描无 outcome 的 `effect/intent`，按 §3.3 幂等表处理：只读/可重放类记 `unknown` 并允许重新派发；事务写类先对账文件哈希；`ShellExec` 记 `unknown` 并写入运行时上下文通知，绝不自动重跑。
4. 未决 `approval/asked` 补 `approval/decided {outcome: 'cancelled'}`；未决 `input` 保持 `admitted`。
5. 不自动晋升 queue；steer 仅在下一个安全边界按常规规则交付。内核进程重新拉起后从日志恢复至 `Idle`。

### 2.5 输入队列与交付语义（OpenCode 借鉴）

- `input/admitted` 必须先于 HTTP 202；`UNIQUE(session_id, idempotency_key)` 保证重连重发幂等。
- 两种交付：`steer`（默认）在当前工具批次结算后的**安全边界**交付，可在一轮内多次插入；`queue` 只在会话即将空闲时逐条交付一条，交付后重新评估 continuation。一批 steer 只重置一次步数额度。
- 控制型输入（`kind: control`：`mode.set`、`approval.set`、`compact`、`revert.stage|commit|cancel`、`route.set`）与提示词同队列有序，在安全边界应用；`compact`/`revert` 是屏障项：steer 在它们之前停止交付，避免跨越压缩/回滚边界。
- 晋升是原子事务：`append user/message(surfaceOp=append, sourceEventSeqs=[admittedSeq])` + 更新 input 状态；恢复只依赖日志中的输入/prompt/attempt/tool 状态，不存在“持久 drain”实体。
- 取消输入：`input/cancelled`；已晋升的则由中断路径处理（§3.4）。

### 2.6 审计、保留与脱敏

- 原始 SSE（可选）、推理内容、审批结果、耗时、缓存命中都在日志或 blob。导出前按密钥模式（`*_KEY`, `*_TOKEN`, `*_SECRET`, `password=`）与路径正则脱敏；原文仅本地保留。
- 日志默认本地保留策略可配（按会话/大小上限归档压缩）；导出 JSONL 可重放。
- 审计视图（原始日志 + 流）与模型视图（投影）分离；人类会话视图是第三种投影（append 原文，不经压缩遮罩）。

---

## 3. 效应内核（Blood）

### 3.1 Effect 契约（闭合词汇表，v0）

内核**只能**发起以下 Effect；未知 kind 由宿主拒绝并记 `CAPABILITY_UNKNOWN`。每个 Effect 的 `params` 必须包含能力令牌（§3.2）；结果统一为 `Result<T, StructuredError>`。

| Effect kind | 操作 | 入参要点 | 结果 | 崩溃/重试策略（§3.3） |
| :--- | :--- | :--- | :--- | :--- |
| `LLMCall` | 单次供应商尝试（含续写标记） | `PreparedCall`：request/header、模型视图、continuation?、replay 策略 | `Stream<StreamChunk>` + terminal finish+usage | 只读可重派（新 `effectId`，记 attempt） |
| `FsRead` | `read` / `glob` / `grep` / `stat` | 路径、行范围、模式、上限 | 结构化内容或句柄（大输出已外置） | 只读可重派 |
| `FsWrite` | `edit` / `write` / `patch` | 原子补丁（前置哈希、后置哈希）、路径集合 | 变更路径、diff 元数据、快照引用 | 前置/后置哈希对账后可幂等 |
| `ShellExec` | 命令执行 / 后台任务 | argv 或命令串、workdir、超时、TTY、沙箱档 | 退出码、stdout/stderr 句柄、结构化状态 | **at-most-once**；unknown 不自动重试 |
| `NetFetch` | HTTP(S) 抓取 | URL、格式、超时、出网策略 | 内容句柄 | 只读可重派（有审计） |
| `LspQuery` | definition / references / symbols / diagnostics | 文件、位置、能力 | 结构化列表（截断） | 只读可重派 |
| `AskPermission` | 单次动作审批 | callId、工具名、资源、原因 | `allowed-once` \| `rejected` \| `cancelled` \| `unavailable` | 可重问；关闭时取消 |
| `AskUser` | 交互式提问 | 问题列表与选项 | 回答或取消 | 可重问 |
| `Snapshot` | create / restore | 步前后快照、回滚路径集 | snapshotId / 恢复结果 | 幂等（按 id） |
| `Blob` | put / get | 内容寻址 | 句柄 / 字节引用 | 幂等 |
| `ClockNow` / `Random` | 取值 | 无 / 字节数 | 值（入日志） | Replay 用录制值 |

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

- **内核**：纯函数 `decide(effectRequest, policySnapshot) → {decision: allow|ask|deny, token?}`；`ask` 先经 `AskPermission`，仅 `allowed-once` 后签发令牌；`deny` 直接不派发。令牌不含 OS 资源句柄；只是“这一次动作”的绑定凭证（通道信任 + 不可伪造的审计绑定，不是零信任签名）。
- **宿主**：独立折叠日志中的 `policy/set` 得当前策略快照；校验令牌字段与请求一致（kind/ops/resources/write/capId 存在且未用过且未过期）、资源做**第二次**路径规范化与敏感目录拒绝、按预设取沙箱档。任一不符 → `CAPABILITY_DENIED`，记 `effect/outcome(error)`，内核把拒绝渲染成 `tool/result(isError)`。
- **规则模型（OpenCode 借鉴）**：规则 `{action, resource, effect: allow|ask|deny}`，`*`/`?` 整值通配，后匹配者胜；全局规则在前、预设/agent 规则追加在后；操作多资源时“任一 deny 即 deny，否则任一 ask 即 ask，否则 allow”；未匹配默认 `ask`。保存的审批 pattern 是项目级 allow 规则，永不覆盖配置中的 deny。硬策略层（`policies`）在规则之后只可把 allow/ask 降为 deny。
- **默认 Base 规则**：`read/glob/grep/lsp` 工作区内 allow（`*.env`、`*.env.*` 为 ask，`*.env.example` allow）；`edit/write/patch` 工作区内 allow、工作区外一律 deny（不采用 OpenCode 的 external_directory 默认 allow）；`shell` ask；`webfetch/websearch` ask；`question` allow；`external_directory` 默认 deny。
- **预设**：`Plan` = 只读工具（read/glob/grep/lsp）+ `FileIO` 只读 Handler；`edit/write/patch/shell` deny（不提供“拒写不拒读”的漏洞）；`Build` = 全工具按上述规则。预设切换是 `policy/set` 事件，只在安全边界生效；因工具声明变化，下一请求 `startsSeries`（冷启动计账）。
- **Shell 扫描器**：仅用于规则匹配与目录推断（解析 bash/zsh/sh/pwsh 的子命令、`cd`、重定向、动态求值保守处理）；**不是安全边界**，解析不清的命令按 ask/deny 处理，隔离由沙箱负责。

### 3.3 Effect Journal：intent / outcome 与崩溃对账

- 派发前：`effect/intent {effectId, kind, callId?, argsHash, capability, mode}` 落盘 + fsync。
- 结算后：`effect/outcome {effectId, status, resultRef?, error?, durationMs?}`；与 `tool/result` 同事务。
- 取消：内核收到 `$/cancelRequest` → 对每个在途 effect 发 `$/cancelRequest(effectId)` → 宿主中止/杀进程组 → 作为 `status: cancelled` 的 outcome 记录（若宿主无法确认副作用是否已发生，则 `unknown`）。
- 恢复时对账按 kind：

| kind | 无 outcome 时的处理 |
| :--- | :--- |
| `FsRead`、`LspQuery`、`NetFetch`、`Blob.get` | 记 `unknown`；需要时以新 `effectId` 重新派发（只读、有日志） |
| `LLMCall` | 记 `unknown`（可能已计费）；以新 `effectId` 重新请求并作为新 attempt 记录 |
| `FsWrite` | 若文件当前哈希 == 令牌/入参中的 `afterHash` → 补记 `ok`（已生效）；若 == `beforeHash` → 未生效，按策略重新派发；否则记 `unknown` 并通知用户冲突 |
| `ShellExec` | 记 `unknown`，追加运行时通知（“上一轮命令可能已执行”）；绝不自动重试；若存在步前快照则提示可回滚 |
| `AskPermission` / `AskUser` | 当前请求记 `cancelled`，无需恢复 |
| `Snapshot` / `Blob.put` | 幂等，按 id/哈希对账 |
| `ClockNow` / `Random` | Replay 取录制值；Real 模式记 `unknown` 后重新取值（本身无副作用） |

### 3.4 状态机

**循环状态**（内核控制状态）：`Idle`、`Claim`、`Assemble`、`Think`、`Act`、`Settle`、`Compact`、`Recover`、`Finish`。
**不是循环状态**：`Plan` / `Build` 是预设（策略包）；`Approval` 是 `Act` 内的等待子状态（由 `AskPermission` 阻塞）；`Error` 是 `Recover` 的触发来源；`Finish` 是状态。

| # | 当前 | 触发 / Guard | 动作（Effect、日志） | 下一状态 |
| :- | :--- | :--- | :--- | :--- |
| T1 | `Idle` | Inbox 有可交付项（prompt 或控制项） | 写 `turn/start` | `Claim` |
| T2 | `Claim` | 无可交付项（竞态/空） | — | `Finish(empty)` |
| T3 | `Claim` | 可交付 prompt / steer 批次 / 1 条 queue | 应用排在前面的控制项（写 `policy/set` / `revert/*`）；prompt 晋升为 `user/message(append)`；重置步数额度（steer 批次重置一次）；写 `step/start` | `Assemble`（控制项为 `compact` → `Compact`） |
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
| 步数预算 | 每 turn 24 步（硬上限 64） | L3：`turn/end(budget)` |
| Token 预算 | 每 turn 输入+输出 token 上限（可配） | L3 |
| 重试预算 | 每个失败码最多 2 次尝试；瞬态退避 + 抖动，总尝试 ≤ 5 | 按 §4.6 终止 |
| 时间预算 | 每 turn wall-clock 上限（可配） | L3 |

**4) 进展标记**：成功 `FsWrite` 且内容有变、测试/构建退出码由非零转零、`tool/result` 为首个新成功结果、用户新 steer 晋升——均重置“无进展”计数；步数额度仅在 steer 批次晋升时重置（OpenCode 语义）。
**5) 取消/中止语义**：L3 触发时若工具在途先取消并等结算，再 `turn/end(budget)`；L1/L2 的注入消息作为 append-only 通知进入下一 step，不篡改历史。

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
7. **测试不变量**：同一系列内，请求 n+1 的规范化 token 序列必须以请求 n 的序列为前缀（允许尾部新增）；replace/revert 后首请求必须标新系列。运行时可在 debug 模式校验并写 `prefix/violation`。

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
  → 内核：tool/result 落盘（surface append，保持 call 顺序） + effect/outcome
```

单调 guards（内核侧，不可被插件放宽）：Plan 预设禁写；工作区外写拒绝；`*.env` 读 ask；写意图前读取检查（read-before-edit，找不到未读文件的写/改就拒绝对话内编辑或要求先读）；同一批内冲突检测（§5.3）。

### 5.2 工具目录（全部随 MVP 交付；按里程碑启用）

| 工具 | 参数要点 | 行为/限额（OpenCode 借鉴） | 权限 action |
| :--- | :--- | :--- | :--- |
| `read` | path, offset?, limit? | 带行号；单页 ≤ 2000 行或 50 KiB；超长行截断；二进制图片/PDF 以附件交给模型（后置） | `read` |
| `glob` | pattern, path?, hidden?, limit? | 默认 100 条、30 秒超时 | `glob` |
| `grep` | pattern, path?, include?, literal?, caseSensitive?, limit? | 正则；默认 100 行、30 秒；退出码 1 映射 `empty` | `grep` |
| `edit` | path, oldString, newString, replaceAll? | oldString 必唯一匹配（否则报错）；原子写；写后按配置运行 formatter | `edit` |
| `write` | path, content | 创建父目录；原子替换；formatter | `edit` |
| `patch` | patchText（Add/Update/Delete/Move 多文件） | 仅当 Adapter 能力声明支持该模型格式时进入工具表（DeepSeek 先不暴露，除非契约验证通过） | `edit`（每个受影响路径） |
| `shell` | command, workdir?, timeout?, background? | 默认 2 分钟前台超时；后台任务返回句柄并通知；大输出外置；沙箱强制 | `shell`（扫描器子命令） |
| `question` | questions[] | 暂停执行向用户提问；不可交互客户端取消 | `question` |
| `todowrite` / `todoread` | 任务列表 | 会话内任务跟踪（可选层） | — |
| `lsp` | kind: definition/references/symbols/diagnostics, file, line?, character? | 结果截断外置；LSP 进程由宿主管理 | `lsp`（或归 read） |
| `webfetch` | url, format | 超时 ≤120s；仅文本；大输出外置；结果视为不可信数据 | `webfetch` |
| `websearch` | query | 通过宿主搜索适配器 | `websearch` |
| `subagent`（后置） | agent, prompt, sessionID? | 子会话 fork seed + 独立 Inbox/日志；权限 ≤ 父预设；结果回传为工具结果 | `subagent` |
| `skill`（后置） | skillId | 把技能指令作为上下文注入 | `skill` |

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

- 规则见 §3.2；审批选项：`Allow once`（`allowed-once`）、`Allow always`（保存工具建议的 pattern 为项目级 allow 规则）、`Reject`（拒绝当前且连带拒绝该会话其余待批请求）。
- `ApprovalPolicy ∈ {ask, never}`：`never` 在 answerer 前判 `rejected`（无人值守/CI）；无回答者、回答者抛错/返回非法值 → `unavailable` → 拒绝；`allowed-once` 只对当次请求有效；每对 asked/decided 必须原子落盘，不写 audit pair 就拒绝授出许可。
- 审批展示必须包含真实 `callId` 关联的工具参数、目标路径、脱敏后的命令/命令行；不复制会漂移的第二份参数渲染。
- `question` 工具是 AskUser Effect，不用于权限。

### 5.5 能力执行与 OS 沙箱

**路径收口算法**（宿主执行层，内核也做一次同构预检）：

1. 根集合 = 会话 `workspaceRoots`（默认仅工作区 + 显式 `add-dir` 的物理绝对目录）；`external_directory` 默认 deny；任何根外路径先被拒绝，再谈 `allow` 规则。
2. 规范化：对目标路径取最近的已存在祖先做 `realpath`（解析全部符号链接），再拼回规范化的不存在尾部；拒绝 `..` 逃逸、空字节、设备文件、FIFO；macOS 大小写不敏感与 Unicode 归一化后比较；Windows 预留（不在 MVP）。
3. 所有文件打开使用“锚定根目录”的方式（能拿到 `openat`/`O_NOFOLLOW` 时用；否则 realpath + 写前二次校验，减少 TOCTOU）。写入采用同目录临时文件 + fsync + rename，保留权限位；失败不破坏原文件。
4. 敏感路径硬拒绝（即使位于工作区内也拒绝写、根外一律拒绝读）：`~/.ssh`、`~/.aws`、`~/.gnupg`、`~/.kube`、`~/.config/gcloud`、`/etc/shadow` 等凭证/密钥位置；工作区内 `.env`/`.env.*` 读为 ask（`.env.example` allow）；写 `.git/` 内 hooks 等为 ask。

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
- **快照是 best-effort**：快照失败记日志并继续；effect journal 仍是副作用事实来源；恢复时两者结合（§3.3）。

### 5.8 LSP 集成

- 宿主为已安装且被检测到的语言服务器按需拉起连接（stdio），不自动下载安装；按文件扩展名路由；单服务器失败不影响主流程，工具结果里报不可用。
- 查询：`definition` / `references` / `documentSymbol` / `workspaceSymbol` / `diagnostics`；结果截断（默认 ≤ 200 项或 32 KiB，超出外置句柄）；位置 0-based LSP ↔ 1-based 展示的转换在宿主完成。
- `read` 返回文本后，可选把该文件的诊断摘要作为工具结果附加（不自动修改前缀，作为 tool/result 内容的一部分或下一批的 additionalContext）；不强制。

---

## 6. 上下文工程

### 6.1 Token Meter

- 估算：按路由计费口径的估算器（文本 token ≈ 字符/4 的保守系数，工具 Schema 单独计），在 `Assemble` 前给内核压力值；provider 返回的权威 `usage` 作为锚点校正后续估算（每步校准）。
- 计账：`TokenUsage`（§4.1）+ 价格表（`input/cacheRead/cacheWrite/output/reasoning` 单价，按模型 profile 配置）；成本归因到 step/turn/会话/系列/冷启动原因。
- 上下文窗口：`request/context.contextWindow` 来自 Adapter 模型元数据；压力阈值默认 75%（可配），触发 `Compact`。

### 6.2 大输出外置（写入即外置）

- 阈值：单条工具/读取内容 > 2,000 行或 50 KiB（或配置值）时，宿主在**构造 `tool/result` 的那一刻**就把完整内容写入 Blob Store，模型面只得到确定性格式的句柄摘要：
  ```text
  [blob sha256:ab12… | 18,432 lines | 412 KiB]
  preview: <前 20 行 + 尾部 10 行>
  read handle: blob:ab12…  (use `read` with blob id + offset/limit)
  ```
- 模型可再 `read(blobId, offset, limit)` 精确取用；句柄文本由宿主确定性生成，同一 blob 永远同文本。
- 严禁先发全文再在后续轮次缩成摘要（会砸穿前缀缓存）；也严禁把外置改写当作 replace（不需要）。
- 原始 SSE 归档同样存 blob（可选），`assistant/message.stream` 存放紧凑的时间块流（同 DSH 的 `AssistantStreamAccumulator` 思路）。

### 6.3 分层压缩

- 触发：`Assemble` 前或 `Settle` 时压力 ≥ 阈值，或 `CONTEXT_WINDOW_EXCEEDED`，或用户 `/compact` 控制项。
- 选择被压缩区间：从最旧的 surface 节点开始，**永不压缩**当前 system 头节点、最近 N 步保留工作集（含最近一条 user 消息及其之后）、当前在途工具批次相关节点；区间必须连续、以节点边界为准。
- 生成：优先用辅助低成本路由（thinking off）做摘要，摘要提示词固定且不带工具；摘要结果写成 `compaction/summary` 事件并携带 `surfaceOp: replace {startSeq, endSeq}` 与 `sourceEventSeqs`；摘要内容稳定持久，后续复用。摘要失败或预算不足 → 机械兜底摘要（文件清单 + 最近命令结果 + 未决任务），标 `strategy: mechanical`。
- 摘要之后：首次请求 `startsSeries: true`、`cold_start(reason=series)`；系统提示重建按 DSH 语义（下一次尝试把初始 system 节点替换为当前 instructions）；人类会话视图仍显示原文。
- 压缩不修改 `request/header.tools` 与静态系统节文本本身；若必须改（例如清理某个运行时 system 节）走 replace 并明确新系列。
- **验收不变量**：压缩后请求的 `requestHash` 与旧系列不同；`sourceEventSeqs` 覆盖所有被遮罩节点；被遮罩原文仍可经人类投影与 fixture 回放访问。

---

## 7. 可观测性与评测

### 7.1 指标（每 step / turn / session 聚合，本地存储 + 可选 OTLP 导出）

- 时延：排队（admitted→promoted）、装配、TTFT、推理/输出分段、工具段（按工具名）、审批等待、总 turn；按 Turn 统计 **P50 / P95**。
- 缓存：每次请求 `cacheReadTokens`、`inputTokens`、`cacheWriteTokens`、命中率、`startsSeries` 原因分布、按 turn 的冷启动次数。
- 成本：每任务 token 与金额（缓存价/未缓存价/输出价分开）、每 step 成本、压缩/辅助调用成本占比。
- 质量/行为：步数、工具调用数、重试次数（按错误码）、`loop/tripped` 次数、审批次数与拒绝率、沙箱拦截次数、`unknown` effect 数、压缩次数与压缩比、人工介入次数。
- 事件导出：结构化 JSONL 可选落盘；OpenTelemetry span 命名为 `turn.{id}.step.{n}`（可选层）。

### 7.2 评测与不变量测试套件（M0 起建立）

- **不变量测试**：
  1. 日志只追加（UPDATE/DELETE 触发器 + 属性测试）；fold 满足 surface 语义（随机事件序列生成）。
  2. 路径收口属性测试：任意路径/符号链接/Unicode 组合都不能逃出根，敏感目录必拒。
  3. 前缀不变式：同系列相邻请求 token 序列前缀关系；replace/revert 后必为新系列。
  4. Replay 确定性：同一 fixture 重放两次的日志投影哈希与最终模型视图哈希一致；篡改请求内容必 `REPLAY_MISMATCH`。
  5. 崩溃注入：在 effect intent 前/后、outcome 前/后、审批中途、tool/result 写入前/后 `kill -9`，按恢复算法重开后不变量全部成立、无重复副作用。
  6. 沙箱逃逸集：写根外、读 `~/.ssh`、符号链接逃逸、网络外连、环境变量泄漏、后台进程残留、fork 炸弹。
  7. 并行冲突：同路径双 edit、edit+shell、patch 交叠路径不产生竞态（结果顺序确定）。
  8. 防死循环：固定 fixture 触发各规则并断言动作（通知/暂停/中止）与日志。
  9. 审批：无回答者/抛错/超时/`never`/拒绝连带 → 全部拒绝且 audit pair 成对。
- **端到端任务集**：≥ 20 个真实仓库多步编码任务（改 bug、加测试、重构、运行测试修复），固定 seeds/输入 fixture；记录基线指标（缓存命中率、每任务 token 成本、步数、无效步数、人工介入、沙箱拦截率）。
- **对照定义**：基线具体到“哪个 harness 的哪个版本 + 哪个模型路由 + 相同任务集”；“无效步数”定义为：未引起工作区/测试/计划状态变化的 step，或触发 `loop/tripped` 的 step。对比结论必须附测量脚本与原始数据。

---

## 8. 客户端与协议

- 宿主提供本地 HTTP API + SSE 事件流（OpenAPI 规范导出）：`session.create`、`session.prompt {delivery: steer|queue, idempotencyKey}`、`session.interrupt`、`session.approval.respond`、`session.question.answer`、`session.subscribe`（SSE：`agent/stream` 瞬态分片、`session/event` 持久事件通知、审批/提问请求）、`session.revert.stage|commit|cancel`、`session.mode.set`、`session.history`（人类投影）。
- 所有会话持久状态在宿主；客户端可随时断线重连并从 SSE 基线（带 `seq` 游标）续传；TUI 只做视图。
- **TUI（Go，bubbletea）**：渲染流式 text/reasoning/tool 卡片；输入框支持 `Enter=steer`、`Ctrl+X Enter=queue`（对齐 OpenCode 习惯）；审批弹窗（once/always/reject + 反馈）；undo/redo 快捷键；模式切换（Plan/Build）；状态栏显示 turn/step/token/缓存命中/沙箱模式；后台任务通知。
- **CLI headless**：`ruyi headless "task"`（stdout 最终答复，stderr 诊断；`--json` 输出事件流；`--session-id` 续跑；`--permission-mode` / `--approval-policy`）。
- **Web / IDE 插件**：后置层，复用同一 API（VS Code / JetBrains 走本地 HTTP+SSE），不引入第二套会话状态。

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
  host/                   # TypeScript (Node LTS) 宿主，pnpm 包
    src/ehabi/            # NDJSON JSON-RPC 服务端、流控、取消、错误归一
    src/session/          # SQLite EventStore、Fold/Projection、Inbox、恢复、迁移
    src/adapter/deepseek/ # DeepSeek Adapter、BlockAssembler、replayState、usage、retry 分类
    src/tools/            # 工具实现、tools.analyze（Schema 校验/归一化/资源提取）、并行调度、外置
    src/policy/           # 规则引擎、shell 扫描器、预设
    src/exec/             # 能力令牌校验、路径收口、Seatbelt/Landlock+bwrap、env 清洗、PTY
    src/snapshot/         # shadow-git 快照、revert 投影
    src/context/          # Token Meter、Blob/Spill、Compaction
    src/approval/         # 审批 broker、question
    src/server/           # HTTP + SSE API、OpenAPI、SSE 基线/续传
    src/obs/              # 指标、OTLP/JSONL 导出
  clients/tui/            # Go (bubbletea) TUI 客户端
  clients/cli/            # headless CLI（薄封装 host 的 headless profile）
  protocol/
    ehabi/                # 方法 schema、错误码、测试向量
    events/               # 事件目录 schema、投影规则版本
    deepseek/             # API profile（模型 ID、字段名、错误映射）
  tests/
    fixtures/             # 录制轨迹、Replay fixture、失序/畸形 SSE
    invariants/           # 属性测试、kill 注入、沙箱逃逸集、并行冲突、不变量校验
    eval/                 # 端到端任务集与基线脚本
  docs/                   # 本文档、ADR、威胁模型、操作手册
```

模块依赖方向：`clients → host(server) → host(各服务)`；`kernel` 只依赖 `protocol/ehabi` 的契约，不 import 任何宿主实现；`host/adapter` 只实现 EHABI 端点，不反向调用内核。

---

## 11. 实施计划（按依赖排序的里程碑；不含工期）

> 通用完成定义（DoD）：代码 + 测试 + 文档；相关不变量测试全部通过；`docs/` 中对应章节更新；无未关闭的阻断级缺陷。每个里程碑由可测验收关闭。

| 里程碑 | 依赖 | 交付物 | 验收标准（功能门槛） |
| :--- | :--- | :--- | :--- |
| **M0 契约冻结** | — | IR 类型、事件目录 v0、Effect 契约、EHABI v1 schema 与测试向量、状态机转移表测试向量、仓库骨架 | 类型/schema 可编译校验；每条不变量有对应测试用例条目；EHABI 请求/响应/流式/取消样例通过校验 |
| **M1 Blood 内核 + 三模式 Handler** | M0 | AgentLoop 全部状态与转移、Policy 引擎、Projection、防死循环、Journal 语义；内存宿主桩（mock 端点）；Real(mock)/DryRun/Replay 绑定 | 同一内核二进制在三绑定下通过同一套状态机测试；属性测试 + 模型检查覆盖 SM1–SM5；Replay 哈希不匹配硬失败；三模式 outcome 标记正确 |
| **M2 宿主底座与持久化** | M0, M1 接口 | TypeScript 宿主、EHABI 服务端、SQLite EventStore（只追加触发器）、投影服务、Inbox steer/queue、崩溃恢复、审批 broker、Blob Store、HTTP+SSE API 骨架、headless CLI 雏形 | 在 intent/outcome/审批/tool-result 各窗口 kill -9 可恢复且无重复副作用；断线重连/幂等键不重复入队；并发客户端有序；UPDATE/DELETE 被拒 |
| **M3 DeepSeek Adapter 与契约** | M2, M1 | DeepSeek Adapter（流请求、BlockAssembler、reasoning/replayState、usage 拆分、错误码与重试矩阵）、请求系列/header 机制、路由配置、fixture 回放 | 录制 fixture 逐块回放一致；畸形/交错/截断 SSE fuzz 通过；空流/超时/取消/上下文超限/推理回传被拒修复路径全部命中预期；requestHash 两次装配一致；前缀不变式测试通过 |
| **M4 工具、沙箱、快照与 Journal 集成** | M2, M3 | 工具目录（read/glob/grep/edit/write/shell/question/todowrite/lsp/webfetch）、`tools.analyze`（Schema 校验/归一化/资源提取）、工具管线、规则引擎 + shell 扫描器、能力令牌双校验、路径收口、Seatbelt / Landlock+bwrap 沙箱、后台任务/PTY 基础、shadow-git 快照 + undo/redo 投影、并行冲突调度 | 路径逃逸属性测试与沙箱逃逸集全过；env 泄漏测试通过；并行冲突用例无竞态；undo/redo 只恢复归属路径；崩溃恢复与 journal 对账通过；shell 在无沙箱平台拒绝启用 |
| **M5 上下文工程、防死循环与全功能联调** | M3, M4 | 大输出外置（写入即外置）、Compaction（模型摘要 + 机械兜底）、Token Meter、Plan/Build 预设与切换、按 step 路由与冷启动归因、LSP 工具收尾、防死循环策略调优、指标与评测脚本 | 前缀不变式与冷启动归因测试通过；各防死循环规则触发正确；压缩 sourceEventSeqs 完整；真实仓库多步任务端到端跑通；Replay 在录制 E2E 上确定性通过；评测基线报告产出 |
| **M6 客户端与扩展层** | M2 API, M4/M5 | Go TUI（流式渲染、steer/queue、审批、undo/redo、模式切换、状态栏）、Web/IDE 适配（后置）、策略层扩展清单（工具插件/压缩/技能/子代理）、可观测性导出、用户文档 | TUI 完整交互流程通过；两个客户端订阅同一会话实时一致；插件负例测试（无法改策略/日志/loop/审批/路径）；可观测性导出可用；最终验收清单全部关闭 |

实施约定：M0 冻结的契约变更必须走 ADR 修订并在受影响里程碑加回归测试；任何里程碑不得跳过不变量测试换取进度；`kernel/` 与 `host/` 可并行开发的前提是 M0 的 EHABI 测试向量先冻结。

---

## 12. 验收总表与功能闸门

### 12.1 必须始终成立的不变量（跨里程碑回归）

| 编号 | 不变量 | 验证方式 |
| :--- | :--- | :--- |
| I1 | Model-visible means logged；请求 = 日志 + 固定版本的纯函数 | 投影单测 + `requestHash` 一致性测试 |
| I2 | 日志只追加；模型视图改写只经 `replace` / `revert` 投影语义 | 触发器测试 + fold 属性测试 |
| I3 | 每个 Effect 有 intent 与 outcome；无令牌/无 intent 不产生副作用 | kill 注入 + 引擎测试 + 宿主校验负例 |
| I4 | 路径收口与敏感目录硬拒；工具环境无凭证 | 属性测试 + 逃逸集 + env 扫描 |
| I5 | 审批 fail-closed，`allowed-once` 唯一放行；audit pair 原子成对 | 审批负例测试 |
| I6 | 同系列请求前缀单调；修改前缀必开新系列并计冷启动 | 前缀不变式 + 录制回放 |
| I7 | 已记录轨迹回放确定性；requestHash 不符即 `REPLAY_MISMATCH` | 回放双跑哈希 + 篡改测试 |
| I8 | 预算有界；防死循环规则触发后按 L1/L2/L3 动作并留痕 | fixture 触发测试 |
| I9 | 并行工具批次对冲突资源绝不并发写；结果按 call 顺序落盘 | 冲突调度测试 |
| I10 | 策略层插件不能改变策略/循环/日志/审批语义 | 负例加载测试 |

### 12.2 功能闸门

| 闸门 | 条件 | 不通过时的处置 |
| :--- | :--- | :--- |
| **G1 Blood 可行性** | 在 macOS 15+ arm64 与 Linux x86-64/arm64 上构建 native 内核；stdlib 能完成 NDJSON 编解码、stdio I/O、结构化并发与取消传播；能对状态机跑属性测试/模型检查；不链接任何宿主文件/网络/时钟服务 | 内核改用 TypeScript 实现同一 Effect 契约/状态机/EHABI 客户端（“效应解释器”模式）；架构、契约、宿主、验收全部不变；ADR 记录原因与差异 |
| **G2 DeepSeek API 版本钉住** | profile 字段（模型 ID、thinking 参数、缓存计名字段、流字段、错误映射）有契约测试覆盖且与真实端点一致 | 更新 profile + 重录 fixture；旧录制仍可按 `profileVersion` 回放 |
| **G3 安全发布** | 沙箱逃逸集、路径收口属性测试、env 泄漏、审批 fail-closed 全过；prompt injection 测试集 0 高危逃逸 | shell/写工具在默认开启沙箱前不得启用；未通过则维持只读/干跑模式发布 |
| **G4 回放诚实性** | 所有“确定性回放”断言都基于录制 fixture；不出现“真实重执行 100% 确定”的表述或测试依赖 | 修正文案与验收用例 |

### 12.3 范围边界（本文明确不做）

- 不做任何真实世界重执行的“确定性保证”；不承诺跨模型供应商的统一行为等价（只要求降级 Adapter 满足契约）。
- 不采用 everything-is-plugin：不提供替换 loop/审批/日志/守卫的插件 API。
- 不在 MVP 自动下载/安装语言服务器或任意外部工具；不自建模型训练/推理服务。
- 不引入远程多租户服务端；仅本地优先（localhost API）。

---

*文档结束。修改本规格需同步更新受影响里程碑的验收用例与 `protocol/` 契约版本。*
