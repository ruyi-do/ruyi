# ADR 0006: Retire TypeScript Contract & Test Layer

- **Status:** Accepted (canonical JSON vectors and `host-go/canonical` superseded by ADR 0007)
- **Date:** 2026-12-29
- **Related:** [ADR 0004](./0004-flutter-macos-desktop-client.md), [ADR 0005](./0005-desktop-only-client-consolidation.md)

## Context

After [ADR 0005](./0005-desktop-only-client-consolidation.md) removed the npm launcher, Go TUI, and Web/IDE clients, `protocol/src` and the Node-based test/invariant scripts no longer served any production client. They remained the only reason the repository required Node.js, pnpm, TypeScript, and four parallel implementations of the same contracts (TS, Go, Blood, Dart DTOs). The desktop client already speaks HTTP + SSE directly and its DTOs were not compile-time checked against the TS layer.

## Decision

1. **Retire the TypeScript toolchain**: delete `protocol/src`, `protocol/test`, `protocol/package.json`, `protocol/tsconfig.json`, root `package.json`, `pnpm-workspace.yaml`, `pnpm-lock.yaml`, `tsconfig.base.json`, `tsconfig.build.json`, all `.mjs` scripts, and `probe/node`.
2. **Keep language-neutral contract artifacts**: `protocol/` now contains only JSON golden vectors and schemas:
   - `events/catalog.json` (event types + surface subset; adds `control/applied`),
   - `rules/effects.json`, `rules/precedence-vectors.json`,
   - `ehabi/methods.json`, `deepseek/profile.json`.
3. **Move contract implementations to Go**:
   - `host-go/canonical` initially implemented RFC 8785-subset canonical JSON for `policyDigest`; ADR 0007 removed it in favour of host-owned policy revisions and kernel-owned request hashes.
   - `tests/go` (new Go module `ruyi.local/tests`) owns contract-vector tests, invariants, architecture guards (`A0`–`A7`), design-principle guards, `cmd/ruyi-eval`, `cmd/ruyi-goals`, and `cmd/probe-tool`.
   - `tests/go/spec` holds pure Go reference helpers for limits, wildcard matching, and revert projection.
4. **Migrate tooling and probes**:
   - `Makefile` provides one-command targets (`make test`, `make verify`, `make eval`, `make goals`, `make goals-full`, `make kernel-test`, `make kernel-integration`, `make desktop-test`, `make p0`).
   - `scripts/bench-perf.sh` replaces `bench-perf.mjs`; `scripts/package-macos-desktop.sh` reads release version from root `VERSION` (and passes `--build-name/--build-number` to Flutter).
   - `probe/run-p0.sh` uses the Go `probe-tool` binary (hostile JSON, EHABI bench, Go framing probe with exact 16 MiB frame sizing).
   - Host `TestPolicyDigestMatchesTSCanonicalDigest` becomes `TestPolicyDigestMatchesCanonicalGolden` with the TS-era digest frozen as a golden constant.
5. **Enforce retirement mechanically**: architecture guard `A1` and principle guard `TestPrincipleTypeScriptToolchainRetired` fail if TypeScript/Node sources or manifests reappear; `protocol/` is restricted to JSON artifacts.
6. **CI follows the three-toolchain stack** (Blood, Go, Dart/Flutter): Linux PR gate runs Go contract/guard tests, Go host tests, and Blood kernel tests; macOS nightly/tag runs Blood integration, P0 probes, and Flutter analyze/test + desktop DMG packaging; release workflow only builds macOS desktop artifacts. Node/pnpm setup steps are removed.

## Consequences

- Toolchain count drops from four to three: **Blood + Go + Dart/Flutter** (plus Xcode for packaging).
- Cross-language golden vectors remain byte-exact and are now enforced by Go tests plus Blood tests; Dart desktop DTO contract tests against `protocol/*.json` and `/openapi.json` remain a follow-up.
- `tests/go` imports `host-go` via a local `replace` directive; host-go direct dependency surface remains only `modernc.org/sqlite`.
- The 24-task eval runner remains a local unit/invariant smoke oracle (19 distinct commands); live LLM calibration is still pending API budget.
