# Privacy & Data Flow

Ruyi is designed to keep session history and credentials local on your Mac.

## What Stays Local

- **Session event log**: Stored in an append-only SQLite database managed by `ruyi-host` on loopback (`127.0.0.1`) with Bearer authentication.
- **API keys**: Stored in `~/.ruyi/auth.json` with restrictive `0600` file permissions. The desktop UI never embeds provider secrets in session logs or exports.
- **Snapshots & blobs**: Shadow-Git snapshots and spilled tool outputs stay under your local Ruyi data directory.

## What Leaves Your Machine

Only requests you explicitly trigger:

- **Model API calls**: Prompts and tool results are sent directly to the provider endpoint you configure (e.g., DeepSeek, Anthropic, OpenAI-compatible, or a local gateway such as Magpie).
- **Optional web/MCP tools**: Disabled or gated behind explicit approval and capability tokens.
- **Optional OTel export**: Only active if you configure an exporter endpoint.

## Hard Sandbox Protections

- Shell commands run inside macOS Seatbelt isolation.
- Sensitive directories (`.git`, `.ssh`, `.aws`, `.gnupg`, `.kube`) are hard-denied by default.
- High-risk operations require fail-closed approval.

For security reporting and full policy details, see [SECURITY.md](../../../SECURITY.md) and the full [zh-CN privacy guide](../../privacy.zh.md).
