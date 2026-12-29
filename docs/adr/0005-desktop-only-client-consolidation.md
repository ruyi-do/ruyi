# ADR 0005: Desktop-Only Client Consolidation

- **Status:** Accepted
- **Date:** 2026-12-29
- **Related:** [ADR 0002](./0002-macos-first-gate.md), [ADR 0003](./0003-dual-host-and-unified-go-cli.md), [ADR 0004](./0004-flutter-macos-desktop-client.md), [Desktop Roadmap](../desktop-roadmap.md)

## Context

The Flutter workbench in `clients/desktop/` is now the product form we want to lead with: it manages (or attaches to) `ruyi-host` / `ruyi_kernel`, configures provider keys, and covers sessions, approvals/questions, Shadow-Git diff/revert, PTY jobs, and metrics. Meanwhile the repository still carries three extra first-party clients:

- `clients/tui/` — Go CLI + terminal TUI;
- `clients/cli/` — `@ruyido/ruyi` thin npm launcher;
- `clients/web-ide/` — minimal browser/IDE TypeScript SDK + page.

Each additional client multiplies tests, CI jobs, release artifacts, docs, and compatibility questions without serving the desktop-workbench positioning. [ADR 0004](./0004-flutter-macos-desktop-client.md) deferred this cleanup until the desktop client was stable and the product direction was explicit; that direction is now confirmed.

## Decision

1. **Retire non-desktop first-party clients**: remove `clients/tui/`, `clients/cli/`, and `clients/web-ide/`. `clients/desktop/` is the sole first-party client. Architecture guard `A7` in `tests/invariants/architecture.test.ts` fails if these directories reappear.
2. **Keep the runtime/contract stack unchanged**: `host-go/` remains the sole production host, `kernel/` remains the Blood deterministic kernel, and `protocol/` continues to hold the event catalog, EHABI method schemas, permission/effect vectors, and DeepSeek profile consumed by Go/Blood tests. Canonical JSON was later removed by ADR 0007.
3. **Drop CLI and npm distribution**: delete the CLI release tarball script and npm publish pipeline; remove `bin`/`exports`/`publishConfig` from the root package (mark it private tooling for contracts/tests). Release packaging is macOS desktop only via `scripts/package-macos-desktop.sh` (`.app` + `.dmg` with embedded `ruyi-host` / `ruyi_kernel`).
4. **Headless automation uses HTTP + SSE**: scripts and automation call `host-go`'s HTTP API directly (`GET /openapi.json`); no bundled CLI binary is shipped.
5. **Docs and CI follow the desktop-only product**: README, user guide, roadmap, audit, tests docs, and GitHub workflows describe and test only the desktop client. Migrating `protocol/` contracts to Dart and `tests/invariants/` / `scripts/run-eval.mjs` to Go was later executed by [ADR 0006](./0006-retire-typescript-contract-layer.md).

## Consequences

- The repository loses the terminal TUI, headless `ruyi run`/`ruyi auth` commands, `@ruyido/ruyi` npm distribution, and the browser/IDE SDK.
- `clients/desktop/lib` must not depend on any removed client; its auth storage and daemon management are self-contained.
- CI drops the Go TUI job and web-ide tests; macOS CI keeps kernel, P0, and Flutter desktop checks; release workflow publishes only the macOS DMG + checksum.
- The architecture guard count grows from 7 to 8 (`A0`–`A7`), and invariants/architecture total becomes 15.
