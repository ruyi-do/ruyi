# CLI client

Modular zero-dependency Node 24 CLI (`ruyi.ts`, `help.ts`, `update.ts`, `auth.ts`, `serve.ts`) over the host HTTP + SSE API, plus a launcher for the Go TUI client (`clients/tui`).

- `ruyi` / `ruyi --help` / `ruyi help <command>` / `ruyi --version`
- `ruyi auth [list|login|logout]` — manage API keys in `~/.local/share/ruyi/auth.json` (`0600`)
- `ruyi serve [--host ADDR] [--port N] [--workspace DIR] [--db PATH] [--model PROVIDER/MODEL] [--token TOKEN] [--kernel BIN]`
- `ruyi providers` / `ruyi models [--provider ID]`
- `ruyi update [--check] [--tag TAG|VERSION] [--json]` (alias: `ruyi upgrade`)
- `ruyi tui [--url URL] [--token TOKEN] [--session-id ID] [--mode build|plan]`
- `ruyi run "task" [...]` (alias for `ruyi headless "task" [...]`)
- `ruyi health` / `ruyi status [--url URL] [--token TOKEN]`
- `ruyi sessions [--url URL] [--token TOKEN]`
- `ruyi metrics --session-id ID [--format json|jsonl|otel] [--url URL] [--token TOKEN]`
- `ruyi export --session-id ID [--format json|jsonl|otel] [--url URL] [--token TOKEN]` (default: `jsonl`)
- `ruyi jobs` / `job-output` / `job-input` / `job-kill`

Environment defaults: `RUYI_HOST_URL`, `RUYI_CLIENT_TOKEN`, `RUYI_AUTH_FILE`, `RUYI_TUI_BIN`.
