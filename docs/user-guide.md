# Ruyi User Guide (M6 Clients & Extensions)

All clients are stateless views over the host HTTP + SSE API (`GET /openapi.json`).

## Headless CLI (`clients/cli/ruyi.ts`)

```sh
node clients/cli/ruyi.ts headless "Explain the failing test" \
  --url http://127.0.0.1:8787 \
  --session-id ses_demo \
  --permission-mode build \
  --approval-policy ask \
  --json
```

Other subcommands:

- `node clients/cli/ruyi.ts sessions --url http://127.0.0.1:8787`
- `node clients/cli/ruyi.ts metrics --session-id ses_demo --format json|jsonl|otel`

## Go TUI (`clients/tui/`)

Build and run:

```sh
cd clients/tui
go build -o ../../.probe-out/ruyi_tui .
../../.probe-out/ruyi_tui -url http://127.0.0.1:8787 -session ses_demo
```

Controls (MVU architecture in pure Go stdlib, no durable state in client):
- `Enter`: send steer prompt (`/queue <text>` in line mode queues)
- `Ctrl+X Enter`: queue prompt
- `Ctrl+P` / `/mode`: toggle `build` / `plan`
- `Ctrl+Z` / `/undo`: stage revert to latest pre-step snapshot
- `Ctrl+Y` / `/redo`: cancel staged revert (redo)
- `Ctrl+R` / `/rules`: toggle saved permission rules
- Approval modal: `o` allow once, `a` allow always (shows exact `savedRule` pattern), `r` reject

## Web / IDE Adapter (`clients/web-ide/`)

- `clients/web-ide/client.ts`: typed HTTP + SSE SDK (`RuyiWebIdeClient`) for browser, VS Code, or JetBrains integrations.
- `clients/web-ide/index.html`: standalone local web view supporting SSE reconnect (`?after=`), steer/queue, mode switching, undo/redo, and status bar metrics.

## MCP Client (`host/src/mcp/client.ts`)

- Supports `stdio` and Streamable HTTP transports.
- User config defines servers (`trusted: true` required before connecting); project config may only enable/disable existing servers and cannot add untrusted servers.
- Tool names map to `<server>_<tool>` with permission resource `*` and default effect `ask`.
- Stdio processes receive an allowlisted environment, 60s default timeout, process-group kill on cancel/timeout, and return `MCP_UNAVAILABLE` (`transient`) on disconnect.
- Tool list changes emit `changeReason: 'tools'` / `startsSeries: true` so the kernel starts a new request series.

## Policy-Layer Extensions (`host/src/extensions/`)

Allowed declarative extensions:
- Prompt sections (ordered, optional condition flags)
- Compaction strategy/threshold config
- Skill packs (Markdown instructions via `skill` lookup)
- Presets (tool subset + rules; bare `shell *` allow is rejected)
- Subagent specs (used with `POST /sessions/:id/fork` writing `session/end-seed`)
- Declared host tool plugins (`{name, parameters, requiredEffects, permissionAction, sandboxProfile}`)

Forbidden overrides (always rejected and logged in `registry.rejections`): replacing `AgentLoop`, altering the effect vocabulary, mutating the event log, disabling guards/anti-loop/sandbox, fail-open approvals, relaxing path confinement, or registering custom projections.

Guarded optional tools:
- `applyWorkspacePatch` (`patch.ts`): disabled unless `patchEnabled: true` (adapter capability gate); workspace-confined and all-or-nothing.
- `validateAttachment` (`attachments.ts`): image/PDF attachments disabled unless explicitly enabled by adapter capability flags.

## Observability (`host/src/obs/metrics.ts`)

- `GET /sessions/:id/metrics`: latency P50/P95, queue wait, cache hit rate & cold-start breakdown, pinned price-table cost, quality counts.
- `GET /sessions/:id/export/jsonl`: structured JSONL export (session, turn, step rows).
- `GET /sessions/:id/export/otel`: OTLP/JSON traces with `turn.{id}` and `turn.{id}.step.{n}` spans.
