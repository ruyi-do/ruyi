import type {
  ContentBlock,
  LlmFailure,
  ReplayEnvelope,
  StreamChunk,
  TokenUsage,
} from '../../../../protocol/src/core.ts';

export class StreamProtocolError extends Error {
  constructor(message: string) {
    super(message);
    this.name = 'StreamProtocolError';
  }
}

export interface AssembledStream {
  blocks: ContentBlock[];
  usage?: TokenUsage;
  finishReason: 'stop' | 'tool_calls' | 'length' | 'error' | 'aborted';
  failure?: LlmFailure;
  replayState?: ReplayEnvelope;
}

interface TextSlot {
  kind: 'text';
  text: string;
  ended: boolean;
  final?: ContentBlock;
}

interface ReasoningSlot {
  kind: 'reasoning';
  thinking: string;
  ended: boolean;
  final?: ContentBlock;
}

interface ToolSlot {
  kind: 'tool-call';
  id?: string;
  name?: string;
  argumentsText: string;
  ended: boolean;
  final?: ContentBlock;
}

type Slot = TextSlot | ReasoningSlot | ToolSlot;

function isNonNegativeInt(value: unknown): value is number {
  return typeof value === 'number' && Number.isInteger(value) && value >= 0;
}

function validateUsage(usage: TokenUsage): void {
  const numeric: [string, number][] = [
    ['inputTokens', usage.inputTokens],
    ['cacheReadTokens', usage.cacheReadTokens],
    ['cacheWriteTokens', usage.cacheWriteTokens],
    ['outputTokens', usage.outputTokens],
  ];
  for (const [name, value] of numeric) {
    if (!isNonNegativeInt(value)) throw new StreamProtocolError(`usage.${name} must be a non-negative integer`);
  }
  if (usage.reasoningTokens !== undefined && !isNonNegativeInt(usage.reasoningTokens)) {
    throw new StreamProtocolError('usage.reasoningTokens must be a non-negative integer');
  }
  if (usage.totalTokens !== undefined && !isNonNegativeInt(usage.totalTokens)) {
    throw new StreamProtocolError('usage.totalTokens must be a non-negative integer');
  }
}

/**
 * Assembles the closed StreamChunk protocol (§4.1) into content blocks plus
 * terminal usage/finish facts. Validates pairing, indexes, kinds, delta/block-end
 * consistency, ordering (usage before finish, nothing after finish).
 */
export class BlockAssembler {
  private readonly slots = new Map<number, Slot>();
  private order: number[] = [];
  private usage: TokenUsage | undefined;
  private finish: { reason: AssembledStream['finishReason']; failure?: LlmFailure; replayState?: ReplayEnvelope } | undefined;
  private ended = false;

  push(chunk: StreamChunk): void {
    if (this.ended) throw new StreamProtocolError('chunk received after finish');
    switch (chunk.type) {
      case 'block-start': {
        if (!isNonNegativeInt(chunk.index)) throw new StreamProtocolError('block-start index must be a non-negative integer');
        if (this.slots.has(chunk.index)) throw new StreamProtocolError(`duplicate block-start for index ${chunk.index}`);
        if (chunk.blockType === 'text') this.slots.set(chunk.index, { kind: 'text', text: '', ended: false });
        else if (chunk.blockType === 'reasoning') this.slots.set(chunk.index, { kind: 'reasoning', thinking: '', ended: false });
        else this.slots.set(chunk.index, { kind: 'tool-call', argumentsText: '', ended: false });
        this.order.push(chunk.index);
        return;
      }
      case 'text-delta': {
        const slot = this.slotFor(chunk.index, 'text');
        if (slot.ended) throw new StreamProtocolError(`text-delta after block-end for index ${chunk.index}`);
        slot.text += chunk.text;
        return;
      }
      case 'reasoning-delta': {
        const slot = this.slotFor(chunk.index, 'reasoning');
        if (slot.ended) throw new StreamProtocolError(`reasoning-delta after block-end for index ${chunk.index}`);
        slot.thinking += chunk.text;
        return;
      }
      case 'tool-call-delta': {
        const slot = this.slotFor(chunk.index, 'tool-call');
        if (slot.ended) throw new StreamProtocolError(`tool-call-delta after block-end for index ${chunk.index}`);
        if (chunk.id !== undefined) {
          if (slot.id !== undefined && slot.id !== chunk.id) throw new StreamProtocolError('conflicting tool-call id');
          slot.id = chunk.id;
        }
        if (chunk.name !== undefined) {
          if (slot.name !== undefined && slot.name !== chunk.name) throw new StreamProtocolError('conflicting tool-call name');
          slot.name = chunk.name;
        }
        slot.argumentsText += chunk.argumentsDelta;
        return;
      }
      case 'block-end': {
        const slot = this.slots.get(chunk.index);
        if (slot === undefined) throw new StreamProtocolError(`block-end for unknown index ${chunk.index}`);
        if (slot.ended) throw new StreamProtocolError(`duplicate block-end for index ${chunk.index}`);
        this.reconcileBlockEnd(chunk.index, slot, chunk.block);
        slot.ended = true;
        slot.final = chunk.block;
        return;
      }
      case 'usage': {
        if (this.usage !== undefined) throw new StreamProtocolError('usage received more than once');
        validateUsage(chunk.usage);
        this.usage = { ...chunk.usage };
        return;
      }
      case 'finish': {
        if (this.finish !== undefined) throw new StreamProtocolError('finish received more than once');
        this.finish = {
          reason: chunk.reason,
          ...(chunk.failure !== undefined ? { failure: chunk.failure } : {}),
          ...(chunk.replayState !== undefined ? { replayState: chunk.replayState } : {}),
        };
        this.ended = true;
        return;
      }
      default: {
        const neverChunk: never = chunk;
        throw new StreamProtocolError(`unknown chunk: ${JSON.stringify(neverChunk)}`);
      }
    }
  }

  result(): AssembledStream {
    if (this.finish === undefined) throw new StreamProtocolError('stream has no finish chunk');
    const blocks: ContentBlock[] = [];
    for (const index of this.order) {
      const slot = this.slots.get(index);
      if (slot === undefined) throw new StreamProtocolError(`missing slot ${index}`);
      if (!slot.ended || slot.final === undefined) {
        throw new StreamProtocolError(`block ${index} was started but never closed with block-end`);
      }
      blocks.push(slot.final);
    }
    return {
      blocks,
      ...(this.usage !== undefined ? { usage: this.usage } : {}),
      finishReason: this.finish.reason,
      ...(this.finish.failure !== undefined ? { failure: this.finish.failure } : {}),
      ...(this.finish.replayState !== undefined ? { replayState: this.finish.replayState } : {}),
    };
  }

  private slotFor<K extends Slot['kind']>(index: number, kind: K): Extract<Slot, { kind: K }> {
    const slot = this.slots.get(index);
    if (slot === undefined) throw new StreamProtocolError(`delta for unknown index ${index}`);
    if (slot.kind !== kind) throw new StreamProtocolError(`chunk kind ${kind} does not match block ${slot.kind} at index ${index}`);
    return slot as Extract<Slot, { kind: K }>;
  }

  private reconcileBlockEnd(index: number, slot: Slot, block: ContentBlock): void {
    if (slot.kind === 'text') {
      if (block.type !== 'text') throw new StreamProtocolError(`block-end type mismatch at index ${index}`);
      if (slot.text.length > 0 && slot.text !== block.text) {
        throw new StreamProtocolError(`text block-end does not match accumulated deltas at index ${index}`);
      }
      return;
    }
    if (slot.kind === 'reasoning') {
      if (block.type !== 'reasoning') throw new StreamProtocolError(`block-end type mismatch at index ${index}`);
      if (slot.thinking.length > 0 && slot.thinking !== block.thinking) {
        throw new StreamProtocolError(`reasoning block-end does not match accumulated deltas at index ${index}`);
      }
      return;
    }
    if (block.type !== 'tool-call') throw new StreamProtocolError(`block-end type mismatch at index ${index}`);
    if (slot.id !== undefined && block.id !== slot.id) throw new StreamProtocolError(`tool-call id mismatch at index ${index}`);
    if (slot.name !== undefined && block.name !== slot.name) throw new StreamProtocolError(`tool-call name mismatch at index ${index}`);
    if (slot.argumentsText.length > 0 && slot.argumentsText !== block.argumentsRaw) {
      throw new StreamProtocolError(`tool-call arguments mismatch at index ${index}`);
    }
    if (block.id.length === 0 || block.name.length === 0) {
      throw new StreamProtocolError(`tool-call block at index ${index} requires id and name`);
    }
  }
}
