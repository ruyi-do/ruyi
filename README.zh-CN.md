<p><img src="./docs/assets/brand/icon-512.png" alt="ruyi（如意）应用图标" width="96" /></p>

# ruyi（如意）

<p align="right"><a href="./README.md">English</a> · <strong>简体中文</strong></p>

一个 **DeepSeek 原生、效应驱动（Effect-Driven）** 的编码 Agent 运行时。会话事实全部存储在**只追加（append-only）SQLite 事件日志**中；确定性内核通过 EHABI 协议发出效应意图，唯一的 Go 原生宿主 `host-go/` 负责受控执行、权限裁决、快照回滚、崩溃恢复与沙箱隔离。

- **Kernel（Blood `0.0.25`）**：确定性 `AgentLoop`、策略引擎、上下文压缩、反死循环保护与状态投影（4,496 行）。
- **Host（Go `1.26` `host-go/` — 唯一宿主）**：**EHABI v1 21/21**、**39 个 HTTP 路由**、纯 Go SQLite `EventStore`、`Real/DryRun/Replay` 三模式、幂等 `RecoverSession`、GC/Revert 与 OS 沙箱（8,894 行，74 项 `-race` 测试）。
- **Clients（Go `1.24` `clients/tui/` & TS `clients/web-ide/`）**：统一单二进制 CLI+TUI（`ruyi` / `ruyi-tui`，2,601 行）、npm 薄启动器 `@ruyido/ruyi` 与纯 HTTP+SSE Web/IDE 客户端。

> 原 TS 参考宿主 `host/` 已归档至 Git 标签 `archive/ts-host` 并从主干移除（见 [ADR 0003](./docs/adr/0003-dual-host-and-unified-go-cli.md)）。

---

## 用户文档与在线指南

- **在线使用指南（GitHub Pages）**：<https://ruyi-do.github.io/ruyi/>（源文件 [`docs/index.html`](./docs/index.html)，启用 Pages `main /docs` 后生效）
- **Markdown 中文使用指南**：[`docs/user-guide.md`](./docs/user-guide.md) —— 安装、模型认证、`ruyi-host` 启动、CLI/TUI、权限沙箱、回滚与常见问题
- **English README**：[`README.md`](./README.md)

### 最短运行路径（面向使用者）

> 注意：`ruyi` 当前没有 `serve` 子命令；请运行 `ruyi-host` 启动宿主。`ruyi-host` 默认端口 `8788` 与客户端默认 `8787` 不同，建议显式加 `--port 8787`。

```sh
# 1. 配置模型凭证（写入 ~/.local/share/ruyi/auth.json，权限 0600）
ruyi auth login deepseek

# 2. 终端 A：启动 Go 宿主（--kernel 指向已编译好的 Blood 内核 ruyi_kernel）
ruyi-host --port 8787 --workspace "$PWD" --kernel /path/to/ruyi_kernel

# 3. 终端 B：连接宿主、执行非交互任务或进入 TUI
export RUYI_HOST_URL=http://127.0.0.1:8787
ruyi health
ruyi run "阅读 README 并总结项目结构" --permission-mode plan
ruyi
```

---

## 技术栈总览

| 层级 | 目录 | 语言 / 运行时 | 规模（非测试） | 构建 / 测试 |
| :--- | :--- | :--- | ---: | :--- |
| **确定性内核** | [`kernel/`](./kernel) | Blood `0.0.25` | 4,496 行 | `pnpm kernel:test`（43 项） |
| **Go 原生宿主（唯一）** | [`host-go/`](./host-go) | Go `1.26` (`CGO_ENABLED=0`) + `modernc.org/sqlite v1.64.0` | 8,894 行 / 14 包 | `go test -race ./...`（74 项，含零 TS E2E） |
| **共享契约层** | [`protocol/`](./protocol) | TypeScript（零运行时依赖） | 1,144 行 | RFC 8785 黄金向量 · `pnpm test`（21 项） |
| **统一 CLI + TUI** | [`clients/tui/`](./clients/tui) | Go `1.24` (`CGO_ENABLED=0`, 纯 stdlib) | 2,601 行 | `go test ./...`（18 项） |
| **npm 薄启动器** | [`clients/cli/`](./clients/cli) | Node.js `24+`（~65 行薄壳） | ~65 行 | 分发/启动原生 Go `ruyi` 二进制 |
| **Web / IDE 客户端** | [`clients/web-ide/`](./clients/web-ide) | TypeScript / HTML | 540 行 | 纯 HTTP + SSE 客户端 |
| **架构守护与不变量** | [`tests/invariants/`](./tests/invariants) | Node.js `node:test` + Go | — | `invariants`（7 项）+ `architecture`（7 项，含 `host/` 禁止复活） |
| **CI / 瘦身发行包** | [`.github/workflows/`](./.github/workflows) | GitHub Actions (Node 24) | — | `darwin-arm64` / `linux-amd64` / `linux-arm64` |

---

## 技术架构图

```mermaid
flowchart TB
    subgraph L1["L1 · 接入与交互层 (Stateless Clients)"]
        direction LR
        C1["ruyi / ruyi-tui\nGo 1.24 stdlib · MVU"]
        C2["@ruyido/ruyi\n~65 行 Node 薄启动器"]
        C3["Web / IDE\nTS · HTML (HTTP+SSE)"]
    end

    subgraph L2["L2 · 传输与契约层 (Protocols & Golden Contracts)"]
        direction LR
        P1["Host HTTP + SSE API\n39 Routes · Bearer · Origin Guard"]
        P2["protocol/\nRFC 8785 Canonical JSON · Vectors"]
        P3["EHABI v1 (21/21 Methods)\nJSON-RPC 2.0 NDJSON over stdio"]
    end

    subgraph L3["L3 · 唯一宿主执行层 (Single Go Host)"]
        direction LR
        H1["host-go / ruyi-host\nGo 1.26 · CGO_ENABLED=0\n21/21 EHABI · DryRun/Replay · Recovery"]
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
        G1["architecture.test.ts\nDAG · 21/21 EHABI · A0 禁 host/"]
        G2["Zero-TS E2E & Eval\nBlood serve + 24 Eval Tasks"]
        G3["Lean Release Tarball\nruyi · ruyi-tui · ruyi-host · ruyi_kernel"]
    end

    C2 -. "exec" .-> C1
    C1 --> P1
    C3 --> P1
    P1 --> H1
    P2 -. "Golden Digest / Schema" .-> H1
    P2 -. "Canonical Parity" .-> K1
    H1 <--> P3
    P3 <--> K1
    H1 --> I1
    H1 --> I2
    H1 --> I3
    H1 --> I4
    H1 --> I5
    H1 --> I6
    L6 -. "CI Gate" .-> L3
    L6 -. "CI Gate" .-> L4
```

---

## 系统运行流程图

```mermaid
sequenceDiagram
    autonumber
    actor User as Client (TUI / CLI / Web)
    participant HTTP as host-go HTTP + SSE (39 Routes)
    participant DB as SQLite EventStore (8 表 / 2 触发器)
    participant EHABI as host-go/ehabi (21/21)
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

---

## EHABI 方法覆盖矩阵（21/21）

| 分类 | 方法 | Blood 内核 | Go `host-go/` |
| :--- | :--- | :---: | :---: |
| 会话与日志 | `ehabi.initialize`, `log.append`, `log.read`, `clock.now`, `policy.get`, `inbox.claim`, `$/cancelRequest` | ✓ | ✓ |
| 交互与压缩 | `permission.ask`, `question.ask`, `compact.summarize` | ✓ | ✓ |
| 快照与模型 | `snapshot.create`, `snapshot.restore`, `llm.call` (streaming + `toolCalls`) | ✓ | ✓ |
| 工作区工具 | `fs.read`, `fs.write`, `fs.edit`, `fs.patch`, `shell.exec` (含 `background` + timeout), `lsp.query` | ✓ | ✓ |
| 扩展（MCP） | `mcp.list`, `mcp.call` | ✓ | ✓ |
| **合计** | — | **20/20** | **21/21 (100%)** |

---

## 开发者快速开始（构建与验证）

```sh
# 1. 构建与测试 Go 原生宿主（纯 Go SQLite + 跨宿主 policyDigest 黄金测试 + 三平台编译）
cd host-go
go test -race -count=1 ./...
go vet ./...
CGO_ENABLED=0 go build -trimpath -o ../.probe-out/ruyi-host ./cmd/ruyi-host

# 2. 构建与测试统一 Go CLI + TUI
cd ../clients/tui
go test ./... && go vet ./...
CGO_ENABLED=0 go build -trimpath -o ../../.probe-out/ruyi .

# 3. 契约、不变量、架构守护与 24 项评估
cd ../..
pnpm install
pnpm typecheck && pnpm build && pnpm test
node --test tests/invariants/invariants.test.ts tests/invariants/architecture.test.ts
pnpm eval

# 4. Blood 内核与 Go 宿主端到端集成（生成 .probe-out/ruyi_kernel）
bash scripts/install-blood.sh
export PATH="$HOME/.blood/bin:$PATH"
pnpm kernel:test
pnpm kernel:integration
pnpm kernel:build

# 5. 构建瘦身发行包（bin/ruyi, bin/ruyi-tui, bin/ruyi-host, 本机已有内核时含 bin/ruyi_kernel）
bash scripts/package-release.sh
```

---

## 仓库结构

| 路径 | 职责 |
| :--- | :--- |
| [`host-go/`](./host-go) | **唯一宿主**（Go 1.26，14 包，8,894 行，21/21 EHABI，39 个 HTTP 路由） |
| [`kernel/`](./kernel) | **确定性内核**（Blood 0.0.25，4,496 行，`AgentLoop`、策略、恢复矩阵、压缩、反死循环、日志投影） |
| [`clients/tui/`](./clients/tui) | **统一 Go CLI + TUI**（Go 1.24 零依赖，2,601 行，`ruyi` / `ruyi-tui`） |
| [`clients/cli/`](./clients/cli) | `@ruyido/ruyi` npm 薄启动器（调用原生 Go `ruyi` 二进制） |
| [`clients/web-ide/`](./clients/web-ide) | 纯 HTTP + SSE 的 Web / IDE 客户端 |
| [`protocol/`](./protocol) | 共享契约与 RFC 8785 黄金向量 |
| [`tests/`](./tests) | SSE fixtures、评估基准（24 项）、核心不变量（7 项）与架构守护（7 项） |
| [`scripts/`](./scripts) | 发行打包（`package-release.sh`）、评估（`run-eval.mjs`）、性能基准（`bench-perf.mjs`）、Blood 安装 |
| [`docs/`](./docs) | 使用指南站点（GitHub Pages）、Gate 报告、ADR、用户指南 |

---

## 相关文档

- [在线使用指南（GitHub Pages）](https://ruyi-do.github.io/ruyi/) · [中文 Markdown 使用指南](./docs/user-guide.md)
- [设计规范 v3（中文）](./deepseek_native_effect_driven_harness.md)
- [ADR 0003：单一 Go 宿主与统一 Go CLI/TUI 架构](./docs/adr/0003-dual-host-and-unified-go-cli.md)
- [G1 可行性探针报告](./docs/gates/G1.md) · [文档索引](./docs/README.md)
- 模块说明：[host-go](./host-go/README.md) · [kernel](./kernel/README.md) · [clients](./clients/README.md) · [tests](./tests/README.md) · [docs](./docs/README.md)

## License

[MIT + No Claude License (MITNC-1.0)](./LICENSE)
