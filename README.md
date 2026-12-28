# ruyi（如意）

一个 **DeepSeek 原生、效应驱动（Effect-Driven）** 的编码 Agent 运行时。会话事实全部存储在**只追加（append-only）SQLite 事件日志**中；确定性内核通过 EHABI 协议发出效应意图，宿主负责受控执行、权限裁决、快照回滚、崩溃恢复与沙箱隔离。

- **Kernel（Blood `0.0.25`）**：确定性 `AgentLoop`、策略引擎、上下文压缩、反死循环保护与状态投影（4,013 行）。
- **Host（主干 Go `1.26` `host-go/`；参考基线 `host/` 已冻结）**：**EHABI v1 20/20 全量对齐**、**39 个 HTTP 路由**、纯 Go SQLite `EventStore`、`Real/DryRun/Replay` 三模式、幂等 `RecoverSession`、GC/Revert 与 OS 沙箱（7,295 行，38 项 Go 测试）。
- **Clients（Go `1.24` `clients/tui/` & TS `clients/web-ide/`）**：统一单二进制 CLI+TUI（`ruyi` / `ruyi-tui`，2,444 行）与纯 HTTP+SSE Web/IDE 客户端。

设计规范见 [deepseek_native_effect_driven_harness.md](./deepseek_native_effect_driven_harness.md)（v3）；`host/` 退场路线与架构守护见 [ADR 0003](./docs/adr/0003-dual-host-and-unified-go-cli.md)。

---

## 技术栈总览

| 层级 | 目录 | 语言 / 运行时 | 规模（非测试） | 状态 / 测试 |
| :--- | :--- | :--- | ---: | :--- |
| **确定性内核** | [`kernel/`](./kernel) | Blood `0.0.25` | 4,013 行 | 主干 · `pnpm kernel:test`（40 项） |
| **Go 原生宿主** | [`host-go/`](./host-go) | Go `1.26` (`CGO_ENABLED=0`) + `modernc.org/sqlite v1.64.0` | 7,295 行 / 14 包 | **唯一演进主干** · 38 项 `-race` 测试（含零 TS E2E） |
| **TS 参考宿主** | [`host/`](./host) | Node.js `24+` / TypeScript + `node:sqlite` | 12,566 行 | **Frozen Reference Oracle** · `pnpm test`（152 项） |
| **共享契约层** | [`protocol/`](./protocol) | TypeScript（零运行时依赖） | 1,144 行 | RFC 8785 黄金向量 · `pnpm test`（21 项） |
| **统一 CLI + TUI** | [`clients/tui/`](./clients/tui) | Go `1.24` (`CGO_ENABLED=0`, 纯 stdlib) | 2,444 行 | **主二进制 `ruyi` / `ruyi-tui`** · 15 项测试 |
| **npm TS CLI** | [`clients/cli/`](./clients/cli) | Node.js `24+` / TypeScript | 1,365 行 | `@ruyido/ruyi@0.2.0`（过渡期保留） |
| **Web / IDE 客户端** | [`clients/web-ide/`](./clients/web-ide) | TypeScript / HTML | 540 行 | 纯 HTTP + SSE 客户端 |
| **架构守护与不变量** | [`tests/invariants/`](./tests/invariants) | Node.js `node:test` | — | `invariants`（7 项）+ `architecture`（6 项） |
| **CI / 瘦身发行包** | [`.github/workflows/`](./.github/workflows) | GitHub Actions (Node 24) | — | 5/5 Linux CI 绿灯 · 发行包仅含 `bin/*` + `protocol/` + `web-ide/` |

---

## 技术架构图

按**当前代码真实状态（`12155f0`）**组织的六层技术架构：

```mermaid
flowchart TB
    subgraph L1["L1 · 接入与交互层 (Stateless Clients)"]
        direction LR
        C1["ruyi / ruyi-tui (主)\nGo 1.24 stdlib · MVU"]
        C2["@ruyido/ruyi CLI (过渡)\nNode 24 · npm 0.2.0"]
        C3["Web / IDE\nTS · HTML (HTTP+SSE)"]
    end

    subgraph L2["L2 · 传输与契约层 (Protocols & Golden Contracts)"]
        direction LR
        P1["Host HTTP + SSE API\n39 Routes · Bearer · Origin Guard"]
        P2["protocol/\nRFC 8785 Canonical JSON · Vectors"]
        P3["EHABI v1 (20/20 Methods)\nJSON-RPC 2.0 NDJSON over stdio"]
    end

    subgraph L3["L3 · 宿主执行层 (Primary Go Host + Frozen TS Oracle)"]
        direction LR
        H1["host-go / ruyi-host (主干)\nGo 1.26 · CGO_ENABLED=0\n20/20 EHABI · DryRun/Replay · Recovery"]
        H2["host/ (Frozen Oracle)\nNode 24 · TS Reference\n仅维护契约与集成基准"]
    end

    subgraph L4["L4 · 确定性内核层 (Deterministic Kernel)"]
        direction LR
        K1["ruyi_kernel (Blood 0.0.25)\nAgentLoop T1-T21 · Policy Fold\nAnti-Loop · Compaction · Recovery"]
    end

    subgraph L5["L5 · 基础设施与隔离层 (Storage / Sandbox / Extensions)"]
        direction LR
        I1[("SQLite Append-Only\n8 表 / 2 触发器")]
        I2[("SHA-256 BlobStore\n引用计数 + GC")]
        I3["Shadow-Git\n快照 + Revert + GC"]
        I4["OS Sandbox\nSeatbelt / bwrap"]
        I5["LLM SSE Adapter\n8 Presets · toolCalls"]
        I6["LSP · MCP · Jobs\n4 Active / 32 Exited FIFO"]
    end

    subgraph L6["L6 · 质量守护与交付层 (CI Gates & Lean Release)"]
        direction LR
        G1["architecture.test.ts\nDAG · 20/20 EHABI · Schema 一致"]
        G2["Zero-TS E2E\nTestRealBloodKernelServeTurnWithGoHost"]
        G3["Lean Release Tarball\nruyi · ruyi-tui · ruyi-host · ruyi_kernel"]
    end

    C1 --> P1
    C2 --> P1
    C3 --> P1
    P1 --> H1
    P1 -. "参考基准" .-> H2
    P2 -. "Golden Digest / Schema" .-> H1
    P2 -. "Shared Types" .-> H2
    P2 -. "Canonical Parity" .-> K1
    H1 <--> P3
    H2 <..-> P3
    P3 <--> K1
    H1 --> I1
    H1 --> I2
    H1 --> I3
    H1 --> I4
    H1 --> I5
    H1 --> I6
    H2 -.-> I1
    L6 -. "5/5 Linux CI Green" .-> L3
    L6 -. "CI Gate" .-> L4
```

---

## 系统运行流程图

单轮 Agent 执行与效应审批闭环（含 `$/stream`、审批/提问 Broker、快照、单次 Capability Token、三模式与崩溃恢复）：

```mermaid
sequenceDiagram
    autonumber
    actor User as Client (TUI / CLI / Web)
    participant HTTP as host-go HTTP + SSE (39 Routes)
    participant DB as SQLite EventStore (8 表 / 2 触发器)
    participant EHABI as host-go/ehabi (20/20)
    participant Kernel as Blood ruyi_kernel
    participant LLM as LLM Provider (SSE)
    participant Tool as Sandbox / Shadow-Git / LSP / MCP

    User->>HTTP: POST /sessions/{id}/prompt
    HTTP->>DB: 原子事务写入 input/admitted (幂等)
    HTTP-->>User: 202 Accepted + SSE 推送

    opt 会话恢复 (initialize / POST /resume)
        EHABI->>DB: RecoverSession (核对 FsWrite hash / 关闭中断 turn / 零重放)
    end

    Kernel->>EHABI: inbox.claim (long-poll, 含 sourceKind)
    EHABI->>DB: 读取待处理输入
    EHABI-->>Kernel: ClaimedInput

    Kernel->>EHABI: llm.call (tools + messages + optional token)
    EHABI->>LLM: POST /chat/completions (stream)
    LLM-->>EHABI: text/reasoning/tool_calls deltas
    EHABI-->>Kernel: $/stream 通知 + 拼装后的 toolCalls

    opt 需要人工审批或提问 (Real 模式)
        Kernel->>EHABI: permission.ask / question.ask
        EHABI->>DB: approval/asked 或 question/asked
        User->>HTTP: POST /approvals/{id}/respond 或 /questions/{id}/answer
        HTTP->>EHABI: 严格校验 savedRule & 更新 RFC 8785 policyDigest
        EHABI->>DB: approval/decided (+ permission/rule-added)
        EHABI-->>Kernel: ApprovalResult / QuestionResult
    end

    Kernel->>EHABI: snapshot.create (Snapshot Token)
    EHABI->>Tool: Shadow-Git 提交 pre 快照
    EHABI->>DB: snapshot/created + snapshot 行

    Kernel->>EHABI: fs.* / shell.exec / lsp.query / mcp.call (单次 Token)
    EHABI->>EHABI: 校验 Token (或 DryRun 零副作用模拟 / Replay 回放)
    EHABI->>Tool: Seatbelt / bwrap / LSP / MCP 隔离执行
    Tool-->>EHABI: 输出与 hash
    EHABI-->>Kernel: EffectResult

    Kernel->>EHABI: log.append (turn/end)
    EHABI->>DB: 追加事件 (BEFORE UPDATE/DELETE 保护)
    DB-->>HTTP: OnEvent 回调
    HTTP-->>User: SSE session.event
```

---

## `host-go` 分层依赖 DAG（由 `architecture.test.ts` 强制校验）

```mermaid
flowchart LR
    CMD["cmd/ruyi-host\n(Composition Root)"] --> HTTP["httpapi\n(39 Routes + SSE)"]
    CMD --> EHABI["ehabi\n(server / policy / llm / tools / brokers\npatch / compact / lsp / mcp / recovery / modes)"]
    CMD --> STORE["eventstore"]
    CMD --> BLOB["blob"]
    CMD --> PROV["provider"]
    CMD --> SNAP["snapshot"]
    CMD --> JOBS["jobs"]

    HTTP --> EHABI
    HTTP --> STORE
    HTTP --> BLOB
    HTTP --> PROV
    HTTP --> JOBS

    EHABI --> ADAPTER["adapter"]
    EHABI --> CAP["capability"]
    EHABI --> STORE
    EHABI --> EXEC["executil"]
    EHABI --> FRAME["framing"]
    EHABI --> JOBS
    EHABI --> LSP["lsp"]
    EHABI --> PROV
    EHABI --> SNAP
    EHABI --> WS["workspace"]

    ADAPTER --> PROV
    JOBS --> EXEC
```

所有叶子包（`blob`, `capability`, `eventstore`, `executil`, `framing`, `lsp`, `provider`, `snapshot`, `workspace`）零内部依赖；`host-go/` 全量无循环依赖、无孤立包。

---

## EHABI 方法覆盖矩阵（20/20 Zero-Gap）

| 分类 | 方法 | Blood 内核 | TS `host/` | Go `host-go/` |
| :--- | :--- | :---: | :---: | :---: |
| 会话与日志 | `ehabi.initialize`, `log.append`, `clock.now`, `policy.get`, `inbox.claim`, `$/cancelRequest` | ✓ | ✓ | ✓ |
| 交互与压缩 | `permission.ask`, `question.ask`, `compact.summarize` | ✓ | ✓ | ✓ |
| 快照与模型 | `snapshot.create`, `snapshot.restore`, `llm.call` (streaming + `toolCalls`) | ✓ | ✓ | ✓ |
| 工作区工具 | `fs.read`, `fs.write`, `fs.edit`, `fs.patch`, `shell.exec` (含 `background` + timeout), `lsp.query` | ✓ | ✓ | ✓ |
| 扩展（MCP） | `mcp.list`, `mcp.call` | ✓ | ✓ | ✓ |
| **合计** | — | **19/19** | **20/20** | **20/20 (100%)** |

---

## 快速开始

### 环境要求

- **Go 1.26+**（`host-go/`，纯 Go `modernc.org/sqlite`）与 **Go 1.24+**（`clients/tui/`）
- **Node.js 24+** 与 **pnpm 12+**（直接执行 `.ts` type stripping）
- **Blood 0.0.25**（`kernel/`；未加入 `PATH` 时设置 `BLOOD_BIN`）
- macOS（Seatbelt `sandbox-exec`）或 Linux（`bubblewrap` / `bwrap`）

### 常用命令

```sh
# 1. TypeScript 契约、参考宿主、不变量与架构守护检查
pnpm install
pnpm typecheck
pnpm test
node --test tests/invariants/invariants.test.ts tests/invariants/architecture.test.ts
pnpm eval

# 2. Go 原生宿主（纯 Go SQLite + 跨宿主 policyDigest 黄金测试 + 零 TS Blood E2E）
cd host-go
go test -race -count=1 ./...
go vet ./...
CGO_ENABLED=0 go build -trimpath -o ../.probe-out/ruyi-host ./cmd/ruyi-host

# 3. 统一 Go CLI + TUI
cd ../clients/tui
go test ./... && go vet ./...
CGO_ENABLED=0 go build -trimpath -o ../../.probe-out/ruyi .

# 4. Blood 内核检查与集成测试
cd ../..
pnpm kernel:test
pnpm kernel:integration

# 5. 构建瘦身发行包（仅含 bin/ruyi, bin/ruyi-tui, bin/ruyi-host, 本机 bin/ruyi_kernel, protocol/, clients/web-ide/）
bash scripts/package-release.sh
```

---

## 仓库结构

| 路径 | 职责 |
| :--- | :--- |
| [`host-go/`](./host-go) | **Go 1.26 主干宿主**（14 包，7,295 行，20/20 EHABI，39 个 HTTP 路由，DryRun/Replay/Recovery/GC/Revert） |
| [`kernel/`](./kernel) | **Blood 0.0.25 确定性内核**（4,013 行，`AgentLoop`、策略、投影、恢复矩阵、压缩与反死循环） |
| [`clients/tui/`](./clients/tui) | **Go 1.24 统一 CLI + TUI**（2,444 行，零第三方依赖，`ruyi` / `ruyi-tui`） |
| [`protocol/`](./protocol) | 共享 TS 契约与黄金向量（1,144 行，RFC 8785 `canonicalJson`、`policy.ts`、`revert.ts`） |
| [`host/`](./host) | **Frozen Reference Oracle**（12,566 行 TS 参考宿主，退场计划见 [`host/README.md`](./host/README.md)） |
| [`clients/cli/`](./clients/cli) | 过渡期 npm `@ruyido/ruyi` TS CLI 入口 |
| [`clients/web-ide/`](./clients/web-ide) | 纯 HTTP + SSE 的 Web / IDE 客户端 |
| [`tests/`](./tests) | SSE fixtures、评估基准（24 项）、核心不变量（7 项）与自动化架构守护（6 项） |
| [`scripts/`](./scripts) | 瘦身发行打包（`package-release.sh`）、Blood 安装（`install-blood.sh`） |
| [`docs/`](./docs) | Gate 报告（[`docs/gates/`](./docs/gates)）、ADRs（[`docs/adr/`](./docs/adr)）、用户指南（[`docs/user-guide.md`](./docs/user-guide.md)） |

---

## 当前验证状态

| 检查项 | 结果 |
| :--- | :--- |
| `host-go` (`go test -race` + `go vet` + 3 平台构建) | **14/14 包 / 38 项测试全部通过**（含零 TS Blood `serve` E2E） |
| `pnpm test` (`protocol` + `host`) | 21 + 152 通过 |
| `tests/invariants/invariants.test.ts` + `architecture.test.ts` | **13/13 通过**（`EHABI 20/20` 零缺口 / DAG / SQLite Schema / 零孤立包） |
| `pnpm eval` | **24/24 通过**（16 dev + 8 holdout） |
| `pnpm kernel:test` (Blood 0.0.25) | **40/40 通过** |
| `clients/tui` (`go test` + `go vet`) | **15/15 通过** |
| 远端 Linux CI（run `52321865635` @ `12155f0`） | **5/5 核心 Linux 任务全绿** |
| npm 发布包 | `@ruyido/ruyi@0.2.0` |

---

## 相关文档

- [设计规范 v3](./deepseek_native_effect_driven_harness.md)
- [ADR 0003：双宿主过渡、统一 Go CLI/TUI 与 `host/` 退场路线](./docs/adr/0003-dual-host-and-unified-go-cli.md)
- [G1 可行性探针报告](./docs/gates/G1.md) · [用户指南](./docs/user-guide.md) · [待办审计](./docs/audit/remaining-deliverables.md)
- 模块说明：[host-go](./host-go/README.md) · [host (Frozen)](./host/README.md) · [kernel](./kernel/README.md) · [clients](./clients/README.md) · [tests](./tests/README.md) · [docs](./docs/README.md)

## License

[MIT + No Claude License (MITNC-1.0)](./LICENSE)