<p><img src="./docs/assets/brand/icon-512.png" alt="ruyi（如意）应用图标" width="96" /></p>

# ruyi

<p align="right"><strong>English</strong> · <a href="./README.zh-CN.md">简体中文</a></p>

A **DeepSeek-native, effect-driven** coding agent runtime. All session facts live in an **append-only SQLite event log**; a deterministic kernel emits effect intents over the EHABI protocol, and a single production Go host (`host-go/`) handles controlled execution, permission arbitration, snapshot revert, crash recovery, and OS sandboxing.

- **Kernel (Blood `0.0.25`)**: deterministic `AgentLoop`, policy engine, context compaction, anti-loop guards, and log-derived state projection (4,496 LOC).
- **Host (Go `1.26`, `host-go/` — sole host)**: **21/21 EHABI v1** methods, **39 HTTP routes**, pure-Go SQLite `EventStore`, `Real/DryRun/Replay` modes, idempotent `RecoverSession`, GC/Revert, and OS sandboxing (8,894 LOC, 74 `-race` test functions).
- **Clients (Go `1.24` `clients/tui/` & TS `clients/web-ide/`)**: unified single-binary CLI + TUI (`ruyi` / `ruyi-tui`, 2,601 LOC), thin npm launcher `@ruyido/ruyi`, and pure HTTP + SSE Web/IDE clients.

> The legacy TypeScript reference host `host/` was archived to Git tag `archive/ts-host` and removed from `main` (see [ADR 0003](./docs/adr/0003-dual-host-and-unified-go-cli.md)).

---

## Documentation

- **Online user guide (Chinese, GitHub Pages)**: <https://ruyi-do.github.io/ruyi/> — source at [`docs/index.html`](./docs/index.html) (live once Pages is enabled from `main /docs`).
- **Chinese user guide (Markdown)**: [`docs/user-guide.md`](./docs/user-guide.md) — installation, provider auth, running `ruyi-host`, CLI/TUI, permissions, sandboxing, revert, and troubleshooting.
- **中文说明 / Chinese README**: [`README.zh-CN.md`](./README.zh-CN.md)

### Quick user workflow

> Note: the Go `ruyi` binary has **no `serve` subcommand** — start the daemon with `ruyi-host`. `ruyi-host` listens on **8788** by default while clients default to **8787**, so pass `--port 8787` explicitly or set `RUYI_HOST_URL` on clients.

```sh
# 1. Store provider credentials (saved to ~/.local/share/ruyi/auth.json, mode 0600)
ruyi auth login deepseek

# 2. Terminal A: start the Go host (--kernel points to a built Blood ruyi_kernel binary)
ruyi-host --port 8787 --workspace "$PWD" --kernel /path/to/ruyi_kernel

# 3. Terminal B: connect, run a headless task, or launch the TUI
export RUYI_HOST_URL=http://127.0.0.1:8787
ruyi health
ruyi run "Read the README and summarize the repository layout" --permission-mode plan
ruyi
```

---

## Tech Stack Overview

| Layer | Directory | Language / Runtime | Non-test size | Build / Test |
| :--- | :--- | :--- | ---: | :--- |
| **Deterministic kernel** | [`kernel/`](./kernel) | Blood `0.0.25` | 4,496 LOC | `pnpm kernel:test` (43 tests) |
| **Go native host (sole)** | [`host-go/`](./host-go) | Go `1.26` (`CGO_ENABLED=0`) + `modernc.org/sqlite v1.64.0` | 8,894 LOC / 14 pkgs | `go test -race ./...` (74 tests, zero-TS E2E) |
| **Shared contracts** | [`protocol/`](./protocol) | TypeScript (zero runtime deps) | 1,146 LOC | RFC 8785 golden vectors · `pnpm test` (21 tests) |
| **Unified CLI + TUI** | [`clients/tui/`](./clients/tui) | Go `1.24` (`CGO_ENABLED=0`, stdlib only) | 2,601 LOC | `go test ./...` (18 tests) |
| **npm thin launcher** | [`clients/cli/`](./clients/cli) | Node.js `24+` (~65-line shell) | ~65 LOC | Spawns native Go `ruyi` binary |
| **Web / IDE client** | [`clients/web-ide/`](./clients/web-ide) | TypeScript / HTML | 575 LOC | Pure HTTP + SSE client |
| **Architecture guards & invariants** | [`tests/invariants/`](./tests/invariants) | Node.js `node:test` + Go | — | `invariants` (7) + `architecture` (7, bans `host/` resurrection) |
| **CI / lean release tarballs** | [`.github/workflows/`](./.github/workflows) | GitHub Actions (Node 24) | — | `darwin-arm64` / `linux-amd64` / `linux-arm64` |

---

## Architecture Diagram

```mermaid
flowchart TB
    subgraph L1["L1 · Access & Interaction (Stateless Clients)"]
        direction LR
        C1["ruyi / ruyi-tui\nGo 1.24 stdlib · MVU"]
        C2["@ruyido/ruyi\n~65 LOC Node launcher"]
        C3["Web / IDE\nTS · HTML (HTTP+SSE)"]
    end

    subgraph L2["L2 · Transport & Contracts (Protocols & Golden Vectors)"]
        direction LR
        P1["Host HTTP + SSE API\n39 Routes · Bearer · Origin Guard"]
        P2["protocol/\nRFC 8785 Canonical JSON · Vectors"]
        P3["EHABI v1 (21/21 Methods)\nJSON-RPC 2.0 NDJSON over stdio"]
    end

    subgraph L3["L3 · Sole Execution Host (Single Go Host)"]
        direction LR
        H1["host-go / ruyi-host\nGo 1.26 · CGO_ENABLED=0\n21/21 EHABI · DryRun/Replay · Recovery"]
    end

    subgraph L4["L4 · Deterministic Kernel"]
        direction LR
        K1["ruyi_kernel (Blood 0.0.25)\nAgentLoop T1-T21 · Policy Fold\nAnti-Loop · Compaction · Recovery"]
    end

    subgraph L5["L5 · Infrastructure & Isolation"]
        direction LR
        I1[("SQLite Append-Only\n8 tables / 2 triggers")]
        I2[("SHA-256 BlobStore\nRefcount + GC")]
        I3["Shadow-Git\nSnapshot + Revert + GC"]
        I4["OS Sandbox\nSeatbelt / bwrap"]
        I5["LLM SSE Adapter\n8 Presets · toolCalls"]
        I6["LSP · MCP · Jobs\n4 Active / 32 Exited FIFO"]
    end

    subgraph L6["L6 · Quality Gates & Delivery"]
        direction LR
        G1["architecture.test.ts\nDAG · 21/21 EHABI · no host/"]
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

## Runtime Sequence Diagram

```mermaid
sequenceDiagram
    autonumber
    actor User as Client (TUI / CLI / Web)
    participant HTTP as host-go HTTP + SSE (39 Routes)
    participant DB as SQLite EventStore (8 tables / 2 triggers)
    participant EHABI as host-go/ehabi (21/21)
    participant Kernel as Blood ruyi_kernel
    participant LLM as LLM Provider (SSE)
    participant Tool as Sandbox / Shadow-Git / LSP / MCP

    User->>HTTP: POST /sessions/{id}/prompt
    HTTP->>DB: Atomic append of input/admitted (idempotent)
    HTTP-->>User: 202 Accepted + SSE stream

    opt Session recovery (initialize / POST /resume)
        EHABI->>DB: RecoverSession (verify FsWrite hashes / close interrupted turns / zero replay)
    end

    Kernel->>EHABI: inbox.claim (long-poll, with sourceKind)
    EHABI->>DB: Read pending inputs
    EHABI-->>Kernel: ClaimedInput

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
    HTTP-->>User: SSE session.event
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
    EHABI --> SNAP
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

# 2. Build & test the unified Go CLI + TUI
cd ../clients/tui
go test ./... && go vet ./...
CGO_ENABLED=0 go build -trimpath -o ../../.probe-out/ruyi .

# 3. Contracts, invariants, architecture guards & 24 eval tasks
cd ../..
pnpm install
pnpm typecheck && pnpm build && pnpm test
node --test tests/invariants/invariants.test.ts tests/invariants/architecture.test.ts
pnpm eval

# 4. Blood kernel & Go host end-to-end integration (produces .probe-out/ruyi_kernel)
bash scripts/install-blood.sh
export PATH="$HOME/.blood/bin:$PATH"
pnpm kernel:test
pnpm kernel:integration
pnpm kernel:build

# 5. Build lean release tarballs (bin/ruyi, bin/ruyi-tui, bin/ruyi-host, plus bin/ruyi_kernel if built)
bash scripts/package-release.sh
```

---

## Repository Layout

| Path | Responsibility |
| :--- | :--- |
| [`host-go/`](./host-go) | **Sole host** (Go 1.26, 14 packages, 8,894 LOC, 21/21 EHABI, 39 HTTP routes) |
| [`kernel/`](./kernel) | **Deterministic kernel** (Blood 0.0.25, 4,496 LOC, `AgentLoop`, policy, recovery matrix, compaction, anti-loop, log-derived projection) |
| [`clients/tui/`](./clients/tui) | **Unified Go CLI + TUI** (Go 1.24 zero deps, 2,601 LOC, `ruyi` / `ruyi-tui`) |
| [`clients/cli/`](./clients/cli) | `@ruyido/ruyi` thin npm launcher (spawns native Go `ruyi` binary) |
| [`clients/web-ide/`](./clients/web-ide) | Pure HTTP + SSE Web / IDE client |
| [`protocol/`](./protocol) | Shared contracts and RFC 8785 golden vectors |
| [`tests/`](./tests) | SSE fixtures, 24-task eval suite, 7 core invariants & 7 architecture guards |
| [`scripts/`](./scripts) | Release packaging (`package-release.sh`), eval (`run-eval.mjs`), benchmarks (`bench-perf.mjs`), Blood installer |
| [`docs/`](./docs) | User guide site (GitHub Pages), gate reports, ADRs, user guides |

---

## Related Documents

- [Online user guide (GitHub Pages, 中文)](https://ruyi-do.github.io/ruyi/) · [中文 Markdown 使用指南](./docs/user-guide.md)
- [Design specification v3 (中文)](./deepseek_native_effect_driven_harness.md)
- [ADR 0003: Single Go host and unified Go CLI/TUI](./docs/adr/0003-dual-host-and-unified-go-cli.md)
- [G1 feasibility probe report](./docs/gates/G1.md) · [Docs index](./docs/README.md)
- Module READMEs: [host-go](./host-go/README.md) · [kernel](./kernel/README.md) · [clients](./clients/README.md) · [tests](./tests/README.md) · [docs](./docs/README.md)

## License

[MIT + No Claude License (MITNC-1.0)](./LICENSE)
