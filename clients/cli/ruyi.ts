#!/usr/bin/env node
import { realpathSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
/**
 * Stateless headless CLI client over the host HTTP + SSE API (§8.1).
 * Usage:
 *   node clients/cli/ruyi.ts headless "task" [--url http://127.0.0.1:8787] [--json] [--session-id ID] [--permission-mode build|plan] [--approval-policy ask|never]
 *   node clients/cli/ruyi.ts sessions [--url ...] [--token TOKEN]
 *   node clients/cli/ruyi.ts metrics --session-id ID [--format json|jsonl|otel] [--url ...] [--token TOKEN]
 *   node clients/cli/ruyi.ts jobs --session-id ID [--url ...] [--token TOKEN]
 *   node clients/cli/ruyi.ts job-output --session-id ID --job-id JID [--offset N] [--limit N] [--url ...] [--token TOKEN]
 *   node clients/cli/ruyi.ts job-input --session-id ID --job-id JID --data TEXT [--url ...] [--token TOKEN]
 *   node clients/cli/ruyi.ts job-kill --session-id ID --job-id JID [--url ...] [--token TOKEN]
 */

export interface CliArgs {
  command: string;
  task?: string;
  url: string;
  token?: string;
  sessionId?: string;
  jobId?: string;
  data?: string;
  offset?: number;
  limit?: number;
  json: boolean;
  permissionMode?: 'build' | 'plan';
  approvalPolicy?: 'ask' | 'never';
  delivery: 'steer' | 'queue';
  format: 'json' | 'jsonl' | 'otel';
  timeoutMs: number;
}

export function parseCliArgs(argv: readonly string[]): CliArgs {
  const command = argv[0] ?? 'help';
  const result: CliArgs = {
    command,
    url: process.env['RUYI_HOST_URL'] ?? 'http://127.0.0.1:8787',
    ...(process.env['RUYI_CLIENT_TOKEN'] ? { token: process.env['RUYI_CLIENT_TOKEN'] } : {}),
    json: false,
    delivery: 'steer',
    format: 'json',
    timeoutMs: 120_000,
  };
  const positional: string[] = [];
  for (let i = 1; i < argv.length; i += 1) {
    const arg = argv[i] ?? '';
    if (arg === '--json') {
      result.json = true;
    } else if (arg === '--url' && argv[i + 1]) {
      result.url = argv[++i] as string;
    } else if (arg === '--token' && argv[i + 1]) {
      result.token = argv[++i] as string;
    } else if (arg === '--session-id' && argv[i + 1]) {
      result.sessionId = argv[++i] as string;
    } else if (arg === '--job-id' && argv[i + 1]) {
      result.jobId = argv[++i] as string;
    } else if (arg === '--data' && i + 1 < argv.length) {
      result.data = argv[++i] as string;
    } else if (arg === '--offset' && argv[i + 1]) {
      const raw = argv[++i] as string;
      const offset = Number(raw);
      if (!Number.isInteger(offset) || offset < 0) {
        throw new Error(`invalid --offset: ${raw} (must be a non-negative integer)`);
      }
      result.offset = offset;
    } else if (arg === '--limit' && argv[i + 1]) {
      const raw = argv[++i] as string;
      const limit = Number(raw);
      if (!Number.isInteger(limit) || limit < 1 || limit > 1_048_576) {
        throw new Error(`invalid --limit: ${raw} (must be an integer between 1 and 1048576)`);
      }
      result.limit = limit;
    } else if (arg === '--permission-mode' && argv[i + 1]) {
      const value = argv[++i] as string;
      if (value !== 'build' && value !== 'plan') throw new Error(`invalid --permission-mode: ${value}`);
      result.permissionMode = value;
    } else if (arg === '--approval-policy' && argv[i + 1]) {
      const value = argv[++i] as string;
      if (value !== 'ask' && value !== 'never') throw new Error(`invalid --approval-policy: ${value}`);
      result.approvalPolicy = value;
    } else if (arg === '--delivery' && argv[i + 1]) {
      const value = argv[++i] as string;
      if (value !== 'steer' && value !== 'queue') throw new Error(`invalid --delivery: ${value}`);
      result.delivery = value;
    } else if (arg === '--format' && argv[i + 1]) {
      const value = argv[++i] as string;
      if (value !== 'json' && value !== 'jsonl' && value !== 'otel') throw new Error(`invalid --format: ${value}`);
      result.format = value;
    } else if (arg === '--timeout-ms' && argv[i + 1]) {
      const raw = argv[++i] as string;
      const ms = Number(raw);
      if (!Number.isInteger(ms) || ms <= 0) {
        throw new Error(`invalid --timeout-ms: ${raw} (must be a positive integer)`);
      }
      result.timeoutMs = ms;
    } else if (!arg.startsWith('--')) {
      positional.push(arg);
    } else {
      throw new Error(`unknown flag: ${arg}`);
    }
  }
  if (command === 'headless' && positional.length > 0) {
    result.task = positional.join(' ');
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

async function main(): Promise<void> {
  const args = parseCliArgs(process.argv.slice(2));
  const base = args.url.replace(/\/+$/, '');
  const authHeaders: Record<string, string> = args.token ? { authorization: `Bearer ${args.token}` } : {};
  if (args.command === 'headless') {
    process.exitCode = await runHeadless(args);
    return;
  }
  if (args.command === 'sessions') {
    const data = await httpJson(`${base}/sessions`, { headers: authHeaders });
    process.stdout.write(`${JSON.stringify(data, null, 2)}\n`);
    return;
  }
  if (args.command === 'metrics') {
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
  process.stderr.write(
    'usage:\n' +
      '  ruyi headless "task" [--url URL] [--token TOKEN] [--session-id ID] [--json] [--permission-mode build|plan] [--approval-policy ask|never] [--delivery steer|queue]\n' +
      '  ruyi sessions [--url URL] [--token TOKEN]\n' +
      '  ruyi metrics --session-id ID [--format json|jsonl|otel] [--url URL] [--token TOKEN]\n' +
      '  ruyi jobs --session-id ID [--url URL] [--token TOKEN]\n' +
      '  ruyi job-output --session-id ID --job-id JID [--offset N] [--limit N] [--json] [--url URL] [--token TOKEN]\n' +
      '  ruyi job-input --session-id ID --job-id JID --data TEXT [--url URL] [--token TOKEN]\n' +
      '  ruyi job-kill --session-id ID --job-id JID [--url URL] [--token TOKEN]\n',
  );
  process.exitCode = args.command === 'help' ? 0 : 2;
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
