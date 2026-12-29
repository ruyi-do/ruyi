# AGENTS.md — 文档规范

本文件规定 `ruyi` 仓库的文档分层、写作规则与维护约束，参考 `deepseek-harness` 的单一事实来源原则与 `alma` 的产品文档分区，并严格遵守 [ADR 0006](./adr/0006-retire-typescript-contract-layer.md)（零 Node/pnpm/TypeScript 工具链）。

## 文档分层（One Home Per Fact）

每个事实只有一个权威归属位置；其他文档需要提及该事实时，使用相对链接指向权威文档，不重复抄写。

| 层级 | 职责 | 不应放入的内容 |
| :--- | :--- | :--- |
| 根 `README.md` / `README.zh-CN.md` | 精简入口：项目定位、快速启动、目录速查、文档导航 | 详尽操作步骤、长篇排障、重复的版本/路径副本 |
| `CONTRIBUTING.md` / `SECURITY.md` | 贡献硬规则、PR 检查清单、私密漏洞报告 | 产品使用教程 |
| `docs/user/guide/` | 面向用户的**操作指南（Tutorial）**：按步骤达成结果（安装、快速开始、排障） | 内核/宿主实现细节、架构决策历史 |
| `docs/user/features/` | 面向用户的**功能说明**：按功能一页（工作区与会话、审批与沙箱、Diff/Revert、Jobs & PTY） | 重复的安装步骤 |
| `docs/user/providers/` | 模型与认证配置说明 | 通用 UI 操作 |
| `docs/user/settings/` | 桌面端设置与运维面板逐项说明 | 源码实现细节 |
| `docs/privacy.zh.md` | 隐私与数据流：本地存储、凭证权限、沙箱与外部请求边界 | 功能教程 |
| `docs/adr/` | 架构决策记录（为何如此选择、放弃了什么） | 面向终端用户的操作步骤 |
| `docs/governance/` | 项目目标、设计原则、实证调研 | 具体命令速查 |
| `docs/gates/` / `docs/audit/` | 闸门实测证据与里程碑审计 | 产品说明 |
| `docs/llms.txt` | 面向 LLM 与检索工具的精简文档索引 | 正文副本 |
| `docs/index.html` | 零 Node 静态在线文档入口（GitHub Pages 直接部署 `/docs`） | 独立的第二份手写长文档 |

## 写作规则

1. **区分操作指南与参考文档**：`guide/` 按前提 → 步骤 → 结果组织，先写新手需要的最小路径；`features/`、`settings/`、`providers/` 面向查阅，直接描述当前行为。
2. **禁止状态与版本漂移**：版本号以仓库根目录 `VERSION` 为准；凭证与配置路径统一为 `~/.ruyi/`（如 `~/.ruyi/auth.json`，权限 `0600`）。
3. **相对链接**：仓库内互相引用使用相对 Markdown 路径，不写死行号。
4. **保持零 Node**：不引入 VitePress、Docusaurus、pnpm 或 npm 构建步骤；在线站点保持纯静态 HTML/CSS/JS。
5. **一段一物理行**：正文段落保持单物理行，便于 diff 审阅；代码块、表格和列表保持清晰缩进。
