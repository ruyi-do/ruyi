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
  <img alt="Version" src="https://img.shields.io/badge/version-v0.7.0-2f5a61?style=flat-square" />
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
| **Deterministic kernel + single host** | Blood `0.0.25` kernel communicates with the Go `1.26` host over EHABI v1 (21/21) stdio NDJSON — zero Node runtime |
| **Security & isolation floor** | Fail-closed approvals, single-use Capability Tokens, hard denials on sensitive dirs, Seatbelt / `bwrap` sandboxing |
| **Traceable & reversible** | Shadow-Git diffs, two-phase Revert / Redo, and idempotent crash recovery without replaying side effects |

## Quick Start

### Option 1: Release DMG (macOS 15+ Apple Silicon)

Download `Ruyi-0.7.0-darwin-arm64.dmg` and its `.sha256` from [GitHub Releases](https://github.com/ruyi-do/ruyi/releases), verify, and drag `Ruyi.app` to Applications. If Gatekeeper blocks the first launch (ad-hoc signed):

```sh
xattr -cr /Applications/Ruyi.app
```

### Option 2: Run or package from source

Requirements: macOS 15+ `arm64`, Go `1.26`, Flutter `3.50.3` (Dart `3.14`), Blood `0.0.25`.

```sh
# 1. Build the Blood kernel (.probe-out/ruyi_kernel)
bash scripts/install-blood.sh && export PATH="$HOME/.blood/bin:$PATH"
make kernel-build

# 2. Run the desktop app in development mode
cd clients/desktop && flutter pub get && flutter run -d macos

# 3. Package Ruyi.app + DMG (embeds ruyi-host and ruyi_kernel)
cd ../.. && bash scripts/package-macos-desktop.sh 0.7.0
```

Configure API keys in the **Provider Keys** dialog (saved to `~/.ruyi/auth.json` with mode `0600` and hot-reloaded), pick a workspace, and start a session.

## Repository Layout

| Path | Responsibility |
| :--- | :--- |
| [`clients/desktop/`](./clients/desktop) | **Sole official client** — Flutter macOS workbench (stateless HTTP + SSE) |
| [`host-go/`](./host-go) | **Sole production host** — Go `1.26`, `CGO_ENABLED=0`, SQLite event log, sandbox, EHABI 21/21 |
| [`kernel/`](./kernel) | **Deterministic kernel** — Blood `0.0.25`, `AgentLoop`, policy engine, compaction, log projection |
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
    H1 <-->|"EHABI v1 (21/21)\nstdio NDJSON"| K1["kernel / ruyi_kernel\nBlood 0.0.25"]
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

Latest verification on 2026-12-30 (commit `fab68b1`, version `0.7.0`):

| Check | Result |
| :--- | :--- |
| Go contract / architecture guards | pass |
| `host-go` 17 packages (`-race` + `go vet`) | pass |
| Blood kernel check + tests | 53/53 pass |
| Flutter desktop analyze + tests | 0 issues, 90/90 pass |
| Local 24-task oracle eval (`make eval`) | 24/24 pass |
| Live 24-task × 5-run LLM calibration (`make eval-live`, `magpie/opencode-go/deepseek-v4.1-flash`) | 120/120 pass, Wilson 95% [0.969, 1.0], cache hit 70.83%, est. cost $0.116, latency p50/p95 10.2s/17.0s |

The live suite uses 16 dev and 8 holdout self-contained Python coding tasks; see the [live evaluation report](./docs/gates/iteration-51-live-eval.md) and [raw baseline](./tests/eval/live/results/baseline-2026-12-30.json). Controlled web fetch (`webfetch`, opt-in) passed real Magpie + public `example.com` smoke tests covering approval, saved-rule reuse, and a full Real → Replay session with zero network; evidence is in [iteration-51-webfetch.md](./docs/gates/iteration-51-webfetch.md).

## Documentation

- **Docs Portal (zero-Node · GitHub Pages)**: <https://ruyi-do.github.io/ruyi/> (source: [`docs/index.html`](./docs/index.html))
- **User Guides (zh-CN)**: [Overview](./docs/user/index.zh.md) · [Installation](./docs/user/guide/installation.zh.md) · [Quick Start](./docs/user/guide/quick-start.zh.md) · [Providers](./docs/user/providers/index.zh.md) · [Troubleshooting](./docs/user/guide/troubleshooting.zh.md)
- **Privacy, Security & Contributing**: [Privacy](./docs/privacy.zh.md) · [SECURITY.md](./SECURITY.md) · [CONTRIBUTING.md](./CONTRIBUTING.md) · [docs/llms.txt](./docs/llms.txt)
- **Architecture Decisions**: [ADR 0004](./docs/adr/0004-flutter-macos-desktop-client.md) · [ADR 0005 Desktop-only](./docs/adr/0005-desktop-only-client-consolidation.md) · [ADR 0006 Zero-Node](./docs/adr/0006-retire-typescript-contract-layer.md) · [ADR 0007 Single-writer IDs](./docs/adr/0007-single-writer-identities.md)
- **Module READMEs**: [host-go](./host-go/README.md) · [kernel](./kernel/README.md) · [clients](./clients/README.md) · [tests](./tests/README.md) · [docs](./docs/README.md)

## License

[MIT + No Claude License (MITNC-1.0)](./LICENSE)
