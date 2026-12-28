# ADR 0001: P0 gate is partial; proceed with M0 contracts

- Status: superseded by ADR 0002
- Date: 2026-12-28

## Context

The P0 feasibility probes (`bash probe/run-p0.sh`, report in `docs/gates/G1.md`) pass on macOS 15+ arm64 with Blood 0.0.25: native build, 2/2 Blood tests, 16 MiB NDJSON frame encode/decode, 9 hostile JSON inputs handled without a crash, structured concurrency and cancellation wake-ups, a 7-state exhaustive model exploration with zero invariant violations, an EHABI round-trip p95 of 0.18 ms (budget 2 ms), and Seatbelt write-confinement verification.

G1 still requires Linux x86-64 and arm64 probes. No Linux runner has executed them yet.

## Decision

Proceed with M0 (language-agnostic protocol, event catalog, permission vectors, EHABI schema, host storage skeleton) while Linux P0 probes remain pending. Do not start M1 kernel implementation in Blood until Linux P0 probes pass in CI. If Linux probes fail, apply the G1 fallback: a TypeScript kernel behind the same EHABI process boundary with the same contracts.

## Consequences

- M0 artifacts must stay runtime-neutral and pass identical vectors from both a TypeScript stub and future Blood code.
- The gate is not closed. `docs/gates/G1.md` records Linux as pending; CI must run `bash probe/run-p0.sh` on Linux and refresh gate evidence before M1.
- No contract changes are needed if the fallback triggers.
