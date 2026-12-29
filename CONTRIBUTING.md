# Contributing to ruyi（如意）

Thanks for contributing. A few rules keep the repository healthy and aligned with our architecture decisions:

- **Single official client:** `clients/desktop/` (Flutter macOS workbench) is the only official client. Do not reintroduce TUI, CLI, npm launcher, or Web/IDE clients ([ADR 0005](docs/adr/0005-desktop-only-client-consolidation.md)).
- **Three-toolchain stack (zero Node):** Blood (`kernel/`), Go (`host-go/`, `tests/go/`), and Dart/Flutter (`clients/desktop/`). Do not add Node.js, pnpm, or TypeScript files or manifests ([ADR 0006](docs/adr/0006-retire-typescript-contract-layer.md)).
- **Single-writer identities:** `policyDigest` is a host-owned policy revision; `requestHash` is a kernel-owned request byte hash ([ADR 0007](docs/adr/0007-single-writer-identities.md)).
- **Append-only event log:** Session facts live in `ruyi-host`'s SQLite event log. Clients are stateless HTTP + SSE views and never persist session history locally.
- **Design principles:** Review [docs/governance/design-principles.md](docs/governance/design-principles.md) before changing architecture, protocol contracts, or policy boundaries.

## Documentation rules

Follow [docs/AGENTS.md](docs/AGENTS.md): one home per fact, keep tutorials and references separate, and update owning docs when behavior or versions change.

## Pull requests

1. Keep each PR focused on one change, with tests for the behavior it modifies.
2. Run the relevant checks locally:
   - `make test` (Go contract, invariant, architecture, and host tests)
   - `make kernel-test` (Blood kernel tests)
   - `make desktop-test` (Flutter analyze and tests)
3. Follow Conventional Commits (e.g. `feat(desktop): ...`, `fix(host-go): ...`, `docs: ...`).

By contributing, you agree that your contribution is licensed under the repository [LICENSE](LICENSE).
