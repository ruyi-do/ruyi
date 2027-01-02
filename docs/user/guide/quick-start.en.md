# Quick Start

Get your first safe, reversible coding session running in three steps.

## 1. Configure a Model Provider

Launch **Ruyi.app**, open **Settings → Provider Keys**, and add a key for:

- **DeepSeek** (official API)
- **Magpie** (local gateway)
- **Anthropic** or any **OpenAI-compatible custom provider**

Keys are stored locally in `~/.ruyi/auth.json` with `0600` permissions and hot-reloaded without restarting the app.

## 2. Pick a Workspace & Mode

Click **Open Workspace** and select a local project directory. Ruyi supports three execution modes:

- **`build`**: Edit files and run tools with Seatbelt sandboxing and fail-closed approval prompts.
- **`plan`**: Explore and propose a plan before making edits.
- **`/dry-run`**: Preview tool calls without modifying files or executing side effects.

## 3. Run, Review, and Roll Back

Ask Ruyi to fix a bug or explain a module. When it edits files:

- Grouped tool calls show step count, duration, and live token/cache metrics.
- Open the **Review** tab in the right inspector to inspect Shadow-Git diffs.
- Revert individual hunks or entire turns cleanly whenever you want to undo a change.

## Keyboard Shortcuts

- `⌘N` — New session
- `⌘O` — Open workspace
- `⌘K` — Command palette & global search
- `⌘Enter` — Send prompt

Next: [Privacy & Data Flow](./privacy.en.md) · [Installation](./installation.en.md)
