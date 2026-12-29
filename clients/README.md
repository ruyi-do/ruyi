# Clients

`clients/` 目前只保留一个官方客户端：**Flutter macOS 桌面工作台** [`desktop/`](./desktop)。

- 所有会话事实仍唯一存储在 `host-go/` 的 append-only SQLite `EventStore` 中；桌面端是**无状态视图层**，只通过 loopback `HTTP + SSE` 与 `ruyi-host` 交互。
- 桌面端负责管理 `ruyi-host` / `ruyi_kernel` 生命周期（也支持附着已运行宿主）、模型凭证 UI（`~/.local/share/ruyi/auth.json`，`0600`）、流式时间线、审批/提问、Shadow-Git Diff 与 Revert、PTY 后台任务与 Metrics 面板。
- 旧的 `clients/tui/`（Go CLI+TUI）、`clients/cli/`（npm 薄启动器）与 `clients/web-ide/` 已按 [ADR 0005](../docs/adr/0005-desktop-only-client-consolidation.md) 退役并移除；架构守护 `A7` 防止其重新引入。

详细架构与路线见 [Desktop 端产品与技术路线图](../docs/desktop-roadmap.md) 与 [ADR 0004](../docs/adr/0004-flutter-macos-desktop-client.md)。
