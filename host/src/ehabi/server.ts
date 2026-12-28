import { randomUUID } from 'node:crypto';
import { canonicalDigest } from '../../../protocol/src/canonical.ts';
import type { SessionId } from '../../../protocol/src/core.ts';
import {
  EHABI_PROTOCOL_VERSION,
  JSON_RPC_ERRORS,
} from '../../../protocol/src/ehabi.ts';
import type {
  EhabiInitializeParams,
  EhabiInitializeResult,
  JsonRpcFailure,
  JsonRpcRequest,
  JsonRpcResponse,
  JsonRpcSuccess,
} from '../../../protocol/src/ehabi.ts';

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
 * Minimum EHABI JSON-RPC server for §1.3/M0: NDJSON framing lives in framing.ts,
 * this class owns request validation, the mandatory `ehabi.initialize`
 * handshake and the `$/cancelRequest` notification sink.
 */
export class EhabiServer {
  readonly state: EhabiHandshakeState = { initialized: false };
  readonly cancelRequests: { effectId: string; reason?: string }[] = [];
  private readonly hostVersion: string;
  private readonly workspaceRoots: string[];
  private readonly newGrantId: () => string;
  private readonly policyDigestFor: (workspaceRoots: string[]) => string;

  constructor(options: EhabiServerOptions = {}) {
    this.hostVersion = options.hostVersion ?? HOST_VERSION;
    this.workspaceRoots = [...(options.workspaceRoots ?? [])];
    this.newGrantId = options.newGrantId ?? (() => `grant_${randomUUID()}`);
    this.policyDigestFor = options.policyDigestFor ?? genesisPolicyDigest;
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
    const reply = (response: JsonRpcResponse): JsonRpcResponse | null =>
      isNotification ? null : response;

    if (request.method === '$/cancelRequest') {
      const params = isRecord(request.params) ? request.params : {};
      if (typeof params.effectId === 'string') {
        this.cancelRequests.push({
          effectId: params.effectId,
          ...(typeof params.reason === 'string' ? { reason: params.reason } : {}),
        });
      }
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

    return reply(failure(id, JSON_RPC_ERRORS.methodNotFound, `unknown method: ${request.method}`));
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
    this.state.initialized = true;
    this.state.protocolVersion = raw.protocolVersion;
    this.state.kernelVersion = raw.kernelVersion;
    this.state.sessionId = raw.sessionId as SessionId;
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
