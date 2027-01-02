<div align="center">

<img src="./docs/assets/brand/icon-rounded.svg" alt="Ruyi app icon" width="84" height="84" />

# Ruyi（如意）

### Let the agent write code. Keep the guardrails in your hands.

A native **macOS Apple Silicon** coding agent workbench — zero Node runtime, instant Shadow-Git rollbacks, OS-sandboxed tools, and transparent token & cache accounting.

<p>
  <a href="https://github.com/ruyi-do/ruyi/releases"><strong>Download DMG (v0.11.0)</strong></a> ·
  <a href="https://ruyi-do.github.io/ruyi/">Docs</a> ·
  <a href="./README.zh-CN.md">简体中文</a> ·
  <a href="#quick-start">Quick Start</a>
</p>

<p>
  <img alt="Version" src="https://img.shields.io/badge/version-v0.11.0-2f5a61?style=flat-square" />
  <img alt="Platform" src="https://img.shields.io/badge/macOS-15%2B%20arm64-232227?style=flat-square" />
  <img alt="License" src="https://img.shields.io/badge/license-MITNC--1.0-6f6b63?style=flat-square" />
</p>

</div>

![Ruyi macOS workbench in light (Xuan Paper) and dark (Pine Ink) themes](./docs/assets/brand/light-vs-dark.jpg)

## Why Ruyi?

| | What you get |
| :--- | :--- |
| **Native & Zero-Node** | Drag `Ruyi.app` into Applications. Powered by an embedded Go host and Blood `0.0.30` kernel — no Node, pnpm, or background daemons to babysit. |
| **Review & Roll Back Anything** | Automatic Shadow-Git snapshots before and after edits. Inspect diffs, revert a single hunk or turn, and recover from crashes without replaying side effects. |
| **Sandboxed by Default** | Shell commands run inside macOS Seatbelt isolation. Sensitive paths (`.git`, `.ssh`, `.aws`, `.gnupg`, `.kube`) are hard-denied, and risky actions stay fail-closed behind approval. |
| **Transparent Token Economics** | Live context meter, prompt cache hit rate, and per-turn cost right in the workbench. One-click compaction keeps long sessions fast and affordable. |

> **Platform scope**: Ruyi currently ships as a single-window **macOS 15+ Apple Silicon (`arm64`)** desktop app. Intel Mac, Windows, and Linux desktop builds are not shipped yet.

## How Ruyi Compares

Ruyi is not trying to replace your editor. It targets developers who already use CLI or IDE coding agents and want **stronger guardrails, zero-Node deployment, painless rollbacks, and predictable token bills**.

| Pain point | CLI agents (e.g. Claude Code / Codex) | Full AI IDEs (e.g. Cursor) | **Ruyi** |
| :--- | :--- | :--- | :--- |
| **Runtime & footprint** | Often require Node/npm or separate CLI setup | Full Electron IDE replacing your editor | Single native macOS `.app` (Flutter + embedded Go `1.26` + Blood `0.0.30`), **zero Node** |
| **Undoing bad edits** | Relies on your git working tree / manual undo | Editor checkpoints tied to IDE state | Built-in **Shadow-Git snapshots**, two-phase Hunk/turn revert & crash recovery without replaying side effects |
| **Shell & file safety** | Permission prompts vary by mode/config | Runs inside editor terminal trust boundary | **Seatbelt isolation**, hard denies on `.git`/`.ssh`/`.aws`/`.gnupg`/`.kube`, single-use Capability Tokens |
| **Preview & determinism** | Live execution by default | Live execution by default | Built-in **`/dry-run`** (zero side effects) and **`/replay`** (tamper check via `REPLAY_MISMATCH`) |
| **Cost & cache visibility** | Typically summarized at turn/CLI end | Abstracted behind plan quotas/credits | Live context meter, prompt cache hit rate (**80%+** in `0.8.0` eval), and per-turn cost |
| **Multi-provider / local** | Usually centered on one vendor ecosystem | Subscription-coupled model catalog | DeepSeek-native, Magpie local gateway, Anthropic & custom OpenAI-compatible endpoints (`0600 auth.json`) |

> **Honest trade-off**: Stick with Cursor, Claude Code, or Codex if you need Windows/Linux/Intel Mac, a full code editor, multi-window cloud collaboration, or commercial terms outside `MITNC-1.0`.

## Quick Start

1. **Download** `Ruyi-0.11.0-darwin-arm64.dmg` and its `.sha256` from [GitHub Releases](https://github.com/ruyi-do/ruyi/releases). Verify the checksum and drag `Ruyi.app` to Applications. (Official tags are Developer ID signed and notarized by Apple.)
2. **Add a key** in **Provider Keys** (DeepSeek, Magpie gateway, Anthropic, or any OpenAI-compatible custom endpoint). Keys are saved locally to `~/.ruyi/auth.json` (`0600`) and hot-reloaded.
3. **Pick a workspace & start** — use `build` to edit with approvals, `plan` to think first, or `/dry-run` to preview without touching disk.

See the English guides: [Installation](./docs/user/guide/installation.en.md) · [Quick Start](./docs/user/guide/quick-start.en.md) · [Privacy & Data Flow](./docs/user/guide/privacy.en.md).

## Real-World Numbers

> Unit checks below ran on `v0.11.0` / Blood `0.0.30` (2027-01-02). Live-eval metrics are the locked `v0.8.0` baseline ([live eval report](./docs/gates/iteration-51-live-eval.md)).

| Metric | Result |
| :--- | :--- |
| **Quality gates** | Go contract & architecture guards pass · Blood kernel `108/108` · Flutter desktop `312/312` (`flutter analyze` clean) |
| **Aider Polyglot Go (21 tasks)** | `21/21` pass, `0.0%` tool errors, **-14.0% output tokens** vs Bare-ReAct (`35,982` vs `41,850`) |
| **Efficiency & cost (Tier-4, `0.8.0`)** | `10/10` pass, cost **-30.4%** (`$0.0182` → `$0.0126`), p95 latency **-29.5%**, tool errors **1.08%** |
| **Prompt cache & safety (Tier-2/3/4)** | **80%+** cache hit rate, `120/120` Tier-1 calibration (`24×5`), **0** security or tamper violations |

<details>
<summary><strong>Preview: tool execution & appearance settings</strong></summary>

| Grouped tool execution (`cache 88%`, `212 tok/s`) | Appearance & theme controls |
| :---: | :---: |
| ![Grouped tool execution timeline](./docs/plans/assets/desktop-ui-ux-v2/04-timeline-tools-light-narrow.jpg) | ![Appearance settings with light/dark, contrast, and accent colors](./docs/plans/assets/desktop-ui-ux-v2/10-settings-appearance-light-narrow.jpg) |

More views in the [Screenshot Gallery](./docs/user/guide/screenshots.zh.md).

</details>

<details>
<summary><strong>Under the hood: architecture & build from source</strong></summary>

Every session fact lives in an append-only SQLite event log owned by `ruyi-host` (`host-go/`, Go `1.26`). A deterministic Blood `0.0.30` kernel (`kernel/`) emits effect intents over EHABI v1 (21/21) stdio NDJSON. The Flutter desktop client (`clients/desktop/`) is stateless and stores no local session database.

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

| Path | Responsibility |
| :--- | :--- |
| [`clients/desktop/`](./clients/desktop) | Sole official client — Flutter macOS workbench (stateless HTTP + SSE) |
| [`host-go/`](./host-go) | Sole production host — Go `1.26`, `CGO_ENABLED=0`, SQLite log, sandbox, EHABI 21/21 |
| [`kernel/`](./kernel) | Deterministic kernel — Blood `0.0.30`, `AgentLoop`, policy engine, compaction |
| [`protocol/`](./protocol) | Language-neutral JSON contracts (events, effects, EHABI schema, profiles) |
| [`tests/go/`](./tests/go) | Contract, invariant, architecture, and principle guards (`make test`) |

Build from source (requires macOS 15+ `arm64`, Go `1.26`, Flutter `3.50.3`, Blood `0.0.30`):

```sh
bash scripts/install-blood.sh && export PATH="$HOME/.blood/bin:$PATH"
make kernel-build
cd clients/desktop && flutter pub get && flutter run -d macos
# Package signed/unsigned DMG:
cd ../.. && bash scripts/package-macos-desktop.sh 0.11.0
```

Verification: `make test` · `make kernel-test` · `make desktop-test` · `make eval && make goals` · `make eval-live`.

</details>

## Documentation

- **Web Portal (zero-Node)**: <https://ruyi-do.github.io/ruyi/>
- **English Guides**: [Installation](./docs/user/guide/installation.en.md) · [Quick Start](./docs/user/guide/quick-start.en.md) · [Privacy](./docs/user/guide/privacy.en.md)
- **中文文档**: [用户总览](./docs/user/index.zh.md) · [安装与运行](./docs/user/guide/installation.zh.md) · [快速开始](./docs/user/guide/quick-start.zh.md) · [模型与认证](./docs/user/providers/index.zh.md) · [常见排障](./docs/user/guide/troubleshooting.zh.md)
- **Governance & ADRs**: [SECURITY.md](./SECURITY.md) · [CONTRIBUTING.md](./CONTRIBUTING.md) · [docs/README.md](./docs/README.md) · [Module READMEs](./host-go/README.md)

## License

[MITNC-1.0](./LICENSE) — MIT License with an explicit exclusion for Anthropic / Claude (`MIT + No Claude License`). Please review `LICENSE` before redistributing or contributing.
