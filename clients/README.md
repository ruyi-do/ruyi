# Clients

所有客户端均为**无状态视图层**，通过宿主 `HTTP + SSE` API 交互；会话事实唯一存储在宿主 SQLite `EventStore` 中。

```mermaid
flowchart LR
    TUI["clients/tui/\nGo 1.24 stdlib\n(ruyi / ruyi-tui)"] -->|"HTTP + SSE"| HOST["Host API\n(ruyi-host / Node 24)"]
    CLI["clients/cli/\nNode 24 TS\n(@ruyido/ruyi)"] -->|"HTTP + SSE"| HOST
    WEB["clients/web-ide/\nTS + HTML\n(Browser / IDE)"] -->|"HTTP + SSE"| HOST
```

| 客户端 | 语言 / 依赖 | 产物 | 职责 | 状态 |
| :--- | :--- | :--- | :--- | :---: |
| [`tui/`](./tui) | Go `1.24`（零第三方依赖，纯 stdlib MVU） | `bin/ruyi`、`bin/ruyi-tui` | 统一单二进制 CLI + 终端交互 TUI | 已实现（15 项测试） |
| [`cli/`](./cli) | Node.js `24` / TypeScript | npm `@ruyido/ruyi` | Headless CLI、`auth`、`serve`、`update`、TUI 启动器 | 已实现 |
| [`web-ide/`](./web-ide) | TypeScript / HTML | `dist/clients/web-ide/` | 纯 HTTP + SSE 的浏览器与 IDE 适配层 | 已实现 |

> 架构守护规则：`tests/invariants/architecture.test.ts`（Rule A1）确保 `clients/web-ide/` 绝不直接导入 `host/src/`，`clients/cli/` 仅允许 `serve.ts` 与 `auth.ts` 两个启动文件引用 `host/src/`。
