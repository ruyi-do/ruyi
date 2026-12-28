# Kernel (Blood)

Status: M1 in progress on macOS arm64. G1's local gate is satisfied by the macOS P0 probes; Linux probes remain a release-blocking CI item (ADR 0002).

Implemented:

- `policy.blood`: permission precedence engine (hard guards, ordered rules with last-match-wins, saved project rules that only upgrade ask to allow, hard policies that only deny, multi-resource aggregation) and codepoint-based `*`/`?` wildcard matching.
- `loop.blood`: pure AgentLoop state machine with phases Idle, Claim, Assemble, Think, Act, Settle, Compact, Recover, Finish; transitions T1–T21 incl. truncation continuation, reasoning-repair new series, compaction, cancellation, finalize; soft step allowance 24 reset on promotion and hard per-turn cap 64.
- `effects.blood`: closed EffectKind vocabulary (7 capability + 5 meta), token issuance only for capability effects, token checks (used, expired, kind, write escalation), single-use consume, approval gate (`allowed-once` only), and recovery disposition per error code.

Tests (`pnpm kernel:test`, Blood 0.0.25):

- `policy_tests.blood`: wildcard/hard-guard tests and parity against all shared vectors in `protocol/rules/precedence-vectors.json`.
- `loop_tests.blood`: full lifecycle, empty claim, repair, truncation continuation, compaction paths, control-only compact, cancel paths, illegal signals, soft/hard budget behavior, and exhaustive state exploration checking SM invariants.
- `effects_tests.blood`: parity against `protocol/rules/effects.json`, token lifecycle, approval gate, recovery disposition.

Planned (§3, §10):

- Projection and request assembly with `canonicalJson` parity and `requestHash`
- EHABI client over NDJSON stdio, three-mode Handler bindings, effect journal semantics on the wire
- Anti-loop failure signatures and the remaining SM1–SM5 checks once projection/host wiring exist
