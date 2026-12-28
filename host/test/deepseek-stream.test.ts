import { readFileSync } from 'node:fs';
import assert from 'node:assert/strict';
import { test } from 'node:test';
import type { StreamChunk } from '../../protocol/src/core.ts';
import { BlockAssembler, StreamProtocolError } from '../src/adapter/deepseek/block-assembler.ts';
import { classifyProviderHttpError } from '../src/adapter/deepseek/errors.ts';
import { DeepSeekStreamDecoder } from '../src/adapter/deepseek/stream-decoder.ts';

function fixture(name: string): Buffer {
  return readFileSync(new URL(`../../tests/fixtures/deepseek/${name}`, import.meta.url));
}

function decode(bytes: Buffer, chunkSize?: number): StreamChunk[] {
  const decoder = new DeepSeekStreamDecoder();
  const chunks: StreamChunk[] = [];
  if (chunkSize === undefined) {
    chunks.push(...decoder.feed(bytes));
  } else {
    for (let offset = 0; offset < bytes.length; offset += chunkSize) {
      chunks.push(...decoder.feed(bytes.subarray(offset, offset + chunkSize)));
    }
  }
  chunks.push(...decoder.end());
  return chunks;
}

function assemble(chunks: StreamChunk[]) {
  const assembler = new BlockAssembler();
  for (const chunk of chunks) assembler.push(chunk);
  return assembler.result();
}

test('reasoning + text stream assembles blocks, usage, and finish in order', () => {
  for (const chunkSize of [undefined, 1, 7, 64]) {
    const chunks = decode(fixture('text-reasoning.sse'), chunkSize);
    const finishIndex = chunks.findIndex((chunk) => chunk.type === 'finish');
    assert.ok(finishIndex >= 0, `finish missing (chunk size ${String(chunkSize)})`);
    assert.equal(finishIndex, chunks.length - 1, 'finish must be the last chunk');
    const usageIndex = chunks.findIndex((chunk) => chunk.type === 'usage');
    assert.ok(usageIndex >= 0 && usageIndex < finishIndex, 'usage must precede finish');

    const assembled = assemble(chunks);
    assert.deepEqual(assembled.blocks, [
      { type: 'reasoning', thinking: 'We need to check the test.' },
      { type: 'text', text: 'Let me look.' },
    ]);
    assert.equal(assembled.finishReason, 'stop');
    assert.deepEqual(assembled.usage, {
      inputTokens: 56,
      cacheReadTokens: 64,
      cacheWriteTokens: 0,
      outputTokens: 30,
      reasoningTokens: 12,
      totalTokens: 150,
    });
    assert.deepEqual(assembled.replayState, {
      response: { provider: 'deepseek', id: 'cmpl-1', model: 'deepseek-chat', finishReason: 'stop' },
    });
  }
});

test('interleaved parallel tool calls assemble in first-seen order with raw arguments', () => {
  const assembled = assemble(decode(fixture('parallel-tools.sse'), 5));
  assert.deepEqual(assembled.blocks, [
    { type: 'tool-call', id: 'call_a', name: 'read', argumentsRaw: '{"path":"a.ts"}' },
    { type: 'tool-call', id: 'call_b', name: 'glob', argumentsRaw: '{"pattern":"**/*.ts"}' },
  ]);
  assert.equal(assembled.finishReason, 'tool_calls');
  assert.equal(assembled.usage, undefined);
});

test('length truncation finalizes on stream end without [DONE]', () => {
  const chunks = decode(fixture('truncated-length.sse'), 11);
  const assembled = assemble(chunks);
  assert.deepEqual(assembled.blocks, [{ type: 'text', text: 'partial answer' }]);
  assert.equal(assembled.finishReason, 'length');
});

test('empty stop maps to retryable EMPTY_RESPONSE error finish', () => {
  const assembled = assemble(decode(fixture('empty-stop.sse')));
  assert.deepEqual(assembled.blocks, []);
  assert.equal(assembled.finishReason, 'error');
  assert.equal(assembled.failure?.code, 'EMPTY_RESPONSE');
});

test('in-band provider error maps to a classified failure finish', () => {
  const assembled = assemble(decode(fixture('inband-error.sse')));
  assert.equal(assembled.finishReason, 'error');
  assert.equal(assembled.failure?.code, 'CONTEXT_WINDOW_EXCEEDED');
  assert.match(assembled.failure?.message ?? '', /maximum context length/i);
});

test('decoder rejects malformed streams', () => {
  const noFinish = new DeepSeekStreamDecoder();
  assert.throws(
    () => {
      noFinish.feed('data: {"choices":[{"delta":{"content":"x"}}]}\n\n');
      noFinish.end();
    },
    StreamProtocolError,
  );

  const badJson = new DeepSeekStreamDecoder();
  assert.throws(() => badJson.feed('data: {oops}\n\n'), /invalid provider SSE JSON/);

  const afterDone = new DeepSeekStreamDecoder();
  afterDone.feed('data: {"choices":[{"delta":{"content":"x"},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n');
  assert.throws(
    () => afterDone.feed('data: {"choices":[{"delta":{"content":"late"}}]}\n\n'),
    /data after stream end/,
  );

  const duplicateFinish = new DeepSeekStreamDecoder();
  assert.throws(
    () =>
      duplicateFinish.feed(
        'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\n' +
          'data: {"choices":[{"delta":{},"finish_reason":"length"}]}\n\n',
      ),
    /finish_reason more than once/,
  );
});

test('HTTP provider error classification covers every canonical code', () => {
  assert.equal(classifyProviderHttpError(401, { error: { message: 'bad key' } }).code, 'AUTH');
  assert.equal(classifyProviderHttpError(403, {}).code, 'AUTH');
  const limited = classifyProviderHttpError(429, { error: { message: 'slow down' } }, { retryAfterMs: 1500, requestId: 'req_1' });
  assert.equal(limited.code, 'RATE_LIMITED');
  assert.equal(limited.retryAfterMs, 1500);
  assert.equal(limited.requestId, 'req_1');
  assert.equal(classifyProviderHttpError(503, { error: 'overloaded' }).code, 'TRANSPORT');
  assert.equal(classifyProviderHttpError(400, { error: { message: 'maximum context length exceeded' } }).code, 'CONTEXT_WINDOW_EXCEEDED');
  assert.equal(classifyProviderHttpError(400, { error: { message: 'reasoning_content must be passed back' } }).code, 'REASONING_REPLAY_REJECTED');
  assert.equal(classifyProviderHttpError(400, { error: { message: 'blocked by content filter' } }).code, 'CONTENT_FILTER');
  assert.equal(classifyProviderHttpError(400, { error: { message: 'bad temperature' } }).code, 'INVALID_REQUEST');
  assert.equal(classifyProviderHttpError(404, {}).code, 'INVALID_REQUEST');
});
