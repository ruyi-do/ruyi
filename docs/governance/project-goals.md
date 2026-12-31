# Project Goals & Success Scorecard

本文档汇总 `ruyi` **整体项目**与**各子系统**的成功度量标准、验收闸门、非功能预算与自动化检查入口。完整规格基线见 [deepseek_native_effect_driven_harness.md](../../deepseek_native_effect_driven_harness.md)（§7、§12），智能体第一性原理评审与优化宪章见 [evaluation-charter.md](./evaluation-charter.md)，客户端战略收口见 [ADR 0005](../adr/0005-desktop-only-client-consolidation.md)，TypeScript 契约/测试层退役见 [ADR 0006](../adr/0006-retire-typescript-contract-layer.md)，单写者身份见 [ADR 0007](../adr/0007-single-writer-identities.md)。

一键运行自动化度量面板：

```sh
make goals           # 默认：契约/架构守护 + Go host (-race) + Blood kernel 单测 + Flutter 桌面分析与测试
make goals-full      # 全量：追加 24 项 eval oracle 与 Blood ↔ Go 实时集成测试
cd tests/go && go run ./cmd/ruyi-goals --json   # 输出结构化 JSON 记分卡（适合 CI / 脚本消费）
```

---

## 一、整体项目成功标准

项目定位为 **Local-first、DeepSeek-native、Effect-Driven** 的编码 Agent 运行时，以 Flutter macOS 原生桌面工作台（`clients/desktop/`）作为唯一官方客户端。整体成功由以下五个维度共同衡量：

### 1.1 跨里程碑核心不变量（`I1`–`I11` & `A0`–`A7`）

| 维度 | 核心要求 | 自动化验证 |
| :--- | :--- | :--- |
| **日志即事实源（`I1`, `I2`）** | `Model-visible means logged`；SQLite `event` 表强制只追加（`BEFORE UPDATE/DELETE` 触发器）；模型视图只能通过 `project_log` / `surfaceOp` / `revert` 投影推导 | `tests/go/invariants_test.go`、`kernel/projection_tests.blood` |
| **能力令牌与隔离（`I3`, `I4`）** | 封闭 `EffectKind` 词汇表；所有能力型副作用须持有单次 Capability Token 与 `effect/intent` + `effect/outcome`；路径收口拒绝越权、符号链接逃逸与敏感目录；工具环境变量不含凭证 | `host-go/capability`、`host-go/workspace`、`host-go/executil` |
| **Fail-Closed 审批（`I5`）** | 仅 `allowed-once` / 合法 `savedRule` 放行；`approval/asked` 与 `approval/decided` 原子成对；通配规则受硬宽度限制（禁止 shell 裸 `*` 与写操作 `*`/`**`）且不可覆盖 `deny` | `tests/go/contract_test.go`、`host-go/ehabi` |
| **前缀与回放确定性（`I6`, `I7`）** | 同系列请求规范化序列化前缀单调；修改前缀必须开新系列并计冷启动；录制轨迹回放确定性一致，篡改或哈希不符即硬失败 `REPLAY_MISMATCH` | `tests/go/contract_test.go`、`host-go/ehabi` |
| **有界预算与不可覆写扩展（`I8`–`I11`）** | 防死循环 L1/L2/L3 按阈值触发；不设每回合步数硬上限（每 24 步检查点续跑）；可选 token/时间预算与不可覆写硬上限（后台任务 4、单帧 16 MiB 等）不可被配置、`steer` 或插件放宽；冲突工具写不并发 | `kernel/antiloop_tests.blood`、`kernel/loop_tests.blood` |
| **架构与单端守护（`A0`–`A7`）** | 零 `host/` 遗留代码（`A0`）；`protocol/` 与桌面客户端无跨层依赖与本地 DB（`A1`）；`host-go` DAG 无环且零孤立包（`A2`, `A5`）；21/21 EHABI 覆盖（`A3`）；8 表 2 触发器（`A4`）；`MITNC-1.0`（`A6`）；退役客户端 `tui`/`cli`/`web-ide` 不得复活（`A7`） | `tests/go/architecture_test.go` |

### 1.2 功能发布闸门（`G1`–`G4`）

| 闸门 | 判定条件 | 证据 / 当前状态 |
| :--- | :--- | :--- |
| **G1 · Blood 可行性** | P0 探针（native 构建、16 MiB NDJSON、9 项恶意 JSON fuzz、结构化取消、模型检查、EHABI 微基准、OS 沙箱）全过 | macOS arm64 已 8/8 通过（[G1.md](../gates/G1.md)）；Linux CI 报告待补归档（[ADR 0002](../adr/0002-macos-first-gate.md)） |
| **G2 · DeepSeek API 钉住** | 模型 ID、thinking 参数格式、缓存计账字段、流字段与推理修复经真实端点验证 | `1-verified`（[profile.json](../../protocol/deepseek/profile.json)） |
| **G3 · 安全发布** | 沙箱逃逸、路径收口、env 脱敏、fail-closed 审批、规则负例全过方可启用写/shell | macOS Seatbelt + Linux bwrap 已接入并有单测守卫 |
| **G4 · 回放诚实性** | 确定性回放断言严格限定于录制 fixture，禁止对真实世界重执行作确定性承诺 | `Replay` 强制校验请求 fixture 与 `REPLAY_MISMATCH` |

### 1.3 非功能时延与内存预算（§7.2）

详情与实测记录见 [perf.md](../gates/perf.md) 与 [bench-perf.sh](../../scripts/bench-perf.sh)：

| 指标 | 目标预算 | 最近实测 | 状态 |
| :--- | :--- | :--- | :--- |
| EHABI 小控制消息往返（≤64 KiB） | `p95 ≤ 2 ms` | `0.029 ms`（Blood 探针） | 达标 |
| EventStore 追加 + fsync | `p95 ≤ 10 ms` | `0.100 ms` | 达标 |
| 内核 `$/stream` 单分片开销 | `p95 ≤ 1 ms` | — | 待专项基准 |
| Host → 客户端事件可见时延 | `p95 ≤ 100 ms` | `0.241 ms`（Host → SSE） | 达标 |
| 步前 Shadow-Git 快照 | `p95 ≤ 150 ms`（≤10 万文件） | `79.78 ms`（5,000 文件） | 5k 达标，100k 待测 |
| 活跃会话宿主 RSS | `≤ 50 MB / active session` | `0.330 MB / session`（`RUYI_BENCH_RSS=1`，10 会话 × 50 事件实测；`host-go/httpapi/rss_bench_test.go`） | 达标 |

### 1.4 24 项基准评测与校准协议（§7.3）

- **本地 Oracle 回归（`make eval`）**：[tasks.json](../../tests/eval/tasks.json) 定义 16 dev + 8 holdout 共 24 项任务，由 Go 运行器 [ruyi-eval](../../tests/go/cmd/ruyi-eval/main.go) 映射到确定性单测、不变量与集成测试，作为每次变更的快速回归门禁。
- **在线 LLM 校准协议**：本地 oracle 基线锁定在 [baseline.lock](../../tests/eval/baseline.lock)（`deepseek-flash` / `1-verified`），正式对比要求每任务每臂至少 5 次运行，报告通过率均值、95% CI、离差、分层 token/金额（缓存/未缓存/输出）、缓存命中率与 `startsSeriesByReason` 冷启动归因、无效步数、`loop/tripped` 与沙箱拦截次数。2026-12-30 已用 24 个自包含 live 任务完成首轮 24×5 校准（`magpie/opencode-go/deepseek-v4.1-flash`，120/120 通过，Wilson 95% [0.969, 1.0]），锁定于 [tests/eval/live/baseline.lock](../../tests/eval/live/baseline.lock)，报告见 [iteration-51-live-eval.md](../gates/iteration-51-live-eval.md)。任务难度偏低，仅作为小型单/双文件任务的闭环基线。

---

## 二、各子系统成功度量

### 2.1 确定性内核（`kernel/` — Blood `0.0.27`）

- **成功标准**：
  - `AgentLoop` T1–T21 状态机转换正确；每 24 步检查点续跑，不设每回合步数硬上限。
  - 封闭 `EffectKind` 词表与单次 Capability Token 校验无绕过路径。
  - 防死循环规则（重复调用 2 次 → 第 3 次 L1 阻断；连续失败 3 次 / 无进展 6 步 → L2 提问暂停；显式 token/时间预算耗尽 → L3 终止）确定性触发。
  - `request_hash` 由内核针对确定性请求字节计算，`project_log`、`policy_fold`、`recovery` 与 `protocol/` 契约向量保持一致；`policyDigest` 以宿主返回的不透明 revision 透传。
- **验证入口**：`make kernel-test`、`make kernel-integration`、`bash probe/run-p0.sh`。
- **已知缺口**：Linux P0 探针报告待从 CI 归档。

### 2.2 唯一生产宿主（`host-go/` — Go `1.26`, 17 包）

- **成功标准**：
  - **协议与架构**：21/21 EHABI v1 方法（20 个 RPC 方法加 `$/cancelRequest` 通知）全实现（`A3`）；17 包 DAG 无环且零孤立包（`A2`, `A5`）；SQLite 8 表 2 触发器完整（`A4`）。
  - **持久与恢复**：只追加事件写盘、幂等入队与晋升、SHA-256 Blob 去重与配额 GC、`RecoverSession` 幂等且重启不重派发副作用。
  - **安全与三模式**：路径收口、Seatbelt/`bwrap` 沙箱与 env 清洗、fail-closed 审批与规则持久化；`DryRun` 零 OS/网络副作用、`Replay` 篡改必报 `REPLAY_MISMATCH`。
  - **工作流与可观测**：Shadow-Git 步前后快照及 stage/commit/cancel/redo；后台 PTY 任务（4/会话上限、16 MiB 输出上限、TERM→KILL）；67 条 HTTP+SSE 路由、`/metrics` 与 `/export`（JSONL/JSON/OTLP）。
- **验证入口**：`cd host-go && go test -race -count=1 ./...`、`go vet ./...`、三平台 `CGO_ENABLED=0` 交叉编译。
- **已知缺口**：10 万文件 Shadow-Git 基准待补；`webfetch` 已落地但默认关闭，需通过 `ruyi.json` 的 `enableWebfetch` 或 `--enable-webfetch` 启用。

### 2.3 共享契约与验证套件（`protocol/` & `tests/`）

- **成功标准**：
  - 零运行时外部依赖，严格保持层隔离（`A1`：不引入 `host/`、`host-go/` 或 `clients/`）。
  - 事件目录、效应/权限向量、EHABI 方法 Schema（[methods.json](../../protocol/ehabi/methods.json)）与硬上限表（[spec.go](../../tests/go/spec/spec.go)）在 Go / Blood / Dart 端一致（TypeScript 层已按 ADR 0006 退役）；`policyDigest` 为宿主 `pol.v2:<session>:<lastPolicyEventSeq>` revision，`requestHash` 为内核 `req.v2|` 字节哈希（ADR 0007）。
  - 24 项本地 eval oracle 保持 100% 通过。
- **验证入口**：`cd tests/go && go test -count=1 ./...`、`make eval`、`make contract-test`。
- **已知缺口**：live 24×5 任务集偏简单，大规模仓库/多轮长程评测集样本量仍需持续扩充。

### 2.4 桌面工作台（`clients/desktop/` — Flutter `3.50` / Dart `3.14`）

- **成功标准**：
  - **无状态客户端不变量**：`pubspec.yaml` 禁止任何本地数据库包（`A1`）；历史 TUI/CLI/Web-IDE 客户端保持移除（`A7`）。
  - **进程与连接可靠性**：托管或附着 `ruyi-host` / `ruyi_kernel`，异常退出不留孤儿进程；SSE 断线游标续传与帧节流合并。
  - **工作台闭环与分发**：工作区与会话全生命周期管理、流式对话与工具卡片、审批/提问与 `savedRule` 预览、Shadow-Git Diff 与回滚、PTY `xterm` 终端与 stdin/Kill、Provider Key（`0600 auth.json`）热加载、`Ruyi.app` + `.dmg` 可签名打包。
- **验证入口**：`cd clients/desktop && flutter analyze && flutter test`（含 `contract_test.dart` 与 `openapi_contract_test.dart`）、`bash scripts/package-macos-desktop.sh <version>`。
- **已知缺口**：Release 签名包下完整的 Hardened Runtime + TCC 目录实测自动化（见 [desktop-roadmap.md](../desktop-roadmap.md)）。
