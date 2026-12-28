# CLI Launcher (`clients/cli/`)

`@ruyido/ruyi` npm 包的轻量启动薄壳（`ruyi.ts`），无重复命令实现、无 `host/` 依赖。启动时按以下优先级查找并透传参数给原生 Go `ruyi` 二进制：

1. `RUYI_BIN` / `RUYI_TUI_BIN` 环境变量
2. 包内 `bin/ruyi` 或仓库 `.probe-out/ruyi`
3. `PATH` 中的 `ruyi`

完整 CLI / TUI 命令见 [`clients/tui/README.md`](../tui/README.md)。
