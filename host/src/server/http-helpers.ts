import type { IncomingMessage, ServerResponse } from 'node:http';
import type { InputDelivery, SessionId } from '../../../protocol/src/core.ts';
import type { InboxKind, InboxStatus } from '../session/event-store.ts';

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

export interface JsonObject {
  [key: string]: unknown;
}

export const MAX_BODY_BYTES = 1024 * 1024;
export const SESSION_ID_PATTERN = /^[A-Za-z0-9._-]{1,128}$/;

export function isRecord(value: unknown): value is JsonObject {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

export function sendJson(res: ServerResponse, status: number, payload: unknown): void {
  if (res.writableEnded) return;
  const body = JSON.stringify(payload);
  res.writeHead(status, {
    'content-type': 'application/json; charset=utf-8',
    'content-length': Buffer.byteLength(body),
  });
  res.end(body);
}

export function sendError(res: ServerResponse, error: HttpError): void {
  sendJson(res, error.status, { error: { code: error.code, message: error.message } });
}

export async function readJsonBody(req: IncomingMessage): Promise<unknown> {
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

export function parseAfter(url: URL): number {
  const raw = url.searchParams.get('after');
  if (raw === null) return -1;
  if (!/^-?\d+$/.test(raw)) throw new HttpError(400, 'INVALID_CURSOR', 'after must be an integer');
  const value = Number(raw);
  if (!Number.isSafeInteger(value) || value < -1) {
    throw new HttpError(400, 'INVALID_CURSOR', 'after must be an integer >= -1');
  }
  return value;
}

export function parseDelivery(value: unknown): InputDelivery {
  if (value === undefined) return 'steer';
  if (value === 'steer' || value === 'queue') return value;
  throw new HttpError(400, 'INVALID_DELIVERY', 'delivery must be "steer" or "queue"');
}

export function parseKind(value: unknown): InboxKind {
  if (value === undefined) return 'prompt';
  if (value === 'prompt' || value === 'system' || value === 'control') return value;
  throw new HttpError(400, 'INVALID_KIND', 'kind must be "prompt", "system" or "control"');
}

export function parseStatus(value: string | null): InboxStatus | undefined {
  if (value === null) return undefined;
  if (value === 'admitted' || value === 'promoted' || value === 'cancelled') return value;
  throw new HttpError(400, 'INVALID_STATUS', 'status must be admitted, promoted or cancelled');
}

export function parseSessionId(params: JsonObject, rawSessionId: string): SessionId {
  if (!SESSION_ID_PATTERN.test(rawSessionId)) {
    throw new HttpError(400, 'INVALID_SESSION_ID', 'session id is malformed');
  }
  void params;
  return rawSessionId as SessionId;
}
