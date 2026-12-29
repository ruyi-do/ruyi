<p><img src="./docs/assets/brand/icon-512.png" alt="ruyi（如意）应用图标" width="96" /></p>

# ruyi（如意）

<p align="right"><a href="./README.md">English</a> · <strong>简体中文</strong></p>

一个 **DeepSeek 原生、效应驱动（effect-driven）** 的编码 Agent 运行时，以一个原生 **Flutter macOS 桌面工作台**作为唯一的官方客户端。所有会话事实保存在**追加式 SQLite 事件日志**中；确定性内核经 EHABI 协议发出效应意图，唯一的 Go 生产宿主（`host-go/`）负责受控执行、权限裁决、快照回滚、崩溃恢复与 OS 沙箱。`clients/desktop/` 是无状态 HTTP + SSE 工作台，负责托管/附着宿主并渲染会话、审批、Diff、Revert、后台任务与指标。

- **内核（Blood `0.0.25`）**：确定性 `AgentLoop`、策略引擎、上下文压缩、反死循环保护与日志投影（4,496 行，43 项测试）。
- **宿主（Go `1.26`，`host-go/` — 唯一宿主）**：**EHABI v1 21/21**（含 `log.read`）、**41 个 HTTP 路由**、持久化 `surfaceOp` 元数据的纯 Go SQLite `EventStore`、`Real/DryRun/Replay` 三模式、幂等 `RecoverSession`、GC/Revert 与 OS 沙箱（8,894 行，95 个 `-race` 测试函数）。
- **桌面客户端（Flutter `3.50` / Dart `3.14`，`clients/desktop/`）**：macOS 优先的原生工作台（Feature Clean Architecture + `flutter_bloc` + `get_it`，零本地会话数据库）；托管或附着 `ruyi-host`，选择工作区、运行会话、审批/提问、审查 Shadow-Git Diff 与 Undo/Redo、查看 PTY 后台任务并管理 Provider 凭证。
- **共享契约（`protocol/`）**：语言无关 JSON — 事件目录、权限/效应向量、EHABI 方法 schema 与 DeepSeek profile；由 Go 契约测试与 Blood 内核测试强制执行。`policyDigest` 为宿主拥有的策略 revision，`requestHash` 为内核拥有的确定性请求字节哈希（ADR 0007）。

> 旧的非桌面客户端（`clients/tui/`、`clients/cli/` npm 启动器、`clients/web-ide/`）以及命令行压缩包与 npm 分发已按 [ADR 0005](./docs/adr/0005-desktop-only-client-consolidation.md) 退役移除；无头自动化请直接使用宿主 HTTP + SSE API（`GET /openapi.json`）。

---

## 文档

- **在线文档中心（中文，GitHub Pages，零 Node）**：<https://ruyi-do.github.io/ruyi/> — 源文件 [`docs/index.html`](./docs/index.html)（从 `main /docs` 启用 Pages 后生效），直读 `docs/user/` Markdown。
- **用户指南（分模块）**：[`docs/user/index.zh.md`](./docs/user/index.zh.md)（含[安装](./docs/user/guide/installation.zh.md)、[快速开始](./docs/user/guide/quick-start.zh.md)、[排障](./docs/user/guide/troubleshooting.zh.md)、[功能](./docs/user/features/workspace-sessions.zh.md)、[模型与认证](./docs/user/providers/index.zh.md)、[设置与运维](./docs/user/settings/index.zh.md)）· [汇总版 `docs/user-guide.md`](./docs/user-guide.md)
- **隐私、安全与贡献**：[`docs/privacy.zh.md`](./docs/privacy.zh.md) · [`SECURITY.md`](./SECURITY.md) · [`CONTRIBUTING.md`](./CONTRIBUTING.md) · [`docs/llms.txt`](./docs/llms.txt)
- **桌面路线图与 ADR**：[`docs/desktop-roadmap.md`](./docs/desktop-roadmap.md) · [`docs/adr/0004-flutter-macos-desktop-client.md`](./docs/adr/0004-flutter-macos-desktop-client.md) · [`docs/adr/0005-desktop-only-client-consolidation.md`](./docs/adr/0005-desktop-only-client-consolidation.md) · [`docs/adr/0006-retire-typescript-contract-layer.md`](./docs/adr/0006-retire-typescript-contract-layer.md)

### 快速开始

前置条件：macOS 15+ arm64、Go `1.26`、Flutter `3.50.3`（Dart `3.14`）、Blood `0.0.25`（若 `.probe-out/ruyi_kernel` 已存在则打包时可选）。

```sh
# 开发模式运行桌面端（从 RUYI_HOST_BIN / RUYI_KERNEL_BIN、.probe-out/、PATH
# 或已附着的外部宿主解析 ruyi-host / ruyi_kernel）
cd clients/desktop
flutter pub get
flutter run -d macos

# 构建内嵌 ruyi-host 与 ruyi_kernel 的 Ruyi.app + DMG
bash scripts/package-macos-desktop.sh 0.5.1
```

桌面端是唯一官方客户端：在 Provider Keys 对话框配置模型 Key（保存到 `~/.ruyi/auth.json`，权限 `0600`），选择工作区并创建会话即可。若需连接手动启动的宿主，在桌面端附着 `http://127.0.0.1:8787`（或自行启动 `ruyi-host` 时传入 `--host` / `--port`）。

---

## 技术栈总览

| 层 | 目录 | 语言 / 运行时 | 非测试规模 | 构建 / 测试 |
| :--- | :--- | :--- | ---: | :--- |
| **确定性内核** | [`kernel/`](./kernel) | Blood `0.0.25` | 4,496 行 | `make kernel-test`（41 项） |
| **Go 原生宿主（唯一）** | [`host-go/`](./host-go) | Go `1.26`（`CGO_ENABLED=0`）+ `modernc.org/sqlite v1.64.0` | 9,123 行 / 14 包 | `go test -race ./...`（95 项，含零 TS E2E） |
| **桌面工作台（唯一客户端）** | [`clients/desktop/`](./clients/desktop) | Flutter `3.50` / Dart `3.14` | `lib/` + `macos/` | `flutter analyze && flutter test` |
| **共享契约** | [`protocol/`](./protocol) | 语言无关 JSON（目录 / 规则 / EHABI schema / profile） | — | Go 契约测试 · `cd tests/go && go test ./...` |
| **契约、不变量与架构测试** | [`tests/go/`](./tests/go) | Go `1.26`（Go module `ruyi.local/tests`） | — | `go test ./...`（契约 4 + 不变量 7 + 架构 8 + 原则 5） |
| **CI / macOS 发布** | [`.github/workflows/`](./.github/workflows) | GitHub Actions | — | Linux 合并闸门 + macOS 原生/桌面 DMG |

---

## 架构图

```mermaid
flowchart TB
    subgraph L1["L1 · 接入与交互（无状态客户端）"]
        D1["clients/desktop/\nFlutter macOS 工作台\nFeature Clean Architecture · flutter_bloc · get_it"]
    end

    subgraph L2["L2 · 传输与契约（协议与黄金向量）"]
        P1["宿主 HTTP + SSE API\n41 个路由 · Bearer · Origin Guard"]
        P2["protocol/\n语言无关 JSON · 目录 · 规则 · EHABI schema"]
        P3["EHABI v1（21/21）\nJSON-RPC 2.0 NDJSON over stdio"]
    end

    subgraph L3["L3 · 唯一执行宿主（单一 Go 宿主）"]
        H1["host-go / ruyi-host\nGo 1.26 · CGO_ENABLED=0\n21/21 EHABI · DryRun/Replay · Recovery"]
    end

    subgraph L4["L4 · 确定性内核"]
        K1["ruyi_kernel（Blood 0.0.25）\nAgentLoop T1-T21 · Policy Fold\nAnti-Loop · Compaction · Log Projection"]
    end

    subgraph L5["L5 · 基础设施与隔离"]
        I1[("SQLite 追加日志\n8 表 / 2 触发器")]
        I2[("SHA-256 BlobStore\n引用计数 + GC")]
        I3["Shadow-Git\n快照 + Revert + GC"]
        I4["OS 沙箱\nSeatbelt / bwrap"]
        I5["LLM SSE 适配器\n8 预设 · toolCalls"]
        I6["LSP · MCP · Jobs\n4 活跃 / 32 退出 FIFO"]
    end

    subgraph L6["L6 · 质量闸门与交付"]
        G1["tests/go architecture_test.go\nDAG · 21/21 EHABI · no host/ · A7 退役客户端 · A1 TS 退役"]
        G2["Go 契约测试与 Eval\nJSON 黄金向量 + 24 本地 oracle"]
        G3["macOS 桌面 DMG\nRuyi.app + ruyi-host + ruyi_kernel"]
    end

    D1 --> P1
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
    L6 -. "CI Gate" .-> D1
```

---

## 运行时时序图

```mermaid
sequenceDiagram
    autonumber
    actor User as 用户（桌面端 / HTTP API）
    participant Desktop as clients/desktop（Flutter）
    participant HTTP as host-go HTTP + SSE（41 路由）
    participant DB as SQLite EventStore（8 表 / 2 触发器）
    participant EHABI as host-go/ehabi（21/21）
    participant Kernel as Blood ruyi_kernel
    participant LLM as LLM Provider（SSE）
    participant Tool as Sandbox / Shadow-Git / LSP / MCP

    Desktop->>HTTP: POST /sessions/{id}/prompt（Bearer）
    HTTP->>DB: 原子追加 input/admitted（幂等）
    HTTP-->>Desktop: 202 Accepted + SSE 流

    opt 会话恢复（initialize / POST /resume）
        EHABI->>DB: RecoverSession（校验 FsWrite 哈希 / 关闭中断轮次 / 零重放）
    end

    Kernel->>EHABI: log.read（从日志重建模型历史）
    Kernel->>EHABI: inbox.claim（长轮询，带 sourceKind）
    EHABI->>DB: 读取待处理输入
    EHABI-->>Kernel: ClaimedInput（或控制输入）

    Kernel->>EHABI: llm.call（tools + messages + 可选 token）
    EHABI->>LLM: POST /chat/completions（流式）
    LLM-->>EHABI: text/reasoning/tool_calls deltas
    EHABI-->>Kernel: $/stream 通知 + 组装后的 toolCalls

    opt 人工审批或用户提问（Real 模式）
        Kernel->>EHABI: permission.ask / question.ask
        EHABI->>DB: approval/asked 或 question/asked
        User->>HTTP: POST /approvals/{id}/respond 或 /questions/{id}/answer
        HTTP->>EHABI: 校验 savedRule 并推进策略 revision
        EHABI->>DB: approval/decided（+ permission/rule-added）
        EHABI-->>Kernel: ApprovalResult / QuestionResult
    end

    Kernel->>EHABI: snapshot.create（Snapshot Token）
    EHABI->>Tool: Shadow-Git 步前快照提交
    EHABI->>DB: snapshot/created + snapshot 行

    Kernel->>EHABI: fs.* / shell.exec / lsp.query / mcp.call（一次性 Token）
    EHABI->>EHABI: 校验 token（或 DryRun 零副作用模拟 / Replay）
    EHABI->>Tool: Seatbelt / bwrap / LSP / MCP 隔离执行
    Tool-->>EHABI: 输出与哈希
    EHABI-->>Kernel: EffectResult

    Kernel->>EHABI: log.append（turn/end）
    EHABI->>DB: 追加事件（受 BEFORE UPDATE/DELETE 触发器保护）
    DB-->>HTTP: OnEvent 回调
    HTTP-->>Desktop: SSE session.event
```

---

## `host-go` 分层依赖 DAG（由 `tests/go/architecture_test.go` 守护）

```mermaid
flowchart LR
    CMD["cmd/ruyi-host\n（组合根）"] --> HTTP["httpapi\n（39 路由 + SSE）"]
    CMD --> EHABI["ehabi\n（server / policy / llm / tools / brokers\npatch / compact / lsp / mcp / recovery / modes）"]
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
    EHABI --> SNAP["snapshot"]
    EHABI --> WS["workspace"]

    ADAPTER --> PROV
    JOBS --> EXEC
```

---

## EHABI 方法覆盖矩阵（21/21）

| 类别 | 方法 | Blood 内核 | Go `host-go/` |
| :--- | :--- | :---: | :---: |
| 会话与日志 | `ehabi.initialize`, `log.append`, `log.read`, `clock.now`, `policy.get`, `inbox.claim`, `$/cancelRequest` | ✓ | ✓ |
| 交互与压缩 | `permission.ask`, `question.ask`, `compact.summarize` | ✓ | ✓ |
| 快照与模型 | `snapshot.create`, `snapshot.restore`, `llm.call`（流式 + `toolCalls`） | ✓ | ✓ |
| 工作区工具 | `fs.read`, `fs.write`, `fs.edit`, `fs.patch`, `shell.exec`（含 `background` + timeout）, `lsp.query` | ✓ | ✓ |
| 扩展（MCP） | `mcp.list`, `mcp.call` | ✓ | ✓ |
| **合计** | — | **20/20 RPC** | **20/20 RPC + `$/cancelRequest`（21）** |

---

## 开发者快速开始（构建与验证）

```sh
# 1. 构建并测试 Go 原生宿主（纯 Go SQLite + 规范策略摘要）
make host-test          # cd host-go && go test -race -count=1 ./... && go vet ./...

# 2. 契约向量、不变量、架构/原则守护与 24 项评估 oracle
make contract-test      # cd tests/go && go test -count=1 ./...
make eval               # cd tests/go && go run ./cmd/ruyi-eval

# 3. Blood 内核与 Go 宿主端到端集成（产出 .probe-out/ruyi_kernel）
bash scripts/install-blood.sh
export PATH="$HOME/.blood/bin:$PATH"
make kernel-test
make kernel-integration

# 4. Flutter 桌面工作台（macOS）
make desktop-test       # flutter analyze && flutter test

# 5. 打包 Ruyi.app + DMG（内嵌 ruyi-host 与 ruyi_kernel）
bash scripts/package-macos-desktop.sh 0.3.0

# 一键验证 / 记分卡
make verify && make goals
```

---

## 仓库结构

| 路径 | 职责 |
| :--- | :--- |
| [`host-go/`](./host-go) | **唯一宿主**（Go 1.26，14 包，9,123 行，21/21 EHABI，41 个 HTTP 路由，宿主策略 revision） |
| [`kernel/`](./kernel) | **确定性内核**（Blood 0.0.25，4,496 行，`AgentLoop`、策略、恢复矩阵、压缩、反死循环、日志投影） |
| [`clients/desktop/`](./clients/desktop) | **唯一客户端** — Flutter macOS 工作台（无状态 HTTP+SSE、宿主生命周期、时间线、审批、Diff/Revert、PTY 任务、Provider 认证） |
| [`protocol/`](./protocol) | 语言无关 JSON 契约：事件目录、权限/效应向量、EHABI schema、DeepSeek profile |
| [`tests/`](./tests) | Go 契约/不变量/架构/原则测试（`tests/go`）、SSE 夹具、24 任务评估映射 |
| [`scripts/`](./scripts) | 桌面 DMG 打包（`package-macos-desktop.sh`）、基准包装（`bench-perf.sh`）、Blood 安装器（`install-blood.sh`）；评估/记分卡位于 `tests/go/cmd` 与 `Makefile` |
| [`docs/`](./docs) | 使用指南站点（GitHub Pages）、桌面路线图、ADR、闸门报告、审计 |

---

## 相关文档

- [在线使用指南（GitHub Pages，中文）](https://ruyi-do.github.io/ruyi/) · [中文 Markdown 使用指南](./docs/user-guide.md)
- [Desktop 端产品与技术路线图（中文）](./docs/desktop-roadmap.md)
- [ADR 0004：Flutter macOS-First 桌面客户端](./docs/adr/0004-flutter-macos-desktop-client.md)
- [ADR 0005：桌面单端化收口](./docs/adr/0005-desktop-only-client-consolidation.md) · [ADR 0006：退役 TypeScript 契约/测试层](./docs/adr/0006-retire-typescript-contract-layer.md) · [ADR 0007：单写者请求/策略身份](./docs/adr/0007-single-writer-identities.md)
- [设计规范 v3（中文）](./deepseek_native_effect_driven_harness.md) — 后端/契约基线；客户端交付以 ADR 0005 为准
- [G1 可行性探针报告](./docs/gates/G1.md) · [文档索引](./docs/README.md)
- 模块 README：[host-go](./host-go/README.md) · [kernel](./kernel/README.md) · [clients](./clients/README.md) · [tests](./tests/README.md) · [docs](./docs/README.md)

## 许可证

[MIT + No Claude License (MITNC-1.0)](./LICENSE)
