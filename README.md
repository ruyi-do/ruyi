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
- M0 contract freeze is in progress: `protocol/` holds the first shared data types, event catalog, `canonicalJson`, fixtures and shared effect/permission vectors; `host/` holds the EHABI framing, `ehabi.initialize` handshake, `log.append` wired to the SQLite append-only event store (`pnpm test`: 12 protocol tests, 22 host tests).
- M1 has started on macOS arm64: `kernel/policy.blood` (permission precedence), `kernel/loop.blood` (AgentLoop T1–T21 transitions, soft 24 / hard 64 step budgets, exhaustive invariant exploration), and `kernel/effects.blood` (closed effect vocabulary, capability tokens, recovery disposition) pass 20 Blood tests (`pnpm kernel:test` with `BLOOD_BIN`), including shared golden vectors. Projection/requestHash, the EHABI client, and three-mode handlers are next.
- Adapter, tools, sandbox, snapshots, jobs, MCP, and clients are not implemented yet.

## Commands

```sh
pnpm install
pnpm typecheck
pnpm test
pnpm p0           # runs P0 probes; set BLOOD_BIN=/path/to/blood if blood is not on PATH
pnpm kernel:test  # Blood check + tests for kernel/ (same BLOOD_BIN)
```

Node 24 runs the `.ts` sources directly (type stripping). `pnpm typecheck` runs `tsc --noEmit`.

To run the Blood probes, install the Blood release for your platform and point `BLOOD_BIN` at the `blood` binary (the probes were verified with Blood 0.0.25 on macOS arm64). The probe script never downloads toolchains itself.
