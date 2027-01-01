# Docs（文档中心）

按用途分层组织，避免根目录混放。`docs/` 根层仅保留 GitHub Pages 静态站点文件与核心指南/路线图入口。

```text
docs/
├── index.html / .nojekyll / assets/   # GitHub Pages 零 Node 静态文档入口（根层不可移动）
├── AGENTS.md                          # 文档分层规范与写作约束
├── llms.txt                           # 面向 LLM 与检索工具的精简文档索引
├── privacy.zh.md                      # 隐私与数据流说明
├── user/                              # 分模块用户文档（guide / features / providers / settings）
├── user-guide.md                      # 汇总版中文用户指南（Markdown）
├── desktop-roadmap.md                 # Desktop 端产品与技术路线图
├── governance/                        # 目标度量、设计原则、实证调研、自我演进闭环
├── adr/                               # 架构决策记录（ADR 0001–0008）
├── gates/                             # 闸门与性能实测证据
└── audit/                             # 里程碑交付审计清单
```

---

## 一、在线站点（GitHub Pages）

- 站点入口：[`docs/index.html`](./index.html)（纯静态 HTML，自包含样式，无构建步骤；配合 [`.nojekyll`](./.nojekyll) 使用）
- 本地预览：

```sh
python3 -m http.server 8080 --bind 127.0.0.1 -d docs
# 浏览器打开 http://127.0.0.1:8080/
```

- 在 GitHub 启用 Pages：`Settings` → `Pages` → `Deploy from a branch`，Branch 选 `main`、目录选 `/docs`。

---

## 二、用户指南与产品路线图

| 文档 | 内容 | 状态 |
| :--- | :--- | :--- |
| [在线使用指南](./index.html) / [Markdown 用户指南](./user-guide.md) | 桌面端安装与开发运行、Provider 认证、`ruyi-host` 托管/附着、权限沙箱、Diff/Revert、PTY 任务与排障 | 已同步桌面单端（v0.11.0） |
| [功能截图画廊](./user/guide/screenshots.zh.md) | v0.10.0 桌面工作台 16 张功能截图：时间线、Composer、命令中心、检查器、文件预览、终端与设置 | 已同步桌面单端（v0.10.0） |
| [Desktop 端产品路线图](./desktop-roadmap.md) | 同类调研、Flutter macOS 架构、风险矩阵与分阶段交付计划 | 持续更新 |

---

## 三、工程治理与原则（`docs/governance/`）

| 文档 | 内容 | 状态 |
| :--- | :--- | :--- |
| [项目目标与成功度量](./governance/project-goals.md) | 整体不变量 `I1`–`I11`、发布闸门 `G1`–`G4`、性能预算、24 项评测与各子系统 KPI（附 `make goals`） | 生效中 |
| [持久设计原则](./governance/design-principles.md) | 7 条架构与决策准绳、ADR 变更自检清单及自动化守护映射 | 生效中 |
| [实证调研与持续细化](./governance/empirical-research.md) | 新需求/想法的源码实证评估流程、路线图核查基线与原则/目标演进记录 | 持续更新 |
| [能力对标与 90% 覆盖计分卡](./governance/capability-parity.md) | 对标 Claude Desktop (Code)、OpenAI Codex、DeepSeek Harness 的加权能力清单与覆盖得分 | 持续更新 |
| [未完成项与待修复清单](./governance/remaining-work.md) | 未满权重的能力缺口、已实现能力的已知限制、待补测试与建议路线图 | 持续更新 |
| [自主自我演进闭环](./governance/self-evolution.md) | 5 条工程硬律、控制面架构、3 类角色路由、不可伪造外部信号、macOS 常驻部署与可观测排障手册 | 生效中 |

---

## 四、架构决策记录（`docs/adr/`）

| 文档 | 内容 | 状态 |
| :--- | :--- | :--- |
| [ADR 0001](./adr/0001-p0-gate-partial.md) | P0 部分通过时启动 M0 契约 | 已替代（见 ADR 0002） |
| [ADR 0002](./adr/0002-macos-first-gate.md) | macOS arm64 优先推进与 Linux CI 跟进 | 生效中 |
| [ADR 0003](./adr/0003-dual-host-and-unified-go-cli.md) | 双宿主过渡、统一 Go CLI/TUI 与自动化架构守护 | 客户端部分已被 ADR 0005 替代 |
| [ADR 0004](./adr/0004-flutter-macos-desktop-client.md) | Flutter macOS-First 桌面客户端技术选型与架构约束 | 生效中 |
| [ADR 0005](./adr/0005-desktop-only-client-consolidation.md) | 桌面单端化：移除 TUI/CLI/Web-IDE 与 CLI/npm 分发 | 生效中 |
| [ADR 0006](./adr/0006-retire-typescript-contract-layer.md) | 退役 TypeScript 契约与 Node/pnpm 测试层，契约测试迁至 Go + 语言无关 JSON | 生效中（canonical 部分被 0007 替代） |
| [ADR 0007](./adr/0007-single-writer-identities.md) | 单写者身份：宿主策略 revision、内核请求字节哈希；删除跨语言 canonical JSON 契约 | 生效中 |
| [ADR 0008](./adr/0008-unified-routing-and-subagent-audit.md) | 统一推理路由助手与 Subagent 独立审计事件落盘（拆解 RFC-103 为 EV-237–EV-239） | 生效中 |

---

## 五、闸门证据与交付审计（`docs/gates/`、`docs/audit/`）

| 文档 | 内容 | 状态 |
| :--- | :--- | :--- |
| [G1 可行性探针报告](./gates/G1.md) | P0 探针证据（Blood 0.0.25、帧解析、沙箱、基准） | macOS 8/8 通过（Linux 待归档） |
| [性能记录](./gates/perf.md) | EHABI 与运行开销基准 | 参考 |
| [待办审计（M0–M6）](./audit/remaining-deliverables.md) | 里程碑交付清单与当前状态 | 持续更新 |
| [Workspace 代码审查报告（2026-12-29）](./audit/2026-12-29-workspace-code-review.md) | 工作区未提交改动的委托模式审查：覆盖、严重度分级问题与行为变化 | 一次性快照 |
| [Workspace 代码审查报告 · 第二轮修复复核（2026-12-29）](./audit/2026-12-29-workspace-code-review-round2.md) | 对 commit `15fdf23` 修复增量的第二轮委托审查：修复核验与遗留/新发现问题 | 一次性快照 |

---

## 六、仓库根层与模块文档

- 根层说明：[README.md](../README.md) · [README.zh-CN.md](../README.zh-CN.md) · [设计规范 v3.1](../deepseek_native_effect_driven_harness.md) · [EVOLUTION.md](../EVOLUTION.md) · [EVOLVE_TODO.md](../EVOLVE_TODO.md) · [code-self.md](../code-self.md) · [discover-self.md](../discover-self.md) · [shrink-self.md](../shrink-self.md)
- 模块说明：[host-go/](../host-go/README.md) · [kernel/](../kernel/README.md) · [clients/desktop/](../clients/desktop/README.md) · [tests/](../tests/README.md)
