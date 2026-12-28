import { spawn } from 'node:child_process';
import type { ChildProcessWithoutNullStreams } from 'node:child_process';
import { readFile } from 'node:fs/promises';
import { realpathSync } from 'node:fs';
import { extname, sep } from 'node:path';
import { pathToFileURL } from 'node:url';
import type { JsonValue } from '../../../protocol/src/canonical.ts';
import { resolveWorkspacePath, sha256Text } from '../exec/workspace.ts';

export const DEFAULT_LSP_TIMEOUT_MS = 15_000;
export const MAX_LSP_FRAME_BYTES = 16 * 1024 * 1024;
export const DEFAULT_LSP_ENV_ALLOWLIST = ['PATH', 'HOME', 'USER', 'LANG', 'LC_ALL', 'TMPDIR', 'TERM'] as const;

export type LspQueryOp = 'definition' | 'references' | 'hover' | 'documentSymbol';

export const LSP_QUERY_OPS: readonly LspQueryOp[] = ['definition', 'references', 'hover', 'documentSymbol'];

export interface LspServerConfig {
  name: string;
  /** File extensions handled by this language server (e.g. ['.ts', '.tsx']). */
  extensions: string[];
  /** Language identifier sent on `textDocument/didOpen` (defaults to extension without dot). */
  languageId?: string;
  command: string;
  args?: string[];
  cwd?: string;
  envAllowlist?: string[];
  extraEnv?: Record<string, string>;
  timeoutMs?: number;
}

export interface LspQueryRequest {
  op: LspQueryOp;
  path: string;
  line?: number;
  character?: number;
  includeDeclaration?: boolean;
}

export interface LspQueryResult {
  ok: boolean;
  path?: string;
  result?: JsonValue;
  error?: { code: 'LSP_UNAVAILABLE' | 'TIMEOUT' | 'INVALID_ARGS' | 'PATH_DENIED' | 'NOT_FOUND' | 'LSP_ERROR'; message: string };
}

interface PendingRpc {
  resolve: (value: JsonValue) => void;
  reject: (error: Error) => void;
  timer: NodeJS.Timeout;
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

function selectMatchingRoot(workspaceRoots: string[], absPath: string): string {
  let best: string | undefined;
  for (const rawRoot of workspaceRoots) {
    let root = rawRoot;
    try {
      root = realpathSync(rawRoot);
    } catch {
      // keep raw root
    }
    const prefix = root.endsWith(sep) ? root : root + sep;
    if ((absPath === root || absPath.startsWith(prefix)) && (best === undefined || root.length > best.length)) {
      best = root;
    }
  }
  return best ?? workspaceRoots[0] ?? absPath;
}

function scrubEnv(
  sourceEnv: NodeJS.ProcessEnv,
  allowlist: readonly string[] = DEFAULT_LSP_ENV_ALLOWLIST,
  extraEnv: Record<string, string> = {},
): Record<string, string> {
  const out: Record<string, string> = {};
  for (const key of allowlist) {
    const value = sourceEnv[key];
    if (typeof value === 'string') out[key] = value;
  }
  for (const [key, value] of Object.entries(extraEnv)) {
    out[key] = value;
  }
  return out;
}

/** Encode a single LSP JSON-RPC message with UTF-8 byte `Content-Length` header. */
export function encodeLspFrame(payload: unknown): Buffer {
  const body = Buffer.from(JSON.stringify(payload), 'utf8');
  const header = Buffer.from(`Content-Length: ${body.length}\r\n\r\n`, 'ascii');
  return Buffer.concat([header, body]);
}

/** Incremental parser for `Content-Length`-framed LSP stdio streams. */
export class LspFrameDecoder {
  private buffer: Buffer = Buffer.alloc(0);

  push(chunk: Buffer): unknown[] {
    this.buffer = this.buffer.length === 0 ? chunk : Buffer.concat([this.buffer, chunk]);
    const messages: unknown[] = [];
    for (;;) {
      const headerEnd = this.buffer.indexOf('\r\n\r\n');
      if (headerEnd < 0) {
        if (this.buffer.length > 64 * 1024) {
          throw new Error('LSP header exceeds 64 KiB');
        }
        break;
      }
      const headerText = this.buffer.subarray(0, headerEnd).toString('ascii');
      const match = /^content-length:\s*(\d+)\s*$/im.exec(headerText);
      if (match === null) {
        throw new Error('LSP frame missing Content-Length header');
      }
      const contentLength = Number(match[1]);
      if (!Number.isInteger(contentLength) || contentLength < 0 || contentLength > MAX_LSP_FRAME_BYTES) {
        throw new Error(`LSP invalid Content-Length: ${match[1]}`);
      }
      const bodyStart = headerEnd + 4;
      const frameEnd = bodyStart + contentLength;
      if (this.buffer.length < frameEnd) break;
      const body = this.buffer.subarray(bodyStart, frameEnd).toString('utf8');
      this.buffer = this.buffer.subarray(frameEnd);
      messages.push(JSON.parse(body) as unknown);
    }
    return messages;
  }
}

class StdioLspSession {
  private readonly config: LspServerConfig;
  private readonly rootPath: string;
  private child: ChildProcessWithoutNullStreams | null = null;
  private readonly decoder = new LspFrameDecoder();
  private readonly pending = new Map<number, PendingRpc>();
  private readonly openDocs = new Map<string, { version: number; hash: string }>();
  private nextId = 1;
  private closed = false;
  private initPromise: Promise<void> | null = null;

  constructor(config: LspServerConfig, rootPath: string) {
    this.config = config;
    this.rootPath = rootPath;
  }

  ensureStarted(): Promise<void> {
    if (this.initPromise !== null) return this.initPromise;
    this.initPromise = this.connect();
    return this.initPromise;
  }

  private async connect(): Promise<void> {
    const env = scrubEnv(process.env, this.config.envAllowlist, this.config.extraEnv);
    const child = spawn(this.config.command, this.config.args ?? [], {
      cwd: this.config.cwd ?? this.rootPath,
      env,
      stdio: ['pipe', 'pipe', 'pipe'],
      detached: true,
    });
    this.child = child;
    child.stderr.resume();
    child.stdin.on('error', (error) => {
      this.closed = true;
      this.failAll(new Error(`LSP_UNAVAILABLE: stdin error: ${error.message}`));
    });
    child.stdout.on('data', (chunk: Buffer) => {
      let messages: unknown[];
      try {
        messages = this.decoder.push(Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk));
      } catch (error) {
        this.closed = true;
        this.failAll(new Error(`LSP_UNAVAILABLE: framing error: ${String(error)}`));
        void this.close();
        return;
      }
      for (const message of messages) {
        this.handleMessage(message);
      }
    });
    child.once('exit', (code, signal) => {
      this.closed = true;
      this.failAll(new Error(`LSP_UNAVAILABLE: server exited (code=${code}, signal=${signal})`));
    });
    child.once('error', (error) => {
      this.closed = true;
      this.failAll(new Error(`LSP_UNAVAILABLE: ${error.message}`));
    });

    await this.request(
      'initialize',
      {
        processId: process.pid,
        rootUri: pathToFileURL(this.rootPath).href,
        capabilities: {},
      },
      this.config.timeoutMs ?? DEFAULT_LSP_TIMEOUT_MS,
    );
    this.notify('initialized', {});
  }

  private handleMessage(message: unknown): void {
    if (!isRecord(message)) return;
    const id = message['id'];
    if (typeof id !== 'number') return;
    const entry = this.pending.get(id);
    if (entry === undefined) return;
    this.pending.delete(id);
    clearTimeout(entry.timer);
    if (isRecord(message['error'])) {
      const msg = typeof message['error']['message'] === 'string' ? message['error']['message'] : 'LSP error';
      entry.reject(new Error(`LSP_ERROR: ${msg}`));
      return;
    }
    entry.resolve((message['result'] ?? null) as JsonValue);
  }

  private failAll(error: Error): void {
    for (const [id, entry] of this.pending) {
      clearTimeout(entry.timer);
      entry.reject(error);
      this.pending.delete(id);
    }
  }

  private notify(method: string, params: unknown): void {
    if (this.closed || this.child === null || this.child.stdin.destroyed) return;
    try {
      this.child.stdin.write(encodeLspFrame({ jsonrpc: '2.0', method, params }));
    } catch {
      // Surface disconnect on the next request.
    }
  }

  request(method: string, params: unknown, timeoutMs: number): Promise<JsonValue> {
    if (this.closed || this.child === null || this.child.stdin.destroyed) {
      return Promise.reject(new Error('LSP_UNAVAILABLE: transport closed'));
    }
    const id = this.nextId++;
    return new Promise<JsonValue>((resolve, reject) => {
      const timer = setTimeout(() => {
        this.pending.delete(id);
        reject(new Error(`TIMEOUT: LSP ${method} exceeded ${timeoutMs}ms`));
      }, timeoutMs);
      timer.unref?.();
      this.pending.set(id, { resolve, reject, timer });
      try {
        this.child?.stdin.write(encodeLspFrame({ jsonrpc: '2.0', id, method, params }));
      } catch (error) {
        const entry = this.pending.get(id);
        if (entry !== undefined) {
          this.pending.delete(id);
          clearTimeout(entry.timer);
          entry.reject(new Error(`LSP_UNAVAILABLE: ${(error as Error).message}`));
        }
      }
    });
  }

  async syncDocument(absPath: string, text: string): Promise<string> {
    const uri = pathToFileURL(absPath).href;
    const hash = sha256Text(text);
    const existing = this.openDocs.get(uri);
    if (existing === undefined) {
      const ext = extname(absPath).replace(/^\./, '') || 'plaintext';
      this.openDocs.set(uri, { version: 1, hash });
      this.notify('textDocument/didOpen', {
        textDocument: {
          uri,
          languageId: this.config.languageId ?? ext,
          version: 1,
          text,
        },
      });
    } else if (existing.hash !== hash) {
      const version = existing.version + 1;
      this.openDocs.set(uri, { version, hash });
      this.notify('textDocument/didChange', {
        textDocument: { uri, version },
        contentChanges: [{ text }],
      });
    }
    return uri;
  }

  async close(): Promise<void> {
    this.closed = true;
    this.failAll(new Error('LSP_UNAVAILABLE: session closed'));
    const pid = this.child?.pid;
    if (pid === undefined || !Number.isInteger(pid) || pid <= 1 || pid === process.pid || pid === process.ppid) return;
    try {
      process.kill(-pid, 'SIGTERM');
    } catch {
      try {
        this.child?.kill('SIGTERM');
      } catch {
        // already exited
      }
    }
  }
}

/**
 * Host-managed LSP client registry (M4, closed effect `LspQuery`).
 * Supports lazy stdio server startup, `Content-Length` framing, workspace
 * path confinement, document sync (`didOpen`/`didChange`), and read-only
 * `definition`, `references`, `hover`, and `documentSymbol` queries.
 */
export class LspClientManager {
  private readonly serversByExt = new Map<string, LspServerConfig>();
  private readonly sessions = new Map<string, StdioLspSession>();

  registerServer(config: LspServerConfig): void {
    for (const rawExt of config.extensions) {
      const ext = rawExt.startsWith('.') ? rawExt.toLowerCase() : `.${rawExt.toLowerCase()}`;
      this.serversByExt.set(ext, config);
    }
  }

  hasServers(): boolean {
    return this.serversByExt.size > 0;
  }

  listServers(): Array<{ name: string; extensions: string[] }> {
    const byName = new Map<string, Set<string>>();
    for (const [ext, config] of this.serversByExt.entries()) {
      let set = byName.get(config.name);
      if (set === undefined) {
        set = new Set<string>();
        byName.set(config.name, set);
      }
      set.add(ext);
    }
    return [...byName.entries()]
      .sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0))
      .map(([name, exts]) => ({ name, extensions: [...exts].sort() }));
  }

  async query(workspaceRoots: string[], request: LspQueryRequest): Promise<LspQueryResult> {
    if (!LSP_QUERY_OPS.includes(request.op)) {
      return {
        ok: false,
        error: { code: 'INVALID_ARGS', message: `unsupported LSP op: ${String(request.op)}` },
      };
    }
    const resolved = await resolveWorkspacePath(workspaceRoots, request.path, { allowMissing: false });
    if (!resolved.ok) {
      return {
        ok: false,
        error: { code: 'PATH_DENIED', message: resolved.error.message },
      };
    }
    const ext = extname(resolved.path).toLowerCase();
    const config = this.serversByExt.get(ext);
    if (config === undefined) {
      return {
        ok: false,
        error: { code: 'LSP_UNAVAILABLE', message: `no LSP server registered for extension ${ext || '(none)'}` },
      };
    }
    const rootPath = selectMatchingRoot(workspaceRoots, resolved.path);
    const key = `${config.name}\0${rootPath}`;
    let session = this.sessions.get(key);
    if (session === undefined) {
      session = new StdioLspSession(config, rootPath);
      this.sessions.set(key, session);
    }
    let text: string;
    try {
      text = await readFile(resolved.path, 'utf8');
    } catch (error) {
      return {
        ok: false,
        error: { code: 'NOT_FOUND', message: (error as Error).message },
      };
    }

    const line = request.line ?? 0;
    const character = request.character ?? 0;
    if (request.op !== 'documentSymbol') {
      if (!Number.isInteger(line) || line < 0 || !Number.isInteger(character) || character < 0) {
        return {
          ok: false,
          error: { code: 'INVALID_ARGS', message: 'line and character must be non-negative integers' },
        };
      }
    }

    try {
      await session.ensureStarted();
      const uri = await session.syncDocument(resolved.path, text);
      const timeoutMs = config.timeoutMs ?? DEFAULT_LSP_TIMEOUT_MS;
      let result: JsonValue;
      if (request.op === 'documentSymbol') {
        result = await session.request('textDocument/documentSymbol', { textDocument: { uri } }, timeoutMs);
      } else if (request.op === 'references') {
        result = await session.request(
          'textDocument/references',
          {
            textDocument: { uri },
            position: { line, character },
            context: { includeDeclaration: request.includeDeclaration !== false },
          },
          timeoutMs,
        );
      } else {
        const method = request.op === 'definition' ? 'textDocument/definition' : 'textDocument/hover';
        result = await session.request(
          method,
          { textDocument: { uri }, position: { line, character } },
          timeoutMs,
        );
      }
      return { ok: true, path: resolved.path, result };
    } catch (error) {
      const msg = (error as Error).message;
      if (msg.startsWith('TIMEOUT:')) {
        return { ok: false, error: { code: 'TIMEOUT', message: msg } };
      }
      if (msg.startsWith('LSP_ERROR:')) {
        return { ok: false, error: { code: 'LSP_ERROR', message: msg } };
      }
      this.sessions.delete(key);
      await session.close().catch(() => undefined);
      return { ok: false, error: { code: 'LSP_UNAVAILABLE', message: msg } };
    }
  }

  async closeAll(): Promise<void> {
    const entries = [...this.sessions.values()];
    this.sessions.clear();
    await Promise.all(entries.map((session) => session.close()));
  }
}
