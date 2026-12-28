# ADR 0002: macOS arm64 is the current development platform

- Status: accepted
- Date: 2026-12-28
- Supersedes: ADR 0001

## Context

ADR 0001 deferred M1 kernel work until Linux P0 probes passed. The P0 probes pass on macOS 15+ arm64 with Blood 0.0.25 (`docs/gates/G1.md`), and the user confirmed that the current development environment is macOS. There is no Linux runner available in this session.

## Decision

For local development, G1's P0 gate is satisfied by the macOS 15+ arm64 probes. M0 and M1 proceed on macOS without waiting for Linux. Linux x86-64 and arm64 P0 probes remain a required CI verification item before release; if Linux fails there, the documented TypeScript kernel fallback still applies and contracts do not change.

## Consequences

- `probe/run-p0.sh` stays portable; on a Linux runner it runs the same probes and refreshes `docs/gates/G1.md`.
- The spec P0/G1 wording records macOS as the current platform and Linux as a release-blocking CI verification, not an M1 blocker.
- No kernel work waits on Linux availability.
