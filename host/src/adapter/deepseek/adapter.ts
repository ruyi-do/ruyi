import type {
  AdapterCapabilities,
  AssistantMessage,
  ContentBlock,
  LlmCallConfig,
  LlmFailure,
  Message,
  StreamChunk,
  ToolSchema,
  UserMessage,
} from '../../../../protocol/src/core.ts';
import { StreamProtocolError } from './block-assembler.ts';
import { classifyProviderHttpError, CONTENT_FILTER_PATTERNS, CONTEXT_EXCEEDED_PATTERNS, REASONING_REPLAY_PATTERNS } from './errors.ts';
import { DeepSeekStreamDecoder } from './stream-decoder.ts';

export const HOST_USER_AGENT = 'ruyi-host/0.1.0';

/** HTTP / transport / protocol failures raised before or during a provider call. */
export class LlmRequestError extends Error {
  readonly failure: LlmFailure;

  constructor(failure: LlmFailure) {
    super(failure.message);
    this.name = 'LlmRequestError';
    this.failure = failure;
  }
}

export type ThinkingFormat = 'deepseek-object' | 'none';

export interface DeepSeekAdapterOptions {
  baseUrl?: string;
  apiKey: string | (() => string);
  /** Display name used in auth/error messages (default: 'DeepSeek'). */
  providerName?: string;
  /** When true (e.g. local Ollama/vLLM), missing API key does not fail auth. */
  authOptional?: boolean;
  /** Optional extra headers merged into every request (e.g. OpenRouter HTTP-Referer). */
  headers?: Record<string, string>;
  /** Controls provider thinking payload serialization (default: 'deepseek-object'). */
  thinkingFormat?: ThinkingFormat;
  /** Optional model ID override (used by ProviderRegistry when stripping provider/ prefix). */
  modelOverride?: string;
  fetchImpl?: typeof fetch;
  /** Per-read idle timeout while consuming the SSE body. Default 5 minutes (§4.1). */
  streamIdleTimeoutMs?: number;
}

/** Minimal streaming interface EhabiServer needs from a chat adapter. */
export interface ChatAdapter {
  stream(call: DeepSeekCallRequest): AsyncIterable<StreamChunk>;
}

export interface DeepSeekCallRequest {
  config: LlmCallConfig;
  messages: Message[];
  tools?: ToolSchema[];
  replayPolicy?: 'normal' | 'strip-reasoning';
  signal?: AbortSignal;
}

export interface ProviderMessage {
  role: 'system' | 'user' | 'assistant' | 'tool';
  content: string | null;
  reasoning_content?: string;
  tool_calls?: { id: string; type: 'function'; function: { name: string; arguments: string } }[];
  tool_call_id?: string;
}

export interface ProviderRequestBody {
  model: string;
  messages: ProviderMessage[];
  stream: true;
  tools?: { type: 'function'; function: { name: string; description: string; parameters: unknown } }[];
  thinking?: { type: 'enabled' | 'disabled' };
  reasoning_effort?: string;
  temperature?: number;
  top_p?: number;
  max_tokens?: number;
  stop?: string[];
}

function textOf(blocks: ContentBlock[]): string {
  return blocks
    .filter((block): block is Extract<ContentBlock, { type: 'text' }> => block.type === 'text')
    .map((block) => block.text)
    .join('');
}

/**
 * Provider-neutral Message → DeepSeek chat request mapping (§4.1, §4.2).
 * Reasoning blocks map to `reasoning_content` within normal request series and
 * are stripped when the kernel requests a replay repair.
 */
export function toProviderMessages(
  messages: Message[],
  replayPolicy: 'normal' | 'strip-reasoning' = 'normal',
): ProviderMessage[] {
  const out: ProviderMessage[] = [];
  for (const message of messages) {
    if (message.role === 'system') {
      out.push({ role: 'system', content: textOf(message.content) });
      continue;
    }
    if (message.role === 'user') {
      const user = message as UserMessage;
      out.push({ role: 'user', content: textOf(user.content) });
      continue;
    }
    if (message.role === 'assistant') {
      const assistant = message as AssistantMessage;
      const text = textOf(assistant.content);
      const toolCalls = assistant.content
        .filter((block): block is Extract<ContentBlock, { type: 'tool-call' }> => block.type === 'tool-call')
        .map((block) => ({
          id: block.id,
          type: 'function' as const,
          function: { name: block.name, arguments: block.argumentsRaw },
        }));
      const reasoning = assistant.content
        .filter((block): block is Extract<ContentBlock, { type: 'reasoning' }> => block.type === 'reasoning')
        .map((block) => block.thinking)
        .join('');
      const providerMessage: ProviderMessage = {
        role: 'assistant',
        content: text.length > 0 ? text : toolCalls.length > 0 ? null : '',
      };
      if (replayPolicy === 'normal' && reasoning.length > 0) {
        providerMessage.reasoning_content = reasoning;
      }
      if (toolCalls.length > 0) providerMessage.tool_calls = toolCalls;
      out.push(providerMessage);
      continue;
    }
    if (message.role === 'tool-result') {
      out.push({
        role: 'tool',
        content: textOf(message.content),
        tool_call_id: message.toolCallId,
      });
    }
  }
  return out;
}

export function buildProviderRequestBody(
  call: DeepSeekCallRequest,
  options: { thinkingFormat?: ThinkingFormat; modelOverride?: string } = {},
): ProviderRequestBody {
  const { config } = call;
  const thinkingFormat = options.thinkingFormat ?? 'deepseek-object';
  const body: ProviderRequestBody = {
    model: options.modelOverride ?? config.model,
    messages: toProviderMessages(call.messages, call.replayPolicy ?? 'normal'),
    stream: true,
  };
  if (thinkingFormat === 'deepseek-object' && config.thinkingMode !== 'auto') {
    body.thinking = { type: config.thinkingMode === 'on' ? 'enabled' : 'disabled' };
  }
  if (config.effort !== undefined) body.reasoning_effort = config.effort;
  if (config.temperature !== undefined) body.temperature = config.temperature;
  if (config.topP !== undefined) body.top_p = config.topP;
  if (config.maxOutputTokens !== undefined) body.max_tokens = config.maxOutputTokens;
  if (config.stop !== undefined) body.stop = config.stop;
  if (call.tools !== undefined && call.tools.length > 0) {
    body.tools = call.tools.map((tool) => ({
      type: 'function',
      function: {
        name: tool.name,
        description: tool.description,
        parameters: tool.parameters,
      },
    }));
  }
  return body;
}

/** Best-effort in-band provider error classification for thrown provider JSON errors. */
export function inBandPatternCode(message: string): string {
  const lower = message.toLowerCase();
  if (CONTEXT_EXCEEDED_PATTERNS.some((p) => lower.includes(p))) return 'CONTEXT_WINDOW_EXCEEDED';
  if (REASONING_REPLAY_PATTERNS.some((p) => lower.includes(p))) return 'REASONING_REPLAY_REJECTED';
  if (CONTENT_FILTER_PATTERNS.some((p) => lower.includes(p))) return 'CONTENT_FILTER';
  return 'INVALID_REQUEST';
}

function parseRetryAfterMs(value: string | null): number | undefined {
  if (value === null) return undefined;
  const seconds = Number(value);
  if (Number.isFinite(seconds) && seconds >= 0) return Math.round(seconds * 1000);
  const date = Date.parse(value);
  if (Number.isFinite(date)) return Math.max(0, date - Date.now());
  return undefined;
}

async function readWithIdleTimeout(
  reader: ReadableStreamDefaultReader<Uint8Array>,
  timeoutMs: number,
  signal: AbortSignal | undefined,
) {
  let timer: NodeJS.Timeout | undefined;
  let abortListener: (() => void) | undefined;
  try {
    return await Promise.race([
      reader.read(),
      new Promise<never>((_, reject) => {
        timer = setTimeout(() => {
          void reader.cancel().catch(() => undefined);
          reject(new LlmRequestError({ code: 'TIMEOUT', message: `provider stream idle for ${timeoutMs} ms` }));
        }, timeoutMs);
        if (signal !== undefined) {
          abortListener = () => {
            void reader.cancel().catch(() => undefined);
            reject(new LlmRequestError({ code: 'ABORTED', message: 'provider stream aborted' }));
          };
          if (signal.aborted) abortListener();
          else signal.addEventListener('abort', abortListener, { once: true });
        }
      }),
    ]);
  } finally {
    if (timer !== undefined) clearTimeout(timer);
    if (signal !== undefined && abortListener !== undefined) signal.removeEventListener('abort', abortListener);
  }
}

/**
 * DeepSeek adapter: request serialization, HTTP SSE consumption through
 * DeepSeekStreamDecoder, canonical error classification, static User-Agent.
 * One `stream()` call is one provider attempt; retries are kernel-owned (§4.1).
 */
export class DeepSeekAdapter {
  private readonly baseUrl: string;
  private readonly apiKey: string | (() => string);
  private readonly providerName: string;
  private readonly authOptional: boolean;
  private readonly extraHeaders: Record<string, string>;
  private readonly thinkingFormat: ThinkingFormat;
  private readonly modelOverride?: string;
  private readonly fetchImpl: typeof fetch;
  private readonly streamIdleTimeoutMs: number;

  constructor(options: DeepSeekAdapterOptions) {
    this.baseUrl = (options.baseUrl ?? 'https://api.deepseek.com').replace(/\/+$/, '');
    this.apiKey = options.apiKey;
    this.providerName = options.providerName ?? 'DeepSeek';
    this.authOptional = options.authOptional === true;
    this.extraHeaders = { ...(options.headers ?? {}) };
    this.thinkingFormat = options.thinkingFormat ?? 'deepseek-object';
    this.modelOverride = options.modelOverride;
    this.fetchImpl = options.fetchImpl ?? fetch;
    this.streamIdleTimeoutMs = options.streamIdleTimeoutMs ?? 5 * 60 * 1000;
  }

  capabilities(): AdapterCapabilities {
    return {
      reasoningReplay: this.thinkingFormat === 'deepseek-object',
      cacheAccounting: true,
      parallelToolCalls: true,
      thinkingModes: this.thinkingFormat === 'deepseek-object' ? ['off', 'on', 'auto'] : ['off', 'auto'],
      systemPromptUpdate: 'in-history',
      toolUpdate: 'none',
      replayState: true,
    };
  }

  private resolveApiKey(): string | undefined {
    const key = typeof this.apiKey === 'function' ? this.apiKey() : this.apiKey;
    if (key.trim().length === 0) {
      if (this.authOptional) return undefined;
      throw new LlmRequestError({ code: 'AUTH', message: `${this.providerName} API key is not configured` });
    }
    return key;
  }

  async *stream(call: DeepSeekCallRequest): AsyncGenerator<StreamChunk> {
    const apiKey = this.resolveApiKey();
    const body = buildProviderRequestBody(call, {
      thinkingFormat: this.thinkingFormat,
      ...(this.modelOverride !== undefined ? { modelOverride: this.modelOverride } : {}),
    });
    const headers: Record<string, string> = {
      ...this.extraHeaders,
      ...(apiKey !== undefined ? { authorization: `Bearer ${apiKey}` } : {}),
      'content-type': 'application/json',
      accept: 'text/event-stream',
      'user-agent': HOST_USER_AGENT,
    };
    let response: Response;
    try {
      response = await this.fetchImpl(`${this.baseUrl}/chat/completions`, {
        method: 'POST',
        headers,
        body: JSON.stringify(body),
        ...(call.signal !== undefined ? { signal: call.signal } : {}),
      });
    } catch (error) {
      if (call.signal?.aborted) {
        throw new LlmRequestError({ code: 'ABORTED', message: 'provider request aborted' });
      }
      throw new LlmRequestError({
        code: 'TRANSPORT',
        message: `provider request failed: ${(error as Error).message}`,
      });
    }

    if (!response.ok) {
      const text = await response.text().catch(() => '');
      let parsed: unknown = text;
      try {
        parsed = JSON.parse(text) as unknown;
      } catch {
        // Non-JSON error body stays a string for message extraction.
      }
      const retryAfterMs = parseRetryAfterMs(response.headers.get('retry-after'));
      const requestId = response.headers.get('x-request-id') ?? undefined;
      const failure = classifyProviderHttpError(response.status, parsed, {
        ...(retryAfterMs !== undefined ? { retryAfterMs } : {}),
        ...(requestId !== undefined ? { requestId } : {}),
      });
      throw new LlmRequestError(failure);
    }

    if (response.body === null) {
      throw new LlmRequestError({ code: 'TRANSPORT', message: 'provider response has no body' });
    }

    const decoder = new DeepSeekStreamDecoder();
    const reader = response.body.getReader();
    try {
      for (;;) {
        const { done, value } = await readWithIdleTimeout(reader, this.streamIdleTimeoutMs, call.signal);
        if (done) break;
        for (const chunk of decoder.feed(value)) yield chunk;
      }
      for (const chunk of decoder.end()) yield chunk;
    } catch (error) {
      if (error instanceof LlmRequestError || error instanceof StreamProtocolError) throw error;
      if (call.signal?.aborted) {
        throw new LlmRequestError({ code: 'ABORTED', message: 'provider stream aborted' });
      }
      throw new LlmRequestError({
        code: 'TRANSPORT',
        message: `provider stream failed: ${(error as Error).message}`,
      });
    } finally {
      try {
        reader.releaseLock();
      } catch {
        // Reader may already be closed after abort/cancel.
      }
    }
  }
}
