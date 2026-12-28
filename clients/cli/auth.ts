import { chmodSync, existsSync, mkdirSync, readFileSync, renameSync, unlinkSync, writeFileSync } from 'node:fs';
import { randomUUID } from 'node:crypto';
import { homedir } from 'node:os';
import { dirname, join } from 'node:path';
import { ProviderRegistry } from '../../host/src/provider/registry.ts';

export function defaultAuthFilePath(env: NodeJS.ProcessEnv = process.env): string {
  return env['RUYI_AUTH_FILE'] ?? join(homedir(), '.local', 'share', 'ruyi', 'auth.json');
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

export function loadAuthFileEntries(filePath: string): Record<string, string> {
  if (!existsSync(filePath)) return {};
  try {
    const parsed: unknown = JSON.parse(readFileSync(filePath, 'utf8'));
    if (!isRecord(parsed)) return {};
    const out: Record<string, string> = {};
    for (const [k, v] of Object.entries(parsed)) {
      if (typeof v === 'string' && v.trim().length > 0) {
        out[k] = v.trim();
      } else if (isRecord(v) && typeof v['key'] === 'string' && v['key'].trim().length > 0) {
        out[k] = v['key'].trim();
      }
    }
    return out;
  } catch {
    return {};
  }
}

export function saveAuthFileEntries(filePath: string, entries: Record<string, string>): void {
  mkdirSync(dirname(filePath), { recursive: true, mode: 0o700 });
  const payload: Record<string, { key: string }> = {};
  for (const key of Object.keys(entries).sort()) {
    const value = entries[key];
    if (typeof value === 'string' && value.trim().length > 0) {
      payload[key] = { key: value.trim() };
    }
  }
  const tmp = `${filePath}.tmp-${randomUUID()}`;
  try {
    writeFileSync(tmp, `${JSON.stringify(payload, null, 2)}\n`, { encoding: 'utf8', mode: 0o600 });
    renameSync(tmp, filePath);
    chmodSync(filePath, 0o600);
  } catch (error) {
    try {
      if (existsSync(tmp)) unlinkSync(tmp);
    } catch {
      // ignore cleanup failure
    }
    throw error;
  }
}

export interface AuthCommandOptions {
  action: 'list' | 'status' | 'login' | 'logout';
  providerId?: string;
  key?: string;
  json: boolean;
  authFilePath?: string;
  env?: NodeJS.ProcessEnv;
  stdout?: (s: string) => void;
  stderr?: (s: string) => void;
  readKey?: (providerId: string) => Promise<string>;
}

async function readKeyFromStdin(providerId: string, stderr: (s: string) => void): Promise<string> {
  if (process.stdin.isTTY) {
    stderr(`Enter API key for ${providerId} (input will be stored with 0600 permissions): `);
  }
  const chunks: Buffer[] = [];
  for await (const chunk of process.stdin) {
    chunks.push(Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk));
    const text = Buffer.concat(chunks).toString('utf8');
    if (text.includes('\n') || text.includes('\r')) break;
  }
  return Buffer.concat(chunks).toString('utf8').split(/\r?\n/)[0]?.trim() ?? '';
}

export async function runAuthCommand(options: AuthCommandOptions): Promise<number> {
  const env = options.env ?? process.env;
  const authPath = options.authFilePath ?? defaultAuthFilePath(env);
  const stdout = options.stdout ?? ((s: string) => process.stdout.write(s));
  const stderr = options.stderr ?? ((s: string) => process.stderr.write(s));

  if (options.action === 'list' || options.action === 'status') {
    const registry = new ProviderRegistry({ env, authFilePath: authPath });
    const providers = registry.listProviders();
    if (options.json) {
      stdout(`${JSON.stringify({ authFile: authPath, providers }, null, 2)}\n`);
      return 0;
    }
    stdout(`auth file: ${authPath}\n`);
    for (const p of providers) {
      const status = p.configured ? `ready (${p.authSource})` : 'missing key';
      const envHint = p.env.length > 0 ? `  env=${p.env.join(',')}` : '';
      stdout(`  ${p.id.padEnd(14)} ${status.padEnd(18)}${envHint}\n`);
    }
    return 0;
  }

  if (!options.providerId || options.providerId.trim().length === 0) {
    stderr(`usage: ruyi auth ${options.action} <provider>${options.action === 'login' ? ' [--key KEY]' : ''}\n`);
    return 2;
  }
  const providerId = options.providerId.trim();

  if (options.action === 'login') {
    const rawKey =
      options.key !== undefined
        ? options.key.trim()
        : await (options.readKey ? options.readKey(providerId) : readKeyFromStdin(providerId, stderr));
    if (rawKey.length === 0) {
      stderr(`[ruyi] empty API key for provider "${providerId}"\n`);
      return 2;
    }
    const entries = loadAuthFileEntries(authPath);
    entries[providerId] = rawKey;
    saveAuthFileEntries(authPath, entries);
    if (options.json) {
      stdout(`${JSON.stringify({ ok: true, provider: providerId, authFile: authPath }, null, 2)}\n`);
    } else {
      stdout(`[ruyi] saved credentials for ${providerId} in ${authPath} (mode 0600)\n`);
    }
    return 0;
  }

  if (options.action === 'logout') {
    const entries = loadAuthFileEntries(authPath);
    const existed = providerId in entries;
    if (existed) {
      delete entries[providerId];
      saveAuthFileEntries(authPath, entries);
    }
    if (options.json) {
      stdout(`${JSON.stringify({ ok: true, provider: providerId, removed: existed }, null, 2)}\n`);
    } else if (existed) {
      stdout(`[ruyi] removed saved credentials for ${providerId}\n`);
    } else {
      stdout(`[ruyi] no saved credentials for ${providerId}\n`);
    }
    return 0;
  }

  return 2;
}
