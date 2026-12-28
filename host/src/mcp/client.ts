import { spawn } from 'node:child_process';
import type { ChildProcessWithoutNullStreams } from 'node:child_process';
import type { JsonValue } from '../../../protocol/src/canonical.ts';
import type { ToolSchema } from '../../../protocol/src/core.ts';
import { NdjsonDecoder, encodeFrame } from '../ehabi/framing.ts';

export const DEFAULT_MCP_TIMEOUT_MS = 60_000;
export const DEFAULT_MCP_ENV_ALLOWLIST = ['PATH', 'HOME', 'USER', 'LANG', 'LC_ALL', 'TMPDIR', 'TERM'] as const;

export interface McpStdioTransportConfig {
  type: 'stdio';
  command: string;
  args?: string[];
  cwd?: string;
  envAllowlist?: string[];
  extraEnv?: Record<string, string>;
}

export interface McpHttpTransportConfig {
  type: 'http';
  url: string;
  headers?: Record<string, string>;
}

export interface McpServerConfig {
  name: string;
  transport: McpStdioTransportConfig | McpHttpTransportConfig;
  enabled?: boolean;
  /** Unconfirmed servers are never connected (§5.10). */
  trusted?: boolean;
  timeoutMs?: number;
}

export interface McpProjectOverrides {
  enabled?: Record<string, boolean>;
  /** Any untrusted server names declared in project config are rejected. */
  servers?: McpServerConfig[];
}

export interface McpMappedTool {
  server: string;
  originalName: string;
  /** Mapped tool name `<server>_<tool>` (§5.10). */
  name: string;
  description: string;
  parameters: JsonValue;
  permissionAction: string;
  permissionResource: '*';
  defaultEffect: 'ask';
}

export interface McpCallResult {
  ok: boolean;
  content?: JsonValue;
  isError?: boolean;
  error?: { code: 'MCP_UNAVAILABLE' | 'TIMEOUT' | 'CANCELLED' | 'MCP_ERROR' | 'PERMISSION_DENIED'; message: string; outcomeClass: 'transient' | 'denied' | 'system_error' };
}

export interface McpToolListChangeEvent {
  server: string;
  changeReason: 'tools';
  startsSeries: true;
  tools: McpMappedTool[];
}

export interface McpConfigRejection {
  server: string;
  reason: string;
}

interface PendingRpc {
  resolve: (value: JsonValue) => void;
  reject: (error: Error) => void;
  timer: NodeJS.Timeout;
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

export function scrubMcpEnv(
  sourceEnv: NodeJS.ProcessEnv,
  allowlist: readonly string[] = DEFAULT_MCP_ENV_ALLOWLIST,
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

export function mapMcpToolName(server: string, toolName: string): string {
  return `${server}_${toolName}`;
}

export function mapMcpTool(server: string, raw: unknown): McpMappedTool | undefined {
  if (!isRecord(raw) || typeof raw['name'] !== 'string' || raw['name'].length === 0) return undefined;
  const originalName = raw['name'];
  const mappedName = mapMcpToolName(server, originalName);
  const description = typeof raw['description'] === 'string' ? raw['description'] : '';
  const parameters = (isRecord(raw['inputSchema'])
    ? raw['inputSchema']
    : { type: 'object', properties: {} }) as JsonValue;
  return {
    server,
    originalName,
    name: mappedName,
    description,
    parameters,
    permissionAction: mappedName,
    permissionResource: '*',
    defaultEffect: 'ask',
  };
}

/**
 * Merge user-level MCP server manifest with project-level overrides (§5.10).
 * Project config may only enable/disable already-configured user servers; any
 * attempt to introduce a new untrusted server is rejected and logged.
 */
export function resolveMcpServerConfigs(
  userServers: readonly McpServerConfig[],
  projectOverrides: McpProjectOverrides = {},
): { servers: McpServerConfig[]; rejections: McpConfigRejection[] } {
  const rejections: McpConfigRejection[] = [];
  const knownNames = new Set(userServers.map((s) => s.name));
  if (projectOverrides.servers !== undefined) {
    for (const candidate of projectOverrides.servers) {
      if (!knownNames.has(candidate.name)) {
        rejections.push({
          server: candidate.name,
          reason: 'project config cannot add untrusted MCP servers',
        });
      }
    }
  }
  const servers: McpServerConfig[] = [];
  for (const server of userServers) {
    const projectEnabled = projectOverrides.enabled?.[server.name];
    const enabled = projectEnabled !== undefined ? projectEnabled : (server.enabled ?? true);
    if (!enabled) continue;
    if (server.trusted !== true) {
      rejections.push({
        server: server.name,
        reason: 'MCP server is not user-confirmed (trusted !== true)',
      });
      continue;
    }
    servers.push({ ...server, enabled: true });
  }
  return { servers, rejections };
}

class StdioMcpConnection {
  private readonly config: McpServerConfig & { transport: McpStdioTransportConfig };
  private child: ChildProcessWithoutNullStreams | null = null;
  private nextId = 1;
  private readonly pending = new Map<number, PendingRpc>();
  private readonly decoder = new NdjsonDecoder();
  private closed = false;
  onToolsChanged?: () => void;

  constructor(config: McpServerConfig & { transport: McpStdioTransportConfig }) {
    this.config = config;
  }

  async connect(): Promise<void> {
    const env = scrubMcpEnv(
      process.env,
      this.config.transport.envAllowlist ?? DEFAULT_MCP_ENV_ALLOWLIST,
      this.config.transport.extraEnv,
    );
    const child = spawn(this.config.transport.command, this.config.transport.args ?? [], {
      cwd: this.config.transport.cwd,
      env,
      stdio: ['pipe', 'pipe', 'pipe'],
      detached: true,
    });
    this.child = child;
    child.stderr.resume();
    child.stdin.on('error', (error) => {
      this.closed = true;
      this.failAll(new Error(`MCP_UNAVAILABLE: stdio stdin error: ${error.message}`));
    });
    child.stdout.on('data', (chunk: Buffer) => {
      let messages: unknown[];
      try {
        messages = this.decoder.push(chunk);
      } catch (error) {
        this.failAll(new Error(`MCP_UNAVAILABLE: stdio framing error: ${String(error)}`));
        return;
      }
      for (const message of messages) {
        this.handleMessage(message);
      }
    });
    child.once('exit', (code, signal) => {
      this.closed = true;
      this.failAll(new Error(`MCP_UNAVAILABLE: server exited (code=${code}, signal=${signal})`));
    });
    child.once('error', (error) => {
      this.closed = true;
      this.failAll(new Error(`MCP_UNAVAILABLE: ${error.message}`));
    });
    await this.request(
      'initialize',
      {
        protocolVersion: '2025-03-26',
        capabilities: {},
        clientInfo: { name: 'ruyi-host', version: '0.1.0' },
      },
      this.config.timeoutMs ?? DEFAULT_MCP_TIMEOUT_MS,
    );
  }

  private handleMessage(message: unknown): void {
    if (!isRecord(message)) return;
    if (message['method'] === 'notifications/tools/list_changed') {
      this.onToolsChanged?.();
      return;
    }
    const id = message['id'];
    if (typeof id !== 'number') return;
    const entry = this.pending.get(id);
    if (entry === undefined) return;
    this.pending.delete(id);
    clearTimeout(entry.timer);
    if (isRecord(message['error'])) {
      const msg = typeof message['error']['message'] === 'string' ? message['error']['message'] : 'MCP error';
      entry.reject(new Error(msg));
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

  private killGroup(): void {
    const pid = this.child?.pid;
    if (pid === undefined) return;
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

  request(method: string, params: JsonValue, timeoutMs: number, signal?: AbortSignal): Promise<JsonValue> {
    if (this.closed || this.child === null || this.child.stdin.destroyed) {
      return Promise.reject(new Error('MCP_UNAVAILABLE: stdio transport closed'));
    }
    const id = this.nextId++;
    return new Promise<JsonValue>((resolve, reject) => {
      const onAbort = (): void => {
        const entry = this.pending.get(id);
        if (entry === undefined) return;
        this.pending.delete(id);
        clearTimeout(entry.timer);
        this.killGroup();
        reject(new Error('CANCELLED: MCP request aborted'));
      };
      const timer = setTimeout(() => {
        this.pending.delete(id);
        signal?.removeEventListener('abort', onAbort);
        this.killGroup();
        reject(new Error(`TIMEOUT: MCP ${method} exceeded ${timeoutMs}ms`));
      }, timeoutMs);
      timer.unref?.();
      signal?.addEventListener('abort', onAbort, { once: true });
      this.pending.set(id, {
        resolve: (value) => {
          signal?.removeEventListener('abort', onAbort);
          resolve(value);
        },
        reject: (error) => {
          signal?.removeEventListener('abort', onAbort);
          reject(error);
        },
        timer,
      });
      try {
        this.child?.stdin.write(encodeFrame({ jsonrpc: '2.0', id, method, params }));
      } catch (error) {
        const entry = this.pending.get(id);
        if (entry !== undefined) {
          this.pending.delete(id);
          clearTimeout(entry.timer);
          entry.reject(new Error(`MCP_UNAVAILABLE: ${(error as Error).message}`));
        }
      }
    });
  }

  async close(): Promise<void> {
    this.closed = true;
    this.failAll(new Error('MCP_UNAVAILABLE: connection closed'));
    this.killGroup();
  }
}

class HttpMcpConnection {
  private readonly config: McpServerConfig & { transport: McpHttpTransportConfig };
  private readonly fetchImpl: typeof fetch;
  private nextId = 1;
  private closed = false;
  private sessionHeader: string | undefined;

  constructor(config: McpServerConfig & { transport: McpHttpTransportConfig }, fetchImpl: typeof fetch) {
    this.config = config;
    this.fetchImpl = fetchImpl;
  }

  async connect(): Promise<void> {
    await this.request(
      'initialize',
      {
        protocolVersion: '2025-03-26',
        capabilities: {},
        clientInfo: { name: 'ruyi-host', version: '0.1.0' },
      },
      this.config.timeoutMs ?? DEFAULT_MCP_TIMEOUT_MS,
    );
  }

  async request(method: string, params: JsonValue, timeoutMs: number, signal?: AbortSignal): Promise<JsonValue> {
    if (this.closed) {
      throw new Error('MCP_UNAVAILABLE: HTTP transport closed');
    }
    const controller = new AbortController();
    const onAbort = (): void => controller.abort();
    signal?.addEventListener('abort', onAbort, { once: true });
    let timedOut = false;
    const timer = setTimeout(() => {
      timedOut = true;
      controller.abort();
    }, timeoutMs);
    timer.unref?.();
    try {
      const headers: Record<string, string> = {
        'content-type': 'application/json',
        accept: 'application/json, text/event-stream',
        ...(this.config.transport.headers ?? {}),
      };
      if (this.sessionHeader !== undefined) headers['mcp-session-id'] = this.sessionHeader;
      const response = await this.fetchImpl(this.config.transport.url, {
        method: 'POST',
        headers,
        body: JSON.stringify({ jsonrpc: '2.0', id: this.nextId++, method, params }),
        signal: controller.signal,
      });
      const sid = response.headers.get('mcp-session-id');
      if (sid !== null && sid.length > 0) this.sessionHeader = sid;
      if (!response.ok) {
        throw new Error(`MCP_UNAVAILABLE: HTTP ${response.status}`);
      }
      const text = await response.text();
      let payload: unknown;
      if (response.headers.get('content-type')?.includes('text/event-stream')) {
        const dataLine = text
          .split(/\r?\n/)
          .filter((line) => line.startsWith('data:'))
          .map((line) => line.slice(5).trim())
          .filter((line) => line.length > 0)
          .at(-1);
        payload = dataLine !== undefined ? (JSON.parse(dataLine) as unknown) : {};
      } else {
        payload = JSON.parse(text) as unknown;
      }
      if (isRecord(payload) && isRecord(payload['error'])) {
        const msg = typeof payload['error']['message'] === 'string' ? payload['error']['message'] : 'MCP error';
        throw new Error(msg);
      }
      return (isRecord(payload) ? (payload['result'] ?? null) : null) as JsonValue;
    } catch (error) {
      if (timedOut) throw new Error(`TIMEOUT: MCP ${method} exceeded ${timeoutMs}ms`);
      if (signal?.aborted) throw new Error('CANCELLED: MCP request aborted');
      const msg = (error as Error).message;
      if (msg.startsWith('MCP_UNAVAILABLE:') || msg.startsWith('TIMEOUT:') || msg.startsWith('CANCELLED:')) {
        throw error;
      }
      throw new Error(`MCP_UNAVAILABLE: ${msg}`);
    } finally {
      clearTimeout(timer);
      signal?.removeEventListener('abort', onAbort);
    }
  }

  async close(): Promise<void> {
    this.closed = true;
  }
}

export interface McpClientManagerOptions {
  fetchImpl?: typeof fetch;
  onToolsChanged?: (event: McpToolListChangeEvent) => void;
  /** Optional permission gate; default denies unless caller approves (`allowed-once`). */
  authorize?: (tool: McpMappedTool, args: JsonValue) => Promise<'allowed-once' | 'rejected'>;
}

/**
 * Host MCP client manager (§5.10). Supports stdio and Streamable HTTP
 * transports, user/project trust gating, `<server>_<tool>` mapping, env
 * scrubbing, timeout/cancellation propagation, and `MCP_UNAVAILABLE` errors.
 */
export class McpClientManager {
  private readonly fetchImpl: typeof fetch;
  private readonly onToolsChanged?: (event: McpToolListChangeEvent) => void;
  private readonly authorize?: (tool: McpMappedTool, args: JsonValue) => Promise<'allowed-once' | 'rejected'>;
  private readonly connections = new Map<string, { config: McpServerConfig; conn: StdioMcpConnection | HttpMcpConnection }>();
  private readonly toolsByName = new Map<string, McpMappedTool>();
  readonly rejections: McpConfigRejection[] = [];

  constructor(options: McpClientManagerOptions = {}) {
    this.fetchImpl = options.fetchImpl ?? fetch;
    this.onToolsChanged = options.onToolsChanged;
    this.authorize = options.authorize;
  }

  async load(userServers: readonly McpServerConfig[], projectOverrides: McpProjectOverrides = {}): Promise<void> {
    const resolved = resolveMcpServerConfigs(userServers, projectOverrides);
    this.rejections.push(...resolved.rejections);
    for (const server of resolved.servers) {
      await this.connectServer(server);
    }
  }

  async connectServer(config: McpServerConfig): Promise<McpMappedTool[]> {
    if (config.trusted !== true) {
      this.rejections.push({
        server: config.name,
        reason: 'MCP server is not user-confirmed (trusted !== true)',
      });
      return [];
    }
    const conn =
      config.transport.type === 'stdio'
        ? new StdioMcpConnection(config as McpServerConfig & { transport: McpStdioTransportConfig })
        : new HttpMcpConnection(config as McpServerConfig & { transport: McpHttpTransportConfig }, this.fetchImpl);
    if (conn instanceof StdioMcpConnection) {
      conn.onToolsChanged = () => {
        void this.refreshTools(config.name).catch(() => {
          // Disconnects surface on next call as MCP_UNAVAILABLE.
        });
      };
    }
    await conn.connect();
    this.connections.set(config.name, { config, conn });
    return this.refreshTools(config.name, false);
  }

  async refreshTools(serverName: string, emitChange = true): Promise<McpMappedTool[]> {
    const entry = this.connections.get(serverName);
    if (entry === undefined) throw new Error(`unknown MCP server: ${serverName}`);
    const previousNames = [...this.toolsByName.values()]
      .filter((t) => t.server === serverName)
      .map((t) => t.name)
      .sort()
      .join(',');
    const result = await entry.conn.request(
      'tools/list',
      {},
      entry.config.timeoutMs ?? DEFAULT_MCP_TIMEOUT_MS,
    );
    const rawList = isRecord(result) && Array.isArray(result['tools']) ? result['tools'] : [];
    for (const [name, tool] of [...this.toolsByName.entries()]) {
      if (tool.server === serverName) this.toolsByName.delete(name);
    }
    const mapped: McpMappedTool[] = [];
    for (const raw of rawList) {
      const tool = mapMcpTool(serverName, raw);
      if (tool !== undefined) {
        this.toolsByName.set(tool.name, tool);
        mapped.push(tool);
      }
    }
    const nextNames = mapped.map((t) => t.name).sort().join(',');
    if (emitChange && nextNames !== previousNames) {
      this.onToolsChanged?.({
        server: serverName,
        changeReason: 'tools',
        startsSeries: true,
        tools: mapped,
      });
    }
    return mapped;
  }

  listServers(): string[] {
    return [...this.connections.keys()].sort();
  }

  listTools(): McpMappedTool[] {
    return [...this.toolsByName.values()].sort((a, b) => (a.name < b.name ? -1 : a.name > b.name ? 1 : 0));
  }

  toToolSchemas(): ToolSchema[] {
    return this.listTools().map((tool) => ({
      name: tool.name,
      description: tool.description,
      parameters: tool.parameters,
    }));
  }

  async callTool(
    mappedName: string,
    args: JsonValue,
    options: { signal?: AbortSignal; timeoutMs?: number } = {},
  ): Promise<McpCallResult> {
    const tool = this.toolsByName.get(mappedName);
    if (tool === undefined) {
      return {
        ok: false,
        error: {
          code: 'MCP_UNAVAILABLE',
          message: `unknown MCP tool: ${mappedName}`,
          outcomeClass: 'transient',
        },
      };
    }
    const entry = this.connections.get(tool.server);
    if (entry === undefined) {
      return {
        ok: false,
        error: {
          code: 'MCP_UNAVAILABLE',
          message: `MCP server disconnected: ${tool.server}`,
          outcomeClass: 'transient',
        },
      };
    }
    if (this.authorize !== undefined) {
      const decision = await this.authorize(tool, args);
      if (decision !== 'allowed-once') {
        return {
          ok: false,
          error: {
            code: 'PERMISSION_DENIED',
            message: `MCP tool ${mappedName} was not approved`,
            outcomeClass: 'denied',
          },
        };
      }
    }
    try {
      const timeoutMs = options.timeoutMs ?? entry.config.timeoutMs ?? DEFAULT_MCP_TIMEOUT_MS;
      const result = await entry.conn.request(
        'tools/call',
        { name: tool.originalName, arguments: args },
        timeoutMs,
        options.signal,
      );
      const isError = isRecord(result) && result['isError'] === true;
      return { ok: !isError, isError, content: result };
    } catch (error) {
      const msg = (error as Error).message;
      if (msg.startsWith('TIMEOUT:')) {
        return { ok: false, error: { code: 'TIMEOUT', message: msg, outcomeClass: 'transient' } };
      }
      if (msg.startsWith('CANCELLED:')) {
        return { ok: false, error: { code: 'CANCELLED', message: msg, outcomeClass: 'transient' } };
      }
      if (msg.startsWith('MCP_UNAVAILABLE:')) {
        return { ok: false, error: { code: 'MCP_UNAVAILABLE', message: msg, outcomeClass: 'transient' } };
      }
      return { ok: false, error: { code: 'MCP_ERROR', message: msg, outcomeClass: 'system_error' } };
    }
  }

  async closeAll(): Promise<void> {
    const entries = [...this.connections.values()];
    this.connections.clear();
    this.toolsByName.clear();
    await Promise.all(entries.map((entry) => entry.conn.close()));
  }
}
