# ADR 0003: Dual Host Transition, Unified Go CLI/TUI, and Automated Architecture Guards

- **Status:** Accepted
- **Date:** 2026-12-28

## Context

Following M0–M6 delivery, the repository supports three runtime ecosystems:
1. **Blood (`0.0.25`)** for the deterministic effect kernel (`kernel/`).
2. **Go (`1.24` / `1.26`)** for the unified zero-dependency CLI+TUI (`clients/tui`) and pure-Go host (`host-go` with `modernc.org/sqlite`, `CGO_ENABLED=0` across `darwin/arm64`, `linux/amd64`, and `linux/arm64`).
3. **Node.js 24 + TypeScript** for shared protocol contracts (`protocol/`), the EHABI reference host (`host/`), and the browser/VS Code client (`clients/web-ide/`).

Without automated architectural checks, dual-host maintenance risks silent drift in `policyDigest`, SQLite schema layout, EHABI method parity, and unwired packages.

## Decision

1. **Keep Blood for the kernel** (`kernel/`), enforcing deterministic state transitions, capability sealing, and policy folding.
2. **Standardize on Go for native binaries**:
   - `clients/tui/` builds the unified `ruyi` / `ruyi-tui` CLI+TUI binary (Go 1.24, stdlib only).
   - `host-go/` provides the standalone `ruyi-host` binary (Go 1.26 + pure-Go `modernc.org/sqlite`, `CGO_ENABLED=0`).
3. **Keep TypeScript where it has clear ecosystem advantage**:
   - `clients/web-ide/` (browser / VS Code ecosystem).
   - `protocol/` and `host/` serve as the executable EHABI reference specification and cross-host golden test oracle until `host-go` closes the remaining optional MCP methods (`mcp.list`, `mcp.call`) and HTTP control-plane parity.
4. **Enforce architecture adherence in CI** via [`tests/invariants/architecture.test.ts`](../../tests/invariants/architecture.test.ts):
   - TS and Go layered dependency DAG checks (zero cycles, strict leaf/transport boundaries).
   - EHABI method registry parity across Blood, TS, and Go (0 remaining method gaps: **20/20**).
   - SQLite table and append-only trigger parity between `host/src/session/schema.ts` and `host-go/eventstore/store.go`.
   - Zero orphaned (unwired) non-`cmd` packages in `host-go/`.
   - Cross-host `policyDigest` canonical JSON golden test (`TestPolicyDigestMatchesTSCanonicalDigest`, including `<`, `>`, `&` unescaped parity).

## Consequences

- Any new EHABI method, SQLite table/trigger, or cross-layer import fails CI immediately unless consciously updated across boundaries.
- Release tarballs (`scripts/package-release.sh`) now ship `bin/ruyi`, `bin/ruyi-tui`, `bin/ruyi-host`, and (on native builds) `bin/ruyi_kernel`.

## Retirement Roadmap (`host/` → `host-go/` only)

`host/` is now **frozen as a Reference Oracle** (see [`host/README.md`](../../host/README.md)). Deleting `host/src/` immediately would break 5 active consumers (`probe/node/*-integration.mjs`, `tests/invariants/invariants.test.ts`, `scripts/bench-perf.mjs`, npm `@ruyido/ruyi` `clients/cli/{serve,auth}.ts`, and `package.json` `exports`). Removal proceeds in 4 safe phases:

1. **Close remaining `host-go` parity gaps**: `mcp.list`/`mcp.call`, crash recovery (`recoverSession`), DryRun/Replay mode bindings, and missing HTTP routes (`/revert`, `/export`, `/fork`, `/metrics`, `/controls`, `/rules/:id/remove`, `/snapshots/gc`, `/interrupt`, `DELETE /sessions/:id`, `POST /blobs/gc`).
2. **Decouple & migrate tests**: move active `*-integration.mjs` out of `probe/node/` into `tests/integration/` targeting `bin/ruyi-host`; archive P0-only probe scripts separately.
3. **Unify CLI distribution**: switch `@ruyido/ruyi` `bin/ruyi` to a thin launcher over the Go `ruyi` binary, retiring duplicated `clients/cli/` commands.
4. **Tag & retire TS host**: tag `archive/ts-host`, remove `host/src/` runtime code and redundant `scripts/package-release.sh` copies while retaining `protocol/` contracts and golden vectors.
