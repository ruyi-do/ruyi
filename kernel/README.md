# Kernel (Blood)

Status: M1 in progress on macOS arm64. G1's local gate is satisfied by the macOS P0 probes; Linux probes remain a release-blocking CI item (ADR 0002).

Implemented:

- `policy.blood`: permission precedence engine (hard guards, ordered rules with last-match-wins, saved project rules that only upgrade ask to allow, hard policies that only deny, multi-resource aggregation) and codepoint-based `*`/`?` wildcard matching.
- `loop.blood`: pure AgentLoop state machine with phases Idle, Claim, Assemble, Think, Act, Settle, Compact, Recover, Finish; transitions T1–T21 incl. truncation continuation, reasoning-repair new series, compaction, cancellation, finalize; soft step allowance 24 reset on promotion and hard per-turn cap 64.
- `effects.blood`: closed EffectKind vocabulary (7 capability + 5 meta), token issuance only for capability effects, token checks (used, expired, kind, write escalation), single-use consume, approval gate (`allowed-once` only), and recovery disposition per error code.
- `canonical.blood`: `canonicalJson` parity with the TypeScript implementation (UTF-16 key sort, ES6 number formatting, string escaping, lone-surrogate policy lives on the TS side because Blood strings are valid UTF-8), `sha256_hex_text`, `canonical_digest_hex`; matches all 9 shared vectors plus digests.
- `projection.blood`: surface op fold (`Append` / `Replace` with contiguous-range validation) and `request_hash_hex`; matches shared request-hash vectors (base, tools reordered, projectionVersion bumped).
- `ehabi.blood` + `main.blood`: NDJSON EHABI client that performs `ehabi.initialize` and `log.append [turn/start, turn/end]` against the host; `pnpm kernel:build && pnpm kernel:ehabi-test` proves the Blood kernel process ↔ EhabiServer ↔ SQLite EventStore slice.

Tests (`pnpm kernel:test`, Blood 0.0.25): 26 passing
- `policy_tests.blood` (3), `loop_tests.blood` (13), `effects_tests.blood` (4), `canonical_tests.blood` (3), `projection_tests.blood` (3). All shared vectors in `protocol/rules/` and `protocol/events/canonical/` are consumed directly.

Planned (§3, §10):

- Kernel runtime that drives `AgentLoop` over EHABI: request assembly from the event log, streaming `llm.call`, tool effect dispatch, journal intents/outcomes
- Three-mode handler binding tests (real mock / dry-run / replay) through the runtime
- Anti-loop failure signatures and the remaining SM1–SM5 checks once the runtime exists
