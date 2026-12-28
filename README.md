# ruyi（如意）

一个 **DeepSeek 原生、效应驱动（Effect-Driven）** 的编码 Agent 运行时。会话事实全部存储在**只追加（append-only）SQLite 事件日志**中；确定性内核通过 EHABI 协议发出效应意图，宿主负责受控执行、权限裁决、快照回滚与沙箱隔离。

- **Kernel（Blood `0.0.25`）**：确定性 `AgentLoop`、策略引擎、上下文压缩、反死循环保护与状态投影。
- **Host（Go `1.26` `host-go/` & Node.js `24` TS `host/`）**：EHABI v1 服务端、纯 Go / Node SQLite `EventStore`、模型适配器、审批/提问 Broker、Shadow-Git 快照、OS 沙箱与 HTTP/SSE API。
- **Clients（Go `1.24` `clients/tui/` & TS `clients/web-ide/`）**：统一单二进制 CLI+TUI（`ruyi` / `ruyi-tui`）与 Web/IDE 客户端。

设计规范见 [deepseek_native_effect_driven_harness.md](./deepseek_native_effect_driven_harness.md)（v3），双宿主与架构守护决策见 [ADR 0003](./docs/adr/0003-dual-host-and-unified-go-cli.md)。

---

## 技术栈总览

| 层级 | 目录 | 语言 / 运行时 | 核心依赖 | 构建 / 测试 |
| :--- | :--- | :--- | :--- | :--- |
| **确定性内核** | [`kernel/`](./kernel) | Blood `0.0.25` | Blood stdlib (`std.Json`, `std.sys.Stdio`) | `blood check` / `pnpm kernel:test`（40 项） |
| **Go 原生宿主** | [`host-go/`](./host-go) | Go `1.26` (`CGO_ENABLED=0`) | `modernc.org/sqlite v1.64.0`（纯 Go，零 CGO）+ Go stdlib | `go test -race ./...`（14 包）· 三平台交叉编译 |
| **TS 参考宿主** | [`host/`](./host) | Node.js `24+` / TypeScript | `node:sqlite`, `node:http`, Type Stripping | `pnpm test`（152 项）· `pnpm eval`（24 项） |
| **共享契约层** | [`protocol/`](./protocol) | TypeScript | 零运行时外部依赖（RFC 8785 `canonicalJson`） | `pnpm test`（21 项） |
| **统一 CLI + TUI** | [`clients/tui/`](./clients/tui) | Go `1.24` (`CGO_ENABLED=0`) | 纯 Go stdlib（零第三方依赖） | `go test ./...`（15 项） |
| **Web / IDE 客户端** | [`clients/web-ide/`](./clients/web-ide) | TypeScript / HTML | 纯 HTTP + SSE 客户端 | `pnpm typecheck && pnpm build` |
| **OS 沙箱与快照** | `executil` / `snapshot` | macOS Seatbelt / Linux `bwrap` / Git | `sandbox-exec`, `bubblewrap`, 裸仓库 `refs/ruyi/shadow` | 内置于 `host-go` 与 `host` |
| **架构守护与不变量** | [`tests/invariants/`](./tests/invariants) | Node.js `node:test` | DAG 检查、EHABI 对齐、SQLite Schema 校验 | `invariants.test.ts` + `architecture.test.ts` |
| **CI / 发布** | [`.github/workflows/`](./.github/workflows) | GitHub Actions (Node 24 Actions) | `ci.yml` · `release.yml` · npm (`@ruyido/ruyi`) | `darwin-arm64` / `linux-amd64` / `linux-arm64` |

---

## 技术架构图

按**技术栈分层 + 协议边界 + 质量守护**组织的端到端技术架构：

```mermaid
flowchart TB
    subgraph L1["L1 · 接入与交互层 (Stateless Clients)"]
        direction LR
        C1["ruyi / ruyi-tui\nGo 1.24 stdlib · MVU"]
        C2["@ruyido/ruyi CLI\nNode 24 · TypeScript"]
        C3["Web / IDE\nTypeScript · HTML"]
    end

    subgraph L2["L2 · 传输与契约层 (Protocols & Shared Contracts)"]
        direction LR
        P1["Host HTTP + SSE API\nBearer Auth · Origin Guard"]
        P2["protocol/\nTS Types · RFC 8785 Canonical JSON"]
        P3["EHABI v1\nJSON-RPC 2.0 NDJSON over stdio"]
    end

    subgraph L3["L3 · 宿主执行层 (Dual Host Runtime)"]
        direction LR
        H1["host-go / ruyi-host\nGo 1.26 · CGO_ENABLED=0\n20/20 EHABI · 39 HTTP Routes"]
        H2["host/\nNode 24 · TS Reference\n20/20 EHABI · Golden Oracle"]
    end

    subgraph L4["L4 · 确定性内核层 (Deterministic Kernel)"]
        direction LR
        K1["ruyi_kernel (Blood 0.0.25)\nAgentLoop T1-T21 · Policy Fold\nAnti-Loop · Compaction · Recovery"]
    end

    subgraph L5["L5 · 基础设施与隔离层 (Storage / Sandbox / External)"]
        direction LR
        I1[("SQLite Append-Only\nmodernc.org/sqlite / node:sqlite")]
        I2[("SHA-256 BlobStore\n内容寻址")]
        I3["Shadow-Git\nrefs/ruyi/shadow"]
        I4["OS Sandbox\nmacOS Seatbelt / Linux bwrap"]
        I5["LLM SSE Providers\nDeepSeek · 8 Presets"]
        I6["LSP & Jobs\nContent-Length · pgid Cap"]
    end

    subgraph L6["L6 · 质量守护与交付层 (Governance & Release)"]
        direction LR
        G1["architecture.test.ts\nDAG · Schema · EHABI Parity"]
        G2["invariants.test.ts & eval\n7 Invariants · 24 Eval Tasks"]
        G3["GitHub Actions\n3-Platform Tarballs + npm"]
    end

    C1 --> P1
    C2 --> P1
    C3 --> P1
    P1 --> H1
    P1 --> H2
    P2 -. "Golden Vectors / Schema" .-> H1
    P2 -. "Shared Types" .-> H2
    P2 -. "Canonical Parity" .-> K1
    H1 <--> P3
    H2 <--> P3
    P3 <--> K1
    H1 --> I1
    H1 --> I2
    H1 --> I3
    H1 --> I4
    H1 --> I5
    H1 --> I6
    H2 --> I1
    L6 -. "CI Gate" .-> L3
    L6 -. "CI Gate" .-> L4
```

---

## 系统运行流程图

单轮 Agent 执行与效应审批闭环（含 `$/stream`、审批/提问 Broker、快照、单次 Capability Token 与只追加事件推送）：

```mermaid
sequenceDiagram
    autonumber
    actor User as Client (TUI / CLI / Web)
    participant HTTP as Host HTTP + SSE API
    participant DB as SQLite EventStore
    participant EHABI as EHABI Server & Brokers
    participant Kernel as Blood ruyi_kernel
    participant LLM as LLM Provider (SSE)
    participant Tool as Sandbox / Shadow-Git / LSP

    User->>HTTP: POST /sessions/{id}/prompt
    HTTP->>DB: 原子事务写入 input/admitted (幂等)
    HTTP-->>User: 202 Accepted + SSE 推送

    Kernel->>EHABI: inbox.claim (long-poll)
    EHABI->>DB: 读取待处理输入 (含 sourceKind)
    EHABI-->>Kernel: ClaimedInput

    Kernel->>EHABI: llm.call (tools + messages)
    EHABI->>LLM: POST /chat/completions (stream)
    LLM-->>EHABI: text/reasoning/tool_calls deltas
    EHABI-->>Kernel: $/stream 通知 + 拼装后的 toolCalls

    opt 需要人工审批或提问
        Kernel->>EHABI: permission.ask / question.ask
        EHABI->>DB: approval/asked 或 question/asked
        User->>HTTP: POST /approvals/{id}/respond 或 /questions/{id}/answer
        HTTP->>EHABI: 校验 savedRule & 更新 policyDigest
        EHABI->>DB: approval/decided (+ permission/rule-added)
        EHABI-->>Kernel: ApprovalResult / QuestionResult
    end

    Kernel->>EHABI: snapshot.create (Snapshot Token)
    EHABI->>Tool: Shadow-Git 提交 pre 快照
    EHABI->>DB: snapshot/created + snapshot 行

    Kernel->>EHABI: fs.* / shell.exec / lsp.query (单次 Capability Token)
    EHABI->>EHABI: 校验 session/op/resource/policyDigest/过期/重放
    EHABI->>Tool: Seatbelt / bwrap 隔离执行
    Tool-->>EHABI: 输出与 hash
    EHABI-->>Kernel: EffectResult

    Kernel->>EHABI: log.append (turn/end)
    EHABI->>DB: 追加事件 (BEFORE UPDATE/DELETE 触发器保护)
    DB-->>HTTP: OnEvent 回调
    HTTP-->>User: SSE session.event
```

---

## `host-go` 分层依赖 DAG（由 `architecture.test.ts` 强制校验）

```mermaid
flowchart LR
    CMD["cmd/ruyi-host\n(Composition Root)"] --> HTTP["httpapi\n(HTTP + SSE)"]
    CMD --> EHABI["ehabi\n(EHABI v1 + Brokers)"]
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

## EHABI 方法覆盖矩阵

| 分类 | 方法 | Blood 内核 | TS `host/` | Go `host-go/` |
| :--- | :--- | :---: | :---: | :---: |
| 会话与日志 | `ehabi.initialize`, `log.append`, `clock.now`, `policy.get`, `inbox.claim`, `$/cancelRequest` | ✓ | ✓ | ✓ |
| 交互与压缩 | `permission.ask`, `question.ask`, `compact.summarize` | ✓ | ✓ | ✓ |
| 快照与模型 | `snapshot.create`, `snapshot.restore`, `llm.call` (streaming + `toolCalls`) | ✓ | ✓ | ✓ |
| 工作区工具 | `fs.read`, `fs.write`, `fs.edit`, `fs.patch`, `shell.exec` (含 `background`), `lsp.query` | ✓ | ✓ | ✓ |
| 扩展（MCP） | `mcp.list`, `mcp.call` | ✓ | ✓ | ✓ |
| **合计** | — | **19/19** | **20/20** | **20/20 (100%)** |

---

## 快速开始

### 环境要求

- **Go 1.26+**（`host-go/`，纯 Go `modernc.org/sqlite`）与 **Go 1.24+**（`clients/tui/`）
- **Node.js 24+** 与 **pnpm 12+**（直接执行 `.ts` type stripping）
- **Blood 0.0.25**（`kernel/` 与 P0 探针；未加入 `PATH` 时设置 `BLOOD_BIN`）
- macOS（Seatbelt `sandbox-exec`）或 Linux（`bubblewrap` / `bwrap`）

### 常用命令

```sh
# 1. TypeScript 契约、参考宿主、不变量与架构守护检查
pnpm install
pnpm typecheck
pnpm test
node --test tests/invariants/invariants.test.ts tests/invariants/architecture.test.ts
pnpm eval

# 2. Go 原生宿主（纯 Go SQLite + 跨宿主 policyDigest 黄金测试 + 三平台编译）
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

# 5. 构建发行包（含 bin/ruyi, bin/ruyi-tui, bin/ruyi-host, 及本机 bin/ruyi_kernel）
bash scripts/package-release.sh
```

---

## 仓库结构

| 路径 | 职责 |
| :--- | :--- |
| [`protocol/`](./protocol) | 共享 TS 契约：核心类型、事件目录、RFC 8785 `canonicalJson`、`policy.ts`、`revert.ts` |
| [`host-go/`](./host-go) | Go 1.26 原生宿主（14 包，纯 Go SQLite，**20/20 EHABI**，39 个 HTTP 路由，含 DryRun/Replay/Recovery/GC/Revert） |
| [`host/`](./host) | Node 24 / TS 参考宿主（EHABI 20/20，SQLite `EventStore`，Golden 对比基准） |
| [`kernel/`](./kernel) | Blood 0.0.25 确定性内核（`AgentLoop`、策略、投影、恢复矩阵、压缩与反死循环） |
| [`clients/tui/`](./clients/tui) | Go 1.24 零依赖统一 CLI + TUI（`ruyi` / `ruyi-tui`） |
| [`clients/cli/`](./clients/cli) | npm 分发的 TS CLI 入口（`@ruyido/ruyi`） |
| [`clients/web-ide/`](./clients/web-ide) | 纯 HTTP + SSE 的 Web / IDE 客户端 |
| [`tests/`](./tests) | SSE fixtures、评估基准（24 项）、核心不变量与自动化架构守护测试 |
| [`scripts/`](./scripts) | 发行打包（`package-release.sh`）、Blood 安装（`install-blood.sh`） |
| [`docs/`](./docs) | Gate 报告（[`docs/gates/`](./docs/gates)）、ADRs（[`docs/adr/`](./docs/adr)）、用户指南（[`docs/user-guide.md`](./docs/user-guide.md)） |

---

## 当前验证状态

| 检查项 | 结果 |
| :--- | :--- |
| `pnpm test` (`protocol` + `host`) | 21 + 152 通过 |
| `tests/invariants/invariants.test.ts` | 7/7 通过 |
| `tests/invariants/architecture.test.ts` | 6/6 通过（DAG / EHABI 对齐 / SQLite Schema / 零孤立包 / License） |
| `pnpm eval` | 24/24 通过 |
| `pnpm kernel:test` (Blood 0.0.25) | 40/40 通过 |
| `clients/tui` (`go test` + `go vet`) | 15/15 通过 |
| `host-go` (`go test -race` + `go vet` + 3 平台构建) | 14/14 包通过（含跨宿主 `policyDigest` 黄金测试与 `ruyi-host` 烟测） |
| npm 发布包 | `@ruyido/ruyi@0.1.1` |

---

## 相关文档

- [设计规范 v3](./deepseek_native_effect_driven_harness.md)
- [ADR 0003：双宿主过渡、统一 Go CLI/TUI 与自动化架构守护](./docs/adr/0003-dual-host-and-unified-go-cli.md)
- [G1 可行性探针报告](./docs/gates/G1.md) · [用户指南](./docs/user-guide.md) · [待办审计](./docs/audit/remaining-deliverables.md)
- 模块说明：[host-go](./host-go/README.md) · [kernel](./kernel/README.md) · [clients](./clients/README.md) · [tests](./tests/README.md) · [docs](./docs/README.md)

## License

[MIT + No Claude License (MITNC-1.0)](./LICENSE)
