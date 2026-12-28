import { randomUUID } from 'node:crypto';
import { realpathSync } from 'node:fs';
import { canonicalDigest, canonicalJson } from '../../../protocol/src/canonical.ts';
import type { JsonValue } from '../../../protocol/src/canonical.ts';
import type { LlmFailure, SessionId } from '../../../protocol/src/core.ts';
import type { EventInput } from '../../../protocol/src/events.ts';
import { validateEventInput } from '../../../protocol/src/events.ts';
import type { EventStore } from '../session/event-store.ts';
import { EHABI_PROTOCOL_VERSION, JSON_RPC_ERRORS } from '../../../protocol/src/ehabi.ts';
import type {
  EhabiInitializeParams,
  EhabiInitializeResult,
  EhabiLlmCallResult,
  EhabiReadResult,
  JsonRpcFailure,
  JsonRpcNotification,
  JsonRpcRequest,
  JsonRpcResponse,
  JsonRpcSuccess,
} from '../../../protocol/src/ehabi.ts';
import type { ChatAdapter, DeepSeekCallRequest } from '../adapter/deepseek/adapter.ts';
import { LlmRequestError } from '../adapter/deepseek/adapter.ts';
import { BlockAssembler, StreamProtocolError } from '../adapter/deepseek/block-assembler.ts';
import { ToolExecutor } from '../exec/tool-executor.ts';

export const HOST_VERSION = '0.1.0';

export interface EhabiHandshakeState {
  initialized: boolean;
  sessionId?: SessionId;
  sessionGrantId?: string;
  kernelVersion?: string;
  protocolVersion?: string;
}

export interface EhabiServerOptions {
  hostVersion?: string;
  workspaceRoots?: string[];
  newGrantId?: () => string;
  policyDigestFor?: (workspaceRoots: string[]) => string;
  eventStore?: EventStore;
  chatAdapter?: ChatAdapter;
  /** Receives server-to-kernel notifications such as `$/stream`. */
  sendNotification?: (message: JsonRpcNotification) => void;
  /** Optional preconfigured tool executor (tests may inject platform or clock options). */
  toolExecutor?: ToolExecutor;
}

export function genesisPolicyDigest(workspaceRoots: string[]): string {
  return canonicalDigest({
    approval: 'ask',
    preset: 'build',
    rules: [],
    savedRules: [],
    workspaceRoots: [...workspaceRoots].sort(),
  });
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

function failure(
  id: string | number | null,
  code: number,
  message: string,
  data?: Record<string, unknown>,
): JsonRpcFailure {
  return data === undefined
    ? { jsonrpc: '2.0', id, error: { code, message } }
    : { jsonrpc: '2.0', id, error: { code, message, data: data as JsonRpcFailure['error']['data'] } };
}

/**
 * Minimum EHABI JSON-RPC server for §1.3: NDJSON framing lives in framing.ts.
 * Owns request validation, the mandatory `ehabi.initialize` handshake,
 * `log.append` to the EventStore, `llm.call` over a streaming ChatAdapter
 * (`$/stream` notifications + final assembled result), `fs.read` confined to
 * workspace roots, and `$/cancelRequest` aborting active chat streams.
 */
export class EhabiServer {
  readonly state: EhabiHandshakeState = { initialized: false };
  readonly cancelRequests: { effectId: string; reason?: string }[] = [];
  private readonly hostVersion: string;
  private readonly workspaceRoots: string[];
  private readonly newGrantId: () => string;
  private readonly policyDigestFor: (workspaceRoots: string[]) => string;
  private readonly eventStore?: EventStore;
  private readonly chatAdapter?: ChatAdapter;
  private readonly sendNotification?: (message: JsonRpcNotification) => void;
  private readonly activeCalls = new Map<string, AbortController>();
  private readonly tools: ToolExecutor;

  constructor(options: EhabiServerOptions = {}) {
    this.hostVersion = options.hostVersion ?? HOST_VERSION;
    this.workspaceRoots = (options.workspaceRoots ?? []).map((root) => {
      try {
        return realpathSync(root);
      } catch {
        return root;
      }
    });
    this.newGrantId = options.newGrantId ?? (() => `grant_${randomUUID()}`);
    this.policyDigestFor = options.policyDigestFor ?? genesisPolicyDigest;
    this.eventStore = options.eventStore;
    this.chatAdapter = options.chatAdapter;
    this.sendNotification = options.sendNotification;
    this.tools = options.toolExecutor ?? new ToolExecutor(this.workspaceRoots);
  }

  handle(message: unknown): Promise<JsonRpcResponse | null> {
    if (!isRecord(message)) {
      return Promise.resolve(failure(null, JSON_RPC_ERRORS.invalidRequest, 'request must be an object'));
    }
    const id = message.id;
    if (id !== undefined && id !== null && typeof id !== 'string' && typeof id !== 'number') {
      return Promise.resolve(failure(null, JSON_RPC_ERRORS.invalidRequest, 'id must be a string or number'));
    }
    const requestId = (id ?? null) as string | number | null;
    const isNotification = id === undefined;
    if (message.jsonrpc !== '2.0' || typeof message.method !== 'string') {
      return Promise.resolve(
        isNotification ? null : failure(requestId, JSON_RPC_ERRORS.invalidRequest, 'invalid JSON-RPC 2.0 request'),
      );
    }
    const request = message as unknown as JsonRpcRequest;
    return this.dispatch(request, isNotification);
  }

  private async dispatch(request: JsonRpcRequest, isNotification: boolean): Promise<JsonRpcResponse | null> {
    const id = (request.id ?? null) as string | number | null;
    const reply = (response: JsonRpcResponse): JsonRpcResponse | null => (isNotification ? null : response);

    if (request.method === '$/cancelRequest') {
      const params = isRecord(request.params) ? request.params : {};
      const effectId = typeof params.effectId === 'string' ? params.effectId : undefined;
      const requestId =
        typeof params.requestId === 'string' || typeof params.requestId === 'number'
          ? params.requestId
          : undefined;
      if (effectId !== undefined) {
        this.cancelRequests.push({
          effectId,
          ...(typeof params.reason === 'string' ? { reason: params.reason } : {}),
        });
      }
      this.cancelActive(effectId, requestId);
      return null;
    }

    if (request.method === 'ehabi.initialize') {
      if (this.state.initialized) {
        return reply(failure(id, JSON_RPC_ERRORS.invalidRequest, 'ehabi.initialize was already called'));
      }
      return reply(this.initialize(request.params, id));
    }

    if (!this.state.initialized) {
      return reply(
        failure(id, JSON_RPC_ERRORS.invalidRequest, 'ehabi.initialize must be the first request', {
          code: 'NOT_INITIALIZED',
        }),
      );
    }

    if (request.method === 'log.append') {
      return reply(this.appendLog(request.params, id));
    }

    if (request.method === 'clock.now') {
      return reply({ jsonrpc: '2.0', id, result: { nowMs: Date.now() } });
    }

    if (request.method === 'inbox.claim') {
      return reply(await this.handleInboxClaim(request.params, id));
    }

    if (request.method === 'fs.read') {
      return reply(await this.handleFsRead(request.params, id));
    }

    if (request.method === 'fs.write') {
      const result = await this.tools.write(request.params, this.state.sessionId ?? '');
      return reply({ jsonrpc: '2.0', id, result: result as unknown as JsonValue });
    }

    if (request.method === 'fs.edit') {
      const result = await this.tools.edit(request.params, this.state.sessionId ?? '');
      return reply({ jsonrpc: '2.0', id, result: result as unknown as JsonValue });
    }

    if (request.method === 'shell.exec') {
      const result = await this.tools.shell(request.params, this.state.sessionId ?? '');
      return reply({ jsonrpc: '2.0', id, result: result as unknown as JsonValue });
    }

    if (request.method === 'llm.call') {
      const response = await this.handleLlmCall(request.params, id);
      return reply(response);
    }

    return reply(failure(id, JSON_RPC_ERRORS.methodNotFound, `unknown method: ${request.method}`));
  }

  close(): void {
    this.tools.cleanup();
  }

  private cancelActive(effectId?: string, requestId?: string | number): void {
    const controllers = new Set<AbortController>();
    if (effectId !== undefined) {
      const controller = this.activeCalls.get(`effect:${effectId}`);
      if (controller !== undefined) controllers.add(controller);
    }
    if (requestId !== undefined) {
      const controller = this.activeCalls.get(`request:${String(requestId)}`);
      if (controller !== undefined) controllers.add(controller);
    }
    for (const controller of controllers) {
      controller.abort(new Error('cancelled by client'));
    }
  }

  /**
   * EHABI inbox.claim (§2.5): read-only selection of the next eligible admitted
   * input with optional long-poll (waitMs up to 30s). The kernel logs
   * user/message with inputId; EventStore.append promotes the row atomically.
   */
  private async handleInboxClaim(params: unknown, id: string | number | null): Promise<JsonRpcResponse> {
    if (this.eventStore === undefined) {
      return failure(id, JSON_RPC_ERRORS.internalError, 'event store is not configured', {
        code: 'EVENT_STORE_UNAVAILABLE',
      });
    }
    const sessionId = this.state.sessionId;
    if (sessionId === undefined) {
      return failure(id, JSON_RPC_ERRORS.invalidRequest, 'session is not initialized');
    }
    let boundary: 'step' | 'idle' = 'idle';
    let waitMs = 0;
    if (params !== undefined && !isRecord(params)) {
      return failure(id, JSON_RPC_ERRORS.invalidParams, 'inbox.claim params must be an object');
    }
    const raw = isRecord(params) ? params : {};
    if (raw.boundary !== undefined) {
      if (raw.boundary !== 'step' && raw.boundary !== 'idle') {
        return failure(id, JSON_RPC_ERRORS.invalidParams, 'boundary must be "step" or "idle"');
      }
      boundary = raw.boundary;
    }
    if (raw.waitMs !== undefined) {
      if (typeof raw.waitMs !== 'number' || !Number.isInteger(raw.waitMs) || raw.waitMs < 0 || raw.waitMs > 30000) {
        return failure(id, JSON_RPC_ERRORS.invalidParams, 'waitMs must be an integer in 0..30000');
      }
      waitMs = raw.waitMs;
    }
    const toResult = (row: ReturnType<EventStore['peekInput']>): JsonValue => {
      if (row === null) return {};
      const text =
        typeof row.content === 'object' && row.content !== null
          ? ((row.content as Record<string, unknown>)['text'] as string | undefined) ?? ''
          : '';
      return {
        input: {
          inputId: row.inputId,
          delivery: row.delivery,
          kind: row.kind,
          text,
          admittedSeq: row.admittedSeq,
        },
      };
    };
    let row = this.eventStore.peekInput(sessionId, boundary);
    if (row === null && waitMs > 0) {
      const deadline = Date.now() + waitMs;
      for (;;) {
        const remaining = deadline - Date.now();
        if (remaining <= 0) break;
        await new Promise<void>((resolve) => {
          let settled = false;
          let timer: NodeJS.Timeout | undefined;
          let unsubscribe: (() => void) | undefined;
          const finish = (): void => {
            if (settled) return;
            settled = true;
            if (timer !== undefined) clearTimeout(timer);
            unsubscribe?.();
            resolve();
          };
          unsubscribe = this.eventStore?.onEvent((eventSessionId, event) => {
            if (eventSessionId === sessionId && event.type === 'input/admitted') finish();
          });
          timer = setTimeout(finish, remaining);
        });
        row = this.eventStore.peekInput(sessionId, boundary);
        if (row !== null) break;
      }
    }
    return { jsonrpc: '2.0', id, result: toResult(row) };
  }

  private appendLog(params: unknown, id: string | number | null): JsonRpcSuccess | JsonRpcFailure {
    if (this.eventStore === undefined) {
      return failure(id, JSON_RPC_ERRORS.internalError, 'event store is not configured', {
        code: 'EVENT_STORE_UNAVAILABLE',
      });
    }
    const sessionId = this.state.sessionId;
    if (sessionId === undefined) {
      return failure(id, JSON_RPC_ERRORS.invalidRequest, 'session is not initialized');
    }
    if (!isRecord(params) || !Array.isArray(params.events)) {
      return failure(id, JSON_RPC_ERRORS.invalidParams, 'log.append requires params.events array');
    }
    if (params.barrier !== undefined && typeof params.barrier !== 'boolean') {
      return failure(id, JSON_RPC_ERRORS.invalidParams, 'params.barrier must be boolean');
    }
    try {
      const events = params.events as EventInput[];
      for (const event of events) {
        if (!isRecord(event) || typeof event.type !== 'string' || !('data' in event)) {
          throw new Error('each event requires type and data');
        }
        validateEventInput(event as EventInput);
      }
      // EventStore runs with synchronous=FULL and commits one transaction per
      // call, so every append is already a durability barrier (barrier flag is
      // accepted for forward compatibility).
      const seqs = this.eventStore.append(sessionId, events);
      return { jsonrpc: '2.0', id, result: { seqs } };
    } catch (error) {
      return failure(id, JSON_RPC_ERRORS.invalidParams, (error as Error).message, {
        code: 'INVALID_EVENT',
      });
    }
  }

  private async handleFsRead(params: unknown, id: string | number | null): Promise<JsonRpcResponse> {
    if (!isRecord(params) || typeof params.path !== 'string' || params.path.length === 0) {
      return failure(id, JSON_RPC_ERRORS.invalidParams, 'fs.read requires params.path');
    }
    const result: EhabiReadResult = await this.tools.read(params.path);
    return { jsonrpc: '2.0', id, result: result as unknown as JsonValue };
  }

  private async handleLlmCall(params: unknown, id: string | number | null): Promise<JsonRpcResponse> {
    if (this.chatAdapter === undefined) {
      return failure(id, JSON_RPC_ERRORS.internalError, 'chat adapter is not configured', {
        code: 'ADAPTER_UNAVAILABLE',
      });
    }
    if (!isRecord(params) || !isRecord(params.request)) {
      return failure(id, JSON_RPC_ERRORS.invalidParams, 'llm.call requires params.request object');
    }
    const request = params.request;
    const config = request.config;
    if (
      !isRecord(config) ||
      typeof config.provider !== 'string' ||
      typeof config.model !== 'string' ||
      typeof config.thinkingMode !== 'string' ||
      !Array.isArray(request.messages)
    ) {
      return failure(
        id,
        JSON_RPC_ERRORS.invalidParams,
        'llm.call request requires config{provider,model,thinkingMode} and messages[]',
      );
    }
    const effectId =
      typeof params.effectId === 'string' && params.effectId.length > 0
        ? params.effectId
        : `llm_${String(id ?? 'notify')}`;
    const controller = new AbortController();
    if (id !== null) this.activeCalls.set(`request:${String(id)}`, controller);
    this.activeCalls.set(`effect:${effectId}`, controller);
    const assembler = new BlockAssembler();
    try {
      const replayPolicy = request.replayPolicy;
      const call: DeepSeekCallRequest = {
        config: config as unknown as DeepSeekCallRequest['config'],
        messages: request.messages as unknown as DeepSeekCallRequest['messages'],
        ...(Array.isArray(request.tools) ? { tools: request.tools as DeepSeekCallRequest['tools'] } : {}),
        ...(replayPolicy === 'normal' || replayPolicy === 'strip-reasoning' ? { replayPolicy } : {}),
        signal: controller.signal,
      };
      for await (const chunk of this.chatAdapter.stream(call)) {
        assembler.push(chunk);
        this.sendNotification?.({
          jsonrpc: '2.0',
          method: '$/stream',
          params: { requestId: id, effectId, chunk } as unknown as JsonValue,
        });
      }
      const assembled = assembler.result();
      const result: EhabiLlmCallResult = {
        finishReason: assembled.finishReason,
        blocks: assembled.blocks,
        blocksJson: canonicalJson(assembled.blocks as unknown as JsonValue),
        toolCalls: assembled.blocks
          .filter((block): block is Extract<typeof block, { type: 'tool-call' }> => block.type === 'tool-call')
          .map((block) => ({ id: block.id, name: block.name, argumentsRaw: block.argumentsRaw })),
        ...(assembled.failure !== undefined ? { failure: assembled.failure } : {}),
        ...(assembled.usage !== undefined ? { usage: assembled.usage } : {}),
        ...(assembled.replayState !== undefined ? { replayState: assembled.replayState } : {}),
      };
      return { jsonrpc: '2.0', id, result: result as unknown as JsonValue };
    } catch (error) {
      let finishReason: EhabiLlmCallResult['finishReason'] = 'error';
      let failurePayload: LlmFailure;
      if (error instanceof LlmRequestError) {
        failurePayload = error.failure;
        if (controller.signal.aborted || error.failure.code === 'ABORTED') finishReason = 'aborted';
      } else if (error instanceof StreamProtocolError) {
        failurePayload = { code: 'PROTOCOL_VIOLATION', message: error.message };
      } else {
        failurePayload = { code: 'TRANSPORT', message: (error as Error).message };
      }
      const result: EhabiLlmCallResult = {
        finishReason,
        failure: failurePayload,
        blocks: [],
        blocksJson: '[]',
        toolCalls: [],
      };
      return { jsonrpc: '2.0', id, result: result as unknown as JsonValue };
    } finally {
      if (id !== null) this.activeCalls.delete(`request:${String(id)}`);
      this.activeCalls.delete(`effect:${effectId}`);
    }
  }

  private initialize(params: unknown, id: string | number | null): JsonRpcSuccess | JsonRpcFailure {
    if (!isRecord(params)) {
      return failure(id, JSON_RPC_ERRORS.invalidParams, 'initialize params must be an object');
    }
    const raw = params as Partial<EhabiInitializeParams>;
    if (
      typeof raw.protocolVersion !== 'string' ||
      typeof raw.kernelVersion !== 'string' ||
      typeof raw.sessionId !== 'string' ||
      raw.sessionId.length === 0 ||
      !Array.isArray(raw.capabilities) ||
      !raw.capabilities.every((item) => typeof item === 'string')
    ) {
      return failure(id, JSON_RPC_ERRORS.invalidParams, 'invalid initialize params');
    }
    if (raw.protocolVersion !== EHABI_PROTOCOL_VERSION) {
      return failure(id, JSON_RPC_ERRORS.invalidParams, `unsupported protocolVersion: ${raw.protocolVersion}`, {
        code: 'PROTOCOL_VIOLATION',
        supported: [EHABI_PROTOCOL_VERSION],
      });
    }
    const grantId = this.newGrantId();
    const sessionId = raw.sessionId as SessionId;
    if (this.eventStore !== undefined) {
      try {
        this.eventStore.openSession(sessionId, this.workspaceRoots);
      } catch (error) {
        return failure(id, JSON_RPC_ERRORS.internalError, `cannot open session: ${(error as Error).message}`);
      }
    }
    this.state.initialized = true;
    this.state.protocolVersion = raw.protocolVersion;
    this.state.kernelVersion = raw.kernelVersion;
    this.state.sessionId = sessionId;
    this.state.sessionGrantId = grantId;
    const result: EhabiInitializeResult = {
      ok: true,
      protocolVersion: EHABI_PROTOCOL_VERSION,
      hostVersion: this.hostVersion,
      sessionGrantId: grantId,
      workspaceRoots: this.workspaceRoots,
      policyDigest: this.policyDigestFor(this.workspaceRoots),
    };
    return {
      jsonrpc: '2.0',
      id,
      result: result as unknown as JsonRpcSuccess['result'],
    };
  }
}
