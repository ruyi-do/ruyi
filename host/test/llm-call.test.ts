import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { mkdtempSync, realpathSync, rmSync, symlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { canonicalJson } from '../../protocol/src/canonical.ts';
import type { StreamChunk } from '../../protocol/src/core.ts';
import type { EhabiLlmCallResult, EhabiReadResult, JsonRpcFailure, JsonRpcNotification, JsonRpcSuccess } from '../../protocol/src/ehabi.ts';
import { JSON_RPC_ERRORS } from '../../protocol/src/ehabi.ts';
import type { ChatAdapter, DeepSeekCallRequest } from '../src/adapter/deepseek/adapter.ts';
import { LlmRequestError } from '../src/adapter/deepseek/adapter.ts';
import { EhabiServer } from '../src/ehabi/server.ts';
import { EventStore } from '../src/session/event-store.ts';

const INIT_PARAMS = {
  protocolVersion: '1',
  kernelVersion: '0.0.1',
  sessionId: 'ses_llm',
  capabilities: ['ndjson'],
};

function initRequest(id: number) {
  return { jsonrpc: '2.0', id, method: 'ehabi.initialize', params: INIT_PARAMS };
}

function llmCallParams(effectId: string, overrides: Record<string, unknown> = {}) {
  return {
    effectId,
    request: {
      config: { provider: 'deepseek', model: 'deepseek-chat', thinkingMode: 'off' },
      messages: [
        {
          id: 'm1',
          role: 'user',
          content: [{ type: 'text', text: 'hi' }],
          source: { kind: 'user' },
        },
      ],
      replayPolicy: 'normal',
      ...overrides,
    },
  };
}

function textChunks(text: string): StreamChunk[] {
  return [
    { type: 'block-start', index: 0, blockType: 'text' },
    { type: 'text-delta', index: 0, text },
    { type: 'block-end', index: 0, block: { type: 'text', text } },
    { type: 'usage', usage: { inputTokens: 3, cacheReadTokens: 1, cacheWriteTokens: 0, outputTokens: 2 } },
    { type: 'finish', reason: 'stop' },
  ];
}

function scriptedAdapter(chunks: StreamChunk[], onCall?: (call: DeepSeekCallRequest) => void): ChatAdapter {
  return {
    async *stream(call) {
      onCall?.(call);
      for (const chunk of chunks) yield chunk;
    },
  };
}

test('llm.call streams $/stream notifications and returns assembled blocks', async () => {
  const notifications: JsonRpcNotification[] = [];
  let seenCall: DeepSeekCallRequest | undefined;
  const chunks = textChunks('hello');
  const server = new EhabiServer({
    chatAdapter: scriptedAdapter(chunks, (call) => {
      seenCall = call;
    }),
    sendNotification: (message) => notifications.push(message),
  });
  await server.handle(initRequest(1));
  const response = (await server.handle({
    jsonrpc: '2.0',
    id: 2,
    method: 'llm.call',
    params: llmCallParams('eff_1', {
      tools: [{ name: 'read', description: 'Read', parameters: { type: 'object' } }],
    }),
  })) as JsonRpcSuccess;
  const result = response.result as unknown as EhabiLlmCallResult;
  assert.equal(result.finishReason, 'stop');
  assert.deepEqual(result.blocks, [{ type: 'text', text: 'hello' }]);
  assert.equal(result.blocksJson, canonicalJson([{ type: 'text', text: 'hello' }]));
  assert.deepEqual(result.toolCalls, []);
  assert.deepEqual(result.usage, { inputTokens: 3, cacheReadTokens: 1, cacheWriteTokens: 0, outputTokens: 2 });

  assert.equal(notifications.length, chunks.length);
  for (const [index, note] of notifications.entries()) {
    assert.equal(note.method, '$/stream');
    const params = note.params as unknown as { requestId: number; effectId: string; chunk: StreamChunk };
    assert.equal(params.requestId, 2);
    assert.equal(params.effectId, 'eff_1');
    assert.deepEqual(params.chunk, chunks[index]);
  }
  assert.ok(seenCall !== undefined);
  assert.equal(seenCall?.replayPolicy, 'normal');
  assert.equal(seenCall?.tools?.length, 1);
  assert.ok(seenCall?.signal instanceof AbortSignal);
});

test('llm.call returns tool call summaries from the assembled blocks', async () => {
  const chunks: StreamChunk[] = [
    { type: 'block-start', index: 0, blockType: 'tool-call' },
    { type: 'tool-call-delta', index: 0, id: 'call_1' as never, name: 'read', argumentsDelta: '{"path":' },
    { type: 'tool-call-delta', index: 0, argumentsDelta: '"a.txt"}' },
    {
      type: 'block-end',
      index: 0,
      block: { type: 'tool-call', id: 'call_1' as never, name: 'read', argumentsRaw: '{"path":"a.txt"}' },
    },
    { type: 'finish', reason: 'tool_calls' },
  ];
  const server = new EhabiServer({ chatAdapter: scriptedAdapter(chunks) });
  await server.handle(initRequest(1));
  const response = (await server.handle({
    jsonrpc: '2.0',
    id: 2,
    method: 'llm.call',
    params: llmCallParams('eff_tool'),
  })) as JsonRpcSuccess;
  const result = response.result as unknown as EhabiLlmCallResult;
  assert.equal(result.finishReason, 'tool_calls');
  assert.deepEqual(result.toolCalls, [{ id: 'call_1', name: 'read', argumentsRaw: '{"path":"a.txt"}' }]);
  assert.equal(result.blocksJson, canonicalJson(result.blocks));
});

test('llm.call maps adapter failures to error results and aborts on $/cancelRequest', async () => {
  const failing = new EhabiServer({
    chatAdapter: {
      async *stream() {
        throw new LlmRequestError({ code: 'RATE_LIMITED', message: 'slow down', status: 429 });
      },
    },
  });
  await failing.handle(initRequest(1));
  const failed = (await failing.handle({
    jsonrpc: '2.0',
    id: 2,
    method: 'llm.call',
    params: llmCallParams('eff_fail'),
  })) as JsonRpcSuccess;
  const failedResult = failed.result as unknown as EhabiLlmCallResult;
  assert.equal(failedResult.finishReason, 'error');
  assert.equal(failedResult.failure?.code, 'RATE_LIMITED');
  assert.deepEqual(failedResult.blocks, []);

  let firstChunkSent: (() => void) | undefined;
  const firstChunk = new Promise<void>((resolve) => {
    firstChunkSent = resolve;
  });
  let aborted = false;
  const slowAdapter: ChatAdapter = {
    async *stream(call) {
      yield { type: 'block-start', index: 0, blockType: 'text' };
      firstChunkSent?.();
      await new Promise<void>((_resolve, reject) => {
        call.signal?.addEventListener(
          'abort',
          () => {
            aborted = true;
            reject(new LlmRequestError({ code: 'ABORTED', message: 'cancelled by client' }));
          },
          { once: true },
        );
      });
      yield { type: 'finish', reason: 'aborted' };
    },
  };
  const cancelable = new EhabiServer({ chatAdapter: slowAdapter });
  await cancelable.handle(initRequest(1));
  const pending = cancelable.handle({
    jsonrpc: '2.0',
    id: 3,
    method: 'llm.call',
    params: llmCallParams('eff_cancel'),
  });
  await firstChunk;
  const cancelReply = await cancelable.handle({
    jsonrpc: '2.0',
    method: '$/cancelRequest',
    params: { effectId: 'eff_cancel', reason: 'user interrupt' },
  });
  assert.equal(cancelReply, null);
  const cancelled = (await pending) as JsonRpcSuccess;
  const cancelledResult = cancelled.result as unknown as EhabiLlmCallResult;
  assert.equal(aborted, true);
  assert.equal(cancelledResult.finishReason, 'aborted');
  assert.equal(cancelledResult.failure?.code, 'ABORTED');
  assert.ok(cancelable.cancelRequests.some((item) => item.effectId === 'eff_cancel'));
});

test('llm.call reports missing adapter and invalid params', async () => {
  const noAdapter = new EhabiServer();
  await noAdapter.handle(initRequest(1));
  const missing = (await noAdapter.handle({
    jsonrpc: '2.0',
    id: 2,
    method: 'llm.call',
    params: llmCallParams('eff_x'),
  })) as JsonRpcFailure;
  assert.equal(missing.error.code, JSON_RPC_ERRORS.internalError);
  assert.equal((missing.error.data as { code?: string } | undefined)?.code, 'ADAPTER_UNAVAILABLE');

  const withAdapter = new EhabiServer({ chatAdapter: scriptedAdapter(textChunks('x')) });
  await withAdapter.handle(initRequest(1));
  const invalid = (await withAdapter.handle({
    jsonrpc: '2.0',
    id: 3,
    method: 'llm.call',
    params: { effectId: 'eff_y', request: { config: {}, messages: 'nope' } },
  })) as JsonRpcFailure;
  assert.equal(invalid.error.code, JSON_RPC_ERRORS.invalidParams);
});

test('fs.read stays inside workspace roots and reports domain errors', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'ruyi-fs-read-'));
  const outsideDir = mkdtempSync(join(tmpdir(), 'ruyi-fs-outside-'));
  try {
    const root = realpathSync(dir);
    const outside = realpathSync(outsideDir);
    writeFileSync(join(root, 'a.txt'), 'hello from a.txt');
    writeFileSync(join(outside, 'secret.txt'), 'outside secret');
    symlinkSync(join(outside, 'secret.txt'), join(root, 'escape.txt'));

    const store = new EventStore();
    const server = new EhabiServer({
      workspaceRoots: [root],
      eventStore: store,
      policyDigestFor: () => 'digest-test',
    });
    await server.handle(initRequest(1));
    const makeReadToken = (resource: string) => {
      const now = Date.now();
      return {
        capId: `cap_${randomUUID()}`,
        sessionId: 'ses_llm',
        turn: 1,
        step: 1,
        callId: 'call_read',
        effectKind: 'FsRead',
        ops: ['read'],
        resources: [resource],
        write: false,
        preset: 'build',
        policyDigest: 'digest-test',
        issuedAt: now,
        expiresAt: now + 60_000,
      };
    };
    const read = async (id: number, path: string, resource: string, withToken = true): Promise<EhabiReadResult> => {
      const response = (await server.handle({
        jsonrpc: '2.0',
        id,
        method: 'fs.read',
        params: {
          path,
          ...(withToken ? { token: makeReadToken(resource), callId: `call_read_${id}` } : {}),
        },
      })) as JsonRpcSuccess;
      return response.result as unknown as EhabiReadResult;
    };

    const noToken = await read(10, 'a.txt', join(root, 'a.txt'), false);
    assert.equal(noToken.ok, false);
    assert.equal(noToken.error?.code, 'CAPABILITY_DENIED');

    const ok = await read(2, 'a.txt', join(root, 'a.txt'));
    assert.equal(ok.ok, true);
    assert.equal(ok.content, 'hello from a.txt');
    assert.equal(ok.path, join(root, 'a.txt'));
    assert.equal(ok.size, Buffer.byteLength('hello from a.txt'));
    const observed = store.readAll('ses_llm' as never).filter((event) => event.type === 'fs/observed') as any[];
    assert.equal(observed.length, 1);
    assert.equal(observed[0].data.path, join(root, 'a.txt'));
    assert.equal(observed[0].data.callId, 'call_read_2');

    const absoluteOk = await read(3, join(root, 'a.txt'), join(root, 'a.txt'));
    assert.equal(absoluteOk.ok, true);

    const denied = await read(4, join(outside, 'secret.txt'), join(outside, 'secret.txt'));
    assert.equal(denied.ok, false);
    assert.equal(denied.error?.code, 'PATH_DENIED');

    const traversal = await read(5, '../etc/passwd', '../etc/passwd');
    assert.equal(traversal.ok, false);
    assert.equal(traversal.error?.code, 'PATH_DENIED');

    const symlinkEscape = await read(6, 'escape.txt', join(root, 'escape.txt'));
    assert.equal(symlinkEscape.ok, false);
    assert.equal(symlinkEscape.error?.code, 'PATH_DENIED');

    const missing = await read(7, 'missing.txt', join(root, 'missing.txt'));
    assert.equal(missing.ok, false);
    assert.equal(missing.error?.code, 'NOT_FOUND');

    const directory = await read(8, '.', root);
    assert.equal(directory.ok, false);
    assert.equal(directory.error?.code, 'NOT_A_FILE');

    const badParams = (await server.handle({
      jsonrpc: '2.0',
      id: 9,
      method: 'fs.read',
      params: {},
    })) as JsonRpcFailure;
    assert.equal(badParams.error.code, JSON_RPC_ERRORS.invalidParams);
    store.close();
  } finally {
    rmSync(dir, { recursive: true, force: true });
    rmSync(outsideDir, { recursive: true, force: true });
  }
});
