<p><img src="./docs/assets/brand/icon-512.png" alt="ruyi（如意）应用图标" width="96" /></p>

# ruyi

<p align="right"><strong>English</strong> · <a href="./README.zh-CN.md">简体中文</a></p>

A **DeepSeek-native, effect-driven** coding agent runtime with a native **Flutter macOS desktop workbench** as its sole first-party client. All session facts live in an **append-only SQLite event log**; a deterministic kernel emits effect intents over the EHABI protocol, and a single production Go host (`host-go/`) handles controlled execution, permission arbitration, snapshot revert, crash recovery, and OS sandboxing. `clients/desktop/` is a stateless HTTP + SSE workbench that manages the host/kernel lifecycle and renders sessions, approvals, diffs, reverts, jobs, and metrics.

- **Kernel (Blood `0.0.25`)**: deterministic `AgentLoop`, policy engine, context compaction, anti-loop guards, and log-derived state projection (4,496 LOC, 43 tests).
- **Host (Go `1.26`, `host-go/` — sole host)**: **21/21 EHABI v1** (incl. `log.read`), **39 HTTP routes**, pure-Go SQLite `EventStore` with persisted `surfaceOp` metadata, `Real/DryRun/Replay` modes, idempotent `RecoverSession`, GC/Revert, and OS sandboxing (8,894 LOC, 74 `-race` test functions).
- **Desktop client (Flutter `3.50` / Dart `3.14`, `clients/desktop/`)**: macOS-first native workbench (Feature Clean Architecture + `flutter_bloc` + `get_it`) with no local session database; manages or attaches to `ruyi-host`, lets users pick workspaces, runs sessions, approves permissions, reviews Shadow-Git diffs/undo/redo, watches PTY jobs, and edits provider credentials.
- **Shared contracts (`protocol/`)**: TypeScript RFC 8785 canonical JSON, event catalog, EHABI method schemas, permission/effect/requestHash golden vectors, and cross-language parity tests (1,146 LOC, 21 tests).

> Legacy non-desktop clients (`clients/tui/`, `clients/cli/` npm launcher, `clients/web-ide/`) and CLI tarball/npm publishing are retired; see [ADR 0005](./docs/adr/0005-desktop-only-client-consolidation.md). Headless automation uses the host HTTP + SSE API (`GET /openapi.json`).

---

## Documentation

- **Online user guide (Chinese, GitHub Pages)**: <https://ruyi-do.github.io/ruyi/> — source at [`docs/index.html`](./docs/index.html) (live once Pages is enabled from `main /docs`).
- **Chinese user guide (Markdown)**: [`docs/user-guide.md`](./docs/user-guide.md) — desktop installation, provider auth, workbench workflow, permissions, sandboxing, revert, jobs, and troubleshooting.
- **Desktop roadmap & ADR**: [`docs/desktop-roadmap.md`](./docs/desktop-roadmap.md) · [`docs/adr/0004-flutter-macos-desktop-client.md`](./docs/adr/0004-flutter-macos-desktop-client.md) · [`docs/adr/0005-desktop-only-client-consolidation.md`](./docs/adr/0005-desktop-only-client-consolidation.md)

### Quick start

Prerequisites: macOS 15+ arm64, Go `1.26`, Flutter `3.50.3` (Dart `3.14`), Blood `0.0.25` (optional for packaging if `.probe-out/ruyi_kernel` already exists).

```sh
# Run the desktop app in development (resolves ruyi-host / ruyi_kernel from
# RUYI_HOST_BIN / RUYI_KERNEL_BIN, .probe-out/, PATH, or an attached external host)
cd clients/desktop
flutter pub get
flutter run -d macos

# Build a signed Ruyi.app + DMG with embedded ruyi-host and ruyi_kernel
bash scripts/package-macos-desktop.sh 0.3.0
```

The desktop app appears as the sole client: configure provider keys in the Provider Keys dialog (stored at `~/.local/share/ruyi/auth.json`, mode `0600`), pick a workspace, and start a session. For a manually started host, attach from the desktop to `http://127.0.0.1:8787` (or pass `--host` / `--port` when launching `ruyi-host` yourself).

---

## Tech Stack Overview

| Layer | Directory | Language / Runtime | Non-test size | Build / Test |
| :--- | :--- | :--- | ---: | :--- |
| **Deterministic kernel** | [`kernel/`](./kernel) | Blood `0.0.25` | 4,496 LOC | `pnpm kernel:test` (43 tests) |
| **Go native host (sole)** | [`host-go/`](./host-go) | Go `1.26` (`CGO_ENABLED=0`) + `modernc.org/sqlite v1.64.0` | 8,894 LOC / 14 pkgs | `go test -race ./...` (74 tests, zero-TS E2E) |
| **Desktop workbench (sole client)** | [`clients/desktop/`](./clients/desktop) | Flutter `3.50` / Dart `3.14` | `lib/` + `macos/` | `flutter analyze && flutter test` |
| **Shared contracts** | [`protocol/`](./protocol) | TypeScript (zero runtime deps) | 1,146 LOC | RFC 8785 golden vectors · `pnpm test` (21 tests) |
| **Architecture guards & invariants** | [`tests/invariants/`](./tests/invariants) | Node.js `node:test` + Go | — | `invariants` (7) + `architecture` (8, retired client dirs stay absent) |
| **CI / macOS release** | [`.github/workflows/`](./.github/workflows) | GitHub Actions | — | Linux merge gate + macOS native/desktop DMG |

---

## Architecture Diagram

```mermaid
flowchart TB
    subgraph L1["L1 · Access & Interaction (Stateless Client)"]
        D1["clients/desktop/\nFlutter macOS workbench\nFeature Clean Architecture · flutter_bloc · get_it"]
    end

    subgraph L2["L2 · Transport & Contracts (Protocols & Golden Vectors)"]
        P1["Host HTTP + SSE API\n39 Routes · Bearer · Origin Guard"]
        P2["protocol/\nRFC 8785 Canonical JSON · Vectors"]
        P3["EHABI v1 (21/21)\nJSON-RPC 2.0 NDJSON over stdio"]
    end

    subgraph L3["L3 · Sole Execution Host (Single Go Host)"]
        H1["host-go / ruyi-host\nGo 1.26 · CGO_ENABLED=0\n21/21 EHABI · DryRun/Replay · Recovery"]
    end

    subgraph L4["L4 · Deterministic Kernel"]
        K1["ruyi_kernel (Blood 0.0.25)\nAgentLoop T1-T21 · Policy Fold\nAnti-Loop · Compaction · Log Projection"]
    end

    subgraph L5["L5 · Infrastructure & Isolation"]
        I1[("SQLite Append-Only\n8 tables / 2 triggers")]
        I2[("SHA-256 BlobStore\nRefcount + GC")]
        I3["Shadow-Git\nSnapshot + Revert + GC"]
        I4["OS Sandbox\nSeatbelt / bwrap"]
        I5["LLM SSE Adapter\n8 Presets · toolCalls"]
        I6["LSP · MCP · Jobs\n4 Active / 32 Exited FIFO"]
    end

    subgraph L6["L6 · Quality Gates & Delivery"]
        G1["architecture.test.ts\nDAG · 21/21 EHABI · no host/ · A7 retired clients"]
        G2["Zero-TS E2E & Eval\nBlood serve + 24 local oracles"]
        G3["macOS Desktop DMG\nRuyi.app + ruyi-host + ruyi_kernel"]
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

## Runtime Sequence Diagram

```mermaid
sequenceDiagram
    autonumber
    actor User as User (Desktop / HTTP API)
    participant Desktop as clients/desktop (Flutter)
    participant HTTP as host-go HTTP + SSE (39 Routes)
    participant DB as SQLite EventStore (8 tables / 2 triggers)
    participant EHABI as host-go/ehabi (21/21)
    participant Kernel as Blood ruyi_kernel
    participant LLM as LLM Provider (SSE)
    participant Tool as Sandbox / Shadow-Git / LSP / MCP

    Desktop->>HTTP: POST /sessions/{id}/prompt (Bearer)
    HTTP->>DB: Atomic append of input/admitted (idempotent)
    HTTP-->>Desktop: 202 Accepted + SSE stream

    opt Session recovery (initialize / POST /resume)
        EHABI->>DB: RecoverSession (verify FsWrite hashes / close interrupted turns / zero replay)
    end

    Kernel->>EHABI: log.read (rebuild model history from log)
    Kernel->>EHABI: inbox.claim (long-poll, with sourceKind)
    EHABI->>DB: Read pending inputs
    EHABI-->>Kernel: ClaimedInput (or control input)

    Kernel->>EHABI: llm.call (tools + messages + optional token)
    EHABI->>LLM: POST /chat/completions (stream)
    LLM-->>EHABI: text/reasoning/tool_calls deltas
    EHABI-->>Kernel: $/stream notifications + assembled toolCalls

    opt Human approval or user question (Real mode)
        Kernel->>EHABI: permission.ask / question.ask
        EHABI->>DB: approval/asked or question/asked
        User->>HTTP: POST /approvals/{id}/respond or /questions/{id}/answer
        HTTP->>EHABI: Validate savedRule & update RFC 8785 policyDigest
        EHABI->>DB: approval/decided (+ permission/rule-added)
        EHABI-->>Kernel: ApprovalResult / QuestionResult
    end

    Kernel->>EHABI: snapshot.create (Snapshot Token)
    EHABI->>Tool: Shadow-Git pre-step snapshot commit
    EHABI->>DB: snapshot/created + snapshot row

    Kernel->>EHABI: fs.* / shell.exec / lsp.query / mcp.call (single-use Token)
    EHABI->>EHABI: Verify token (or DryRun zero-side-effect simulation / Replay)
    EHABI->>Tool: Seatbelt / bwrap / LSP / MCP isolated execution
    Tool-->>EHABI: Output & hash
    EHABI-->>Kernel: EffectResult

    Kernel->>EHABI: log.append (turn/end)
    EHABI->>DB: Append events (guarded by BEFORE UPDATE/DELETE triggers)
    DB-->>HTTP: OnEvent callback
    HTTP-->>Desktop: SSE session.event
```

---

## `host-go` Layered Dependency DAG (enforced by `architecture.test.ts`)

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
    EHABI --> SNAP["snapshot"]
    EHABI --> WS["workspace"]

    ADAPTER --> PROV
    JOBS --> EXEC
```

---

## EHABI Method Coverage Matrix (21/21)

| Category | Methods | Blood kernel | Go `host-go/` |
| :--- | :--- | :---: | :---: |
| Session & log | `ehabi.initialize`, `log.append`, `log.read`, `clock.now`, `policy.get`, `inbox.claim`, `$/cancelRequest` | ✓ | ✓ |
| Interaction & compaction | `permission.ask`, `question.ask`, `compact.summarize` | ✓ | ✓ |
| Snapshots & model | `snapshot.create`, `snapshot.restore`, `llm.call` (streaming + `toolCalls`) | ✓ | ✓ |
| Workspace tools | `fs.read`, `fs.write`, `fs.edit`, `fs.patch`, `shell.exec` (incl. `background` + timeout), `lsp.query` | ✓ | ✓ |
| Extensions (MCP) | `mcp.list`, `mcp.call` | ✓ | ✓ |
| **Total** | — | **20/20** | **21/21 (100%)** |

---

## Developer Quick Start (Build & Verify)

```sh
# 1. Build & test the Go native host (pure-Go SQLite + cross-host policyDigest golden tests)
cd host-go
go test -race -count=1 ./...
go vet ./...
CGO_ENABLED=0 go build -trimpath -o ../.probe-out/ruyi-host ./cmd/ruyi-host

# 2. Contracts, invariants, architecture guards & 24 eval oracles
cd ..
pnpm install
pnpm typecheck && pnpm build && pnpm test
node --test tests/invariants/invariants.test.ts tests/invariants/architecture.test.ts
pnpm eval

# 3. Blood kernel & Go host end-to-end integration (produces .probe-out/ruyi_kernel)
bash scripts/install-blood.sh
export PATH="$HOME/.blood/bin:$PATH"
pnpm kernel:test
pnpm kernel:integration
pnpm kernel:build

# 4. Flutter desktop workbench (macOS)
cd clients/desktop
flutter pub get
flutter analyze
flutter test

# 5. Package Ruyi.app + DMG (embeds ruyi-host and ruyi_kernel)
cd ../..
bash scripts/package-macos-desktop.sh 0.3.0
```

---

## Repository Layout

| Path | Responsibility |
| :--- | :--- |
| [`host-go/`](./host-go) | **Sole host** (Go 1.26, 14 packages, 8,894 LOC, 21/21 EHABI, 39 HTTP routes) |
| [`kernel/`](./kernel) | **Deterministic kernel** (Blood 0.0.25, 4,496 LOC, `AgentLoop`, policy, recovery matrix, compaction, anti-loop, log projection) |
| [`clients/desktop/`](./clients/desktop) | **Sole client** — Flutter macOS workbench (stateless HTTP+SSE, daemon manager, timeline, approvals, diff/revert, PTY jobs, provider auth) |
| [`protocol/`](./protocol) | Shared contracts and RFC 8785 golden vectors |
| [`tests/`](./tests) | SSE fixtures, 24-task eval mapping, 7 core invariants & 8 architecture guards |
| [`scripts/`](./scripts) | Desktop DMG packaging (`package-macos-desktop.sh`), eval (`run-eval.mjs`), benchmarks (`bench-perf.mjs`), Blood installer (`install-blood.sh`) |
| [`docs/`](./docs) | User guide site (GitHub Pages), desktop roadmap, ADRs, gate reports, audit |

---

## Related Documents

- [Online user guide (GitHub Pages, 中文)](https://ruyi-do.github.io/ruyi/) · [中文 Markdown 使用指南](./docs/user-guide.md)
- [Desktop roadmap (中文)](./docs/desktop-roadmap.md)
- [ADR 0004: Flutter macOS-first desktop client](./docs/adr/0004-flutter-macos-desktop-client.md)
- [ADR 0005: Desktop-only client consolidation](./docs/adr/0005-desktop-only-client-consolidation.md)
- [Design specification v3 (中文)](./deepseek_native_effect_driven_harness.md) — backend/contract baseline; client delivery follows ADR 0005
- [G1 feasibility probe report](./docs/gates/G1.md) · [Docs index](./docs/README.md)
- Module READMEs: [host-go](./host-go/README.md) · [kernel](./kernel/README.md) · [clients](./clients/README.md) · [tests](./tests/README.md) · [docs](./docs/README.md)

## License

[MIT + No Claude License (MITNC-1.0)](./LICENSE)
