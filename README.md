<div align="center">

<img src="./docs/assets/brand/icon-rounded.svg" alt="Ruyi app icon" width="88" height="88" />

# Ruyi（如意）

**DeepSeek-native, effect-driven coding agent runtime · Flutter macOS desktop workbench**

<p>
  <strong>English</strong> ·
  <a href="./README.zh-CN.md">简体中文</a> ·
  <a href="https://ruyi-do.github.io/ruyi/">Docs</a> ·
  <a href="https://github.com/ruyi-do/ruyi/releases">Releases</a> ·
  <a href="./LICENSE">MITNC-1.0</a>
</p>

<p>
  <img alt="Version" src="https://img.shields.io/badge/version-v0.11.0-2f5a61?style=flat-square" />
  <img alt="Platform" src="https://img.shields.io/badge/macOS-15%2B%20arm64-232227?style=flat-square" />
  <img alt="Stack" src="https://img.shields.io/badge/stack-Flutter%20%7C%20Go%20%7C%20Blood-2f5a61?style=flat-square" />
  <img alt="License" src="https://img.shields.io/badge/license-MITNC--1.0-6f6b63?style=flat-square" />
</p>

</div>

---

Ruyi stores all session facts in an **append-only SQLite event log**. A deterministic Blood kernel emits effect intents over EHABI, the single Go production host (`host-go/`) enforces permissions, snapshots, crash recovery, and OS sandboxing, and `clients/desktop/` serves as the sole official client — a stateless native macOS workbench.

## Highlights

| Area | Details |
| :--- | :--- |
| **Desktop-only client** | Native Flutter macOS workbench (`clients/desktop/`) that manages or attaches to `ruyi-host` with zero local session database |
| **Deterministic kernel + single host** | Blood `0.0.30` kernel communicates with the Go `1.26` host over EHABI v1 (21/21) stdio NDJSON — zero Node runtime |
| **Security & isolation floor** | Fail-closed approvals, single-use Capability Tokens, hard denials on sensitive dirs, Seatbelt / `bwrap` sandboxing |
| **Traceable & reversible** | Shadow-Git diffs, two-phase Revert / Redo, and idempotent crash recovery without replaying side effects |

## Screenshots

Representative views of the `v0.10.0` desktop workbench (captured with an isolated `RUYI_HOME` and demo sessions — no real user data):

| Session timeline & tool calls | Composer slash commands |
| :---: | :---: |
| ![Session timeline with sidebar filters, streamed reply, and tool call group](./docs/assets/screenshots/01-workbench-timeline.png) | ![Composer slash command menu](./docs/assets/screenshots/02-composer-slash-commands.png) |
| **Model picker** | **Context window & compaction** |
| ![Model picker listing Magpie gateway models](./docs/assets/screenshots/04-model-picker.png) | ![Context window usage popover](./docs/assets/screenshots/05-context-window.png) |

See the [screenshot gallery](./docs/user/guide/screenshots.zh.md) for the rest: `@` file mentions, command palette search, tool call details, inspector, review & snapshots, file preview, terminal, settings, and hooks.

## Quick Start

### Option 1: Release DMG (macOS 15+ Apple Silicon)

Download `Ruyi-0.11.0-darwin-arm64.dmg` and its `.sha256` from [GitHub Releases](https://github.com/ruyi-do/ruyi/releases), verify, and drag `Ruyi.app` to Applications. Official release tags require Developer ID signing and notarization secrets; release DMGs are signed and notarized / stapled by Apple so Gatekeeper accepts the app on first launch.

### Option 2: Run or package from source

Requirements: macOS 15+ `arm64`, Go `1.26`, Flutter `3.50.3` (Dart `3.14`), Blood `0.0.30`.

```sh
# 1. Build the Blood kernel (.probe-out/ruyi_kernel)
bash scripts/install-blood.sh && export PATH="$HOME/.blood/bin:$PATH"
make kernel-build

# 2. Run the desktop app in development mode
cd clients/desktop && flutter pub get && flutter run -d macos

# 3. Package Ruyi.app + DMG (embeds ruyi-host and ruyi_kernel)
cd ../.. && bash scripts/package-macos-desktop.sh 0.11.0
```

Configure API keys in the **Provider Keys** dialog (saved to `~/.ruyi/auth.json` with mode `0600` and hot-reloaded), pick a workspace, and start a session.

## Repository Layout

| Path | Responsibility |
| :--- | :--- |
| [`clients/desktop/`](./clients/desktop) | **Sole official client** — Flutter macOS workbench (stateless HTTP + SSE) |
| [`host-go/`](./host-go) | **Sole production host** — Go `1.26`, `CGO_ENABLED=0`, SQLite event log, sandbox, EHABI 21/21 |
| [`kernel/`](./kernel) | **Deterministic kernel** — Blood `0.0.30`, `AgentLoop`, policy engine, compaction, log projection |
| [`protocol/`](./protocol) | Language-neutral JSON contracts (event catalog, effect vectors, EHABI schema, DeepSeek profile) |
| [`tests/go/`](./tests/go) | Contract, invariant, architecture, and design-principle guard tests (`make test`) |
| [`scripts/`](./scripts) | Desktop DMG packaging, Blood installer, and benchmark scripts |
| [`docs/`](./docs) | Zero-Node static docs portal, user guides, ADRs, and governance docs |

<details>
<summary><strong>Architecture overview</strong></summary>

```mermaid
flowchart TB
    D1["clients/desktop/\nFlutter macOS workbench"] --> P1["HTTP + SSE API\n127.0.0.1 + Bearer"]
    P1 --> H1["host-go / ruyi-host\nGo 1.26 · single host"]
    H1 <-->|"EHABI v1 (21/21)\nstdio NDJSON"| K1["kernel / ruyi_kernel\nBlood 0.0.30"]
    H1 --> I1[("SQLite Event Log")]
    H1 --> I2["Shadow-Git / BlobStore"]
    H1 --> I3["Seatbelt / bwrap Sandbox"]
    H1 --> I4["LLM SSE / LSP / MCP / Jobs"]
```

</details>

## Verification

```sh
make test                 # Go contract, invariant, architecture guard, and host tests
make kernel-test          # Blood kernel tests
make desktop-test         # Flutter analyze and tests
make eval && make goals   # 24 local eval tasks and goal metrics
make eval-live            # 24x5 live LLM calibration (requires local Magpie gateway)
```

## Evaluation

Latest verification on 2027-01-02 (unit checks on `0.11.0` / Blood `0.0.30`; live-eval rows are the `0.8.0` baseline):

| Check | Result |
| :--- | :--- |
| Go contract / architecture guards (`tests/go`) | pass |
| `host-go` packages (`executil` / `ehabi` / `httpapi`, `-race` + `go vet`) | pass |
| Blood kernel check + tests | 108/108 pass |
| Flutter desktop analyze + tests | 0 issues, 312/312 pass |
| Local 24-task oracle eval (`make eval`) | 24/24 pass |
| Tier-1 live calibration (`24×5`, `deepseek-v4.1-flash`) | 120/120 pass, Wilson 95% [0.969, 1.0], cache hit 70.83%, est. cost $0.116, p50/p95 10.2s/17.0s |
| Tier-2 high-discrimination suite (16 tasks: multifile, compaction, recovery, redteam) | 16/16 pass, cache hit 80.13% (+4.40pp), parallelism 1.44 calls/step (+21.0%), host overhead 7.16% (-33.2%), 0 security/tamper violations |
| Tier-3 multi-turn, Go `-race`, 4,500-line spec, indirect injection (8 tasks) | 8/8 pass, cache hit 80.71%, 0 cold starts, est. cost $0.0167 |
| Tier-4 BFCL / tau-bench / terminal / cache / efficiency (10 tasks) | 10/10 pass, cost -30.4% ($0.0182 → $0.0126), uncached/solved -25.2%, output/solved -34.1%, p95 60.5s → 42.6s (-29.5%), tool errors 6.31% → 1.08% |
| Live compaction stress (`--context-window 6000`) | Tier-3 3/3 pass (5 compactions, -23.8% input tokens); Tier-4 2/2 pass (7 turns, 1 compaction, cache hit 79.55%) |
| Aider Polyglot Go (21 tasks) vs Bare-ReAct | Both 21/21 pass & 0.0% tool errors; Ruyi beats Bare-ReAct on output tokens (35,982 vs 41,850, -14.0%) and parallelism (1.34 vs 1.19 calls/step), total cost within +3.1% ($0.0451 vs $0.0437) |
| Multi-model `pass^2` on Tier-4 core (4×2 each) | `hy4-flash` 8/8 (cache 86.89%, $0.00143/solved, p95 114.2s) · `deepseek-v4.1-flash` 8/8 (cache 84.32%, $0.00185/solved, 0% errors, p95 40.3s) |

All live suites run against real `ruyi-host` + `ruyi_kernel` and verify pristine test files before restoring; see [tests/eval/live/README.md](./tests/eval/live/README.md), [iteration-51-live-eval.md](./docs/gates/iteration-51-live-eval.md), and [iteration-51-webfetch.md](./docs/gates/iteration-51-webfetch.md).

## Documentation

- **Docs Portal (zero-Node · GitHub Pages)**: <https://ruyi-do.github.io/ruyi/> (source: [`docs/index.html`](./docs/index.html))
- **User Guides (zh-CN)**: [Overview](./docs/user/index.zh.md) · [Installation](./docs/user/guide/installation.zh.md) · [Quick Start](./docs/user/guide/quick-start.zh.md) · [Providers](./docs/user/providers/index.zh.md) · [Troubleshooting](./docs/user/guide/troubleshooting.zh.md)
- **Privacy, Security & Contributing**: [Privacy](./docs/privacy.zh.md) · [SECURITY.md](./SECURITY.md) · [CONTRIBUTING.md](./CONTRIBUTING.md) · [docs/llms.txt](./docs/llms.txt)
- **Architecture Decisions**: [ADR 0004](./docs/adr/0004-flutter-macos-desktop-client.md) · [ADR 0005 Desktop-only](./docs/adr/0005-desktop-only-client-consolidation.md) · [ADR 0006 Zero-Node](./docs/adr/0006-retire-typescript-contract-layer.md) · [ADR 0007 Single-writer IDs](./docs/adr/0007-single-writer-identities.md)
- **Module READMEs**: [host-go](./host-go/README.md) · [kernel](./kernel/README.md) · [clients](./clients/README.md) · [tests](./tests/README.md) · [docs](./docs/README.md)

## License

[MIT + No Claude License (MITNC-1.0)](./LICENSE)
