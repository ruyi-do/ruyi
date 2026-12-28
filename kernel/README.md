# Kernel (Blood)

Status: not implemented. M1 starts after the M0 contract freeze and after G1 passes on Linux as well as macOS (see `docs/adr/0001-p0-gate-partial.md`).

Planned contents (§3, §10):

- `AgentLoop` state machine (Idle, Claim, Assemble, Think, Act, Settle, Compact, Recover, Finish)
- Policy engine: permission precedence table, capability token issuance
- Projection and request assembly with `requestHash`
- Closed Effect contracts and the EHABI client
- Model-exploration and property tests for SM1–SM5

If G1 fails on Linux, the documented fallback is a TypeScript kernel behind the same EHABI process boundary; the contracts in `protocol/` do not change.
