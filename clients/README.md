# Clients

所有客户端均为**无状态视图层**，通过 `host-go` 的 `HTTP + SSE` API 交互；会话事实唯一存储在 `host-go` SQLite `EventStore` 中。

```mermaid
flowchart LR
    NPM["clients/cli/\n@ruyido/ruyi\n(~65 行 Node 薄壳)"] -. "exec" .-> TUI["clients/tui/\nGo 1.24 stdlib\n(ruyi / ruyi-tui)"]
    TUI -->|"HTTP + SSE"| HOST["host-go / ruyi-host\n(Go 1.26, 39 Routes)"]
    WEB["clients/web-ide/\nTS + HTML\n(Browser / IDE)"] -->|"HTTP + SSE"| HOST
```

| 客户端 | 语言 / 依赖 | 产物 | 职责 |
| :--- | :--- | :--- | :--- |
| [`tui/`](./tui) | Go `1.24`（零第三方依赖，纯 stdlib MVU） | `bin/ruyi`、`bin/ruyi-tui` | 唯一 CLI + 终端交互 TUI（18 项测试） |
| [`cli/`](./cli) | Node.js `24`（~65 行薄启动器） | npm `@ruyido/ruyi` | 转发命令至原生 Go `ruyi` 二进制 |
| [`web-ide/`](./web-ide) | TypeScript / HTML | `dist/clients/web-ide/` | 纯 HTTP + SSE 的浏览器与 IDE 适配层 |
