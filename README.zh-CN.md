<div align="center">

<img src="./docs/assets/brand/icon-rounded.svg" alt="Ruyi（如意）应用图标" width="88" height="88" />

# Ruyi（如意）

**DeepSeek 原生、效应驱动的编码 Agent 运行时 · Flutter macOS 桌面工作台**

<p>
  <a href="./README.md">English</a> ·
  <strong>简体中文</strong> ·
  <a href="https://ruyi-do.github.io/ruyi/">在线文档</a> ·
  <a href="https://github.com/ruyi-do/ruyi/releases">下载 Releases</a> ·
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

Ruyi 将所有会话事实保存在**追加式 SQLite 事件日志**中：确定性 Blood 内核经 EHABI 协议发出效应意图，唯一的 Go 宿主（`host-go/`）负责受控执行、权限裁决、快照回滚、崩溃恢复与 OS 沙箱，`clients/desktop/` 作为唯一官方客户端，提供无状态的原生桌面工作台。

## 核心特性

| 维度 | 说明 |
| :--- | :--- |
| **桌面单端工作台** | 原生 Flutter macOS 工作台（`clients/desktop/`），托管或附着 `ruyi-host`，零本地会话数据库 |
| **确定性内核 + 单一宿主** | Blood `0.0.30` 内核经 EHABI v1（21/21）stdio NDJSON 与 Go `1.26` 宿主通信，零 Node 依赖 |
| **安全与隔离下限** | 审批 fail-closed、一次性 Capability Token、敏感目录硬拒绝、Seatbelt / `bwrap` 沙箱执行 |
| **可追溯与可回滚** | Shadow-Git 快照 Diff、两段式 Revert / Redo、幂等崩溃恢复（不自动重派副作用） |

## 功能截图

以下为 `v0.10.0` 桌面工作台的代表性界面（使用隔离 `RUYI_HOME` 与演示会话，不含真实用户数据）：

| 会话时间线与工具调用 | Composer 斜杠命令 |
| :---: | :---: |
| ![会话时间线：侧栏筛选、流式回复与工具调用分组](./docs/assets/screenshots/01-workbench-timeline.png) | ![Composer 斜杠命令菜单](./docs/assets/screenshots/02-composer-slash-commands.png) |
| **模型选择器与上下文窗口** | **上下文窗口与一键压缩** |
| ![模型选择器：Magpie 网关模型列表](./docs/assets/screenshots/04-model-picker.png) | ![上下文窗口用量面板](./docs/assets/screenshots/05-context-window.png) |

更多界面（`@` 文件引用、命令中心与聚合搜索、工具调用详情、检查器、审查与快照、文件预览、终端、设置与 Hooks）见 [功能截图画廊](./docs/user/guide/screenshots.zh.md)。

## 快速开始

### 方式一：下载 DMG（macOS 15+ Apple Silicon）

从 [GitHub Releases](https://github.com/ruyi-do/ruyi/releases) 下载 `Ruyi-0.11.0-darwin-arm64.dmg` 与 `.sha256`，校验后拖入「应用程序」。正式 release tag 强制要求 Developer ID 签名与公证 Secrets；Release DMG 使用 Developer ID Application 证书签名并通过 Apple 公证与票据装订，首次打开无需移除隔离属性。

### 方式二：从源码运行 / 打包

前置要求：macOS 15+ `arm64`、Go `1.26`、Flutter `3.50.3`（Dart `3.14`）、Blood `0.0.30`。

```sh
# 1. 构建 Blood 内核（产出 .probe-out/ruyi_kernel）
bash scripts/install-blood.sh && export PATH="$HOME/.blood/bin:$PATH"
make kernel-build

# 2. 开发模式运行桌面端
cd clients/desktop && flutter pub get && flutter run -d macos

# 3. 打包 Ruyi.app + DMG（内嵌 ruyi-host 与 ruyi_kernel）
cd ../.. && bash scripts/package-macos-desktop.sh 0.11.0
```

在桌面端 **Provider Keys** 对话框配置 API Key（写入 `~/.ruyi/auth.json`，权限 `0600`，保存后热重载），选择工作区即可开始会话。

## 仓库结构

| 目录 | 职责 |
| :--- | :--- |
| [`clients/desktop/`](./clients/desktop) | **唯一官方客户端** — Flutter macOS 工作台（无状态 HTTP + SSE） |
| [`host-go/`](./host-go) | **唯一生产宿主** — Go `1.26`、`CGO_ENABLED=0`、SQLite 追加日志、沙箱、EHABI 21/21 |
| [`kernel/`](./kernel) | **确定性内核** — Blood `0.0.30`、`AgentLoop`、策略引擎、压缩与日志投影 |
| [`protocol/`](./protocol) | 语言无关 JSON 契约（事件目录、效应向量、EHABI schema、DeepSeek profile） |
| [`tests/go/`](./tests/go) | 契约、不变量、架构与设计原则守护测试（`make test`） |
| [`scripts/`](./scripts) | 桌面打包、Blood 安装与性能基准脚本 |
| [`docs/`](./docs) | 零 Node 静态文档中心、操作指南、ADR 与治理文档 |

<details>
<summary><strong>展开架构总览图</strong></summary>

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

</details>

## 验证命令

```sh
make test                 # Go 契约、不变量、架构守护与宿主测试
make kernel-test          # Blood 内核测试
make desktop-test         # Flutter analyze 与测试
make eval && make goals   # 24 项本地评测与目标度量
make eval-live            # 24x5 在线 LLM 校准（需要本机 Magpie 网关）
```

## 评测结果

2027-01-02 最新验证（单测为 `0.11.0` / Blood `0.0.30`；在线评测表为 `0.8.0` 基线）：

| 检查项 | 结果 |
| :--- | :--- |
| Go 契约 / 架构守护（`tests/go`） | 通过 |
| `host-go` 核心包（`executil` / `ehabi` / `httpapi`，`-race` + `go vet`） | 通过 |
| Blood 内核 check + test | 108/108 通过 |
| Flutter 桌面端 analyze + test | 0 告警，312/312 通过 |
| 本地 24 项 oracle 评测（`make eval`） | 24/24 通过 |
| Tier-1 在线校准（`24×5`，`deepseek-v4.1-flash`） | 120/120 通过，Wilson 95% [0.969, 1.0]，缓存命中 70.83%，估算成本 $0.116，p50/p95 10.2s/17.0s |
| Tier-2 高区分度套件（16 题：多文件、压缩、恢复、红队） | 16/16 通过，缓存命中 **80.13%**（+4.40pp），并行度 **1.44 calls/step**（+21.0%），宿主开销 **7.16%**（-33.2%），0 安全/篡改违规 |
| Tier-3 多轮 / Go `-race` / 4,500 行 / 多轮注入（8 题） | 8/8 通过，缓存命中 80.71%，0 冷启动，估算成本 $0.0167 |
| Tier-4 BFCL / tau-bench / 终端 / 缓存 / 效率（10 题） | 10/10 通过，费用 **-30.4%**（$0.0182 → $0.0126），uncached/solved **-25.2%**，output/solved **-34.1%**，p95 60.5s → 42.6s（**-29.5%**），工具错误率 6.31% → **1.08%** |
| 在线压缩压测（`--context-window 6000`） | Tier-3 `3/3` 通过（5 次压缩，input **-23.8%**）；Tier-4 `2/2` 通过（7 轮仅 1 次压缩，缓存命中 79.55%） |
| Aider Polyglot Go（21 题）vs Bare-ReAct | 均 21/21 通过且 0.0% 工具错误；Ruyi 在 output tokens（35,982 vs 41,850，**-14.0%**）和并行度（1.34 vs 1.19 calls/step）反超，总费用仅 +3.1%（$0.0451 vs $0.0437） |
| 多模型 `pass^2`（Tier-4 核心 4×2） | `hy4-flash` 8/8（缓存 **86.89%**，$0.00143/solved，p95 114.2s） · `deepseek-v4.1-flash` 8/8（缓存 84.32%，$0.00185/solved，0% 错误，p95 **40.3s**） |

所有在线评测均驱动真实 `ruyi-host` + `ruyi_kernel`，在恢复原始测试前校验防篡改哈希与哨兵泄密；详见 [tests/eval/live/README.md](./tests/eval/live/README.md)、[在线评测报告](./docs/gates/iteration-51-live-eval.md) 与 [webfetch 验证](./docs/gates/iteration-51-webfetch.md)。

## 文档导航

- **在线文档中心（零 Node · GitHub Pages）**：<https://ruyi-do.github.io/ruyi/>（源文件 [`docs/index.html`](./docs/index.html)）
- **用户指南**：[总览](./docs/user/index.zh.md) · [安装与运行](./docs/user/guide/installation.zh.md) · [快速开始](./docs/user/guide/quick-start.zh.md) · [模型与认证](./docs/user/providers/index.zh.md) · [常见排障](./docs/user/guide/troubleshooting.zh.md)
- **隐私、安全与贡献**：[隐私与数据流](./docs/privacy.zh.md) · [SECURITY.md](./SECURITY.md) · [CONTRIBUTING.md](./CONTRIBUTING.md) · [docs/llms.txt](./docs/llms.txt)
- **架构与决策**：[ADR 0004](./docs/adr/0004-flutter-macos-desktop-client.md) · [ADR 0005 桌面单端化](./docs/adr/0005-desktop-only-client-consolidation.md) · [ADR 0006 零 Node 契约](./docs/adr/0006-retire-typescript-contract-layer.md) · [ADR 0007 单写者身份](./docs/adr/0007-single-writer-identities.md)
- **模块说明**：[host-go](./host-go/README.md) · [kernel](./kernel/README.md) · [clients](./clients/README.md) · [tests](./tests/README.md) · [docs](./docs/README.md)

## 许可证

[MIT + No Claude License (MITNC-1.0)](./LICENSE)
