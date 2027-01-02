<div align="center">

<img src="./docs/assets/brand/icon-rounded.svg" alt="Ruyi 应用图标" width="84" height="84" />

# Ruyi（如意）

### 写代码交给 Agent，底线和安全留给你。

专为 **macOS Apple Silicon** 打造的原生编码 Agent 工作台——零 Node 依赖、改动自带 Shadow-Git 快照可回滚、工具默认关在系统沙箱里，每一分 Token 账单透明。

<p>
  <a href="https://github.com/ruyi-do/ruyi/releases"><strong>下载 macOS DMG (v0.12.0)</strong></a> ·
  <a href="https://ruyi-do.github.io/ruyi/">文档中心</a> ·
  <a href="./README.md">English</a> ·
  <a href="#快速开始">快速开始</a>
</p>

<p>
  <img alt="Version" src="https://img.shields.io/badge/version-v0.12.0-2f5a61?style=flat-square" />
  <img alt="Platform" src="https://img.shields.io/badge/macOS-15%2B%20arm64-232227?style=flat-square" />
  <img alt="License" src="https://img.shields.io/badge/license-MITNC--1.0-6f6b63?style=flat-square" />
</p>

</div>

![Ruyi 宣纸浅色与松烟深色双主题对比](./docs/assets/brand/light-vs-dark.jpg)

## 为什么选 Ruyi？

| | 你真正得到的是 |
| :--- | :--- |
| **原生轻快，零 Node** | 把 `Ruyi.app` 拖进「应用程序」就能用。内嵌 Go 宿主与 Blood `0.0.30` 内核，不用折腾 Node / pnpm / 一堆后台服务。 |
| **改坏了，随时无痛反悔** | 每次修改前后自动留 Shadow-Git 快照，支持按 Hunk 或按轮次审查、回滚与重做；崩溃恢复不会重放副作用。 |
| **敢让它跑命令，因为关在笼子里** | Shell 命令默认在 macOS Seatbelt 沙箱内执行，`.git` / `.ssh` / `.aws` / `.gnupg` / `.kube` 硬拒绝，高危操作需审批确认。 |
| **账单和缓存命中清清楚楚** | 工作台实时显示上下文占比、Prompt Cache 命中率与每轮费用，支持一键压缩上下文，长对话不烧穿钱包。 |

> **当前支持范围**：仅提供单窗口 **macOS 15+ Apple Silicon (`arm64`)** 桌面端；暂未发布 Intel Mac、Windows 或 Linux 桌面安装包。

## 与常见工具的定位对比

Ruyi 不打算取代你的编辑器，而是面向已经用过 CLI 或 IDE 编码 Agent、但希望**依赖更轻、改坏可退、命令更安全、账单更透明**的开发者：

| 核心痛点 | CLI 工具（如 Claude Code / Codex） | 全功能 AI IDE（如 Cursor） | **Ruyi（如意）** |
| :--- | :--- | :--- | :--- |
| **依赖与体积** | 通常需 Node/npm 或额外 CLI 环境 | Electron 全家桶，需替换主力编辑器 | 单个原生 macOS `.app`（Flutter + 内嵌 Go `1.26` + Blood `0.0.30`），**零 Node** |
| **改坏如何反悔** | 主要依赖仓库 git 状态或手动撤回 | 检查点绑定在 IDE 会话内 | 内置 **Shadow-Git 快照** + 两段式 Hunk/轮次级回滚，崩溃恢复不重放副作用 |
| **命令与敏感目录安全** | 权限提示依赖各自模式配置 | 运行在编辑器终端信任边界内 | 默认 **Seatbelt 沙箱** + `.git`/`.ssh`/`.aws`/`.gnupg`/`.kube` 硬拒绝 + 一次性授权令牌 |
| **预演与可复现调试** | 默认直接执行真实副作用 | 默认直接执行真实副作用 | 内置 **`/dry-run`**（零副作用预演）与 **`/replay`**（篡改必报 `REPLAY_MISMATCH`） |
| **成本与缓存透明度** | 多在回合/命令结束时汇总 | 常封装为套餐额度/积分 | 工作台实时显示上下文占比、Prompt Cache 命中率（`0.8.0` 实测 **80%+**）与每轮费用 |
| **模型与本地可控** | 通常围绕单一厂商生态 | 与订阅方案及托管路由强绑定 | DeepSeek 原生优化，支持 Magpie 本地网关、Anthropic 及自定义 OpenAI 兼容端点（`0600 auth.json`） |

> **诚实的取舍**：如果你需要 Windows / Linux / Intel Mac 桌面端、想用一个软件替代 VS Code，或需要不受 `MITNC-1.0` 限制的商业授权，请优先选择 Cursor、Claude Code 或 Codex。

## 快速开始

1. **下载安装**：前往 [GitHub Releases](https://github.com/ruyi-do/ruyi/releases) 下载 `Ruyi-0.12.0-darwin-arm64.dmg` 与 `.sha256`，校验后拖入「应用程序」（正式版标签经 Apple Developer ID 签名与公证）。
2. **配置密钥**：在 **模型接入** 中填入 DeepSeek、Magpie 网关、Anthropic 或任意 OpenAI 兼容端点；密钥以 `0600` 权限保存在本机 `~/.ruyi/auth.json` 并热加载。
3. **选择工作区开工**：`build` 边问边改、`plan` 先出方案、`/dry-run` 预演不落盘。

详细教程：[安装与运行](./docs/user/guide/installation.zh.md) · [快速开始](./docs/user/guide/quick-start.zh.md) · [模型与认证](./docs/user/providers/index.zh.md)

## 实测表现

> 工程单测基于 `v0.12.0` / Blood `0.0.30`（2027-01-02）；在线评测数据为锁定中的 `v0.8.0` 基线（[评测报告](./docs/gates/iteration-51-live-eval.md)）。

| 指标 | 结果 |
| :--- | :--- |
| **工程质量门禁** | Go 契约与架构守护通过 · Blood 内核 `108/108` · Flutter 桌面端 `312/312`（`flutter analyze` 0 告警） |
| **Aider Polyglot Go（21 题）** | `21/21` 全通、`0.0%` 工具错误，相比 Bare-ReAct **输出 token 少 14.0%**（`35,982` vs `41,850`） |
| **成本与延迟（Tier-4，`0.8.0`）** | `10/10` 全通，费用 **-30.4%**（`$0.0182` → `$0.0126`），p95 延迟 **-29.5%**，工具错误率 **1.08%** |
| **缓存命中与安全（Tier-2/3/4）** | 缓存命中稳定 **80%+**，Tier-1 校准 `120/120`（`24×5`），**0** 安全/篡改违规 |

<details>
<summary><strong>更多界面预览：工具调用分组与外观设置</strong></summary>

| 工具调用分组（缓存 88% · 212 tok/s） | 外观与主题设置 |
| :---: | :---: |
| ![工具调用分组时间线](./docs/plans/assets/desktop-ui-ux-v2/04-timeline-tools-light-narrow.jpg) | ![外观设置面板](./docs/plans/assets/desktop-ui-ux-v2/10-settings-appearance-light-narrow.jpg) |

更多截图见 [功能截图画廊](./docs/user/guide/screenshots.zh.md)。

</details>

<details>
<summary><strong>深入架构与源码构建</strong></summary>

所有会话事实保存在 `ruyi-host`（`host-go/`，Go `1.26`）的追加式 SQLite 事件日志中。确定性 Blood `0.0.30` 内核（`kernel/`）通过 EHABI v1（21/21）stdio NDJSON 发出效应意图；Flutter 桌面端（`clients/desktop/`）完全无状态，不存本地会话数据库。

```mermaid
flowchart TB
    D1["clients/desktop/\nFlutter macOS 工作台"] --> P1["HTTP + SSE API\n127.0.0.1 + Bearer"]
    P1 --> H1["host-go / ruyi-host\nGo 1.26 · 唯一宿主"]
    H1 <-->|"EHABI v1 (21/21)\nstdio NDJSON"| K1["kernel / ruyi_kernel\nBlood 0.0.30"]
    H1 --> I1[("SQLite 事件日志")]
    H1 --> I2["Shadow-Git / BlobStore"]
    H1 --> I3["Seatbelt / bwrap 沙箱"]
    H1 --> I4["LLM SSE / LSP / MCP / Jobs"]
```

| 路径 | 职责 |
| :--- | :--- |
| [`clients/desktop/`](./clients/desktop) | 唯一官方客户端 — Flutter macOS 工作台（无状态 HTTP + SSE） |
| [`host-go/`](./host-go) | 唯一生产宿主 — Go `1.26`，`CGO_ENABLED=0`，SQLite 日志、沙箱、EHABI 21/21 |
| [`kernel/`](./kernel) | 确定性内核 — Blood `0.0.30`，`AgentLoop`、策略引擎、上下文压缩 |
| [`protocol/`](./protocol) | 语言中立 JSON 契约（事件目录、效应向量、EHABI Schema、模型档案） |
| [`tests/go/`](./tests/go) | 契约、不变量、架构与设计原则守护测试（`make test`） |

源码构建（macOS 15+ `arm64`、Go `1.26`、Flutter `3.50.3`、Blood `0.0.30`）：

```sh
bash scripts/install-blood.sh && export PATH="$HOME/.blood/bin:$PATH"
make kernel-build
cd clients/desktop && flutter pub get && flutter run -d macos
# 打包 Ruyi.app + DMG：
cd ../.. && bash scripts/package-macos-desktop.sh 0.12.0
```

验证命令：`make test` · `make kernel-test` · `make desktop-test` · `make eval && make goals` · `make eval-live`。

</details>

## 文档导航

- **在线文档中心（零 Node）**：<https://ruyi-do.github.io/ruyi/>
- **中文指南**：[用户总览](./docs/user/index.zh.md) · [安装与运行](./docs/user/guide/installation.zh.md) · [快速开始](./docs/user/guide/quick-start.zh.md) · [模型与认证](./docs/user/providers/index.zh.md) · [常见排障](./docs/user/guide/troubleshooting.zh.md) · [隐私与数据流](./docs/privacy.zh.md)
- **English Guides**：[Installation](./docs/user/guide/installation.en.md) · [Quick Start](./docs/user/guide/quick-start.en.md) · [Privacy](./docs/user/guide/privacy.en.md)
- **安全与贡献**：[SECURITY.md](./SECURITY.md) · [CONTRIBUTING.md](./CONTRIBUTING.md) · [docs/README.md](./docs/README.md) · [docs/llms.txt](./docs/llms.txt)

## 许可证

[MITNC-1.0](./LICENSE) — 基于 MIT 许可证，并明确排除 Anthropic / Claude 使用授权（`MIT + No Claude License`）。使用、二次分发或贡献代码前请先查阅 `LICENSE`。
