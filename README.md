# ruyi（如意）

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
| M0 host contracts | `protocol/` frozen shapes + vectors + `policy.ts` snapshot fold + `revert.ts` projection; `host/` EHABI framing, `ehabi.initialize`, `log.append` → SQLite EventStore, `inbox.claim` long-poll, `policy.get` + host-folded `policyDigest` enforced on capability tokens, streaming `llm.call` with `$/stream` + `$/cancelRequest`, DeepSeek adapter core, Real/DryRun/Replay handler bindings (simulated previews, fixture replay by `requestHash` with hard `REPLAY_MISMATCH`, session `mode` metadata), HTTP/SSE API + durable Inbox, `SessionManager` spawning a Blood kernel child per HTTP session (plus `POST /sessions/:id/resume` and crash `detachSession`), crash recovery/reconciliation (interrupted turn closure, FsWrite hash outcomes, approval/cancel, job unknown, recovery notices), shadow-git snapshots (`snapshot.create`/`snapshot.restore`, `snapshot/created`) and undo/redo reverts (staged restore, redo snapshot, commit on next prompt, hidden-range projection, HTTP `revert/stage|commit|cancel`), background jobs/PTY (`JobManager`, `BlobStore`, `job/started|exited|killed`, job-notice system inputs, 4-job cap, TERM→KILL shutdown), approval/question broker (`permission.ask`/`question.ask` with audited asked/decided pairs, `savedRule` validation and `permission/rule-added|removed`, HTTP pending/respond/answer, `/policy` and rule-removal endpoints), plus workspace-confined `fs.read`/`fs.write`/`fs.edit` (FsRead tokens, `fs/observed` events, read-before-edit `STALE_READ` freshness) and sandboxed `shell.exec`, `clock.now` |
| M1 kernel (macOS arm64) | `kernel/` policy engine, AgentLoop state machine, effect contracts, `canonicalJson`/`requestHash` parity, surface fold, EHABI client, and `runtime.blood` driving a full turn with `read`/`write`/`edit`/`shell` tool dispatch (FsRead capability tokens, read-before-edit), automatic pre/post shadow-git snapshots per step (`snapshot.create` with Snapshot capability tokens), context-pressure compaction (`compaction/summary` replace, new request series), anti-loop guards (`loop/tripped` L1 repeat call, L2 repeated failure/no-progress AskUser, L3 step budget) with `kernel/antiloop.blood`, shell `background:true`/`pty:true` job launch (immediate `jobId`) and job-notice turn prompts, shell approval gate with saved-rule reuse, one-time capability tokens, effect intent/outcome journaling and cancel handling |

Current automated tests: `pnpm test` runs 21 protocol + 104 host tests; `pnpm kernel:test` runs 29 Blood tests. `pnpm kernel:integration` builds the kernel and runs nine vertical slices: `ehabi-test` (initialize + log.append), `runtime-test` (33-event turn with 4 snapshot events + `fs/observed` from the read tool, 16 `$/stream` chunks, 7 paired effects, cancel path), `tools-test` (66-event turn with `write`/`edit`/`shell`/`read`, 14 effects incl. 4 Snapshot effects, a pre-read edit rejected with `STALE_READ` then read+edit succeeding, two approved shell commands, recovery hash metadata, capability tokens, 2 `fs/observed` events, sandbox escape blocked, path escape rejected with `PATH_DENIED`, plus EHABI `snapshot.restore` deleting then restoring `notes.txt`), `http-test` (HTTP-created session → spawned Blood kernel → `inbox.claim` long-poll → steer prompt turn 1 + queue prompt turn 2 via SSE, inputs promoted, kernel stopped on close), `approval-test` (live HTTP session: approval ask/decide, `savedRule` reuse, deny without effect, AskUser over HTTP, kernel restart via `POST /sessions/:id/resume` restoring the folded policy digest + saved rule), `modes-test` (Real/DryRun/Replay bindings with simulated previews, fixture replay by `requestHash`, `REPLAY_MISMATCH`), `recovery-test` (real SIGKILL crash windows: write killed before execution reconciles `not_applied`; write killed after file write reconciles `ok`; approval killed while pending reconciles `approval/decided cancelled`; no effect re-dispatched; notice turns resume cleanly), `compaction-test` (low context window triggers model summaries with `compaction/summary` replace + new series; L1 blocks identical repeated call; L2 AskUser on repeated failure and 6 no-progress steps; L3 step budget at 24 ends turn `budget`) and `jobs-test` (live HTTP session: background shell returns `jobId`, job exits with stdout/stderr captured into a content-addressed blob, `job/started`/`job/exited` + job row updated, `job-notice` system input queued and promoted as turn 2 `user/message(source.kind='job-notice')`).

**Next:** tool-output spill/blob externalization, evaluation suite, token/time/retry budgets, snapshot/job blob GC and quotas, Linux P0/CI. See [docs/audit/remaining-deliverables.md](./docs/audit/remaining-deliverables.md) for the full M0–M6 checklist.

## Docs

- [Working specification v3](./deepseek_native_effect_driven_harness.md)
- [G1 feasibility probe report](./docs/gates/G1.md)
- [ADRs](./docs/adr)
- Component notes: [kernel](./kernel/README.md) · [clients](./clients/README.md) · [tests](./tests/README.md) · [docs](./docs/README.md)

## License

[MIT + No Claude License (MITNC-1.0)](./LICENSE) — MIT-style permissions for everyone except Anthropic, PBC and its affiliates (including Claude and Claude Code).
