# Remaining deliverables audit (M0–M6)

Snapshot after implementing EHABI `inbox.claim`, the live HTTP session manager, the write/edit/shell tool chain, the approval/question broker, host-folded policy snapshots with restart recovery, the Real/DryRun/Replay three-mode handler bindings, crash recovery/reconciliation, shadow-git snapshots with undo/redo revert projection, kernel automatic pre/post step snapshots, FsRead token gating with read-before-edit freshness, and compaction/anti-loop runtime wiring.
Legend: `[x]` implemented and verified by tests/scripts; `[~]` partial slice; `[ ]` not started.

## M0 — Contracts

- [x] Core data types, event catalog, `canonicalJson` + vectors, permission/effect/requestHash golden vectors.
- [x] TS/Blood parity for `canonicalJson`, `requestHash`, permission precedence, closed effect vocabulary, surface fold.
- [~] EHABI v1: methods implemented in code + tests (initialize, log.append, llm.call, fs.*, shell.exec, clock.now, inbox.claim, permission.ask, question.ask, policy.get); machine-readable method schema files under `protocol/ehabi/` still missing.
- [ ] Bounded default/hard-limit table is specified (§12.4) but runtime enforcement exists only for loop step budgets and capability tokens.

## M1 — Kernel runtime

- [x] Permission precedence engine (`policy.blood`), AgentLoop T1–T21 state machine + exhaustive exploration (`loop.blood`), effect vocabulary/token checks (`effects.blood`).
- [x] Blood `runtime.blood`: single-turn CLI mode and `serve` mode (claim loop from durable Inbox), streaming `llm.call`, read/write/edit/shell tool dispatch with one-time capability tokens (including FsRead tokens; model reads emit `fs/observed` when the host attaches a callId), automatic pre/post step snapshots, context-pressure compaction (`compaction/summary` surface replace + new request series), anti-loop guards (`loop/tripped` L1/L2/L3 + policy notices) via `snapshot.create` (Snapshot capability token, `effect/intent`/`effect/outcome`, host `snapshot/created`; snapshot failure logs an error outcome and the turn continues), FsWrite `effect/intent.recovery.files[]` before/after hash metadata (pre-read + predicted replacement hash), effect intent/outcome journaling, cancel handling, and shell approval gate (`permission.ask` before executing an unsaved command, in-session saved-rule reuse, deny/cancel returns `PERMISSION_DENIED`/`PERMISSION_CANCELLED` without issuing a token).
- [x] Policy fold + restart recovery: `protocol/src/policy.ts` folds `policy/set`, `permission/rule-added` and `permission/rule-removed` into the canonical snapshot/digest; host `ehabi.initialize` returns the folded digest + saved rules and `policy.get` refreshes them; kernel `serve` seeds saved rules from initialize and refreshes digest/rules at each turn's safe boundary; `permission.ask` responses carry the updated digest after a saved rule. No tool invokes the `question.ask` client helper yet.
- [x] Live path: HTTP `POST /sessions` spawns a Blood kernel child via `SessionManager`; prompt admission wakes `inbox.claim`; kernel logs `turn/start` + `user/message(inputId)`; `EventStore.append` promotes the input atomically; SSE stream carries the turn to `turn/end`.
- [x] Three-mode handler binding (Real / DryRun / Replay) at host EHABI endpoints; Blood runtime/state machine unchanged. DryRun simulates `FsWrite`/`ShellExec` with previews and no OS side effects, auto-answers `permission.ask` via folded policy (`would_allow`/`would_ask`/`would_deny`, no UI prompt), and stamps `effect/intent.mode=dry-run` + successful `effect/outcome.status=simulated`. Replay looks up raw LLM streams by recomputed `requestHash`, returns recorded effects/approvals/clock without touching OS, stamps `mode=replay` + `status=replayed`; missing/tampered fixtures return terminal `REPLAY_MISMATCH`.
- [~] FixtureStore supports in-process export/import (`exportFile`/`fromFile`), but HTTP/CLI fixture file commands and a full policy-precedence preview for DryRun (currently preset + saved rules) are still missing.
- [~] Request assembly rebuilds history in memory per turn; it does not yet reload projection from the persisted log, and `request/header` is re-logged per turn instead of inherited (`startsSeries` each turn).
- [ ] Runtime wiring for T8/T16 retries/continuations (currently error/truncation paths abort the turn), ClockNow journaling (clock.now is called without intent/outcome), mid-turn steer boundary delivery.

## M2 — Host runtime

- [x] Append-only SQLite `EventStore` + triggers; durable Inbox (`admitInput`, `peekInput`, `claimInput`, `cancelInput`, idempotency, promotion in the same transaction as `user/message`).
- [x] EHABI framing, `ehabi.initialize`, `log.append`, streamed `$/stream`, `$/cancelRequest`, `inbox.claim` long-poll (≤30s).
- [x] HTTP + SSE API: health, sessions (+ `POST /sessions/:id/resume` restarting a kernel on the persisted log), prompts (steer/queue/idempotency; admitting a prompt auto-commits a staged revert), inputs list/cancel, events cursor, SSE baseline + live push, pending approvals list/respond, pending questions list/answer, `GET /policy`, `POST /rules/:ruleId/remove`, `GET /snapshots`, `GET /reverts`, `POST /revert/stage|commit|cancel` (`/redo` alias).
- [x] `SessionManager` spawns one Blood kernel child per live HTTP session and wires NDJSON stdio ↔ per-session `EhabiServer` ↔ shared `EventStore`; session metadata records `mode` (`real`/`dry-run`/`replay`) and `POST /sessions` accepts it.
- [x] Approval broker: EHABI `permission.ask` (audited `approval/asked` + `approval/decided`, `savedRule` validated against the tool-suggested pattern and width limits, `permission/rule-added` appended in the same batch; `approvalPolicy: 'never'` rejects deterministically; `close()` cancels pending approvals fail-closed) and `question.ask` (audited `question/asked` + `question/answered`), exposed over HTTP (`GET approvals`, `POST approvals/:id/respond`, `GET questions`, `POST questions/:id/answer`).
- [x] Host folds `policy/set` + `permission/rule-added|removed` into the policy snapshot and `policyDigest`; `CapabilityVerifier` rejects tokens whose digest differs from the current host-folded digest, and `permission.ask` results carry the updated digest to the kernel.
- [~] Approval UI/client integration is still missing (HTTP endpoints exist; TUI/Web clients are not built).
- [x] Crash recovery/reconciliation (`host/src/session/recovery.ts`, run at session resume and `EhabiServer.initialize` before the kernel reaches Idle): closes open turns with `turn/end{interrupted}`; adds missing `effect/outcome` without re-dispatching (FsWrite hash reconciliation `ok`/`not_applied`/`unknown` + conflict notice, ShellExec/NetFetch/LLM/FsRead/ClockNow unknown, AskPermission/AskUser cancelled, Snapshot matched by `snapshot/created`); closes unresolved `approval/asked` with `approval/decided{cancelled}`; marks running jobs `unknown`, attempts pgid termination, appends `job/exited{host_restart}` and enqueues a system job-notice; leaves admitted inputs untouched; queues recovery notices as system inputs; idempotent on repeat runs. `SessionManager.detachSession` simulates host/kernel crash without fail-closed writes.
- [ ] Session archive/delete/export, blob store service and GC, control inputs (`mode.set`, `compact`, `revert`) in the HTTP/inbox flow; recovery notices are queued as system inputs rather than injected as `runtime-context` mid-turn.

## M3 — DeepSeek adapter

- [x] SSE stream decoder, BlockAssembler, canonical error classification, fetch-based `DeepSeekAdapter` with fixtures (`tests/fixtures/deepseek/`) and timeout/cancel plumbing.
- [~] `protocol/deepseek/profile.json` is marked `0-unverified`; live API contract tests (G2) not run (requires API key and current DeepSeek endpoint verification).
- [ ] Live reasoning replay/repair behavior verified against the real API; bounded retry matrix wired into kernel recovery; cache-hit telemetry surfaced through HTTP/metrics.

## M4 — Tools, sandbox, snapshots

- [x] Workspace confinement (`realpath`, symlink/traversal/sensitive-dir rejection), atomic write, `fs.read` / `fs.write` / `fs.edit`, sandboxed `shell.exec` (Seatbelt; bwrap path untested on Linux), env scrubbing, timeout/truncation, capability-token verification for write/edit/shell.
- [x] `fs.read` capability-token gating: kernel signs one-time FsRead tokens (`op:read`, `write:false`, resolved path resource) for model reads and internal recovery pre-reads; host verifies token + policyDigest before reading. Model reads (`callId` present) append `fs/observed {path, contentHash, size, mtimeNs, callId}`; internal pre-reads do not.
- [x] Read-before-edit: host `fs.edit` compares the current file hash against the latest `fs/observed` for the resolved path and returns `STALE_READ` when never read or changed since last read (external modification invalidates freshness); audit log records the rejection. Kernel returns `STALE_READ` as an error `tool/result` to the model, then succeeds after a real `read` tool call.
- [x] Policy digest verification against the host-folded policy snapshot for write/edit/shell capability tokens (token `policyDigest` must equal current folded digest).
- [x] Shadow-git snapshots (`host/src/snapshot/shadow-git.ts`): per-session bare shadow repo, commits non-ignored workspace files excluding `.git` and oversized files, writes `snapshot/created {snapshotId, turn, step, phase, repoOid}` + snapshot table row; path diff (`git diff --name-only`) and targeted restore (restores blobs/symlinks, deletes files absent from target, rejects traversal). EHABI `snapshot.create` / `snapshot.restore` wired with DryRun simulation and Replay fixture outcomes; Blood `ehabi.blood` has `snapshot_create`/`snapshot_restore` client functions.
- [x] Undo/redo revert semantics (`host/src/session/revert.ts`, `protocol/src/revert.ts`): `stageRevert` selects the target pre-snapshot, captures a redo snapshot, computes touched paths by snapshot diff, restores only those paths, appends `revert/staged`; `commitRevert` appends `revert/committed` and projection hides conversation events in `(targetSeq, committedSeq)` while new events after commit stay visible; `cancelRevert` restores the redo snapshot and appends `revert/cancelled`; cancel/redo restores only file paths and returns a warning about non-rollbackable ShellExec/NetFetch/jobs.
- [x] Kernel runtime creates a `Snapshot` capability effect before each step (`phase:'pre'`) and after each settled tool/text step (`phase:'post'`), calling EHABI `snapshot.create` with a one-time Snapshot token; `kernel-tools-integration` asserts 4 `snapshot/created` events (`pre/post/pre/post`) and restores `notes.txt` through EHABI `snapshot.restore` (pre snapshot deletes the created file, post snapshot restores final content).
- [~] Snapshot GC (retain recent 20 steps/session), snapshot metadata GC quota, and snapshot-restore usage inside kernel recovery remain.
- [~] Recovery reconciliation for `job/*` events and the `job` table exists (unknown + pgid termination + host_restart notice), but background job/PTY execution (§5.9), LSP integration, `patch` tool and interactive TUI approval prompts are still missing.

## M5 — Context and evaluation

- [x] Token meter + compaction runtime wiring: host `token-meter.ts` estimates tokens (chars/4), applies the 75% threshold and exposes `contextWindow` in `ehabi.initialize`; kernel measures history+tools pressure at `Assemble`, transitions `PressureHigh -> Compact -> CompactDone`, calls host `compact.summarize` (fixed no-tools thinking-off summary prompt, mechanical fallback with file list/commands/recent snippets, fixture replay support), logs `compaction/summary` with `surfaceOp.replace {startSeq, endSeq}`, `replacedSeqs` + `sourceEventSeqs` covering masked nodes and `strategy: model|mechanical`, rebuilds model history with the summary node, and emits `request/header {reason:'series', startsSeries:true}` + new `seriesId`/requestHash for the next request.
- [~] Spill/blob externalization at insertion (large tool output handles) is not implemented; compaction currently operates on the in-memory/request history nodes and `/compact` control input plus human-projection masking beyond surface replace are still pending. Token meter is character-based (not yet calibrated from provider usage).
- [x] Anti-loop runtime wiring: `kernel/antiloop.blood` defines deterministic call/failure signatures and hard thresholds (repeat call 2, repeated failure 3, no progress 6) with Blood tests; `runtime.blood` tracks consecutive identical calls, accumulated failure signatures, per-step progress markers (successful read/write/edit, shell exit 0), and logs `loop/tripped`: L1 blocks the 3rd identical call (`LOOP_TRIPPED` tool result + `policy-notice`), L2 pauses via `question.ask` on 3 identical failures or 6 no-progress steps (Continue/Change approach/Abort, notice + abort path), L3 step-budget exhaustion logs `loop/tripped{rule:'step_budget', action:'L3'}` and ends the turn `budget`.
- [~] Token/time turn budgets, per-error-code bounded retry matrix, steer-batch soft-allowance reset and workspace/test exit-code transition progress markers beyond exit 0 are still pending; per-turn route selection and cold-start attribution are not wired.
- [ ] Evaluation suite: 24-task dataset, baseline lock, repeat/CI protocol, threshold calibration report.

## M6 — Clients and extensions

- [ ] TUI (Go/bubbletea), Web/IDE client, standalone headless CLI.
- [ ] MCP client (§5.10), policy-layer plugin manifests, subagent/skill/patch/image-PDF extras, subagent session fork.
- [ ] Observability export/OTLP, user documentation.

## CI / platform

- [ ] Linux x86-64/arm64 P0 probes and CI workflow (`probe/run-p0.sh` on Linux).
- [ ] CI pipeline for typecheck/tests/Blood/integration scripts; release packaging.
