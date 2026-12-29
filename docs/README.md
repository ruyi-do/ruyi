# Docs

## 使用指南（GitHub Pages）

- 站点入口：[`docs/index.html`](./index.html)（纯静态 HTML，自包含样式，无外部依赖与构建步骤）
- 已包含空文件 [`.nojekyll`](./.nojekyll)，避免 GitHub Pages 走 Jekyll 处理；Markdown 版同步在 [`user-guide.md`](./user-guide.md)。

本地预览：

```sh
python3 -m http.server 8080 --bind 127.0.0.1 -d docs
# 浏览器打开 http://127.0.0.1:8080/
```

在 GitHub 上启用 Pages（任选其一，仓库当前尚未在远端开启 Pages）：

1. **分支发布（最简单，推荐）**：仓库 `Settings` → `Pages` → `Build and deployment` → `Source` 选 `Deploy from a branch`，Branch 选 `main`、目录选 **`/docs`** 后保存。之后每次推送到 `main` 会自动更新，默认地址为 `https://ruyi-do.github.io/ruyi/`。
2. **GitHub Actions 发布**：`Source` 选 `GitHub Actions`，添加官方 `actions/configure-pages` + `actions/upload-pages-artifact`（`path: docs`）+ `actions/deploy-pages` 工作流即可，无需引入静态站点生成器。

## 文档索引

| 文档 | 内容 | 状态 |
| :--- | :--- | :--- |
| [在线使用指南](./index.html) / [Markdown 用户指南](./user-guide.md) | 桌面端安装与开发运行、Provider 认证、`ruyi-host` 托管/附着、权限沙箱、Diff/Revert、PTY 任务与排障 | 已同步桌面单端（v0.3.0） |
| [项目目标与成功度量](./project-goals.md) | 整体不变量 `I1`–`I11`、发布闸门 `G1`–`G4`、性能预算、24 项评测与各子系统 KPI（附 `pnpm goals`） | 生效中 |
| [持久设计原则](./design-principles.md) | 7 条架构与决策准绳、ADR 变更自检清单及自动化守护映射 | 生效中 |
| [实证调研与持续细化](./empirical-research.md) | 新需求/想法的源码实证评估流程、路线图核查基线与原则/目标演进记录 | 持续更新 |
| [设计规范 v3](../deepseek_native_effect_driven_harness.md) | 效应驱动运行时、EHABI 契约、权限与恢复完整规范 | 基线规范 |
| [G1 可行性探针报告](./gates/G1.md) | P0 探针证据（Blood 0.0.25、帧解析、沙箱、基准） | macOS 8/8 通过 |
| [性能记录](./gates/perf.md) | EHABI 与运行开销基准 | 参考 |
| [ADR 0001](./adr/0001-p0-gate-partial.md) | P0 部分通过时启动 M0 契约 | 已替代（见 ADR 0002） |
| [ADR 0002](./adr/0002-macos-first-gate.md) | macOS arm64 优先推进与 Linux CI 跟进 | 生效中 |
| [ADR 0003](./adr/0003-dual-host-and-unified-go-cli.md) | 双宿主过渡、统一 Go CLI/TUI 与自动化架构守护 | 客户端部分已被 ADR 0005 替代 |
| [ADR 0004](./adr/0004-flutter-macos-desktop-client.md) | Flutter macOS-First 桌面客户端技术选型与架构约束 | 生效中 |
| [ADR 0005](./adr/0005-desktop-only-client-consolidation.md) | 桌面单端化：移除 TUI/CLI/Web-IDE 与 CLI/npm 分发 | 生效中 |
| [Desktop 端产品路线图](./desktop-roadmap.md) | 同类调研、Flutter macOS 架构、风险矩阵与分阶段交付计划 | 未来方向 |
| [待办审计（M0–M6）](./audit/remaining-deliverables.md) | 里程碑交付清单与当前状态 | 持续更新 |
