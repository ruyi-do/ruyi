import { readFileSync } from 'node:fs';
import assert from 'node:assert/strict';
import { test } from 'node:test';
import type { AssistantMessage, Message, SystemMessage, ToolResultMessage, ToolSchema, UserMessage } from '../../protocol/src/core.ts';
import { BlockAssembler } from '../src/adapter/deepseek/block-assembler.ts';
import { DeepSeekAdapter, HOST_USER_AGENT, LlmRequestError, toProviderMessages } from '../src/adapter/deepseek/adapter.ts';
import type { StreamChunk } from '../../protocol/src/core.ts';

function streamingResponse(bytes: Buffer, chunkSize = 13): Response {
  const stream = new ReadableStream<Uint8Array>({
    start(controller) {
      for (let offset = 0; offset < bytes.length; offset += chunkSize) {
        controller.enqueue(new Uint8Array(bytes.subarray(offset, offset + chunkSize)));
      }
      controller.close();
    },
  });
  return new Response(stream, { status: 200, headers: { 'content-type': 'text/event-stream' } });
}

function sampleMessages(): Message[] {
  const system: SystemMessage = {
    id: 'm1',
    role: 'system',
    content: [{ type: 'text', text: 'You are ruyi.' }],
    source: { kind: 'system-prompt', sections: [{ name: 'base', text: 'You are ruyi.' }] },
  };
  const user: UserMessage = {
    id: 'm2',
    role: 'user',
    content: [{ type: 'text', text: 'Fix the failing test.' }],
    source: { kind: 'user' },
  };
  const assistant: AssistantMessage = {
    id: 'm3',
    role: 'assistant',
    provider: 'deepseek',
    model: 'deepseek-chat',
    content: [
      { type: 'reasoning', thinking: 'Check the test first.' },
      { type: 'text', text: 'Reading the file.' },
      { type: 'tool-call', id: 'call_1' as never, name: 'read', argumentsRaw: '{"path":"a.ts"}' },
    ],
  };
  const toolResult: ToolResultMessage = {
    role: 'tool-result',
    toolCallId: 'call_1' as never,
    content: [{ type: 'text', text: 'file contents' }],
  };
  return [system, user, assistant, toolResult];
}

const readTool: ToolSchema = {
  name: 'read',
  description: 'Read a file',
  parameters: { type: 'object', properties: { path: { type: 'string' } }, required: ['path'] },
};

test('adapter maps messages/tools/reasoning and streams fixture chunks', async () => {
  const fixture = readFileSync(new URL('../../tests/fixtures/deepseek/text-reasoning.sse', import.meta.url));
  const calls: { url: string; init: RequestInit }[] = [];
  const fakeFetch: typeof fetch = async (input, init) => {
    calls.push({ url: String(input), init: init ?? {} });
    return streamingResponse(fixture, 11);
  };
  const adapter = new DeepSeekAdapter({
    baseUrl: 'https://api.deepseek.test/',
    apiKey: 'sk-test',
    fetchImpl: fakeFetch,
  });
  const config = {
    provider: 'deepseek',
    model: 'deepseek-chat',
    thinkingMode: 'on' as const,
    effort: 'high',
    temperature: 0.2,
    maxOutputTokens: 128,
  };
  const chunks: StreamChunk[] = [];
  for await (const chunk of adapter.stream({ config, messages: sampleMessages(), tools: [readTool] })) {
    chunks.push(chunk);
  }
  const assembled = new BlockAssembler();
  for (const chunk of chunks) assembled.push(chunk);
  const result = assembled.result();
  assert.deepEqual(result.blocks, [
    { type: 'reasoning', thinking: 'We need to check the test.' },
    { type: 'text', text: 'Let me look.' },
  ]);
  assert.equal(result.finishReason, 'stop');
  assert.equal(result.usage?.inputTokens, 56);
  assert.equal(calls.length, 1);

  const call = calls[0];
  assert.ok(call !== undefined);
  assert.equal(call.url, 'https://api.deepseek.test/chat/completions');
  const headers = call.init.headers as Record<string, string>;
  assert.equal(headers['authorization'], 'Bearer sk-test');
  assert.equal(headers['user-agent'], HOST_USER_AGENT);
  const body = JSON.parse(String(call.init.body)) as Record<string, unknown>;
  assert.equal(body['model'], 'deepseek-chat');
  assert.equal(body['stream'], true);
  assert.deepEqual(body['thinking'], { type: 'enabled' });
  assert.equal(body['reasoning_effort'], 'high');
  assert.equal(body['temperature'], 0.2);
  assert.equal(body['max_tokens'], 128);
  const messages = body['messages'] as Record<string, unknown>[];
  assert.deepEqual(messages.map((message) => message['role']), ['system', 'user', 'assistant', 'tool']);
  assert.equal(messages[0]?.['content'], 'You are ruyi.');
  assert.equal(messages[2]?.['reasoning_content'], 'Check the test first.');
  assert.deepEqual(messages[2]?.['tool_calls'], [
    { id: 'call_1', type: 'function', function: { name: 'read', arguments: '{"path":"a.ts"}' } },
  ]);
  assert.equal(messages[3]?.['tool_call_id'], 'call_1');
  assert.deepEqual(body['tools'], [
    {
      type: 'function',
      function: {
        name: 'read',
        description: 'Read a file',
        parameters: readTool.parameters,
      },
    },
  ]);
});

test('strip-reasoning replay policy removes reasoning_content from history', () => {
  const messages = toProviderMessages(sampleMessages(), 'strip-reasoning');
  const assistant = messages.find((message) => message.role === 'assistant');
  assert.ok(assistant !== undefined);
  assert.equal('reasoning_content' in assistant, false);
  assert.equal(assistant.tool_calls?.length, 1);
});

test('adapter maps HTTP errors to canonical failures without retrying', async () => {
  let fetchCalls = 0;
  const adapterWith = (response: Response): DeepSeekAdapter =>
    new DeepSeekAdapter({
      baseUrl: 'https://api.deepseek.test',
      apiKey: 'sk-test',
      fetchImpl: async () => {
        fetchCalls += 1;
        return response;
      },
    });
  const call = {
    config: { provider: 'deepseek', model: 'deepseek-chat', thinkingMode: 'off' as const },
    messages: sampleMessages(),
  };
  async function expectFailure(adapter: DeepSeekAdapter): Promise<LlmRequestError> {
    try {
      for await (const _chunk of adapter.stream(call)) {
        // no-op
      }
    } catch (error) {
      assert.ok(error instanceof LlmRequestError);
      return error;
    }
    throw new Error('expected LlmRequestError');
  }

  const contextError = await expectFailure(
    adapterWith(
      new Response(JSON.stringify({ error: { message: 'maximum context length exceeded' } }), { status: 400 }),
    ),
  );
  assert.equal(contextError.failure.code, 'CONTEXT_WINDOW_EXCEEDED');
  assert.equal(contextError.failure.status, 400);

  const rateLimited = await expectFailure(
    adapterWith(
      new Response(JSON.stringify({ error: { message: 'slow down' } }), {
        status: 429,
        headers: { 'retry-after': '2', 'x-request-id': 'req_9' },
      }),
    ),
  );
  assert.equal(rateLimited.failure.code, 'RATE_LIMITED');
  assert.equal(rateLimited.failure.retryAfterMs, 2000);
  assert.equal(rateLimited.failure.requestId, 'req_9');

  const auth = await expectFailure(adapterWith(new Response('nope', { status: 401 })));
  assert.equal(auth.failure.code, 'AUTH');
  assert.equal(fetchCalls, 3, 'adapter must not retry; recovery is kernel-owned');

  const network = new DeepSeekAdapter({
    apiKey: 'sk-test',
    fetchImpl: async () => {
      throw new Error('ECONNREFUSED');
    },
  });
  await assert.rejects(
    async () => {
      for await (const _chunk of network.stream(call)) {
        // no-op
      }
    },
    (error: unknown) => error instanceof LlmRequestError && error.failure.code === 'TRANSPORT',
  );

  const noKey = new DeepSeekAdapter({ apiKey: '   ', fetchImpl: async () => new Response('') });
  await assert.rejects(
    async () => {
      for await (const _chunk of noKey.stream(call)) {
        // no-op
      }
    },
    (error: unknown) => error instanceof LlmRequestError && error.failure.code === 'AUTH',
  );
});

test('adapter advertises the pinned DeepSeek capability profile', () => {
  const adapter = new DeepSeekAdapter({ apiKey: 'sk-test', fetchImpl: async () => new Response('') });
  assert.deepEqual(adapter.capabilities(), {
    reasoningReplay: true,
    cacheAccounting: true,
    parallelToolCalls: true,
    thinkingModes: ['off', 'on', 'auto'],
    systemPromptUpdate: 'in-history',
    toolUpdate: 'none',
    replayState: true,
  });
});
