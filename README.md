# ruyi

DeepSeek-native, effect-driven coding agent runtime. The working specification is [deepseek_native_effect_driven_harness.md](./deepseek_native_effect_driven_harness.md).

## Layout

| Path | Purpose | Spec |
| :--- | :--- | :--- |
| `protocol/` | Shared TypeScript contracts: core types, event catalog, `canonicalJson`, EHABI types, fixtures | §1.8, §2.1, §4.1 |
| `host/` | TypeScript (Node LTS) host: EHABI server, SQLite event store, adapter, tools, sandbox, jobs, MCP | §1, §2, §5, §8 |
| `kernel/` | Blood effect kernel: AgentLoop, policy, projection, EHABI client | §3 |
| `probe/` | P0 feasibility probes for gate G1 (Blood, NDJSON framing, hostile JSON, cancellation, model check, EHABI microbench, sandbox availability) | §11, §12.2 |
| `clients/` | TUI (Go), Web/IDE, headless CLI clients | §8.1 |
| `tests/` | Fixtures, invariant suites, end-to-end evaluation | §7, §11 |
| `docs/` | Gate evidence (`docs/gates/`) and ADRs (`docs/adr/`) | §11 |

## Current status

- Specification v3 is committed.
- P0 feasibility probes are in `probe/` and their evidence lands in `docs/gates/G1.md`. macOS arm64 probes pass with Blood 0.0.25 (8/8); Linux probes are pending a Linux runner. Gate decision: `docs/adr/0001-p0-gate-partial.md`.
- M0 contract freeze is in progress: `protocol/` holds the shared data types, event catalog, `canonicalJson` + requestHash vectors, DeepSeek profile and shared effect/permission vectors; `host/` holds EHABI framing, `ehabi.initialize`, `log.append` wired to the append-only SQLite EventStore, `llm.call` streaming (`$/stream` notifications, final assembled blocks, cancel via `$/cancelRequest`), `fs.read` confined to workspace roots, and the DeepSeek adapter core (`pnpm test`: 15 protocol tests, 41 host tests).
- M1 on macOS arm64: `kernel/` has the permission engine, AgentLoop state machine, effect contracts, `canonicalJson`/`requestHash` parity, surface fold, EHABI client, and `runtime.blood`, which drives `AgentLoop` over EHABI for a full turn (prompt → streaming `llm.call` → `read` tool via `fs.read` → follow-up `llm.call` → `turn/end`) with effect intent/outcome journaling. `pnpm kernel:test` runs 26 Blood tests; `pnpm kernel:build && pnpm kernel:runtime-test` proves 20 events, 16 `$/stream` chunks, 3 paired effects and the cancel path end to end.
- Next: host HTTP/SSE API and inbox, more tools (write/edit/shell) with workspace sandbox, snapshots, compaction.
- Adapter, tools, sandbox, snapshots, jobs, MCP, and clients are not implemented yet.

## Commands

```sh
pnpm install
pnpm typecheck
pnpm test
pnpm p0           # runs P0 probes; set BLOOD_BIN=/path/to/blood if blood is not on PATH
pnpm kernel:test  # Blood check + tests for kernel/ (same BLOOD_BIN)
pnpm kernel:build && pnpm kernel:ehabi-test  # Blood kernel process ↔ host EHABI ↔ EventStore slice
pnpm kernel:runtime-test  # AgentLoop over EHABI: streaming llm.call, read tool, journal, cancel
```

Node 24 runs the `.ts` sources directly (type stripping). `pnpm typecheck` runs `tsc --noEmit`.

To run the Blood probes, install the Blood release for your platform and point `BLOOD_BIN` at the `blood` binary (the probes were verified with Blood 0.0.25 on macOS arm64). The probe script never downloads toolchains itself.
