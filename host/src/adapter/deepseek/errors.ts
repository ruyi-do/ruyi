import type { LlmFailure } from '../../../../protocol/src/core.ts';

export interface HttpFailureContext {
  retryAfterMs?: number;
  requestId?: string;
}

export const CONTEXT_EXCEEDED_PATTERNS: readonly string[] = [
  'context length',
  'maximum context',
  'context_length_exceeded',
  'too many tokens',
  'context window',
];

export const REASONING_REPLAY_PATTERNS: readonly string[] = [
  'reasoning_content',
  'reasoning content',
  'thinking mode',
  'must be passed back',
  'reasoning item',
];

export const CONTENT_FILTER_PATTERNS: readonly string[] = [
  'content filter',
  'content_filter',
  'content management policy',
  'moderation',
  'safety policy',
];

export function extractErrorMessage(body: unknown): string {
  if (typeof body === 'string') return body.slice(0, 500);
  if (typeof body === 'object' && body !== null) {
    const record = body as Record<string, unknown>;
    if (typeof record['message'] === 'string') return record['message'].slice(0, 500);
    const error = record['error'];
    if (typeof error === 'string') return error.slice(0, 500);
    if (typeof error === 'object' && error !== null) {
      const nested = error as Record<string, unknown>;
      if (typeof nested['message'] === 'string') return nested['message'].slice(0, 500);
      if (typeof nested['code'] === 'string') return nested['code'].slice(0, 500);
    }
  }
  return '';
}

function matchesAny(text: string, patterns: readonly string[]): boolean {
  const lower = text.toLowerCase();
  return patterns.some((pattern) => lower.includes(pattern));
}

/**
 * Map a provider HTTP failure (or in-band error body) to a canonical LlmFailure
 * (§4.6). Provider-specific patterns stay here and are verified by contract
 * tests against the pinned DeepSeek API profile (gate G2).
 */
export function classifyProviderHttpError(
  status: number,
  body: unknown,
  context: HttpFailureContext = {},
): LlmFailure {
  const message = extractErrorMessage(body);
  const base = {
    ...(context.retryAfterMs !== undefined ? { retryAfterMs: context.retryAfterMs } : {}),
    ...(context.requestId !== undefined ? { requestId: context.requestId } : {}),
  };

  let code: string;
  let normalizedMessage: string;

  if (status === 401 || status === 403) {
    code = 'AUTH';
    normalizedMessage = message || 'authentication failed';
  } else if (status === 429) {
    code = 'RATE_LIMITED';
    normalizedMessage = message || 'rate limited';
  } else if (status >= 500 || status === 408) {
    code = 'TRANSPORT';
    normalizedMessage = message || `provider HTTP ${status}`;
  } else if (status === 400 || status === 409 || status === 413 || status === 422) {
    if (matchesAny(message, CONTEXT_EXCEEDED_PATTERNS)) {
      code = 'CONTEXT_WINDOW_EXCEEDED';
      normalizedMessage = message;
    } else if (matchesAny(message, REASONING_REPLAY_PATTERNS)) {
      code = 'REASONING_REPLAY_REJECTED';
      normalizedMessage = message;
    } else if (matchesAny(message, CONTENT_FILTER_PATTERNS)) {
      code = 'CONTENT_FILTER';
      normalizedMessage = message;
    } else {
      code = 'INVALID_REQUEST';
      normalizedMessage = message || `provider HTTP ${status}`;
    }
  } else {
    code = 'INVALID_REQUEST';
    normalizedMessage = message || `provider HTTP ${status}`;
  }

  return { code, message: normalizedMessage, status, ...base };
}
