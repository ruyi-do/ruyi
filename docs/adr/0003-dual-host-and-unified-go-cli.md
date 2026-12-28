# ADR 0003: Dual Host Transition, Unified Go CLI/TUI, and Automated Architecture Guards

- **Status:** Accepted
- **Date:** 2026-12-28

## Context

Following M0–M6 delivery, the repository operates three runtime ecosystems:
1. **Blood (`0.0.25`)** for the deterministic effect kernel (`kernel/`, 4,013 non-test LOC).
2. **Go (`1.24` / `1.26`)** for the unified zero-dependency CLI+TUI (`clients/tui/`, 2,444 LOC) and pure-Go host (`host-go/`, 7,295 LOC across 14 packages with `modernc.org/sqlite v1.64.0`, `CGO_ENABLED=0` across `darwin/arm64`, `linux/amd64`, and `linux/arm64`).
3. **Node.js 24 + TypeScript** for shared protocol contracts (`protocol/`, 1,144 LOC), the frozen EHABI reference host (`host/`, 12,566 LOC), and the browser/VS Code client (`clients/web-ide/`, 540 LOC).

Without automated architectural checks, dual-host maintenance risks silent drift in `policyDigest`, SQLite schema layout, EHABI method parity, and unwired packages.

## Decision

1. **Keep Blood for the kernel** (`kernel/`), enforcing deterministic state transitions, capability sealing, and policy folding behind the EHABI process boundary.
2. **Standardize on Go for native binaries**:
   - `clients/tui/` builds the unified `ruyi` / `ruyi-tui` CLI+TUI binary (Go 1.24, stdlib only).
   - `host-go/` is the **primary host runtime** (`ruyi-host`, Go 1.26 + pure-Go `modernc.org/sqlite`, `CGO_ENABLED=0`).
3. **Keep TypeScript where it has clear ecosystem advantage**:
   - `clients/web-ide/` (browser / VS Code ecosystem).
   - `protocol/` remains the canonical schema/vector source; `host/` is frozen as the **Reference Oracle**.
4. **Enforce architecture adherence in CI** via [`tests/invariants/architecture.test.ts`](../../tests/invariants/architecture.test.ts):
   - TS and Go layered dependency DAG checks (zero cycles, strict leaf/transport boundaries).
   - EHABI method registry parity across Blood, TS, and Go (**20/20**, 0 remaining method gaps).
   - SQLite table (8) and append-only trigger (2) parity between `host/src/session/schema.ts` and `host-go/eventstore/store.go`.
   - Zero orphaned (unwired) non-`cmd` packages in `host-go/`.
   - Cross-host `policyDigest` canonical JSON golden test (`TestPolicyDigestMatchesTSCanonicalDigest`, including `<`, `>`, `&` unescaped parity).

## Consequences

- Any new EHABI method, SQLite table/trigger, or cross-layer import fails CI immediately unless consciously updated across boundaries.
- Release tarballs (`scripts/package-release.sh`) now ship a lean bundle (`bin/ruyi`, `bin/ruyi-tui`, `bin/ruyi-host`, native `bin/ruyi_kernel`, `protocol/`, `clients/web-ide/`, `README.md`, `LICENSE`) with **no frozen `host/src/`**.

## Retirement Roadmap (`host/` → `host-go/` only)

- [x] **Phase 1 — Functional Parity & Lean Packaging** (`1d7354e`, `a04c0a8`, `12155f0`):
  - `mcp.list` / `mcp.call` (**20/20 EHABI** enforced in CI)
  - Idempotent `RecoverSession` & atomic `DeleteSession` (trigger restored)
  - `Real` / `DryRun` / `Replay` `FixtureStore`, Blob/Snapshot GC, Revert stage/commit/cancel, Controls (**39 HTTP routes**)
  - Zero-TS real Blood `serve` E2E test (`TestRealBloodKernelServeTurnWithGoHost`, `0.21s` `-race`)
  - Removed `host/src/` and duplicate TS CLI copies from `scripts/package-release.sh`
  - Remote Linux CI run `52321865635` green (5/5 core Linux jobs)
- [ ] **Phase 2 — Decouple & migrate tests**: move active `*-integration.mjs` out of `probe/node/` into `tests/integration/` targeting `bin/ruyi-host`; switch `scripts/bench-perf.mjs`; archive P0-only probe scripts.
- [ ] **Phase 3 — Unify CLI distribution**: switch npm `@ruyido/ruyi` `bin/ruyi` to a thin launcher over the Go `ruyi` binary, retiring duplicated `clients/cli/` commands.
- [ ] **Phase 4 — Tag & retire TS host**: tag `archive/ts-host` and remove `host/src/` runtime code while retaining `protocol/` contracts and golden vectors.
