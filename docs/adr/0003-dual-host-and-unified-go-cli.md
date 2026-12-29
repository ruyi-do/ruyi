# ADR 0003: Single Go Host (`host-go/`), Unified Go CLI/TUI, and Architecture Guards

- **Status:** Superseded in part by ADR 0005 (client unification; Go host remains)
- **Date:** 2026-12-28

## Context

The repository originally maintained both a TypeScript reference host (`host/`, 12,566 LOC) and a pure-Go host (`host-go/`, 7,295 LOC), plus duplicated TS/Go CLI entrypoints. That dual-host setup caused 71% duplicate maintenance cost and real cross-host drift (`policyDigest` field ordering and HTML escaping).

## Decision

1. **Retire `host/` and duplicate TS CLI commands**: archived at Git tag `archive/ts-host` (`9ae4cee`) and removed from `main`.
2. **Single production host — `host-go/`** (Go 1.26 + pure-Go `modernc.org/sqlite v1.64.0`, `CGO_ENABLED=0` across `darwin/arm64`, `linux/amd64`, and `linux/arm64`, **20/20 EHABI**, **39 HTTP routes**).
3. **Keep Blood `0.0.25` for `kernel/`** behind the EHABI stdio NDJSON process boundary.
4. **Unified Go CLI+TUI — `clients/tui/`** (`ruyi` / `ruyi-tui`, Go 1.24 stdlib); `clients/cli/ruyi.ts` is now a ~65-line thin launcher forwarding to the native Go binary.
5. **Keep `protocol/` and `clients/web-ide/` in TypeScript** for canonical golden vectors and browser/VS Code ecosystems.
6. **Enforce architecture adherence in CI** via [`tests/invariants/architecture.test.ts`](../../tests/invariants/architecture.test.ts):
   - **A0**: legacy `host/` directory must remain absent.
   - **A1**: TS files have zero `host/src` imports.
   - **A2**: `host-go` layered DAG and zero cycles.
   - **A3**: Blood kernel EHABI calls ⊆ `host-go` (20/20).
   - **A4**: SQLite 8 tables and 2 append-only triggers enforced in `host-go/eventstore/store.go`.
   - **A5**: zero orphaned non-`cmd` packages in `host-go/`.
   - **A6**: `MITNC-1.0` license metadata intact.

## Completed Phases

- [x] **Phase 1** (`1d7354e`, `a04c0a8`, `12155f0`): 20/20 EHABI, `RecoverSession`, `DeleteSession`, `Real`/`DryRun`/`Replay`, GC, Revert, Controls (39 HTTP routes), zero-TS Blood `serve` E2E, lean release tarball.
- [x] **Phase 2** (this commit): tagged `archive/ts-host`, rewired `eval` (24 tasks), `invariants.test.ts` (7 tests), `bench-perf.mjs`, `framing-probe.mjs`, `clients/cli/ruyi.ts` thin launcher, and `kernel:integration` to `host-go/`; deleted `host/`, duplicate CLI modules, and obsolete `probe/node/*-integration.mjs`.
