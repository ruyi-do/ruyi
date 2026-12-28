import { getPackageVersion } from './update.ts';

export function formatHelp(topic?: string, version = getPackageVersion()): string {
  const normalized =
    topic === 'run'
      ? 'headless'
      : topic === 'status'
        ? 'health'
        : topic === 'upgrade'
          ? 'update'
          : topic;
  if (normalized === 'auth') {
    return [
      'ruyi auth - Manage provider API keys in ~/.local/share/ruyi/auth.json (0600)',
      '',
      'Usage:',
      '  ruyi auth list [--json]',
      '  ruyi auth login <provider> [--key KEY] [--json]',
      '  ruyi auth logout <provider> [--json]',
      '',
      'Environment:',
      '  RUYI_AUTH_FILE              Override path to auth.json',
      '',
    ].join('\n');
  }
  if (normalized === 'serve') {
    return [
      'ruyi serve - Start the local Ruyi Host HTTP + SSE server',
      '',
      'Usage:',
      '  ruyi serve [options]',
      '',
      'Options:',
      '  --host ADDR                 Bind address (default: 127.0.0.1)',
      '  --port N                    Port number (default: 8787)',
      '  --workspace DIR             Default workspace root (default: cwd)',
      '  --db PATH                   SQLite event store path (or :memory:)',
      '  --model PROVIDER/MODEL      Default model (e.g. deepseek/deepseek-flash)',
      '  --token TOKEN               Require Bearer client token',
      '  --kernel BIN                Path to ruyi_kernel binary',
      '  -h, --help                  Show this help message',
      '',
    ].join('\n');
  }
  if (normalized === 'update') {
    return [
      'ruyi update (alias: upgrade) - Check for and install CLI updates from npm',
      '',
      'Usage:',
      '  ruyi update [options]',
      '',
      'Options:',
      '  --check                     Check only; do not install',
      '  --tag TAG_OR_VERSION        Target npm dist-tag or version (default: latest)',
      '  --json                      Print structured JSON output',
      '  -h, --help                  Show this help message',
      '',
      'Examples:',
      '  ruyi update --check',
      '  ruyi update',
      '  ruyi update --tag 0.2.0',
      '',
    ].join('\n');
  }
  if (normalized === 'tui') {
    return [
      'ruyi tui - Launch the interactive terminal UI',
      '',
      'Usage:',
      '  ruyi tui [options]',
      '',
      'Options:',
      '  --url URL                   Host HTTP URL (default: $RUYI_HOST_URL or http://127.0.0.1:8787)',
      '  --token TOKEN               Bearer client token (default: $RUYI_CLIENT_TOKEN)',
      '  --session-id ID             Attach to an existing session (empty creates a new session)',
      '  --mode, --permission-mode   Initial preset: build | plan',
      '  -h, --help                  Show this help message',
      '',
      'TUI Controls:',
      '  Enter / Ctrl+X Enter        Send prompt (steer / queue)',
      '  Ctrl+P / /mode              Toggle build | plan preset',
      '  /models / /model <id>       List or switch session model route',
      '  Ctrl+J / /jobs              Toggle background jobs panel (/kill <jobId>)',
      '  Ctrl+R / /rules             Toggle saved permission rules',
      '  Ctrl+Z / Ctrl+Y             Undo / redo staged revert',
      '  /answer <text>              Answer a pending question',
      '  o / a / r                   Approve once / always save rule / reject',
      '',
      'Binary lookup order:',
      '  1. $RUYI_TUI_BIN  2. bundled ruyi-tui / .probe-out/ruyi_tui  3. ruyi-tui in PATH  4. go run in clients/tui',
      '',
      'Example:',
      '  ruyi tui --url http://127.0.0.1:8787 --mode plan',
      '',
    ].join('\n');
  }
  if (normalized === 'headless') {
    return [
      'ruyi headless (alias: run) - Run a task non-interactively over HTTP + SSE',
      '',
      'Usage:',
      '  ruyi run "task" [options]',
      '  ruyi headless "task" [options]',
      '',
      'Options:',
      '  --session-id ID             Reuse or create a specific session ID',
      '  --permission-mode MODE      build | plan',
      '  --approval-policy POLICY    ask | never',
      '  --delivery MODE             steer | queue (default: steer)',
      '  --json                      Stream raw SSE events as NDJSON',
      '  --timeout-ms N              Stream timeout in milliseconds (default: 120000)',
      '  --url URL                   Host HTTP URL',
      '  --token TOKEN               Bearer client token',
      '  -h, --help                  Show this help message',
      '',
      'Example:',
      '  ruyi run "summarize repo layout" --permission-mode plan --json',
      '',
    ].join('\n');
  }
  if (normalized === 'metrics' || normalized === 'export') {
    return [
      'ruyi metrics / export - Inspect or export session metrics and traces',
      '',
      'Usage:',
      '  ruyi metrics --session-id ID [--format json|jsonl|otel] [options]',
      '  ruyi export --session-id ID [--format json|jsonl|otel] [options]',
      '',
      'Options:',
      '  --session-id ID             Target session ID (required)',
      '  --format FORMAT             json | jsonl | otel (default: json for metrics, jsonl for export)',
      '  --url URL                   Host HTTP URL',
      '  --token TOKEN               Bearer client token',
      '  -h, --help                  Show this help message',
      '',
    ].join('\n');
  }
  if (normalized === 'jobs' || normalized === 'job-output' || normalized === 'job-input' || normalized === 'job-kill') {
    return [
      'ruyi job commands - Inspect and control background shell/PTY jobs',
      '',
      'Usage:',
      '  ruyi jobs --session-id ID [--url URL] [--token TOKEN]',
      '  ruyi job-output --session-id ID --job-id JID [--offset N] [--limit N] [--json]',
      '  ruyi job-input --session-id ID --job-id JID --data TEXT',
      '  ruyi job-kill --session-id ID --job-id JID',
      '',
    ].join('\n');
  }
  return [
    `ruyi ${version} - Event-sourced coding agent CLI`,
    '',
    'Usage:',
    '  ruyi <command> [options]',
    '',
    'Commands:',
    '  serve                   Start the local Ruyi Host HTTP + SSE server',
    '  auth [list|login|logout] Manage provider API keys (0600 auth.json)',
    '  tui                     Launch the interactive terminal UI (Go client)',
    '  run, headless "task"    Run a task non-interactively over HTTP + SSE',
    '  sessions                List sessions on the host',
    '  providers               List configured model providers and auth status',
    '  models                  List available provider/model entries (--provider ID)',
    '  health, status          Check host connectivity and health',
    '  metrics                 Fetch session metrics (json | jsonl | otel)',
    '  export                  Export session metrics/traces (default: jsonl)',
    '  jobs                    List background shell/PTY jobs for a session',
    '  job-output              Read live or persisted output bytes from a job',
    '  job-input               Send stdin text to an interactive PTY job',
    '  job-kill                Terminate a running background job',
    '  help [command]          Show help for a command',
    '  update, upgrade         Check for and install CLI updates from npm',
    '  version                 Print CLI version',
    '',
    'Global options:',
    '  --url URL               Host HTTP URL (default: $RUYI_HOST_URL or http://127.0.0.1:8787)',
    '  --token TOKEN           Bearer client token (default: $RUYI_CLIENT_TOKEN)',
    '  -h, --help              Show help message',
    '  -v, --version           Print CLI version',
    '',
    'Environment:',
    '  RUYI_HOST_URL           Default host HTTP URL',
    '  RUYI_CLIENT_TOKEN       Default Bearer token for authenticated hosts',
    '  RUYI_AUTH_FILE          Override path to auth.json',
    '  RUYI_TUI_BIN            Override path to the ruyi-tui binary',
    '',
    'Examples:',
    '  ruyi auth login deepseek && ruyi serve',
    '  ruyi tui --url http://127.0.0.1:8787',
    '  ruyi run "fix failing test" --permission-mode build --json',
    '  ruyi export --session-id ses_123 --format otel',
    '',
  ].join('\n');
}
