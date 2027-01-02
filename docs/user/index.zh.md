# Ruyi（如意）用户文档

对应版本：`v0.11.0`。`clients/desktop/`（Flutter macOS 工作台）是 Ruyi 的**唯一官方客户端**；旧的 TUI、命令行 `ruyi`、npm 启动器与 Web/IDE 客户端已按 [ADR 0005](../adr/0005-desktop-only-client-consolidation.md) 移除。无头自动化请直接调用 `ruyi-host` 的 HTTP + SSE API（`GET /openapi.json`）。

## 按场景阅读

### 1. 开始使用
- [安装与运行](./guide/installation.zh.md)：下载 Release DMG、验签公证、源码构建与附着外部宿主
- [快速开始](./guide/quick-start.zh.md)：配置密钥、选择工作区并完成首个任务
- [功能截图画廊](./guide/screenshots.zh.md)：浅色宣纸 / 深色松烟主界面与常用面板

### 2. 核心工作流
- [工作区与会话](./features/workspace-sessions.zh.md)：`real` / `dry-run` / `replay` 模式与时间线
- [任务规划 Plan](./features/planning.zh.md)：先出方案再动代码的协作流程
- [Diff 与 Revert](./features/diff-revert.zh.md)：Shadow-Git 快照差异、两段式回滚与 Redo
- [审批、模式与沙箱](./features/approvals-sandbox.zh.md)：`build`/`plan`、`savedRule` 与隔离边界
- [目标模式 Goals](./features/goals.zh.md) · [验证门 Verify Gate](./features/verify-gate.zh.md)

### 3. 进阶与自动化
- [Agent 工具集](./features/agent-tools.zh.md) · [后台任务 Jobs & PTY](./features/jobs-pty.zh.md)
- [扩展与子代理](./features/extensions-subagents.zh.md) · [Hooks](./features/hooks.zh.md) · [定时任务](./features/scheduled-tasks.zh.md)
- [路径规则](./features/path-rules.zh.md) · [Notebook](./features/notebook.zh.md)

### 4. 配置、集成与排障
- [模型与认证](./providers/index.zh.md) · [设置与运维](./settings/index.zh.md)
- [OTel 导出](./features/otel-export.zh.md) · [HTTP API 集成](./guide/api-integration.zh.md)
- [常见排障](./guide/troubleshooting.zh.md) · [隐私与数据流](../privacy.zh.md) · [SECURITY.md](../../SECURITY.md)

## 架构速览

```text
Flutter 桌面工作台 (clients/desktop/)
        │  HTTP + SSE (loopback 127.0.0.1 + Bearer token)
        ▼
ruyi-host (host-go/, 唯一宿主) ── EHABI stdio ── ruyi_kernel (kernel/, Blood 0.0.30)
        │
        ├─ SQLite 追加式事件日志 (8 表 / 2 触发器)
        ├─ BlobStore / Shadow-Git / OS 沙箱 (Seatbelt / bwrap)
        └─ LLM SSE 适配器 / LSP / MCP / 后台 Jobs
```

桌面端本身**不保存会话事实**，只负责渲染、输入与审批；所有状态都在 `ruyi-host` 的 SQLite 事件日志中。
