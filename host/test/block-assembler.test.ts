import assert from 'node:assert/strict';
import { test } from 'node:test';
import type { StreamChunk } from '../../protocol/src/core.ts';
import { BlockAssembler, StreamProtocolError } from '../src/adapter/deepseek/block-assembler.ts';

const start = (index: number, blockType: 'text' | 'reasoning' | 'tool-call'): StreamChunk => ({
  type: 'block-start',
  index,
  blockType,
});

test('assembles text, reasoning, and tool blocks with usage and replay state', () => {
  const assembler = new BlockAssembler();
  const chunks: StreamChunk[] = [
    start(0, 'reasoning'),
    { type: 'reasoning-delta', index: 0, text: 'think ' },
    { type: 'reasoning-delta', index: 0, text: 'more' },
    { type: 'block-end', index: 0, block: { type: 'reasoning', thinking: 'think more' } },
    start(1, 'text'),
    { type: 'text-delta', index: 1, text: 'hello' },
    { type: 'block-end', index: 1, block: { type: 'text', text: 'hello' } },
    start(2, 'tool-call'),
    { type: 'tool-call-delta', index: 2, id: 'call_1' as never, name: 'read', argumentsDelta: '{"path":' },
    { type: 'tool-call-delta', index: 2, argumentsDelta: '"a.ts"}' },
    { type: 'block-end', index: 2, block: { type: 'tool-call', id: 'call_1' as never, name: 'read', argumentsRaw: '{"path":"a.ts"}' } },
    { type: 'usage', usage: { inputTokens: 10, cacheReadTokens: 5, cacheWriteTokens: 0, outputTokens: 3 } },
    { type: 'finish', reason: 'tool_calls', replayState: { response: { provider: 'deepseek' } } },
  ];
  for (const chunk of chunks) assembler.push(chunk);
  const result = assembler.result();
  assert.equal(result.blocks.length, 3);
  assert.deepEqual(result.blocks[2], { type: 'tool-call', id: 'call_1', name: 'read', argumentsRaw: '{"path":"a.ts"}' });
  assert.equal(result.finishReason, 'tool_calls');
  assert.equal(result.usage?.cacheReadTokens, 5);
  assert.deepEqual(result.replayState, { response: { provider: 'deepseek' } });
});

test('rejects chunks that break the stream protocol', () => {
  const cases: { name: string; chunks: StreamChunk[]; pattern: RegExp }[] = [
    {
      name: 'delta before block-start',
      chunks: [{ type: 'text-delta', index: 0, text: 'x' }, { type: 'finish', reason: 'stop' }],
      pattern: /delta for unknown index/,
    },
    {
      name: 'wrong delta kind',
      chunks: [start(0, 'text'), { type: 'reasoning-delta', index: 0, text: 'x' }, { type: 'finish', reason: 'stop' }],
      pattern: /does not match block text/,
    },
    {
      name: 'duplicate block-start',
      chunks: [start(0, 'text'), start(0, 'text'), { type: 'finish', reason: 'stop' }],
      pattern: /duplicate block-start/,
    },
    {
      name: 'conflicting tool-call id',
      chunks: [
        start(0, 'tool-call'),
        { type: 'tool-call-delta', index: 0, id: 'a' as never, argumentsDelta: '' },
        { type: 'tool-call-delta', index: 0, id: 'b' as never, argumentsDelta: '' },
        { type: 'finish', reason: 'tool_calls' },
      ],
      pattern: /conflicting tool-call id/,
    },
    {
      name: 'block-end mismatch',
      chunks: [start(0, 'text'), { type: 'text-delta', index: 0, text: 'a' }, { type: 'block-end', index: 0, block: { type: 'text', text: 'b' } }],
      pattern: /does not match accumulated/,
    },
    {
      name: 'chunk after finish',
      chunks: [{ type: 'finish', reason: 'stop' }, { type: 'usage', usage: { inputTokens: 1, cacheReadTokens: 0, cacheWriteTokens: 0, outputTokens: 1 } }],
      pattern: /after finish/,
    },
    {
      name: 'usage more than once',
      chunks: [
        { type: 'usage', usage: { inputTokens: 1, cacheReadTokens: 0, cacheWriteTokens: 0, outputTokens: 1 } },
        { type: 'usage', usage: { inputTokens: 1, cacheReadTokens: 0, cacheWriteTokens: 0, outputTokens: 1 } },
        { type: 'finish', reason: 'stop' },
      ],
      pattern: /usage received more than once/,
    },
    {
      name: 'negative usage',
      chunks: [
        { type: 'usage', usage: { inputTokens: -1, cacheReadTokens: 0, cacheWriteTokens: 0, outputTokens: 1 } },
        { type: 'finish', reason: 'stop' },
      ],
      pattern: /non-negative integer/,
    },
    {
      name: 'finish more than once',
      chunks: [{ type: 'finish', reason: 'stop' }, { type: 'finish', reason: 'stop' }],
      pattern: /after finish/,
    },
  ];
  for (const item of cases) {
    const assembler = new BlockAssembler();
    assert.throws(
      () => {
        for (const chunk of item.chunks) assembler.push(chunk);
        assembler.result();
      },
      (error: unknown) => error instanceof StreamProtocolError && item.pattern.test(error.message),
      item.name,
    );
  }
});

test('result() requires finish and closed blocks', () => {
  const noFinish = new BlockAssembler();
  assert.throws(() => noFinish.result(), /no finish chunk/);

  const unclosed = new BlockAssembler();
  unclosed.push(start(0, 'text'));
  unclosed.push({ type: 'finish', reason: 'stop' });
  assert.throws(() => unclosed.result(), /never closed/);

  const closed = new BlockAssembler();
  closed.push(start(0, 'text'));
  closed.push({ type: 'text-delta', index: 0, text: 'ok' });
  closed.push({ type: 'block-end', index: 0, block: { type: 'text', text: 'ok' } });
  closed.push({ type: 'finish', reason: 'stop' });
  assert.deepEqual(closed.result().blocks, [{ type: 'text', text: 'ok' }]);
});
