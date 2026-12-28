# Ruyi User Guide (M6 Clients & Extensions)

All clients are stateless views over the host HTTP + SSE API (`GET /openapi.json`).

## Quick Start (OpenCode-style CLI)

```sh
# 1. Configure credentials (saved with 0600 permissions)
ruyi auth login deepseek

# 2. Start the local Host daemon (auto-loads providers, auth.json, and ruyi_kernel)
ruyi serve --workspace . --port 8787

# 3. Inspect providers/models or launch TUI / run a headless task
ruyi providers
ruyi models
ruyi tui --url http://127.0.0.1:8787
ruyi run "Explain the failing test" --permission-mode plan --json
```

## Headless CLI (`clients/cli/ruyi.ts`)

- `ruyi` / `ruyi --help` / `ruyi help <command>` / `ruyi --version`
- `ruyi update [--check] [--tag TAG|VERSION] [--json]` (alias: `upgrade`)
- `ruyi auth [list|login|logout]` (`~/.local/share/ruyi/auth.json`, mode `0600`)
- `ruyi serve [--host ADDR] [--port N] [--workspace DIR] [--db PATH] [--model PROVIDER/MODEL] [--token TOKEN] [--kernel BIN]`
- `ruyi providers` / `ruyi models [--provider ID]`
- `ruyi health` / `ruyi status`
- `ruyi tui [--url URL] [--token TOKEN] [--session-id ID] [--mode build|plan]`
- `ruyi run` / `ruyi headless "task" [--url URL] [--token TOKEN] [--session-id ID] [--json] [--permission-mode build|plan] [--approval-policy ask|never] [--delivery steer|queue]`
- `ruyi sessions [--url URL] [--token TOKEN]`
- `ruyi metrics` / `ruyi export --session-id ID [--format json|jsonl|otel]`
- `ruyi jobs` / `job-output` / `job-input` / `job-kill`

## Multi-Provider Configuration (`host/src/provider/registry.ts`)

Supports `provider/model` IDs across built-in OpenAI-compatible providers (`deepseek`, `openai`, `openrouter`, `moonshot`, `dashscope`, `zhipu`, `siliconflow`, `ollama`), merged from `~/.config/ruyi/providers.json` and project `ruyi.json` (with `{env:VAR}` interpolation and `~/.local/share/ruyi/auth.json` fallback).

```json
{
  "model": "deepseek/deepseek-flash",
  "providers": {
    "my-gateway": {
      "name": "Internal Gateway",
      "baseUrl": "https://llm.example.com/v1",
      "env": ["MY_LLM_KEY"],
      "models": {
        "coder-1": { "name": "Coder 1", "contextLimit": 128000, "outputLimit": 16384, "reasoning": true }
      }
    }
  }
}
```

## Go TUI (`clients/tui/`)

Build and run:

```sh
cd clients/tui
go build -o ../../.probe-out/ruyi_tui .
ruyi tui --url http://127.0.0.1:8787 --session-id ses_demo
```

Controls (MVU architecture in pure Go stdlib, no durable state in client):
- `Enter`: send steer prompt (`/queue <text>` queues for next turn boundary)
- `/help`, `/mode build|plan`, `/models`, `/model <provider/model>`
- `/sessions`, `/switch <sessionId>`, `/fork [childId]`, `/compact`, `/interrupt`
- `/jobs`, `/output <jobId>`, `/input <jobId> <text>`, `/kill <jobId>`
- `/rules`, `/unrule <ruleId>`, `/answer <text>`
- `/undo`, `/redo`, `/commit-revert`, `/clear`, `/quit`
- Approval modal: `o` allow once, `a` allow always (shows exact `savedRule` pattern), `r` reject

## Platform Sandbox Notes

- **macOS**: uses Seatbelt (`/usr/bin/sandbox-exec`).
- **Linux**: uses Bubblewrap (`bwrap`). Note that Ubuntu 24.04 Azure CI kernels omit `landlock` (`{"bwrap":true,"landlock":false}`), so CI P0 probes gate Linux on `bwrap` while reporting `landlock` honestly as advisory metadata.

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
