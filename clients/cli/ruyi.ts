#!/usr/bin/env node
import { spawn } from 'node:child_process';
import { accessSync, constants, existsSync, readFileSync, realpathSync } from 'node:fs';
import { dirname, join, delimiter } from 'node:path';
import { fileURLToPath } from 'node:url';
import { runAuthCommand } from './auth.ts';
import { runServeCommand } from './serve.ts';
/**
 * Stateless CLI client over the host HTTP + SSE API (§8.1).
 * Launches the Go TUI (`ruyi tui`) or runs headless tasks, session/metrics
 * queries, and background job controls.
 */

export interface CliArgs {
  command: string;
  subcommand?: string;
  task?: string;
  url: string;
  token?: string;
  sessionId?: string;
  jobId?: string;
  data?: string;
  offset?: number;
  limit?: number;
  json: boolean;
  help: boolean;
  version: boolean;
  permissionMode?: 'build' | 'plan';
  approvalPolicy?: 'ask' | 'never';
  delivery: 'steer' | 'queue';
  format: 'json' | 'jsonl' | 'otel';
  timeoutMs: number;
  check: boolean;
  tag: string;
  provider?: string;
  authAction?: 'list' | 'status' | 'login' | 'logout';
  apiKey?: string;
  host: string;
  port: number;
  dbPath?: string;
  workspaceRoot?: string;
  model?: string;
  kernelBin?: string;
}

const KNOWN_COMMANDS = new Set([
  'help',
  'version',
  'update',
  'upgrade',
  'auth',
  'serve',
  'tui',
  'headless',
  'run',
  'sessions',
  'providers',
  'models',
  'health',
  'status',
  'metrics',
  'export',
  'jobs',
  'job-output',
  'job-input',
  'job-kill',
]);

export interface PackageInfo {
  name: string;
  version: string;
}

export function getPackageInfo(): PackageInfo {
  const here = dirname(fileURLToPath(import.meta.url));
  for (const rel of ['../../package.json', '../../../package.json']) {
    const candidate = join(here, rel);
    try {
      if (existsSync(candidate)) {
        const pkg = JSON.parse(readFileSync(candidate, 'utf8')) as { name?: unknown; version?: unknown };
        const name = typeof pkg.name === 'string' && pkg.name.length > 0 ? pkg.name : '@ruyido/ruyi';
        const version = typeof pkg.version === 'string' && pkg.version.length > 0 ? pkg.version : '0.0.0';
        return { name, version };
      }
    } catch {
      // try next candidate
    }
  }
  return { name: '@ruyido/ruyi', version: '0.0.0' };
}

export function getPackageVersion(): string {
  return getPackageInfo().version;
}

export function compareSemver(a: string, b: string): number {
  const parse = (raw: string): { core: [number, number, number]; pre: string[] } | undefined => {
    const match = /^v?(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.-]+))?(?:\+.*)?$/.exec(raw.trim());
    if (!match) return undefined;
    return {
      core: [Number(match[1]), Number(match[2]), Number(match[3])],
      pre: match[4] ? match[4].split('.') : [],
    };
  };
  const pa = parse(a);
  const pb = parse(b);
  if (!pa || !pb) return a === b ? 0 : -1;
  for (let i = 0; i < 3; i += 1) {
    if (pa.core[i]! !== pb.core[i]!) return pa.core[i]! < pb.core[i]! ? -1 : 1;
  }
  if (pa.pre.length === 0 && pb.pre.length === 0) return 0;
  if (pa.pre.length === 0) return 1;
  if (pb.pre.length === 0) return -1;
  const len = Math.max(pa.pre.length, pb.pre.length);
  for (let i = 0; i < len; i += 1) {
    const xa = pa.pre[i];
    const xb = pb.pre[i];
    if (xa === undefined) return -1;
    if (xb === undefined) return 1;
    if (xa === xb) continue;
    const na = /^\d+$/.test(xa) ? Number(xa) : undefined;
    const nb = /^\d+$/.test(xb) ? Number(xb) : undefined;
    if (na !== undefined && nb !== undefined) return na < nb ? -1 : 1;
    if (na !== undefined) return -1;
    if (nb !== undefined) return 1;
    return xa < xb ? -1 : 1;
  }
  return 0;
}

export type InstallMethod = 'npm' | 'pnpm' | 'bun' | 'source';

export function detectInstallMethod(entryPath: string = fileURLToPath(import.meta.url)): InstallMethod {
  const normalized = entryPath.replace(/\\/g, '/');
  if (!normalized.includes('/node_modules/')) {
    const here = dirname(entryPath);
    for (const rel of ['../..', '../../..']) {
      if (existsSync(join(here, rel, '.git'))) return 'source';
    }
  }
  if (normalized.includes('/.pnpm/') || normalized.includes('/pnpm/global/')) return 'pnpm';
  if (normalized.includes('/.bun/install/global/')) return 'bun';
  return 'npm';
}

export function buildUpdateCommand(
  method: InstallMethod,
  packageName: string,
  targetVersion: string,
): { command: string; args: string[] } {
  const spec = `${packageName}@${targetVersion}`;
  if (method === 'pnpm') return { command: 'pnpm', args: ['add', '-g', spec] };
  if (method === 'bun') return { command: 'bun', args: ['add', '-g', spec] };
  if (method === 'source') return { command: 'git', args: ['pull'] };
  return { command: 'npm', args: ['install', '-g', spec] };
}

function isExecutable(filePath: string): boolean {
  try {
    accessSync(filePath, constants.X_OK);
    return true;
  } catch {
    return false;
  }
}

function findOnPath(binName: string): string | undefined {
  const pathEnv = process.env['PATH'] ?? '';
  for (const dir of pathEnv.split(delimiter)) {
    if (!dir) continue;
    const candidate = join(dir, binName);
    if (isExecutable(candidate)) return candidate;
  }
  return undefined;
}

export interface TuiLaunchSpec {
  command: string;
  args: string[];
  cwd?: string;
  source: 'env' | 'bundled' | 'path' | 'go-run';
}

export function resolveTuiCommand(args: CliArgs, env: NodeJS.ProcessEnv = process.env): TuiLaunchSpec | undefined {
  const tuiArgs: string[] = ['-url', args.url];
  if (args.token) tuiArgs.push('-token', args.token);
  if (args.sessionId) tuiArgs.push('-session', args.sessionId);
  if (args.permissionMode) tuiArgs.push('-mode', args.permissionMode);

  const envBin = env['RUYI_TUI_BIN'];
  if (envBin && isExecutable(envBin)) {
    return { command: envBin, args: tuiArgs, source: 'env' };
  }

  const here = dirname(fileURLToPath(import.meta.url));
  const localCandidates = [
    join(here, 'ruyi-tui'),
    join(here, 'ruyi_tui'),
    join(here, '../../.probe-out/ruyi_tui'),
    join(here, '../../../.probe-out/ruyi_tui'),
    join(here, '../tui/ruyi-tui'),
  ];
  for (const candidate of localCandidates) {
    if (isExecutable(candidate)) {
      return { command: candidate, args: tuiArgs, source: 'bundled' };
    }
  }

  const onPath = findOnPath('ruyi-tui');
  if (onPath) {
    return { command: onPath, args: tuiArgs, source: 'path' };
  }

  const goBin = findOnPath('go');
  if (goBin) {
    for (const rel of ['../tui', '../../clients/tui', '../../../clients/tui']) {
      const tuiDir = join(here, rel);
      if (existsSync(join(tuiDir, 'main.go'))) {
        return { command: goBin, args: ['run', '.', ...tuiArgs], cwd: tuiDir, source: 'go-run' };
      }
    }
  }
  return undefined;
}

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
    '  RUYI_TUI_BIN            Override path to the ruyi-tui binary',
    '',
    'Examples:',
    '  ruyi tui --url http://127.0.0.1:8787',
    '  ruyi run "fix failing test" --permission-mode build --json',
    '  ruyi export --session-id ses_123 --format otel',
    '',
  ].join('\n');
}

function splitFlag(raw: string): { flag: string; inlineValue?: string } {
  const eq = raw.indexOf('=');
  if (raw.startsWith('--') && eq > 2) {
    return { flag: raw.slice(0, eq), inlineValue: raw.slice(eq + 1) };
  }
  return { flag: raw };
}

export function parseCliArgs(argv: readonly string[]): CliArgs {
  const first = argv[0];
  let command = 'help';
  let startIndex = 0;
  let help = false;
  let version = false;
  let subcommand: string | undefined;

  if (first === undefined || first === '-h' || first === '--help') {
    command = 'help';
    help = true;
    startIndex = argv.length;
  } else if (first === '-v' || first === '--version' || first === 'version') {
    command = 'version';
    version = true;
    startIndex = 1;
  } else if (first === 'help') {
    command = 'help';
    help = true;
    subcommand = argv[1];
    startIndex = argv.length;
  } else if (first.startsWith('-')) {
    throw new Error(`unknown flag: ${first}`);
  } else {
    command = first;
    startIndex = 1;
  }

  const result: CliArgs = {
    command,
    ...(subcommand !== undefined ? { subcommand } : {}),
    url: process.env['RUYI_HOST_URL'] ?? 'http://127.0.0.1:8787',
    ...(process.env['RUYI_CLIENT_TOKEN'] ? { token: process.env['RUYI_CLIENT_TOKEN'] } : {}),
    json: false,
    help,
    version,
    delivery: 'steer',
    format: command === 'export' ? 'jsonl' : 'json',
    timeoutMs: 120_000,
    check: false,
    tag: 'latest',
    host: '127.0.0.1',
    port: 8787,
  };
  const positional: string[] = [];
  for (let i = startIndex; i < argv.length; i += 1) {
    const rawArg = argv[i] ?? '';
    const { flag, inlineValue } = splitFlag(rawArg);
    const takeValue = (): string | undefined => {
      if (inlineValue !== undefined) return inlineValue;
      if (i + 1 < argv.length) return argv[++i] as string;
      return undefined;
    };

    if (flag === '-h' || flag === '--help') {
      result.help = true;
    } else if (flag === '-v' || flag === '--version') {
      result.version = true;
    } else if (flag === '--json') {
      result.json = true;
    } else if (flag === '--check') {
      result.check = true;
    } else if (flag === '--tag') {
      const value = takeValue();
      if (!value) throw new Error('--tag requires a value');
      result.tag = value;
    } else if (flag === '--provider') {
      const value = takeValue();
      if (!value) throw new Error('--provider requires a value');
      result.provider = value;
    } else if (flag === '--key') {
      const value = takeValue();
      if (value === undefined) throw new Error('--key requires a value');
      result.apiKey = value;
    } else if (flag === '--host') {
      const value = takeValue();
      if (!value) throw new Error('--host requires a value');
      result.host = value;
    } else if (flag === '--port') {
      const raw = takeValue();
      const port = Number(raw);
      if (raw === undefined || !Number.isInteger(port) || port < 0 || port > 65535) {
        throw new Error(`invalid --port: ${raw ?? ''} (must be 0..65535)`);
      }
      result.port = port;
    } else if (flag === '--db') {
      const value = takeValue();
      if (!value) throw new Error('--db requires a value');
      result.dbPath = value;
    } else if (flag === '--workspace') {
      const value = takeValue();
      if (!value) throw new Error('--workspace requires a value');
      result.workspaceRoot = value;
    } else if (flag === '--model') {
      const value = takeValue();
      if (!value) throw new Error('--model requires a value');
      result.model = value;
    } else if (flag === '--kernel') {
      const value = takeValue();
      if (!value) throw new Error('--kernel requires a value');
      result.kernelBin = value;
    } else if (flag === '--url') {
      const value = takeValue();
      if (!value) throw new Error('--url requires a value');
      result.url = value;
    } else if (flag === '--token') {
      const value = takeValue();
      if (!value) throw new Error('--token requires a value');
      result.token = value;
    } else if (flag === '--session-id' || flag === '--session') {
      const value = takeValue();
      if (!value) throw new Error(`${flag} requires a value`);
      result.sessionId = value;
    } else if (flag === '--job-id') {
      const value = takeValue();
      if (!value) throw new Error('--job-id requires a value');
      result.jobId = value;
    } else if (flag === '--data') {
      const value = takeValue();
      if (value === undefined) throw new Error('--data requires a value');
      result.data = value;
    } else if (flag === '--offset') {
      const raw = takeValue();
      const offset = Number(raw);
      if (raw === undefined || !Number.isInteger(offset) || offset < 0) {
        throw new Error(`invalid --offset: ${raw ?? ''} (must be a non-negative integer)`);
      }
      result.offset = offset;
    } else if (flag === '--limit') {
      const raw = takeValue();
      const limit = Number(raw);
      if (raw === undefined || !Number.isInteger(limit) || limit < 1 || limit > 1_048_576) {
        throw new Error(`invalid --limit: ${raw ?? ''} (must be an integer between 1 and 1048576)`);
      }
      result.limit = limit;
    } else if (flag === '--permission-mode' || flag === '--mode') {
      const value = takeValue();
      if (value !== 'build' && value !== 'plan') throw new Error(`invalid ${flag}: ${value ?? ''}`);
      result.permissionMode = value;
    } else if (flag === '--approval-policy') {
      const value = takeValue();
      if (value !== 'ask' && value !== 'never') throw new Error(`invalid --approval-policy: ${value ?? ''}`);
      result.approvalPolicy = value;
    } else if (flag === '--delivery') {
      const value = takeValue();
      if (value !== 'steer' && value !== 'queue') throw new Error(`invalid --delivery: ${value ?? ''}`);
      result.delivery = value;
    } else if (flag === '--format') {
      const value = takeValue();
      if (value !== 'json' && value !== 'jsonl' && value !== 'otel') throw new Error(`invalid --format: ${value ?? ''}`);
      result.format = value;
    } else if (flag === '--timeout-ms') {
      const raw = takeValue();
      const ms = Number(raw);
      if (raw === undefined || !Number.isInteger(ms) || ms <= 0) {
        throw new Error(`invalid --timeout-ms: ${raw ?? ''} (must be a positive integer)`);
      }
      result.timeoutMs = ms;
    } else if (!rawArg.startsWith('-')) {
      positional.push(rawArg);
    } else {
      throw new Error(`unknown flag: ${rawArg}`);
    }
  }
  if ((command === 'headless' || command === 'run') && positional.length > 0) {
    result.task = positional.join(' ');
  }
  if (command === 'auth') {
    const action = positional[0] ?? 'list';
    if (action !== 'list' && action !== 'status' && action !== 'login' && action !== 'logout') {
      throw new Error(`invalid auth subcommand: ${action} (expected list, login, or logout)`);
    }
    result.authAction = action;
    if (positional[1]) result.provider = positional[1];
  }
  return result;
}

function extractAssistantText(event: Record<string, unknown>): string {
  const data = event['data'];
  if (typeof data !== 'object' || data === null) return '';
  const msg = (data as Record<string, unknown>)['message'];
  if (typeof msg !== 'object' || msg === null) return '';
  const content = (msg as Record<string, unknown>)['content'];
  if (!Array.isArray(content)) return '';
  return content
    .filter((b): b is { type: string; text: string } => typeof b === 'object' && b !== null && (b as Record<string, unknown>)['type'] === 'text' && typeof (b as Record<string, unknown>)['text'] === 'string')
    .map((b) => b.text)
    .join('');
}

async function httpJson(url: string, init?: RequestInit): Promise<unknown> {
  const res = await fetch(url, {
    ...init,
    headers: { 'content-type': 'application/json', ...(init?.headers ?? {}) },
  });
  const text = await res.text();
  if (!res.ok) throw new Error(`HTTP ${res.status}: ${text}`);
  return text.length > 0 ? (JSON.parse(text) as unknown) : {};
}

export async function runHeadless(
  args: CliArgs,
  io: { stdout: (s: string) => void; stderr: (s: string) => void } = {
    stdout: (s) => process.stdout.write(s),
    stderr: (s) => process.stderr.write(s),
  },
): Promise<number> {
  const base = args.url.replace(/\/+$/, '');
  if (!args.task || args.task.trim().length === 0) {
    io.stderr('usage: ruyi headless "task" [--url URL] [--session-id ID] [--json] [--permission-mode build|plan] [--approval-policy ask|never]\n');
    return 2;
  }

  const authHeaders: Record<string, string> = args.token ? { authorization: `Bearer ${args.token}` } : {};
  let sessionId = args.sessionId;
  if (sessionId === undefined) {
    const created = (await httpJson(`${base}/sessions`, { method: 'POST', headers: authHeaders, body: JSON.stringify({}) })) as { sessionId: string };
    sessionId = created.sessionId;
  } else {
    const check = await fetch(`${base}/sessions/${encodeURIComponent(sessionId)}`, { headers: authHeaders });
    if (check.status === 404) {
      await httpJson(`${base}/sessions`, { method: 'POST', headers: authHeaders, body: JSON.stringify({ sessionId }) });
    }
  }

  if (args.permissionMode !== undefined || args.approvalPolicy !== undefined) {
    await httpJson(`${base}/sessions/${encodeURIComponent(sessionId)}/mode`, {
      method: 'POST',
      headers: authHeaders,
      body: JSON.stringify({
        ...(args.permissionMode !== undefined ? { preset: args.permissionMode } : {}),
        ...(args.approvalPolicy !== undefined ? { approval: args.approvalPolicy } : {}),
      }),
    });
  }

  const beforeEvents = (await httpJson(`${base}/sessions/${encodeURIComponent(sessionId)}/events?after=-1`, { headers: authHeaders })) as {
    events: Array<{ seq: number }>;
  };
  const startCursor = beforeEvents.events.length > 0 ? Math.max(...beforeEvents.events.map((e) => e.seq)) : -1;

  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), args.timeoutMs);
  timer.unref?.();

  const streamPromise = (async () => {
    const res = await fetch(`${base}/sessions/${encodeURIComponent(sessionId)}/stream?after=${startCursor}`, {
      signal: controller.signal,
      headers: authHeaders,
    });
    if (!res.ok || !res.body) throw new Error(`SSE stream failed: HTTP ${res.status}`);
    const reader = res.body.getReader();
    const decoder = new TextDecoder();
    let buffer = '';
    let lastAssistant = '';
    while (true) {
      const { value, done } = await reader.read();
      if (done) break;
      buffer += decoder.decode(value, { stream: true }).replace(/\r\n/g, '\n');
      let idx = buffer.indexOf('\n\n');
      while (idx >= 0) {
        const frame = buffer.slice(0, idx);
        buffer = buffer.slice(idx + 2);
        idx = buffer.indexOf('\n\n');
        const dataLine = frame
          .split(/\r?\n/)
          .find((line) => line.startsWith('data:'));
        if (!dataLine) continue;
        const event = JSON.parse(dataLine.slice(5).trim()) as Record<string, unknown>;
        if (args.json) {
          io.stdout(`${JSON.stringify(event)}\n`);
        }
        if (event['type'] === 'assistant/message') {
          const text = extractAssistantText(event);
          if (text.length > 0) lastAssistant = text;
        }
        if (event['type'] === 'turn/end') {
          const reason = (event['data'] as Record<string, unknown> | undefined)?.['reason'];
          controller.abort();
          return { lastAssistant, reason: typeof reason === 'string' ? reason : 'completed' };
        }
      }
    }
    return { lastAssistant, reason: 'eof' };
  })();

  await httpJson(`${base}/sessions/${encodeURIComponent(sessionId)}/prompt`, {
    method: 'POST',
    headers: authHeaders,
    body: JSON.stringify({ text: args.task, delivery: args.delivery }),
  });

  try {
    const outcome = await streamPromise;
    if (!args.json && outcome.lastAssistant.length > 0) {
      io.stdout(`${outcome.lastAssistant}\n`);
    }
    io.stderr(`[ruyi] session=${sessionId} turn/end=${outcome.reason}\n`);
    return outcome.reason === 'completed' ? 0 : 1;
  } catch (error) {
    if (controller.signal.aborted) {
      io.stderr(`[ruyi] session=${sessionId} timed out after ${args.timeoutMs}ms\n`);
      return 124;
    }
    io.stderr(`[ruyi] error: ${(error as Error).message}\n`);
    return 1;
  } finally {
    clearTimeout(timer);
  }
}

export interface UpdateDeps {
  fetchImpl?: typeof fetch;
  stdout?: (s: string) => void;
  stderr?: (s: string) => void;
  packageInfo?: PackageInfo;
  installMethod?: InstallMethod;
  runInstall?: (command: string, args: string[]) => Promise<number>;
}

export async function runUpdate(args: CliArgs, deps: UpdateDeps = {}): Promise<number> {
  const fetchImpl = deps.fetchImpl ?? fetch;
  const stdout = deps.stdout ?? ((s: string) => process.stdout.write(s));
  const stderr = deps.stderr ?? ((s: string) => process.stderr.write(s));
  const pkg = deps.packageInfo ?? getPackageInfo();
  const method = deps.installMethod ?? detectInstallMethod();
  const registryUrl = `https://registry.npmjs.org/${encodeURIComponent(pkg.name)}/${encodeURIComponent(args.tag)}`;

  const res = await fetchImpl(registryUrl, { signal: AbortSignal.timeout(10_000) });
  if (!res.ok) {
    throw new Error(`failed to query npm registry (${res.status}) for ${pkg.name}@${args.tag}`);
  }
  const meta = (await res.json()) as { version?: unknown };
  if (typeof meta.version !== 'string' || meta.version.length === 0) {
    throw new Error(`npm registry returned no version for ${pkg.name}@${args.tag}`);
  }
  const targetVersion = meta.version;
  const cmp = compareSemver(pkg.version, targetVersion);
  const updateAvailable = args.tag === 'latest' ? cmp < 0 : cmp !== 0;
  const cmd = buildUpdateCommand(method, pkg.name, targetVersion);
  const cmdText = `${cmd.command} ${cmd.args.join(' ')}`;

  const emit = (payload: Record<string, unknown>, text: string): void => {
    if (args.json) {
      stdout(`${JSON.stringify(payload, null, 2)}\n`);
    } else {
      stdout(`${text}\n`);
    }
  };

  if (!updateAvailable) {
    emit(
      { packageName: pkg.name, currentVersion: pkg.version, targetVersion, updateAvailable: false, method, updated: false },
      `[ruyi] ${pkg.name} is already up to date (${pkg.version}).`,
    );
    return 0;
  }

  if (args.check) {
    const hint = method === 'source' ? 'git pull && pnpm install --frozen-lockfile && pnpm build' : cmdText;
    emit(
      { packageName: pkg.name, currentVersion: pkg.version, targetVersion, updateAvailable: true, method, command: hint, updated: false },
      `[ruyi] update available: ${pkg.version} -> ${targetVersion}\nRun: ${hint}`,
    );
    return 0;
  }

  if (method === 'source') {
    stderr(
      `[ruyi] running from a source checkout (${pkg.version} -> ${targetVersion} available).\n` +
        'Update manually with: git pull && pnpm install --frozen-lockfile && pnpm build\n',
    );
    return 1;
  }

  const runInstall =
    deps.runInstall ??
    ((command: string, cmdArgs: string[]) =>
      new Promise<number>((resolve, reject) => {
        const child = spawn(command, cmdArgs, { stdio: 'inherit', env: process.env });
        child.once('error', (error) => reject(error));
        child.once('exit', (code, signal) => resolve(typeof code === 'number' ? code : signal ? 128 : 1));
      }));

  if (!args.json) {
    stdout(`[ruyi] updating ${pkg.name}: ${pkg.version} -> ${targetVersion} (${cmdText})\n`);
  }
  const code = await runInstall(cmd.command, cmd.args);
  if (code !== 0) {
    stderr(`[ruyi] update failed with exit code ${code}\n`);
    return code;
  }
  emit(
    { packageName: pkg.name, currentVersion: pkg.version, targetVersion, updateAvailable: true, method, command: cmdText, updated: true },
    `[ruyi] updated ${pkg.name} to ${targetVersion}.`,
  );
  return 0;
}

async function runTui(args: CliArgs): Promise<number> {
  const spec = resolveTuiCommand(args);
  if (!spec) {
    process.stderr.write(
      '[ruyi] ruyi-tui binary not found.\n' +
        'Build it from the repo:   cd clients/tui && go build -o ruyi-tui .\n' +
        'Or point to it directly:  RUYI_TUI_BIN=/path/to/ruyi-tui ruyi tui\n' +
        'Or download a bundle:     https://github.com/ruyi-do/ruyi/releases\n',
    );
    return 127;
  }
  return new Promise<number>((resolve, reject) => {
    const child = spawn(spec.command, spec.args, {
      stdio: 'inherit',
      ...(spec.cwd !== undefined ? { cwd: spec.cwd } : {}),
      env: process.env,
    });
    child.once('error', (error) => reject(error));
    child.once('exit', (code, signal) => {
      if (typeof code === 'number') {
        resolve(code);
      } else {
        resolve(signal ? 128 : 1);
      }
    });
  });
}

async function main(): Promise<void> {
  const args = parseCliArgs(process.argv.slice(2));
  if (args.version && !args.help) {
    process.stdout.write(`${getPackageVersion()}\n`);
    return;
  }
  if (args.help) {
    const topic = args.command === 'help' ? args.subcommand : args.command;
    process.stdout.write(formatHelp(topic));
    return;
  }
  if (!KNOWN_COMMANDS.has(args.command)) {
    process.stderr.write(`[ruyi] unknown command: ${args.command}\nRun "ruyi --help" for usage.\n`);
    process.exitCode = 2;
    return;
  }
  const base = args.url.replace(/\/+$/, '');
  const authHeaders: Record<string, string> = args.token ? { authorization: `Bearer ${args.token}` } : {};
  if (args.command === 'auth') {
    process.exitCode = await runAuthCommand({
      action: args.authAction ?? 'list',
      ...(args.provider !== undefined ? { providerId: args.provider } : {}),
      ...(args.apiKey !== undefined ? { key: args.apiKey } : {}),
      json: args.json,
    });
    return;
  }
  if (args.command === 'serve') {
    process.exitCode = await runServeCommand({
      host: args.host,
      port: args.port,
      ...(args.dbPath !== undefined ? { dbPath: args.dbPath } : {}),
      ...(args.workspaceRoot !== undefined ? { workspaceRoot: args.workspaceRoot } : {}),
      ...(args.token !== undefined ? { token: args.token } : {}),
      ...(args.model !== undefined ? { model: args.model } : {}),
      ...(args.kernelBin !== undefined ? { kernelBin: args.kernelBin } : {}),
    });
    return;
  }
  if (args.command === 'update' || args.command === 'upgrade') {
    process.exitCode = await runUpdate(args);
    return;
  }
  if (args.command === 'tui') {
    process.exitCode = await runTui(args);
    return;
  }
  if (args.command === 'headless' || args.command === 'run') {
    process.exitCode = await runHeadless(args);
    return;
  }
  if (args.command === 'health' || args.command === 'status') {
    const data = await httpJson(`${base}/health`, { headers: authHeaders });
    process.stdout.write(`${JSON.stringify(data, null, 2)}\n`);
    return;
  }
  if (args.command === 'sessions') {
    const data = await httpJson(`${base}/sessions`, { headers: authHeaders });
    process.stdout.write(`${JSON.stringify(data, null, 2)}\n`);
    return;
  }
  if (args.command === 'providers') {
    const data = (await httpJson(`${base}/providers`, { headers: authHeaders })) as {
      defaultModel?: string;
      providers?: Array<{ id: string; name: string; configured: boolean; authSource: string; baseUrl: string; modelCount: number }>;
    };
    if (args.json) {
      process.stdout.write(`${JSON.stringify(data, null, 2)}\n`);
      return;
    }
    process.stdout.write(`default: ${data.defaultModel ?? ''}\n`);
    for (const p of data.providers ?? []) {
      const status = p.configured ? `ready (${p.authSource})` : 'missing key';
      process.stdout.write(`  ${p.id.padEnd(14)} ${status.padEnd(18)} models=${String(p.modelCount).padEnd(3)} ${p.baseUrl}\n`);
    }
    return;
  }
  if (args.command === 'models') {
    const qs = args.provider ? `?provider=${encodeURIComponent(args.provider)}` : '';
    const data = (await httpJson(`${base}/models${qs}`, { headers: authHeaders })) as {
      defaultModel?: string;
      models?: Array<{ id: string; configured: boolean; contextLimit: number; reasoning: boolean; toolCall: boolean }>;
    };
    if (args.json) {
      process.stdout.write(`${JSON.stringify(data, null, 2)}\n`);
      return;
    }
    process.stdout.write(`default: ${data.defaultModel ?? ''}\n`);
    for (const m of data.models ?? []) {
      const flags = [m.configured ? 'ready' : 'no-key', m.reasoning ? 'reasoning' : '', m.toolCall ? 'tools' : '']
        .filter(Boolean)
        .join(',');
      process.stdout.write(`  ${m.id.padEnd(36)} ctx=${String(m.contextLimit).padEnd(9)} [${flags}]\n`);
    }
    return;
  }
  if (args.command === 'metrics' || args.command === 'export') {
    if (!args.sessionId) throw new Error('--session-id is required');
    const path =
      args.format === 'jsonl'
        ? `/sessions/${encodeURIComponent(args.sessionId)}/export/jsonl`
        : args.format === 'otel'
          ? `/sessions/${encodeURIComponent(args.sessionId)}/export/otel`
          : `/sessions/${encodeURIComponent(args.sessionId)}/metrics`;
    const res = await fetch(`${base}${path}`, { headers: authHeaders });
    if (!res.ok) throw new Error(`HTTP ${res.status}: ${await res.text()}`);
    process.stdout.write(`${await res.text()}\n`);
    return;
  }
  if (args.command === 'jobs') {
    if (!args.sessionId) throw new Error('--session-id is required');
    const data = await httpJson(`${base}/sessions/${encodeURIComponent(args.sessionId)}/jobs`, { headers: authHeaders });
    process.stdout.write(`${JSON.stringify(data, null, 2)}\n`);
    return;
  }
  if (args.command === 'job-output') {
    if (!args.sessionId) throw new Error('--session-id is required');
    if (!args.jobId) throw new Error('--job-id is required');
    const qs = new URLSearchParams();
    if (args.offset !== undefined) qs.set('offset', String(args.offset));
    if (args.limit !== undefined) qs.set('limit', String(args.limit));
    const query = qs.toString();
    const path = `/sessions/${encodeURIComponent(args.sessionId)}/jobs/${encodeURIComponent(args.jobId)}/output${query ? `?${query}` : ''}`;
    const data = (await httpJson(`${base}${path}`, { headers: authHeaders })) as { content?: string };
    process.stdout.write(args.json ? `${JSON.stringify(data, null, 2)}\n` : `${data.content ?? ''}`);
    return;
  }
  if (args.command === 'job-input') {
    if (!args.sessionId) throw new Error('--session-id is required');
    if (!args.jobId) throw new Error('--job-id is required');
    if (args.data === undefined) throw new Error('--data is required');
    const data = await httpJson(
      `${base}/sessions/${encodeURIComponent(args.sessionId)}/jobs/${encodeURIComponent(args.jobId)}/input`,
      { method: 'POST', headers: authHeaders, body: JSON.stringify({ data: args.data }) },
    );
    process.stdout.write(`${JSON.stringify(data, null, 2)}\n`);
    return;
  }
  if (args.command === 'job-kill') {
    if (!args.sessionId) throw new Error('--session-id is required');
    if (!args.jobId) throw new Error('--job-id is required');
    const data = await httpJson(
      `${base}/sessions/${encodeURIComponent(args.sessionId)}/jobs/${encodeURIComponent(args.jobId)}/kill`,
      { method: 'POST', headers: authHeaders },
    );
    process.stdout.write(`${JSON.stringify(data, null, 2)}\n`);
    return;
  }
  process.stdout.write(formatHelp());
}

function isMainModule(): boolean {
  const entry = process.argv[1];
  if (!entry) return false;
  try {
    return fileURLToPath(import.meta.url) === realpathSync(entry);
  } catch {
    return false;
  }
}

if (isMainModule()) {
  main().catch((error: unknown) => {
    process.stderr.write(`[ruyi] ${(error as Error).message}\n`);
    process.exitCode = 1;
  });
}
