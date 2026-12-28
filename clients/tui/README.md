# TUI client

Implemented as a zero-dependency Go MVU (Elm/Bubbletea-style Model-Update-View) client (`client.go`, `model.go`, `main.go`, `model_test.go`) connecting to the host over localhost HTTP + SSE. Owns no session state.

## Usage
- `ruyi tui [--url URL] [--token TOKEN] [--session-id ID] [--mode build|plan]` (or run `ruyi-tui -h`)
- Environment defaults: `RUYI_HOST_URL`, `RUYI_CLIENT_TOKEN`

## Interactive commands
- `/help` — toggle inline command reference
- `/mode build|plan` — switch or toggle permission preset
- `/queue <text>` — queue prompt for the next turn boundary (plain text steers immediately)
- `/sessions` / `/switch <sessionId>` / `/fork [childId]` — manage and switch sessions
- `/compact` / `/interrupt` — compact context or cancel pending admitted inputs
- `/jobs` / `/output <jobId>` / `/input <jobId> <text>` / `/kill <jobId>` — inspect and control background shell/PTY jobs
- `/rules` / `/unrule <ruleId>` — view or remove saved permission rules
- `/answer <text>` — respond to a pending question
- `/undo` / `/redo` / `/commit-revert` — stage, cancel, or commit snapshot reverts
- `/clear` / `/quit` — clear local viewport or exit

Note: uses Go stdlib (no third-party `charmbracelet/bubbletea` dependency fetch required for offline builds). Verified with `go test -v ./...`, `go vet ./...`, and `go build`.
