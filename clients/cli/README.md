# CLI client

Implemented in [`ruyi.ts`](./ruyi.ts). Zero-dependency Node 24 CLI over the host HTTP + SSE API, plus a launcher for the Go TUI client (`clients/tui`).

- `ruyi` / `ruyi --help` / `ruyi help <command>` / `ruyi --version`
- `ruyi update [--check] [--tag TAG|VERSION] [--json]` (alias: `ruyi upgrade`)
- `ruyi tui [--url URL] [--token TOKEN] [--session-id ID] [--mode build|plan]`
- `ruyi run "task" [...]` (alias for `ruyi headless "task" [...]`)
- `ruyi health` / `ruyi status [--url URL] [--token TOKEN]`
- `ruyi sessions [--url URL] [--token TOKEN]`
- `ruyi metrics --session-id ID [--format json|jsonl|otel] [--url URL] [--token TOKEN]`
- `ruyi export --session-id ID [--format json|jsonl|otel] [--url URL] [--token TOKEN]` (default: `jsonl`)
- `ruyi jobs` / `job-output` / `job-input` / `job-kill`

Environment defaults: `RUYI_HOST_URL`, `RUYI_CLIENT_TOKEN`, `RUYI_TUI_BIN`.
