# ADR 0004: Flutter macOS-First Desktop Client (`clients/desktop/`)

- **Status:** Accepted (Planned Direction)
- **Date:** 2026-12-29
- **Related:** [ADR 0002](./0002-macos-first-gate.md), [ADR 0003](./0003-dual-host-and-unified-go-cli.md), [ADR 0005](./0005-desktop-only-client-consolidation.md), [Desktop Roadmap](../desktop-roadmap.md)

## Context

`ruyi` currently provides a headless Go daemon (`host-go/`), a deterministic Blood kernel (`kernel/`), a pure-Go CLI+TUI (`clients/tui/`), and a minimal browser/IDE client (`clients/web-ide/`). End users still face high setup friction (`ruyi auth login`, manually starting `ruyi-host --port 8787 --kernel ...`, and managing approvals/reverts in terminal text views).

To establish a complete desktop product form—**not a browser web page**—we evaluated peer products (OpenCode's progression from Tauri to Electron to Rust/Rune, Claude Code Desktop, OpenAI Codex Desktop, OpenChamber, Zed/GPUI, and Wails) as well as Blood's native `pkg/ui`.

## Decision

1. **Adopt Flutter (`clients/desktop/`, macOS-first, Feature Clean Architecture + `flutter_bloc` + `get_it`)** for the native desktop client:
   - Aligns with `ruyi`'s lightweight native binary ethos (ARM64 AOT + Metal Impeller rendering, lower idle RAM and faster cold start than Electron/Chromium) without taking on the early-stage UI/IME/widget risk of Blood `pkg/ui` or introducing a Rust toolchain for Tauri.
   - Prioritizes `darwin/arm64` first per [ADR 0002](./0002-macos-first-gate.md), while preserving a clean path to Linux/Windows later.
2. **Position as an Effect-Driven Agent Workbench (not a full IDE)**:
   - Focuses on managed local daemon lifecycle, streaming timeline, interactive approval/question handling, Shadow-Git Diff & Undo/Redo/Commit inspection, `xterm` PTY job viewing, and visual provider/auth/metrics controls—leaving heavy multi-cursor code editing to the user's preferred IDE.
3. **Preserve the Stateless Client Invariant**:
   - `clients/desktop/` owns **no** second SQLite or durable session store. All session facts remain exclusively in `host-go/`'s append-only SQLite `EventStore`.
   - Dart communicates directly with `host-go` over loopback `127.0.0.1` HTTP + SSE (with Bearer token), avoiding browser `Origin` restrictions.
4. **Distribute outside macOS App Sandbox**:
   - Direct `.app`/`.dmg` builds set `com.apple.security.app-sandbox = false` (using Hardened Runtime + signing/notarization instead) so `ruyi.app` can spawn `ruyi-host` / `ruyi_kernel`, access `~/.local/share/ruyi/`, and execute Seatbelt-confined workspace tools across user-selected folders.
5. **Defer TypeScript Removal (No Premature Rewrite)**:
   - Existing TypeScript protocol contracts, invariant guards, and eval scripts (`protocol/`, `tests/invariants/`, `scripts/run-eval.mjs`) remain in place while the desktop runtime stabilizes.
   - The former npm launcher and other non-desktop clients are retired by [ADR 0005](./0005-desktop-only-client-consolidation.md); migrating `protocol/` contracts to Dart and `invariants`/`eval` to Go remains a later optional cleanup.

## Consequences

- `host-go/` requires three targeted additions to support a first-class desktop lifecycle:
  1. Parent-process watchdog / stdin-EOF exit + single-instance coordination so crashed/killed desktop windows do not leave orphan `ruyi-host`/`ruyi_kernel` processes.
  2. Read-only unified diff endpoint (`GET /sessions/{id}/snapshots/diff`) over `SnapshotService`.
  3. Safe auth/provider reload (`POST /providers/reload` or lock-protected reload of `auth.json`) since `provider.Registry` currently loads `auth.json` only at startup.
- macOS release packaging and CI verification for `clients/desktop/` will run on `macos-15` runners (`.github/workflows/macos-ci.yml`), keeping Linux per-PR gates fast.
