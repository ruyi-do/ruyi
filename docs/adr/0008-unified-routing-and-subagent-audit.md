# ADR 0008: Unified LLM Routing, Circuit Breaking, and Subagent Audit Events

- **Status**: Accepted (sliced into `EV-237`, `EV-238`, `EV-239`)
- **Date**: 2026-12-31
- **Source**: `RFC-103` (`EVOLUTION.md`), `docs/governance/remaining-work.md`

## Context

`host-go/ehabi/llm.go` (`handleLlmCall`) implements provider fallback (`FallbackChain`), circuit-breaker health tracking (`Health().Allow / RecordFailure / RecordSuccess`), retryable-failure classification (`IsRetryableFailure`), exponential backoff (`BackoffDelay`), and fallbackable-failure routing (`IsFallbackableFailure`).

However, two other LLM call sites bypass this routing plane and construct bare `&adapter.Client{...}` instances directly:
1. `host-go/ehabi/compact.go` (`handleCompactSummarize`): any transient 429/5xx silently degrades compaction to a mechanical summary without retrying or failing over, and does not emit latency/token telemetry.
2. `host-go/ehabi/subagent_parallel.go` (`execSubagentLoop`): any transient provider error aborts the child task immediately, child token/latency costs are unattributed, and `handleSubagentParallel` lacks `ModeDryRun`/`ModeReplay` fixture gating.

In addition, dumping raw subagent intermediate steps into the parent session's model-visible event stream would bloat parent context windows and violate `kernel/projection.blood` history-rebuilding invariants.

## Decisions

### 1. Shared Internal Routing Helper (`host-go/ehabi/routing_helper.go`)
- Extract the candidate selection, retry/backoff, circuit-breaker recording, and streaming loop from `handleLlmCall` into an internal helper (`streamWithRouting`) shared by:
  - `handleLlmCall` (strictly zero behavior change; retains `emitDelta` and the `emittedAny` no-retry guard)
  - `handleCompactSummarize` (gains retry, backoff, health tracking, fallback, `durationMs`, `usage`, `usedModel`, `fallbackFrom`; falls back to mechanical summary only after all candidates fail)
  - `execSubagentLoop` (gains retry, backoff, health tracking, fallback, and per-step `usage`/`durationMs` accumulation)

### 2. Non-Projected Subagent Audit Events + Blob-Spilled Transcripts
- Parent model-visible history (`kernel/projection.blood`) MUST NOT ingest child subagent intermediate turns; only the parent tool result enters model context.
- On completion of each child task, the host persists **one non-projected audit event** (`subagent/completed`) into `eventstore` with:
  - `taskId`, `mode` (`read` | `write`), `ok`, `code`, `steps`, `wrote`, `merged`, `mergeCommit`
  - `usedModel`, `fallbackFrom`, `durationMs`, and aggregated `usage` (`inputTokens`, `outputTokens`, `cacheReadTokens`, `cacheWriteTokens`)
  - optional `transcriptBlobRef` pointing to the full child transcript spilled into `host-go/blob` (bounded by existing blob retention/ref-counting rules on session delete/fork).
- The kernel's sequential `subagent` tool additionally persists correlated non-projected audit events (`subagent/started`, `subagent/step`, `subagent/tool-call`, `subagent/tool-result`, `subagent/completed`) keyed by `parentCallId`; they remain outside `surfaceEventTypes` so `kernel/projection.blood` never ingests them into parent model context. The desktop EventProjector folds these events into the parent tool card's collapsible subagent trace.
- `handleMetrics` aggregates `subagent/completed` (alongside `compaction/summary` from `EV-233`) into session `llmDurationMs`, token totals, and estimated cost.

### 3. DryRun / Replay Compatibility
- All new response fields on `compact.summarize` (`durationMs`, `usage`, `usedModel`, `fallbackFrom`) are optional and additive; existing recorded Replay fixtures remain valid.
- `handleSubagentParallel` MUST check `s.mode`:
  - `ModeReplay`: look up `effectFixtureKey("subagent.parallel", rawParams)` and return recorded output (or `REPLAY_MISMATCH`) with zero OS/network/worktree side effects.
  - `ModeDryRun`: return a deterministic simulated response and record the fixture without creating worktrees or calling providers.

## Implementation Slices (Single-Round Budget ≤ 5 Files, ≤ 150 Net LOC Each)
1. `EV-237`: Extract `streamWithRouting` and wire `handleCompactSummarize` + unit tests.
2. `EV-238`: Wire `execSubagentLoop` to `streamWithRouting`, aggregate `usage`/`durationMs`/`steps` on `SubagentTaskResult`, and add `ModeDryRun`/`ModeReplay` gating to `handleSubagentParallel`.
3. `EV-239`: Persist non-projected `subagent/completed` audit events (with optional blob transcript ref) and include them in `handleMetrics` aggregation + tests.
