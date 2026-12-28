# ruyi

A DeepSeek-native, effect-driven coding agent runtime.

- **Host** (TypeScript / Node 24) owns the session log, model adapter, tools, sandbox and transport.
- **Kernel** (Blood) runs the deterministic `AgentLoop`, permission policy and projection over an EHABI process boundary.
- **Clients** (TUI, CLI, Web/IDE) are planned pure views over the host HTTP + SSE API.

The working specification is [deepseek_native_effect_driven_harness.md](./deepseek_native_effect_driven_harness.md) (v3).

## Architecture

```text
clients (planned)  TUI · CLI · Web/IDE
        │  HTTP + SSE
host               EHABI server · SQLite EventStore · DeepSeek adapter · tools
        │  EHABI (NDJSON over stdio)
kernel             AgentLoop · policy · projection · runtime
```

Session facts live in an append-only SQLite event log; the kernel emits effect intents/outcomes and the host executes them.

## Requirements

- Node.js 24+ (runs `.ts` sources directly via type stripping)
- pnpm 12+
- Blood 0.0.25 for `kernel/` and P0 probes; set `BLOOD_BIN` if `blood` is not on `PATH`
- macOS 15+ arm64 is the current development platform (see [ADR 0002](./docs/adr/0002-macos-first-gate.md)); Linux probes are still pending

## Quick start

```sh
pnpm install
pnpm typecheck
pnpm test          # protocol + host unit tests
pnpm p0            # P0 feasibility probes; writes docs/gates/G1.md
```

Kernel tests and integration checks:

```sh
pnpm kernel:test                          # Blood check + unit tests
pnpm kernel:build                         # build .probe-out/ruyi_kernel
pnpm kernel:ehabi-test                    # kernel ↔ host EHABI ↔ EventStore
pnpm kernel:runtime-test                  # full AgentLoop turn over EHABI
```

## Repository layout

| Path | Purpose | Spec |
| :--- | :--- | :--- |
| [`protocol/`](./protocol) | Shared TypeScript contracts: core types, event catalog, `canonicalJson`, EHABI types, fixtures | §1.8, §2.1, §4.1 |
| [`host/`](./host) | Node host: EHABI server, SQLite event store, DeepSeek adapter, HTTP/SSE API, inbox, tools | §1, §2, §5, §8 |
| [`kernel/`](./kernel) | Blood effect kernel: AgentLoop, policy, projection, EHABI client, runtime | §3 |
| [`probe/`](./probe) | P0 feasibility probes for gate G1 (Blood, framing, hostile JSON, cancellation, model check, EHABI bench, sandbox) | §11, §12.2 |
| [`clients/`](./clients) | Planned TUI (Go), Web/IDE, headless CLI clients | §8.1 |
| [`tests/`](./tests) | Fixtures, invariant suites, end-to-end evaluation (scaffold) | §7, §11 |
| [`docs/`](./docs) | Gate evidence ([`docs/gates/`](./docs/gates)) and ADRs ([`docs/adr/`](./docs/adr)) | §11 |

## Status

| Area | State |
| :--- | :--- |
| Specification | v3 committed |
| P0 gate (G1) | macOS arm64 probes pass 8/8 with Blood 0.0.25 ([report](./docs/gates/G1.md)); Linux probes pending a runner ([ADR 0001](./docs/adr/0001-p0-gate-partial.md), [ADR 0002](./docs/adr/0002-macos-first-gate.md)) |
| M0 host contracts | `protocol/` frozen shapes + vectors; `host/` EHABI framing, `ehabi.initialize`, `log.append` → SQLite EventStore, streaming `llm.call` with `$/stream` + `$/cancelRequest`, DeepSeek adapter core, HTTP/SSE API and inbox, plus workspace-confined `fs.read`/`fs.write`/`fs.edit` and sandboxed `shell.exec`, `clock.now` |
| M1 kernel (macOS arm64) | `kernel/` policy engine, AgentLoop state machine, effect contracts, `canonicalJson`/`requestHash` parity, surface fold, EHABI client, and `runtime.blood` driving a full turn with `read`/`write`/`edit`/`shell` tool dispatch, one-time capability tokens, effect intent/outcome journaling and cancel handling |

Current automated tests: `pnpm test` runs 15 protocol + 57 host tests; `pnpm kernel:test` runs 26 Blood tests. `pnpm kernel:integration` builds the kernel and runs the three vertical slices: `ehabi-test` (initialize + log.append), `runtime-test` (20-event turn, 16 `$/stream` chunks, 3 paired effects, cancel path) and `tools-test` (40-event turn with `write`/`edit`/`shell`/`read`, 8 effects, capability tokens, sandbox escape blocked, path escape rejected with `PATH_DENIED`).

**Next:** kernel claims inputs from the durable Inbox over EHABI and the HTTP API drives live kernel sessions; approval broker, replay/dry-run modes, snapshots/undo, compaction and anti-loop runtime wiring, clients, MCP, background jobs, evaluation suite.

## Docs

- [Working specification v3](./deepseek_native_effect_driven_harness.md)
- [G1 feasibility probe report](./docs/gates/G1.md)
- [ADRs](./docs/adr)
- Component notes: [kernel](./kernel/README.md) · [clients](./clients/README.md) · [tests](./tests/README.md) · [docs](./docs/README.md)

## License

[MIT + No Claude License (MITNC-1.0)](./LICENSE) — MIT-style permissions for everyone except Anthropic, PBC and its affiliates (including Claude and Claude Code).
