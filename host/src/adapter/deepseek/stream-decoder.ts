import type {
  CallId,
  ContentBlock,
  LlmFailure,
  StreamChunk,
  TokenUsage,
} from '../../../../protocol/src/core.ts';
import { StreamProtocolError } from './block-assembler.ts';
import { classifyProviderHttpError } from './errors.ts';

interface ProviderToolCall {
  index?: number;
  id?: string | null;
  type?: string;
  function?: { name?: string | null; arguments?: string | null };
}

interface ProviderDelta {
  content?: string | null;
  reasoning_content?: string | null;
  tool_calls?: ProviderToolCall[];
}

interface ProviderChoice {
  index?: number;
  delta?: ProviderDelta;
  finish_reason?: string | null;
}

interface ProviderUsage {
  prompt_tokens?: number;
  completion_tokens?: number;
  total_tokens?: number;
  prompt_cache_hit_tokens?: number;
  prompt_cache_miss_tokens?: number;
  completion_tokens_details?: { reasoning_tokens?: number };
}

interface ProviderChunk {
  id?: string;
  model?: string;
  choices?: ProviderChoice[];
  usage?: ProviderUsage | null;
  error?: unknown;
}

interface ToolStreamState {
  blockIndex: number;
  id?: string;
  name?: string;
  args: string;
}

interface OpenBlock {
  kind: 'text' | 'reasoning' | 'tool-call';
  blockIndex: number;
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

function isNonEmptyString(value: unknown): value is string {
  return typeof value === 'string' && value.length > 0;
}

/** Map provider usage to disjoint TokenUsage (§4.1): prompt_tokens includes cache hits. */
export function mapDeepSeekUsage(usage: ProviderUsage): TokenUsage {
  const prompt = typeof usage.prompt_tokens === 'number' ? usage.prompt_tokens : 0;
  const hit = typeof usage.prompt_cache_hit_tokens === 'number' ? usage.prompt_cache_hit_tokens : 0;
  const output = typeof usage.completion_tokens === 'number' ? usage.completion_tokens : 0;
  const reasoning = usage.completion_tokens_details?.reasoning_tokens;
  const mapped: TokenUsage = {
    inputTokens: Math.max(0, prompt - hit),
    cacheReadTokens: hit,
    cacheWriteTokens: 0,
    outputTokens: output,
  };
  if (typeof reasoning === 'number') mapped.reasoningTokens = reasoning;
  if (typeof usage.total_tokens === 'number') mapped.totalTokens = usage.total_tokens;
  return mapped;
}

function mapFinishReason(reason: string): {
  reason: 'stop' | 'tool_calls' | 'length' | 'error';
  failure?: LlmFailure;
} {
  switch (reason) {
    case 'stop':
      return { reason: 'stop' };
    case 'tool_calls':
    case 'function_call':
      return { reason: 'tool_calls' };
    case 'length':
      return { reason: 'length' };
    case 'content_filter':
      return {
        reason: 'error',
        failure: { code: 'CONTENT_FILTER', message: 'provider finished with content_filter' },
      };
    case 'insufficient_system_resource':
      return {
        reason: 'error',
        failure: { code: 'TRANSPORT', message: 'provider finished with insufficient_system_resource' },
      };
    default:
      return {
        reason: 'error',
        failure: { code: 'INVALID_REQUEST', message: `unknown provider finish_reason: ${reason}` },
      };
  }
}

/**
 * Translates DeepSeek/OpenAI-style SSE bytes into the closed StreamChunk
 * protocol (§4.1, §4.4): handles arbitrary byte chunking, interleaved
 * reasoning/text/parallel tool-call deltas, usage-before-finish ordering,
 * empty-completion EMPTY_RESPONSE mapping, and in-band error chunks.
 */
export class DeepSeekStreamDecoder {
  private readonly textDecoder = new TextDecoder('utf-8');
  private lineBuffer = '';
  private dataLines: string[] = [];
  private out: StreamChunk[] = [];
  private nextIndex = 0;
  private openBlocks: OpenBlock[] = [];
  private reasoningBlockIndex: number | undefined;
  private textBlockIndex: number | undefined;
  private readonly toolBlocks = new Map<number, ToolStreamState>();
  private readonly textParts: string[] = [];
  private readonly reasoningParts: string[] = [];
  private pendingFinishReason: string | undefined;
  private pendingFailure: LlmFailure | undefined;
  private pendingUsage: TokenUsage | undefined;
  private providerId: string | undefined;
  private providerModel: string | undefined;
  private finished = false;

  get isFinished(): boolean {
    return this.finished;
  }

  feed(chunk: string | Uint8Array): StreamChunk[] {
    const text = typeof chunk === 'string' ? chunk : this.textDecoder.decode(chunk, { stream: true });
    this.consumeText(text);
    return this.drain();
  }

  end(): StreamChunk[] {
    const tail = this.textDecoder.decode();
    if (tail.length > 0) this.consumeText(tail);
    if (this.lineBuffer.length > 0) {
      this.processLine(this.lineBuffer);
      this.lineBuffer = '';
    }
    if (this.dataLines.length > 0) this.dispatchEvent();
    if (!this.finished) {
      if (this.pendingFinishReason !== undefined || this.pendingFailure !== undefined) {
        this.finalize();
      } else {
        throw new StreamProtocolError('SSE stream ended without finish_reason or [DONE]');
      }
    }
    return this.drain();
  }

  private drain(): StreamChunk[] {
    const result = this.out;
    this.out = [];
    return result;
  }

  private consumeText(text: string): void {
    this.lineBuffer += text;
    for (;;) {
      const index = this.lineBuffer.indexOf('\n');
      if (index < 0) break;
      const line = this.lineBuffer.slice(0, index);
      this.lineBuffer = this.lineBuffer.slice(index + 1);
      this.processLine(line);
    }
  }

  private processLine(rawLine: string): void {
    const line = rawLine.endsWith('\r') ? rawLine.slice(0, -1) : rawLine;
    if (line.length === 0) {
      this.dispatchEvent();
      return;
    }
    if (line.startsWith(':')) return;
    if (line.startsWith('data:')) {
      let value = line.slice(5);
      if (value.startsWith(' ')) value = value.slice(1);
      this.dataLines.push(value);
    }
    // event:, id:, retry: fields are ignored; DeepSeek payloads live in data:.
  }

  private dispatchEvent(): void {
    if (this.dataLines.length === 0) return;
    const data = this.dataLines.join('\n');
    this.dataLines = [];
    this.handleData(data);
  }

  private handleData(data: string): void {
    const trimmed = data.trim();
    if (trimmed.length === 0) return;
    if (trimmed === '[DONE]') {
      if (!this.finished) this.finalize();
      return;
    }
    if (this.finished) throw new StreamProtocolError('provider sent data after stream end');
    let parsed: unknown;
    try {
      parsed = JSON.parse(trimmed) as unknown;
    } catch (error) {
      throw new StreamProtocolError(`invalid provider SSE JSON: ${(error as Error).message}`);
    }
    if (!isRecord(parsed)) throw new StreamProtocolError('provider SSE payload must be an object');
    this.handleChunk(parsed as ProviderChunk);
  }

  private handleChunk(chunk: ProviderChunk): void {
    if (chunk.error !== undefined && (chunk.choices === undefined || chunk.choices.length === 0)) {
      this.pendingFailure = classifyProviderHttpError(400, { error: chunk.error });
      this.pendingFinishReason = '__error__';
      return;
    }
    if (isNonEmptyString(chunk.id)) this.providerId = chunk.id;
    if (isNonEmptyString(chunk.model)) this.providerModel = chunk.model;
    if (chunk.usage !== undefined && chunk.usage !== null) {
      if (!isRecord(chunk.usage)) throw new StreamProtocolError('provider usage must be an object');
      this.pendingUsage = mapDeepSeekUsage(chunk.usage as ProviderUsage);
    }
    if (!Array.isArray(chunk.choices) || chunk.choices.length === 0) return;
    const choice = chunk.choices[0];
    if (!isRecord(choice)) throw new StreamProtocolError('provider choice must be an object');
    const delta = isRecord(choice.delta) ? (choice.delta as ProviderDelta) : {};
    this.handleDelta(delta);
    if (choice.finish_reason !== undefined && choice.finish_reason !== null) {
      if (typeof choice.finish_reason !== 'string') {
        throw new StreamProtocolError('provider finish_reason must be a string');
      }
      if (this.pendingFinishReason !== undefined) {
        throw new StreamProtocolError('provider sent finish_reason more than once');
      }
      this.pendingFinishReason = choice.finish_reason;
    }
  }

  private handleDelta(delta: ProviderDelta): void {
    if (typeof delta.reasoning_content === 'string' && delta.reasoning_content.length > 0) {
      let index = this.reasoningBlockIndex;
      if (index === undefined) {
        index = this.nextIndex;
        this.nextIndex += 1;
        this.reasoningBlockIndex = index;
        this.openBlocks.push({ kind: 'reasoning', blockIndex: index });
        this.out.push({ type: 'block-start', index, blockType: 'reasoning' });
      }
      this.reasoningParts.push(delta.reasoning_content);
      this.out.push({ type: 'reasoning-delta', index, text: delta.reasoning_content });
    }
    if (typeof delta.content === 'string' && delta.content.length > 0) {
      let index = this.textBlockIndex;
      if (index === undefined) {
        index = this.nextIndex;
        this.nextIndex += 1;
        this.textBlockIndex = index;
        this.openBlocks.push({ kind: 'text', blockIndex: index });
        this.out.push({ type: 'block-start', index, blockType: 'text' });
      }
      this.textParts.push(delta.content);
      this.out.push({ type: 'text-delta', index, text: delta.content });
    }
    if (Array.isArray(delta.tool_calls)) {
      for (const rawCall of delta.tool_calls) {
        if (!isRecord(rawCall)) throw new StreamProtocolError('provider tool_call must be an object');
        const call = rawCall as ProviderToolCall;
        const providerIndex = typeof call.index === 'number' ? call.index : 0;
        let state = this.toolBlocks.get(providerIndex);
        const newDelta: Extract<StreamChunk, { type: 'tool-call-delta' }> = {
          type: 'tool-call-delta',
          index: 0,
          argumentsDelta: '',
        };
        if (state === undefined) {
          state = { blockIndex: this.nextIndex, args: '' };
          this.nextIndex += 1;
          this.toolBlocks.set(providerIndex, state);
          this.openBlocks.push({ kind: 'tool-call', blockIndex: state.blockIndex });
          this.out.push({ type: 'block-start', index: state.blockIndex, blockType: 'tool-call' });
        }
        newDelta.index = state.blockIndex;

        if (isNonEmptyString(call.id)) {
          if (state.id !== undefined && state.id !== call.id) {
            throw new StreamProtocolError('provider sent conflicting tool-call ids');
          }
          if (state.id === undefined) {
            state.id = call.id;
            newDelta.id = call.id as CallId;
          }
        }
        const fn = isRecord(call.function) ? call.function : {};
        if (isNonEmptyString(fn.name)) {
          if (state.name !== undefined && state.name !== fn.name) {
            throw new StreamProtocolError('provider sent conflicting tool-call names');
          }
          if (state.name === undefined) {
            state.name = fn.name;
            newDelta.name = fn.name;
          }
        }
        const argsPiece = typeof fn.arguments === 'string' ? fn.arguments : '';
        state.args += argsPiece;
        newDelta.argumentsDelta = argsPiece;
        if (newDelta.id !== undefined || newDelta.name !== undefined || newDelta.argumentsDelta.length > 0) {
          this.out.push(newDelta);
        }
      }
    }
  }

  private finalize(): void {
    if (this.finished) return;
    if (this.pendingFinishReason === undefined) {
      throw new StreamProtocolError('cannot finalize stream without provider finish_reason');
    }

    // Close open blocks in first-seen order, carrying the assembled blocks.
    for (const block of this.openBlocks) {
      if (block.kind === 'text') {
        const content: ContentBlock = { type: 'text', text: this.textParts.join('') };
        this.out.push({ type: 'block-end', index: block.blockIndex, block: content });
      } else if (block.kind === 'reasoning') {
        const content: ContentBlock = { type: 'reasoning', thinking: this.reasoningParts.join('') };
        this.out.push({ type: 'block-end', index: block.blockIndex, block: content });
      } else {
        const state = this.findToolState(block.blockIndex);
        if (state === undefined) throw new StreamProtocolError('internal tool state missing');
        if (state.id === undefined || state.name === undefined) {
          throw new StreamProtocolError('provider tool call is missing id or name');
        }
        const content: ContentBlock = {
          type: 'tool-call',
          id: state.id as CallId,
          name: state.name,
          argumentsRaw: state.args,
        };
        this.out.push({ type: 'block-end', index: block.blockIndex, block: content });
      }
    }

    if (this.pendingUsage !== undefined) {
      this.out.push({ type: 'usage', usage: this.pendingUsage });
    }

    let finish: Extract<StreamChunk, { type: 'finish' }>;
    if (this.pendingFailure !== undefined) {
      finish = { type: 'finish', reason: 'error', failure: this.pendingFailure };
    } else {
      const mapped = mapFinishReason(this.pendingFinishReason);
      if (this.openBlocks.length === 0 && mapped.reason === 'stop') {
        finish = {
          type: 'finish',
          reason: 'error',
          failure: { code: 'EMPTY_RESPONSE', message: 'provider returned no content blocks' },
        };
      } else {
        finish = { type: 'finish', reason: mapped.reason };
        if (mapped.failure !== undefined) finish.failure = mapped.failure;
      }
    }

    const response: Record<string, string> = { provider: 'deepseek' };
    if (this.providerId !== undefined) response['id'] = this.providerId;
    if (this.providerModel !== undefined) response['model'] = this.providerModel;
    if (this.pendingFinishReason !== undefined) response['finishReason'] = this.pendingFinishReason;
    finish.replayState = { response };
    this.out.push(finish);
    this.finished = true;
  }

  private findToolState(blockIndex: number): ToolStreamState | undefined {
    for (const state of this.toolBlocks.values()) {
      if (state.blockIndex === blockIndex) return state;
    }
    return undefined;
  }
}
