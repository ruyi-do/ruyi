# Kernel (Blood)

Status: M1 in progress on macOS arm64. G1's local gate is satisfied by the macOS P0 probes; Linux probes remain a release-blocking CI item (ADR 0002).

Implemented:

- `policy.blood`: permission precedence engine (hard guards, ordered rules with last-match-wins, saved project rules that only upgrade ask to allow, hard policies that only deny, multi-resource aggregation) and codepoint-based `*`/`?` wildcard matching.
- `policy_tests.blood`: wildcard tests, hard-guard test, and parity against all shared golden vectors in `protocol/rules/precedence-vectors.json`.

Planned (§3, §10):

- `AgentLoop` state machine (Idle, Claim, Assemble, Think, Act, Settle, Compact, Recover, Finish)
- Projection and request assembly with `requestHash`
- Closed Effect contracts, capability token issuance and the EHABI client
- Anti-loop policy, effect journal semantics, and model-exploration tests for SM1–SM5
