import { randomUUID, timingSafeEqual } from 'node:crypto';
import { chmodSync, mkdirSync, writeFileSync } from 'node:fs';
import { dirname } from 'node:path';
import { createServer } from 'node:http';
import type { IncomingMessage, Server, ServerResponse } from 'node:http';
import type { AddressInfo } from 'node:net';
import type { InputDelivery, RuleId, SessionId } from '../../../protocol/src/core.ts';
import { SESSION_FORMAT_VERSION } from '../../../protocol/src/core.ts';
import type { SessionEvent } from '../../../protocol/src/events.ts';
import { foldPolicySnapshot, policyDigestOf, savedRulesOf } from '../../../protocol/src/policy.ts';
import { HOST_VERSION } from '../ehabi/server.ts';
import type { EventStore, InboxKind, InboxStatus } from '../session/event-store.ts';
import type { SessionManager } from '../session/session-manager.ts';
import { ShadowGitSnapshots } from '../snapshot/shadow-git.ts';
import { cancelRevert, commitRevert, foldRevertState, RevertError, stageRevert } from '../session/revert.ts';
import { parseEffectMode } from '../ehabi/fixtures.ts';
import type { EffectMode } from '../ehabi/fixtures.ts';
import { projectConversationEvents } from '../../../protocol/src/revert.ts';
import { computeSessionMetrics, exportMetricsJsonl, exportOtelTraces } from '../obs/metrics.ts';
import type { ExtensionRegistry } from '../extensions/registry.ts';
import type { McpClientManager } from '../mcp/client.ts';
import { buildOpenApiSpec } from './openapi.ts';
import { BlobStore } from '../blob/blob-store.ts';
import { applyControlInput, drainControlInputs } from '../session/controls.ts';
import { FixtureStore } from '../ehabi/fixtures.ts';

export class HttpError extends Error {
  readonly status: number;
  readonly code: string;

  constructor(status: number, code: string, message: string) {
    super(message);
    this.name = 'HttpError';
    this.status = status;
    this.code = code;
  }
}

export interface HostHttpServerOptions {
  store: EventStore;
  defaultWorkspaceRoots?: string[];
  hostVersion?: string;
  heartbeatMs?: number;
  /** When present, POST /sessions spawns a real Blood kernel child for the session. */
  sessionManager?: SessionManager;
  /** Shared shadow-git snapshot service (defaults to sessionManager.snapshots or a new service). */
  snapshotService?: ShadowGitSnapshots;
  snapshotRoot?: string;
  /** Optional policy-layer extension registry (§9). */
  extensions?: ExtensionRegistry;
  /** Optional MCP client manager (§5.10). */
  mcp?: McpClientManager;
  /** Optional content-addressed blob store for downloads and GC (§8.3). */
  blobStore?: BlobStore;
  /** Optional shared fixture store for export/import endpoints (§3.7). */
  fixtures?: FixtureStore;
  /** Optional Bearer client token required on all non-/health endpoints (§8.2). */
  clientToken?: string;
  /** If set alongside or without clientToken, writes the active token (0600) to disk. */
  clientTokenPath?: string;
  /** Slow-consumer SSE backpressure frame cap (§8.1, default 256). */
  sseMaxBufferedFrames?: number;
}

interface JsonObject {
  [key: string]: unknown;
}

const MAX_BODY_BYTES = 1024 * 1024;
const SESSION_ID_PATTERN = /^[A-Za-z0-9._-]{1,128}$/;

function isRecord(value: unknown): value is JsonObject {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

function sendJson(res: ServerResponse, status: number, payload: unknown): void {
  if (res.writableEnded) return;
  const body = JSON.stringify(payload);
  res.writeHead(status, {
    'content-type': 'application/json; charset=utf-8',
    'content-length': Buffer.byteLength(body),
  });
  res.end(body);
}

function sendError(res: ServerResponse, error: HttpError): void {
  sendJson(res, error.status, { error: { code: error.code, message: error.message } });
}

async function readJsonBody(req: IncomingMessage): Promise<unknown> {
  const chunks: Buffer[] = [];
  let size = 0;
  for await (const chunk of req) {
    const buffer = Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk);
    size += buffer.length;
    if (size > MAX_BODY_BYTES) {
      throw new HttpError(413, 'BODY_TOO_LARGE', `request body exceeds ${MAX_BODY_BYTES} bytes`);
    }
    chunks.push(buffer);
  }
  if (size === 0) return {};
  const text = Buffer.concat(chunks).toString('utf8');
  try {
    return JSON.parse(text) as unknown;
  } catch {
    throw new HttpError(400, 'INVALID_JSON', 'request body must be valid JSON');
  }
}

function parseAfter(url: URL): number {
  const raw = url.searchParams.get('after');
  if (raw === null) return -1;
  if (!/^-?\d+$/.test(raw)) throw new HttpError(400, 'INVALID_CURSOR', 'after must be an integer');
  const value = Number(raw);
  if (!Number.isSafeInteger(value) || value < -1) {
    throw new HttpError(400, 'INVALID_CURSOR', 'after must be an integer >= -1');
  }
  return value;
}

function parseDelivery(value: unknown): InputDelivery {
  if (value === undefined) return 'steer';
  if (value === 'steer' || value === 'queue') return value;
  throw new HttpError(400, 'INVALID_DELIVERY', 'delivery must be "steer" or "queue"');
}

function parseKind(value: unknown): InboxKind {
  if (value === undefined) return 'prompt';
  if (value === 'prompt' || value === 'system' || value === 'control') return value;
  throw new HttpError(400, 'INVALID_KIND', 'kind must be "prompt", "system" or "control"');
}

function parseStatus(value: string | null): InboxStatus | undefined {
  if (value === null) return undefined;
  if (value === 'admitted' || value === 'promoted' || value === 'cancelled') return value;
  throw new HttpError(400, 'INVALID_STATUS', 'status must be admitted, promoted or cancelled');
}

function parseSessionId(params: JsonObject, rawSessionId: string): SessionId {
  if (!SESSION_ID_PATTERN.test(rawSessionId)) {
    throw new HttpError(400, 'INVALID_SESSION_ID', 'session id is malformed');
  }
  void params;
  return rawSessionId as SessionId;
}

/**
 * Local HTTP + SSE API skeleton (§8.1): sessions, durable prompt admission,
 * inbox listing/cancel, event reads and an SSE `session.event` stream with
 * `after` cursor replay. Clients hold no session state.
 */
export class HostHttpServer {
  private readonly store: EventStore;
  private readonly defaultWorkspaceRoots: string[];
  private readonly hostVersion: string;
  private readonly heartbeatMs: number;
  private readonly sessionManager?: SessionManager;
  private readonly snapshots: ShadowGitSnapshots;
  private readonly extensions?: ExtensionRegistry;
  private readonly mcp?: McpClientManager;
  private readonly blobStore: BlobStore;
  private readonly fixtures: FixtureStore;
  private readonly clientToken?: string;
  private readonly sseMaxBufferedFrames: number;
  private readonly server: Server;
  private readonly activeStreams = new Set<ServerResponse>();
  private listening = false;

  constructor(options: HostHttpServerOptions) {
    this.store = options.store;
    this.defaultWorkspaceRoots = [...(options.defaultWorkspaceRoots ?? [])];
    this.hostVersion = options.hostVersion ?? HOST_VERSION;
    this.heartbeatMs = options.heartbeatMs ?? 15000;
    this.sessionManager = options.sessionManager;
    this.extensions = options.extensions;
    this.mcp = options.mcp;
    this.blobStore = options.blobStore ?? new BlobStore();
    this.fixtures = options.fixtures ?? options.sessionManager?.fixtures ?? new FixtureStore();
    this.sseMaxBufferedFrames = Math.max(1, Math.floor(options.sseMaxBufferedFrames ?? 256));
    if (options.clientToken !== undefined && options.clientToken.length > 0) {
      this.clientToken = options.clientToken;
    } else if (options.clientTokenPath !== undefined) {
      this.clientToken = randomUUID();
    }
    if (options.clientTokenPath !== undefined && this.clientToken !== undefined) {
      mkdirSync(dirname(options.clientTokenPath), { recursive: true });
      writeFileSync(options.clientTokenPath, `${this.clientToken}\n`, { mode: 0o600 });
      chmodSync(options.clientTokenPath, 0o600);
    }
    this.snapshots =
      options.snapshotService ??
      options.sessionManager?.snapshots ??
      new ShadowGitSnapshots(this.store, options.snapshotRoot !== undefined ? { rootDir: options.snapshotRoot } : {});
    this.server = createServer((req, res) => {
      void this.handleRequest(req, res).catch((error: unknown) => {
        if (res.headersSent) {
          res.end();
          return;
        }
        if (error instanceof HttpError) {
          sendError(res, error);
        } else {
          sendError(res, new HttpError(500, 'INTERNAL_ERROR', (error as Error).message));
        }
      });
    });
  }

  start(port = 0, host = '127.0.0.1'): Promise<{ port: number; url: string }> {
    return new Promise((resolve, reject) => {
      const onError = (error: Error) => {
        this.server.off('listening', onListening);
        reject(error);
      };
      const onListening = () => {
        this.server.off('error', onError);
        this.listening = true;
        const address = this.server.address() as AddressInfo;
        resolve({ port: address.port, url: `http://${host}:${address.port}` });
      };
      this.server.once('error', onError);
      this.server.once('listening', onListening);
      this.server.listen(port, host);
    });
  }

  async close(): Promise<void> {
    if (this.sessionManager !== undefined) {
      await this.sessionManager.closeAll();
    }
    for (const stream of this.activeStreams) {
      try {
        stream.end();
      } catch {
        // ignore already-closed streams
      }
    }
    this.activeStreams.clear();
    await new Promise<void>((resolve, reject) => {
      if (!this.listening) {
        resolve();
        return;
      }
      this.listening = false;
      this.server.close((error) => {
        if (error && (error as NodeJS.ErrnoException).code !== 'ERR_SERVER_NOT_RUNNING') reject(error);
        else resolve();
      });
      this.server.closeAllConnections?.();
    });
  }

  private async handleRequest(req: IncomingMessage, res: ServerResponse): Promise<void> {
    const method = req.method ?? 'GET';
    const url = new URL(req.url ?? '/', 'http://tainted.invalid');
    const segments = url.pathname.split('/').filter((part) => part.length > 0).map(decodeURIComponent);

    if (method === 'GET' && segments.length === 1 && segments[0] === 'health') {
      sendJson(res, 200, { ok: true, service: 'ruyi-host', version: this.hostVersion });
      return;
    }

    // Cross-origin CSRF / DNS-rebinding guard for local daemon (§8.2).
    const origin = req.headers['origin'];
    if (typeof origin === 'string' && origin.length > 0) {
      let allowedOrigin = false;
      try {
        const parsedOrigin = new URL(origin);
        allowedOrigin =
          parsedOrigin.hostname === '127.0.0.1' ||
          parsedOrigin.hostname === 'localhost' ||
          parsedOrigin.hostname === '::1';
      } catch {
        allowedOrigin = false;
      }
      if (!allowedOrigin) {
        throw new HttpError(403, 'ORIGIN_DENIED', 'cross-origin request rejected');
      }
    }

    // Optional Bearer client-token auth (§8.2).
    if (this.clientToken !== undefined) {
      const auth = req.headers['authorization'];
      const expected = Buffer.from(`Bearer ${this.clientToken}`, 'utf8');
      const actual = Buffer.from(typeof auth === 'string' ? auth : '', 'utf8');
      const match = expected.length === actual.length && timingSafeEqual(expected, actual);
      if (!match) {
        throw new HttpError(401, 'UNAUTHORIZED', 'valid Bearer client token required');
      }
    }

    if (method === 'GET' && segments.length === 1 && segments[0] === 'openapi.json') {
      sendJson(res, 200, buildOpenApiSpec(this.hostVersion));
      return;
    }

    if (segments[0] === 'fixtures') {
      if (segments.length === 1 && method === 'GET') {
        sendJson(res, 200, this.fixtures.exportFile());
        return;
      }
      if (segments.length === 2 && segments[1] === 'import' && method === 'POST') {
        const body = await readJsonBody(req);
        const imported = FixtureStore.fromFile(body);
        const exported = imported.exportFile();
        for (const item of exported.llm) this.fixtures.recordLlm(item);
        for (const [k, v] of Object.entries(exported.effects)) this.fixtures.recordEffect(k, v);
        for (const t of exported.clock) this.fixtures.recordClock(t);
        sendJson(res, 200, {
          ok: true,
          imported: {
            llm: exported.llm.length,
            effects: Object.keys(exported.effects).length,
            clock: exported.clock.length,
          },
        });
        return;
      }
    }

    if (segments[0] === 'blobs') {
      if (segments.length === 1 && method === 'GET') {
        sendJson(res, 200, {
          blobs: this.store.listBlobs(),
          totalBytes: this.store.totalBlobBytes(),
        });
        return;
      }
      if (segments.length === 2 && segments[1] === 'gc' && method === 'POST') {
        const body = await readJsonBody(req);
        const gracePeriodMs =
          isRecord(body) && typeof body['gracePeriodMs'] === 'number' && Number.isFinite(body['gracePeriodMs']) && body['gracePeriodMs'] >= 0
            ? body['gracePeriodMs']
            : undefined;
        const result = this.blobStore.collectGarbage(this.store, {
          ...(gracePeriodMs !== undefined ? { gracePeriodMs } : {}),
        });
        sendJson(res, 200, result);
        return;
      }
      if (segments.length === 2 && method === 'GET') {
        const hash = segments[1] ?? '';
        if (!/^[a-f0-9]{64}$/.test(hash)) {
          throw new HttpError(400, 'INVALID_BLOB_HASH', 'blob hash must be 64 lowercase hex characters');
        }
        const meta = this.store.getBlob(hash);
        if (meta === undefined || !this.blobStore.has(hash)) {
          throw new HttpError(404, 'BLOB_NOT_FOUND', `unknown blob: ${hash}`);
        }
        const data = this.blobStore.get(hash);
        res.writeHead(200, {
          'content-type': 'application/octet-stream',
          'content-length': data.length,
          'x-ruyi-blob-kind': meta.kind,
        });
        res.end(data);
        return;
      }
    }

    if (segments[0] === 'sessions') {
      if (segments.length === 1) {
        if (method === 'POST') {
          await this.createSession(req, res);
          return;
        }
        if (method === 'GET') {
          const includeArchived = url.searchParams.get('includeArchived') !== 'false';
          sendJson(res, 200, { sessions: this.store.listSessions({ includeArchived }) });
          return;
        }
      }
      const sessionId = parseSessionId({}, segments[1] ?? '');
      const requireSession = (): void => {
        if (!this.store.hasSession(sessionId)) {
          throw new HttpError(404, 'SESSION_NOT_FOUND', `unknown session: ${sessionId}`);
        }
      };
      if (segments.length === 2 && method === 'GET') {
        requireSession();
        const live = this.sessionManager?.get(sessionId);
        const stored = this.store.getSession(sessionId);
        const storedHeader = stored?.header;
        const storedMode =
          typeof storedHeader === 'object' && storedHeader !== null && !Array.isArray(storedHeader)
            ? parseEffectMode((storedHeader as Record<string, unknown>)['mode'])
            : undefined;
        sendJson(res, 200, {
          sessionId,
          mode: live?.mode ?? storedMode ?? 'real',
          archivedAt: stored?.archivedAt ?? null,
          parentId: stored?.parentId ?? null,
        });
        return;
      }
      if (segments.length === 2 && method === 'DELETE') {
        requireSession();
        const live = this.sessionManager?.get(sessionId);
        if (live !== undefined) await live.stop();
        const deleted = this.store.deleteSession(sessionId);
        sendJson(res, 200, { deleted, sessionId });
        return;
      }
      if (segments.length === 3 && segments[2] === 'archive' && method === 'POST') {
        requireSession();
        const body = await readJsonBody(req);
        const archived = !(isRecord(body) && body['archived'] === false);
        if (archived) {
          const live = this.sessionManager?.get(sessionId);
          if (live !== undefined) await live.stop();
        }
        const result = this.store.archiveSession(sessionId, { archived });
        sendJson(res, 200, result);
        return;
      }
      if (segments.length === 3 && segments[2] === 'export' && method === 'GET') {
        requireSession();
        const format = url.searchParams.get('format');
        if (format === 'jsonl') {
          const jsonl = this.store.exportSessionJsonl(sessionId);
          res.writeHead(200, {
            'content-type': 'application/x-ndjson; charset=utf-8',
            'content-length': Buffer.byteLength(jsonl),
          });
          res.end(jsonl);
          return;
        }
        sendJson(res, 200, this.store.exportSession(sessionId));
        return;
      }
      if (segments.length === 3 && segments[2] === 'control' && method === 'POST') {
        requireSession();
        const body = await readJsonBody(req);
        if (!isRecord(body)) throw new HttpError(400, 'INVALID_BODY', 'body must be an object');
        const action = body['action'];
        if (action !== 'mode.set' && action !== 'compact' && action !== 'revert') {
          throw new HttpError(400, 'INVALID_CONTROL', 'action must be "mode.set", "compact", or "revert"');
        }
        const idempotencyKey =
          typeof body['idempotencyKey'] === 'string' && body['idempotencyKey'].length > 0
            ? body['idempotencyKey']
            : undefined;
        const admitted = this.store.admitInput(sessionId, {
          delivery: parseDelivery(body['delivery']),
          kind: 'control',
          ...(idempotencyKey !== undefined ? { idempotencyKey } : {}),
          content: { action, params: isRecord(body['params']) ? body['params'] : body },
          source: { kind: 'control' },
        });
        if (body['apply'] === false || admitted.duplicate) {
          sendJson(res, 202, {
            inputId: admitted.input.inputId,
            action,
            status: admitted.input.status,
            admittedSeq: admitted.input.admittedSeq,
            applied: false,
            duplicate: admitted.duplicate,
          });
          return;
        }
        const outcome = applyControlInput(this.store, this.snapshots, sessionId, admitted.input);
        if (!outcome.ok && outcome.error !== undefined) {
          throw new HttpError(outcome.error.status, outcome.error.code, outcome.error.message);
        }
        sendJson(res, 200, {
          inputId: outcome.inputId,
          action: outcome.action,
          applied: true,
          eventSeqs: outcome.eventSeqs ?? [],
          result: outcome.result ?? {},
        });
        return;
      }
      if (segments.length === 4 && segments[2] === 'controls' && segments[3] === 'drain' && method === 'POST') {
        requireSession();
        const results = drainControlInputs(this.store, this.snapshots, sessionId);
        sendJson(res, 200, { processed: results.length, results });
        return;
      }
      if (segments.length === 3 && segments[2] === 'resume' && method === 'POST') {
        requireSession();
        if (this.sessionManager === undefined) {
          throw new HttpError(409, 'SESSION_MANAGER_UNAVAILABLE', 'no session manager is configured');
        }
        if (this.sessionManager.get(sessionId) !== undefined) {
          throw new HttpError(409, 'SESSION_ALREADY_LIVE', `session is already running: ${sessionId}`);
        }
        const roots =
          this.store.listSessions().find((session) => session.sessionId === sessionId)?.workspaceRoots ?? [];
        let live;
        try {
          live = await this.sessionManager.createSession(sessionId, roots);
        } catch (error) {
          throw new HttpError(500, 'KERNEL_START_FAILED', (error as Error).message);
        }
        sendJson(res, 200, { sessionId, workspaceRoots: roots, resumed: true, recovery: live.recovery });
        return;
      }
      if (segments.length === 3 && segments[2] === 'policy' && method === 'GET') {
        requireSession();
        sendJson(res, 200, this.policyPayload(sessionId));
        return;
      }
      if (segments.length === 5 && segments[2] === 'rules' && segments[4] === 'remove' && method === 'POST') {
        requireSession();
        const ruleId = segments[3] ?? '';
        const live = this.sessionManager?.get(sessionId);
        if (live !== undefined) {
          const outcome = live.server.removeSavedRule(ruleId);
          if (!outcome.ok) throw new HttpError(outcome.status, outcome.code, outcome.message);
          sendJson(res, 200, { ok: true, ruleId, policyDigest: outcome.policyDigest, policy: this.policyPayload(sessionId) });
          return;
        }
        const snapshot = foldPolicySnapshot(
          this.store.listSessions().find((session) => session.sessionId === sessionId)?.workspaceRoots ?? [],
          this.store.readAll(sessionId),
        );
        if (!snapshot.savedRules.some((rule) => rule.ruleId === ruleId)) {
          throw new HttpError(404, 'RULE_NOT_FOUND', `unknown saved rule: ${ruleId}`);
        }
        this.store.append(sessionId, [
          { type: 'permission/rule-removed', data: { ruleId: ruleId as RuleId } },
        ]);
        sendJson(res, 200, { ok: true, ruleId, policy: this.policyPayload(sessionId) });
        return;
      }
      if (segments.length === 3 && segments[2] === 'prompt' && method === 'POST') {
        requireSession();
        await this.admitPrompt(req, res, sessionId);
        return;
      }
      if (segments.length === 3 && segments[2] === 'inputs' && method === 'GET') {
        requireSession();
        const status = parseStatus(url.searchParams.get('status'));
        sendJson(res, 200, { inputs: this.store.listInputs(sessionId, status) });
        return;
      }
      if (segments.length === 5 && segments[2] === 'inputs' && segments[4] === 'cancel' && method === 'POST') {
        requireSession();
        await this.cancelInput(req, res, sessionId, segments[3] ?? '');
        return;
      }
      if (segments.length === 3 && segments[2] === 'approvals' && method === 'GET') {
        requireSession();
        const live = this.sessionManager?.get(sessionId);
        sendJson(res, 200, { approvals: live?.server.listPendingApprovals() ?? [] });
        return;
      }
      if (segments.length === 5 && segments[2] === 'approvals' && segments[4] === 'respond' && method === 'POST') {
        requireSession();
        const live = this.sessionManager?.get(sessionId);
        if (live === undefined) throw new HttpError(409, 'SESSION_NOT_LIVE', 'session has no live kernel process');
        const body = await readJsonBody(req);
        if (!isRecord(body)) throw new HttpError(400, 'INVALID_BODY', 'body must be an object');
        const outcome = live.server.respondApproval(segments[3] ?? '', body);
        if (!outcome.ok) throw new HttpError(outcome.status, outcome.code, outcome.message);
        sendJson(res, 200, outcome.result);
        return;
      }
      if (segments.length === 3 && segments[2] === 'questions' && method === 'GET') {
        requireSession();
        const live = this.sessionManager?.get(sessionId);
        sendJson(res, 200, { questions: live?.server.listPendingQuestions() ?? [] });
        return;
      }
      if (segments.length === 5 && segments[2] === 'questions' && segments[4] === 'answer' && method === 'POST') {
        requireSession();
        const live = this.sessionManager?.get(sessionId);
        if (live === undefined) throw new HttpError(409, 'SESSION_NOT_LIVE', 'session has no live kernel process');
        const body = await readJsonBody(req);
        if (!isRecord(body)) throw new HttpError(400, 'INVALID_BODY', 'body must be an object');
        const outcome = live.server.answerQuestion(segments[3] ?? '', body);
        if (!outcome.ok) throw new HttpError(outcome.status, outcome.code, outcome.message);
        sendJson(res, 200, outcome.result);
        return;
      }
      if (segments.length === 3 && segments[2] === 'snapshots' && method === 'GET') {
        requireSession();
        sendJson(res, 200, { snapshots: this.snapshots.listSnapshotEvents(sessionId) });
        return;
      }
      if (segments.length === 4 && segments[2] === 'snapshots' && segments[3] === 'gc' && method === 'POST') {
        requireSession();
        const body = await readJsonBody(req);
        const retainSteps =
          isRecord(body) && typeof body['retainSteps'] === 'number' && Number.isInteger(body['retainSteps']) && body['retainSteps'] >= 1
            ? body['retainSteps']
            : undefined;
        sendJson(res, 200, this.snapshots.collectGarbage(sessionId, { ...(retainSteps !== undefined ? { retainSteps } : {}) }));
        return;
      }
      if (segments.length === 3 && segments[2] === 'jobs' && method === 'GET') {
        requireSession();
        sendJson(res, 200, { jobs: this.store.listJobs(sessionId) });
        return;
      }
      if (segments.length === 4 && segments[2] === 'jobs' && method === 'GET') {
        requireSession();
        const jobId = segments[3] ?? '';
        const job = this.store.getJob(jobId);
        if (job === undefined || job.sessionId !== sessionId) {
          throw new HttpError(404, 'JOB_NOT_FOUND', `unknown job: ${jobId}`);
        }
        sendJson(res, 200, { job });
        return;
      }
      if (segments.length === 5 && segments[2] === 'jobs' && segments[4] === 'output' && method === 'GET') {
        requireSession();
        const jobId = segments[3] ?? '';
        const job = this.store.getJob(jobId);
        if (job === undefined || job.sessionId !== sessionId) {
          throw new HttpError(404, 'JOB_NOT_FOUND', `unknown job: ${jobId}`);
        }
        const offsetRaw = url.searchParams.get('offset');
        const limitRaw = url.searchParams.get('limit');
        let offset = 0;
        let limit = 65_536;
        if (offsetRaw !== null) {
          const parsed = Number(offsetRaw);
          if (!Number.isInteger(parsed) || parsed < 0) {
            throw new HttpError(400, 'INVALID_OFFSET', 'offset must be a non-negative integer');
          }
          offset = parsed;
        }
        if (limitRaw !== null) {
          const parsed = Number(limitRaw);
          if (!Number.isInteger(parsed) || parsed < 1 || parsed > 1_048_576) {
            throw new HttpError(400, 'INVALID_LIMIT', 'limit must be an integer between 1 and 1048576');
          }
          limit = parsed;
        }
        const liveMgr = this.sessionManager?.get(sessionId)?.server.getJobManager();
        if (job.status === 'running') {
          const liveSlice = liveMgr?.peekOutput(jobId, offset, limit);
          if (liveSlice !== undefined) {
            sendJson(res, 200, {
              jobId,
              status: job.status,
              live: true,
              available: true,
              ...liveSlice,
            });
            return;
          }
        }
        const blobHash = job.outputBlob;
        const candidateStore =
          blobHash !== null && liveMgr?.blobs.has(blobHash)
            ? liveMgr.blobs
            : blobHash !== null && this.blobStore.has(blobHash)
              ? this.blobStore
              : undefined;
        if (blobHash === null || candidateStore === undefined) {
          sendJson(res, 200, {
            jobId,
            status: job.status,
            live: false,
            available: false,
            content: '',
            offset: 0,
            nextOffset: 0,
            totalBytes: 0,
            truncated: false,
            eof: job.status !== 'running',
            ...(blobHash !== null ? { outputBlob: blobHash } : {}),
          });
          return;
        }
        const buf = candidateStore.get(blobHash);
        const totalBytes = buf.length;
        const start = Math.min(offset, totalBytes);
        const end = Math.min(start + limit, totalBytes);
        sendJson(res, 200, {
          jobId,
          status: job.status,
          live: false,
          available: true,
          outputBlob: blobHash,
          content: buf.subarray(start, end).toString('utf8'),
          offset: start,
          nextOffset: end,
          totalBytes,
          truncated: end < totalBytes,
          eof: end >= totalBytes,
        });
        return;
      }
      if (segments.length === 5 && segments[2] === 'jobs' && segments[4] === 'input' && method === 'POST') {
        requireSession();
        const jobId = segments[3] ?? '';
        const job = this.store.getJob(jobId);
        if (job === undefined || job.sessionId !== sessionId) {
          throw new HttpError(404, 'JOB_NOT_FOUND', `unknown job: ${jobId}`);
        }
        const body = await readJsonBody(req);
        if (!isRecord(body) || typeof body['data'] !== 'string') {
          throw new HttpError(400, 'INVALID_BODY', 'body requires a string data field');
        }
        if (job.status !== 'running') {
          throw new HttpError(409, 'JOB_NOT_RUNNING', `job is not running: ${jobId}`);
        }
        const liveMgr = this.sessionManager?.get(sessionId)?.server.getJobManager();
        if (liveMgr === undefined) {
          throw new HttpError(409, 'JOB_NOT_LIVE', `job has no live process manager: ${jobId}`);
        }
        const written = liveMgr.writeInput(jobId, body['data']);
        if (!written.ok) {
          throw new HttpError(written.status, written.code, written.message);
        }
        sendJson(res, 200, { ok: true, jobId, bytes: written.bytes });
        return;
      }
      if (segments.length === 5 && segments[2] === 'jobs' && segments[4] === 'kill' && method === 'POST') {
        requireSession();
        const jobId = segments[3] ?? '';
        const job = this.store.getJob(jobId);
        if (job === undefined || job.sessionId !== sessionId) {
          throw new HttpError(404, 'JOB_NOT_FOUND', `unknown job: ${jobId}`);
        }
        if (job.status !== 'running') {
          sendJson(res, 200, { ok: true, jobId, alreadyEnded: true, status: job.status });
          return;
        }
        const live = this.sessionManager?.get(sessionId);
        let killed = false;
        if (live !== undefined) {
          killed = live.server.getJobManager()?.killJob(jobId, 'http_kill') ?? false;
        }
        if (!killed) {
          if (job.pgid !== null && job.pgid > 1 && job.pgid !== process.pid && job.pgid !== process.ppid) {
            try {
              process.kill(-job.pgid, 'SIGTERM');
            } catch {
              // already gone
            }
          }
          this.store.finishJob(jobId, 'killed', Date.now(), null, job.outputBlob);
          this.store.append(sessionId, [{ type: 'job/killed', data: { jobId: jobId as never, reason: 'http_kill' } }]);
          killed = true;
        }
        sendJson(res, 200, { ok: true, jobId, killed });
        return;
      }
      if (segments.length === 3 && segments[2] === 'reverts' && method === 'GET') {
        requireSession();
        const events = this.store.readAll(sessionId);
        const state = foldRevertState(events);
        sendJson(res, 200, {
          reverts: this.store.listReverts(sessionId),
          staged: state.staged,
          ranges: state.ranges,
          events: events.filter((event) => event.type.startsWith('revert/')),
        });
        return;
      }
      if (segments.length === 4 && segments[2] === 'revert' && segments[3] === 'stage' && method === 'POST') {
        requireSession();
        const body = await readJsonBody(req);
        if (!isRecord(body)) throw new HttpError(400, 'INVALID_BODY', 'body must be an object');
        try {
          const result = stageRevert({
            store: this.store,
            snapshots: this.snapshots,
            sessionId,
            targetSeq: body['targetSeq'],
            snapshotId: body['snapshotId'],
            paths: body['paths'],
          });
          sendJson(res, 200, result);
        } catch (error) {
          if (error instanceof RevertError) throw new HttpError(error.status, error.code, error.message);
          throw error;
        }
        return;
      }
      if (segments.length === 4 && segments[2] === 'revert' && segments[3] === 'commit' && method === 'POST') {
        requireSession();
        const body = await readJsonBody(req);
        if (!isRecord(body)) throw new HttpError(400, 'INVALID_BODY', 'body must be an object');
        try {
          const result = commitRevert({ store: this.store, sessionId, targetSeq: body['targetSeq'] });
          sendJson(res, 200, result);
        } catch (error) {
          if (error instanceof RevertError) throw new HttpError(error.status, error.code, error.message);
          throw error;
        }
        return;
      }
      if (
        segments.length === 4 &&
        segments[2] === 'revert' &&
        (segments[3] === 'cancel' || segments[3] === 'redo') &&
        method === 'POST'
      ) {
        requireSession();
        const body = await readJsonBody(req);
        if (!isRecord(body)) throw new HttpError(400, 'INVALID_BODY', 'body must be an object');
        try {
          const result = cancelRevert({
            store: this.store,
            snapshots: this.snapshots,
            sessionId,
            targetSeq: body['targetSeq'],
          });
          sendJson(res, 200, result);
        } catch (error) {
          if (error instanceof RevertError) throw new HttpError(error.status, error.code, error.message);
          throw error;
        }
        return;
      }
      if (segments.length === 3 && segments[2] === 'events' && method === 'GET') {
        requireSession();
        const after = parseAfter(url);
        const events = this.store.readAll(sessionId).filter((event) => event.seq > after);
        sendJson(res, 200, { events });
        return;
      }
      if (segments.length === 3 && segments[2] === 'history' && method === 'GET') {
        requireSession();
        const events = projectConversationEvents(this.store.readAll(sessionId));
        sendJson(res, 200, { sessionId, events });
        return;
      }
      if (segments.length === 3 && segments[2] === 'fork' && method === 'POST') {
        requireSession();
        const body = await readJsonBody(req);
        if (!isRecord(body)) throw new HttpError(400, 'INVALID_BODY', 'body must be an object');
        const requestedChild = body['childSessionId'];
        const childId =
          typeof requestedChild === 'string' && SESSION_ID_PATTERN.test(requestedChild)
            ? (requestedChild as SessionId)
            : (`ses_${randomUUID()}` as SessionId);
        const upToSeq =
          typeof body['upToSeq'] === 'number' && Number.isInteger(body['upToSeq']) && body['upToSeq'] >= 0
            ? body['upToSeq']
            : undefined;
        if (this.store.hasSession(childId)) {
          throw new HttpError(409, 'SESSION_EXISTS', `session already exists: ${childId}`);
        }
        const forked = this.store.forkSession(sessionId, childId, {
          ...(upToSeq !== undefined ? { upToSeq } : {}),
        });
        sendJson(res, 201, { parentSessionId: sessionId, ...forked });
        return;
      }
      if (segments.length === 3 && segments[2] === 'mode' && method === 'POST') {
        requireSession();
        const body = await readJsonBody(req);
        if (!isRecord(body)) throw new HttpError(400, 'INVALID_BODY', 'body must be an object');
        const admitted = this.store.admitInput(sessionId, {
          delivery: 'steer',
          kind: 'control',
          content: { action: 'mode.set', params: body },
          source: { kind: 'control' },
        });
        const outcome = applyControlInput(this.store, this.snapshots, sessionId, admitted.input);
        if (!outcome.ok && outcome.error !== undefined) {
          throw new HttpError(outcome.error.status, outcome.error.code, outcome.error.message);
        }
        sendJson(res, 200, {
          ok: true,
          inputId: outcome.inputId,
          seqs: outcome.eventSeqs ?? [],
          policy: this.policyPayload(sessionId),
        });
        return;
      }
      if (segments.length === 3 && segments[2] === 'interrupt' && method === 'POST') {
        requireSession();
        const admitted = this.store.listInputs(sessionId, 'admitted');
        const cancelledIds: string[] = [];
        for (const item of admitted) {
          if (this.store.cancelInput(sessionId, item.inputId, 'interrupted')) {
            cancelledIds.push(item.inputId);
          }
        }
        sendJson(res, 200, { ok: true, cancelledInputIds: cancelledIds });
        return;
      }
      if (segments.length === 3 && segments[2] === 'metrics' && method === 'GET') {
        requireSession();
        sendJson(res, 200, computeSessionMetrics(sessionId, this.store.readAll(sessionId)));
        return;
      }
      if (segments.length === 4 && segments[2] === 'export' && segments[3] === 'jsonl' && method === 'GET') {
        requireSession();
        const jsonl = exportMetricsJsonl(sessionId, this.store.readAll(sessionId));
        res.writeHead(200, {
          'content-type': 'application/x-ndjson; charset=utf-8',
          'content-length': Buffer.byteLength(jsonl),
        });
        res.end(jsonl);
        return;
      }
      if (segments.length === 4 && segments[2] === 'export' && segments[3] === 'otel' && method === 'GET') {
        requireSession();
        sendJson(res, 200, exportOtelTraces(sessionId, this.store.readAll(sessionId)));
        return;
      }
      if (segments.length === 3 && segments[2] === 'extensions' && method === 'GET') {
        requireSession();
        sendJson(
          res,
          200,
          this.extensions?.summary() ?? {
            promptSections: 0,
            skills: [],
            presets: [],
            subagents: [],
            tools: [],
            rejections: [],
          },
        );
        return;
      }
      if (segments.length === 3 && segments[2] === 'mcp' && method === 'GET') {
        requireSession();
        sendJson(res, 200, {
          servers: this.mcp?.listServers() ?? [],
          tools: this.mcp?.listTools() ?? [],
          rejections: this.mcp?.rejections ?? [],
        });
        return;
      }
      if (segments.length === 3 && segments[2] === 'stream' && method === 'GET') {
        requireSession();
        const after = parseAfter(url);
        this.streamEvents(req, res, sessionId, after);
        return;
      }
    }

    throw new HttpError(404, 'NOT_FOUND', `no route for ${method} ${url.pathname}`);
  }

  private policyPayload(sessionId: SessionId): object {
    const live = this.sessionManager?.get(sessionId);
    if (live !== undefined) return live.server.getPolicyView();
    const roots = this.store.listSessions().find((session) => session.sessionId === sessionId)?.workspaceRoots ?? [];
    const snapshot = foldPolicySnapshot(roots, this.store.readAll(sessionId));
    return {
      policyDigest: policyDigestOf(snapshot),
      preset: snapshot.preset,
      approval: snapshot.approval,
      savedRules: savedRulesOf(snapshot),
      rules: snapshot.savedRules,
      workspaceRoots: snapshot.workspaceRoots,
    };
  }

  private async createSession(req: IncomingMessage, res: ServerResponse): Promise<void> {
    const body = await readJsonBody(req);
    if (!isRecord(body)) throw new HttpError(400, 'INVALID_BODY', 'body must be an object');
    let workspaceRoots = this.defaultWorkspaceRoots;
    if (body['workspaceRoots'] !== undefined) {
      if (
        !Array.isArray(body['workspaceRoots']) ||
        !body['workspaceRoots'].every((item) => typeof item === 'string' && item.length > 0)
      ) {
        throw new HttpError(400, 'INVALID_WORKSPACE_ROOTS', 'workspaceRoots must be an array of non-empty strings');
      }
      workspaceRoots = body['workspaceRoots'] as string[];
    }
    let requestedMode: EffectMode | undefined;
    if (body['mode'] !== undefined) {
      requestedMode = parseEffectMode(body['mode']);
      if (requestedMode === undefined) {
        throw new HttpError(400, 'INVALID_MODE', 'mode must be "real", "dry-run" or "replay"');
      }
    }
    const requestedId = body['sessionId'];
    let sessionId: SessionId;
    if (requestedId === undefined) {
      sessionId = `ses_${randomUUID()}` as SessionId;
    } else if (typeof requestedId === 'string' && SESSION_ID_PATTERN.test(requestedId)) {
      sessionId = requestedId as SessionId;
    } else {
      throw new HttpError(400, 'INVALID_SESSION_ID', 'sessionId is malformed');
    }
    if (this.store.hasSession(sessionId)) {
      throw new HttpError(409, 'SESSION_EXISTS', `session already exists: ${sessionId}`);
    }
    const mode: EffectMode = requestedMode ?? 'real';
    if (this.sessionManager !== undefined) {
      try {
        await this.sessionManager.createSession(sessionId, workspaceRoots, {
          ...(requestedMode !== undefined ? { mode: requestedMode } : {}),
        });
      } catch (error) {
        throw new HttpError(500, 'KERNEL_START_FAILED', (error as Error).message);
      }
    } else {
      this.store.openSession(sessionId, workspaceRoots, { header: { mode } });
    }
    sendJson(res, 201, { sessionId, workspaceRoots, formatVersion: SESSION_FORMAT_VERSION, mode });
  }

  private async admitPrompt(req: IncomingMessage, res: ServerResponse, sessionId: SessionId): Promise<void> {
    const body = await readJsonBody(req);
    if (!isRecord(body)) throw new HttpError(400, 'INVALID_BODY', 'body must be an object');
    const text = body['text'];
    if (typeof text !== 'string' || text.trim().length === 0) {
      throw new HttpError(400, 'INVALID_TEXT', 'text must be a non-empty string');
    }
    const delivery = parseDelivery(body['delivery']);
    const kind = parseKind(body['kind']);
    let idempotencyKey: string | undefined;
    if (body['idempotencyKey'] !== undefined) {
      if (typeof body['idempotencyKey'] !== 'string' || body['idempotencyKey'].length === 0) {
        throw new HttpError(400, 'INVALID_IDEMPOTENCY_KEY', 'idempotencyKey must be a non-empty string');
      }
      idempotencyKey = body['idempotencyKey'];
    }
    const revertState = foldRevertState(this.store.readAll(sessionId));
    let committedRevert: { targetSeq: number; snapshotId: string; committedSeq: number } | undefined;
    if (revertState.staged !== null) {
      try {
        committedRevert = commitRevert({ store: this.store, sessionId, targetSeq: revertState.staged.targetSeq }).committed;
      } catch (error) {
        if (error instanceof RevertError) throw new HttpError(error.status, error.code, error.message);
        throw error;
      }
    }
    const result = this.store.admitInput(sessionId, {
      delivery,
      kind,
      ...(idempotencyKey !== undefined ? { idempotencyKey } : {}),
      content: { text },
      source: { kind: 'user' },
    });
    sendJson(res, 202, {
      ...(committedRevert !== undefined ? { committedRevert } : {}),
      inputId: result.input.inputId,
      delivery: result.input.delivery,
      status: result.input.status,
      admittedSeq: result.input.admittedSeq,
      admittedAt: result.input.admittedAt,
      duplicate: result.duplicate,
    });
  }

  private async cancelInput(
    req: IncomingMessage,
    res: ServerResponse,
    sessionId: SessionId,
    inputId: string,
  ): Promise<void> {
    const body = await readJsonBody(req);
    if (!isRecord(body)) throw new HttpError(400, 'INVALID_BODY', 'body must be an object');
    const reason = typeof body['reason'] === 'string' && body['reason'].length > 0 ? body['reason'] : 'cancelled';
    const existing = this.store.getInput(sessionId, inputId);
    if (existing === undefined) throw new HttpError(404, 'INPUT_NOT_FOUND', `unknown input: ${inputId}`);
    if (existing.status !== 'admitted') {
      throw new HttpError(409, 'INPUT_NOT_ADMITTED', `input is ${existing.status}, not admitted`);
    }
    const cancelled = this.store.cancelInput(sessionId, inputId, reason);
    if (!cancelled) throw new HttpError(409, 'INPUT_NOT_ADMITTED', 'input could not be cancelled');
    sendJson(res, 200, { cancelled: true, inputId });
  }

  private streamEvents(req: IncomingMessage, res: ServerResponse, sessionId: SessionId, after: number): void {
    res.writeHead(200, {
      'content-type': 'text/event-stream; charset=utf-8',
      'cache-control': 'no-cache, no-transform',
      connection: 'keep-alive',
      'x-accel-buffering': 'no',
    });
    res.flushHeaders();
    this.activeStreams.add(res);
    let lastSent = after;
    let backpressureCount = 0;
    const writeEvent = (event: SessionEvent): void => {
      if (res.writableEnded || event.seq <= lastSent) return;
      if (res.writableNeedDrain || backpressureCount > 0) {
        backpressureCount += 1;
        if (backpressureCount > this.sseMaxBufferedFrames) {
          cleanup();
          res.end();
          return;
        }
      }
      lastSent = event.seq;
      const ok = res.write(`id: ${event.seq}\nevent: session.event\ndata: ${JSON.stringify(event)}\n\n`);
      if (ok) backpressureCount = 0;
      else backpressureCount += 1;
    };
    const onDrain = (): void => {
      backpressureCount = 0;
    };
    res.on('drain', onDrain);
    for (const event of this.store.readAll(sessionId)) writeEvent(event);
    const unsubscribe = this.store.onEvent((eventSessionId, event) => {
      if (eventSessionId === sessionId) writeEvent(event);
    });
    const heartbeat = setInterval(() => {
      if (!res.writableEnded) res.write(': heartbeat\n\n');
    }, this.heartbeatMs);
    heartbeat.unref?.();
    const cleanup = (): void => {
      clearInterval(heartbeat);
      res.off('drain', onDrain);
      unsubscribe();
      this.activeStreams.delete(res);
    };
    req.on('close', cleanup);
    res.on('close', cleanup);
    void sessionId;
  }
}
