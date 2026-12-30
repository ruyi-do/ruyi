# Ruyi（如意）用户文档

对应版本：`v0.5.1`。`clients/desktop/`（Flutter macOS 工作台）是 Ruyi 的**唯一官方客户端**；旧的 TUI、命令行 `ruyi`、npm 启动器与 Web/IDE 客户端已按 [ADR 0005](../adr/0005-desktop-only-client-consolidation.md) 移除。无头自动化请直接调用 `ruyi-host` 的 HTTP + SSE API（`GET /openapi.json`）。

## 阅读路径

- **初次使用**：先看[安装与运行](./guide/installation.zh.md)，再跟着[快速开始](./guide/quick-start.zh.md)完成第一个会话任务。
- **配置模型**：查看[模型与认证](./providers/index.zh.md)配置 API Key 或环境变量。
- **日常操作**：按功能查阅[工作区与会话](./features/workspace-sessions.zh.md)、[审批、模式与沙箱](./features/approvals-sandbox.zh.md)、[Diff 与 Revert](./features/diff-revert.zh.md)、[后台任务 Jobs & PTY](./features/jobs-pty.zh.md)、[扩展与子代理（配置校验预览）](./features/extensions-subagents.zh.md)。
- **设置与排障**：查看[设置与运维](./settings/index.zh.md)与[常见排障](./guide/troubleshooting.zh.md)。
- **隐私与安全**：查看[隐私与数据流](../privacy.zh.md)与 [SECURITY.md](../../SECURITY.md)。

## 架构速览

```text
Flutter 桌面工作台 (clients/desktop/)
        │  HTTP + SSE (loopback 127.0.0.1 + Bearer token)
        ▼
ruyi-host (host-go/, 唯一宿主) ── EHABI stdio ── ruyi_kernel (kernel/, Blood)
        │
        ├─ SQLite 追加式事件日志 (8 表 / 2 触发器)
        ├─ BlobStore / Shadow-Git / OS 沙箱 (Seatbelt / bwrap)
        └─ LLM SSE 适配器 / LSP / MCP / 后台 Jobs
```

桌面端本身**不保存会话事实**，只负责渲染、输入与审批；所有状态都在 `ruyi-host` 的 SQLite 事件日志中。
