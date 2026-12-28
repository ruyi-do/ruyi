import assert from 'node:assert/strict';
import { test } from 'node:test';
import type { StreamChunk } from '../../protocol/src/core.ts';
import type { JsonRpcFailure, JsonRpcSuccess } from '../../protocol/src/ehabi.ts';
import { JSON_RPC_ERRORS } from '../../protocol/src/ehabi.ts';
import type { ChatAdapter } from '../src/adapter/deepseek/adapter.ts';
import { buildMechanicalSummary } from '../src/context/compaction.ts';
import {
  compactionThresholdTokens,
  estimateTokens,
  pressureRatio,
  shouldCompact,
} from '../src/context/token-meter.ts';
import { EhabiServer } from '../src/ehabi/server.ts';
import { FixtureStore } from '../src/ehabi/fixtures.ts';
import { EventStore } from '../src/session/event-store.ts';

function textAdapter(text: string, calls: unknown[] = []): ChatAdapter {
  return {
    async *stream(call) {
      calls.push(call);
      const chunks: StreamChunk[] = [
        { type: 'block-start', index: 0, blockType: 'text' },
        { type: 'text-delta', index: 0, text },
        { type: 'block-end', index: 0, block: { type: 'text', text } },
        { type: 'finish', reason: 'stop' },
      ];
      for (const chunk of chunks) yield chunk;
    },
  };
}

async function startSummaryServer(options: { chatAdapter?: ChatAdapter; fixtures?: FixtureStore; mode?: 'real' | 'dry-run' | 'replay'; contextWindow?: number }) {
  const store = new EventStore();
  const server = new EhabiServer({
    workspaceRoots: ['/work'],
    eventStore: store,
    ...(options.chatAdapter !== undefined ? { chatAdapter: options.chatAdapter } : {}),
    ...(options.fixtures !== undefined ? { fixtures: options.fixtures } : {}),
    ...(options.mode !== undefined ? { mode: options.mode } : {}),
    ...(options.contextWindow !== undefined ? { contextWindowTokens: options.contextWindow } : {}),
  });
  const init = (await server.handle({
    jsonrpc: '2.0',
    id: 1,
    method: 'ehabi.initialize',
    params: { protocolVersion: '1', kernelVersion: '0.0.25', sessionId: 'ses_ctx', capabilities: ['ndjson'] },
  })) as JsonRpcSuccess;
  let nextId = 2;
  const call = async (method: string, params: unknown): Promise<any> => {
    const response = (await server.handle({ jsonrpc: '2.0', id: nextId++, method, params })) as JsonRpcSuccess;
    return response.result;
  };
  return { store, server, init, call };
}

test('token meter estimates pressure and 75% compaction threshold', () => {
  assert.equal(estimateTokens(''), 0);
  assert.equal(estimateTokens('abcd'), 1);
  assert.equal(estimateTokens('abcde'), 2);
  assert.equal(compactionThresholdTokens(1000), 750);
  assert.equal(compactionThresholdTokens(128000), 96000);
  assert.equal(shouldCompact(749, 1000), false);
  assert.equal(shouldCompact(750, 1000), true);
  assert.equal(pressureRatio(500, 1000), 0.5);
  assert.equal(pressureRatio(5, 0), 1);
});

test('mechanical summary is deterministic and extracts files/commands/recent snippets', () => {
  const texts = [
    JSON.stringify({ role: 'assistant', content: [{ type: 'tool-call', name: 'read', argumentsRaw: '{"path":"/work/src/a.ts"}' }] }),
    JSON.stringify({ role: 'tool-result', content: [{ type: 'text', text: 'read /work/src/b.ts' }] }),
    JSON.stringify({ role: 'assistant', content: [{ type: 'tool-call', name: 'shell', argumentsRaw: '{"command":"npm test"}' }] }),
    JSON.stringify({ role: 'tool-result', content: [{ type: 'text', text: 'xit=0 timedOut=false\nstdout:\ntests ok' }] }),
  ];
  const summary = buildMechanicalSummary(texts);
  const again = buildMechanicalSummary(texts);
  assert.equal(summary, again);
  assert.match(summary, /^\[mechanical summary\] compacted 4 item\(s\)/);
  assert.match(summary, /files: .*src\/a\.ts/);
  assert.match(summary, /src\/b\.ts/);
  assert.match(summary, /commands: npm test/);
  assert.match(summary, /recent:/);
  assert.ok(summary.length < 1200);
});

test('compact.summarize uses the adapter with a fixed no-tools prompt and falls back mechanically', async () => {
  const calls: any[] = [];
  const fixtures = new FixtureStore();
  const texts = [
    JSON.stringify({ role: 'tool-result', content: [{ type: 'text', text: 'read /work/src/a.ts' }] }),
    JSON.stringify({ role: 'assistant', content: [{ type: 'tool-call', name: 'shell', argumentsRaw: '{"command":"npm test"}' }] }),
  ];
  const real = await startSummaryServer({ chatAdapter: textAdapter('Model summary of work.', calls), fixtures, contextWindow: 2000 });
  try {
    assert.equal((real.init.result as any).contextWindow, 2000);
    assert.deepEqual(real.server.getContextConfig(), { contextWindow: 2000, thresholdRatio: 0.75 });
    const result = await real.call('compact.summarize', { texts });
    assert.equal(result.strategy, 'model');
    assert.equal(result.summary, 'Model summary of work.');
    assert.equal(calls.length, 1);
    const call = calls[0];
    assert.deepEqual(call.tools, undefined);
    assert.equal(call.config.thinkingMode, 'off');
    assert.equal(call.messages.length, 1);
    assert.equal(call.messages[0].role, 'user');
    assert.match(call.messages[0].content[0].text, /^Summarize the following compacted conversation context/);
    assert.ok(call.messages[0].content[0].text.includes('/work/src/a.ts'));

    // Replay returns the recorded summary fixture without calling the adapter.
    const replayCalls: unknown[] = [];
    const replay = await startSummaryServer({
      chatAdapter: textAdapter('should not be called', replayCalls),
      fixtures,
      mode: 'replay',
    });
    try {
      const replayed = await replay.call('compact.summarize', { texts });
      assert.equal(replayed.strategy, 'model');
      assert.equal(replayed.summary, 'Model summary of work.');
      assert.equal(replayCalls.length, 0);
    } finally {
      replay.server.close();
      replay.store.close();
    }
  } finally {
    real.server.close();
    real.store.close();
  }

  const failing: ChatAdapter = {
    async *stream() {
      throw new Error('summary model unavailable');
    },
  };
  const fallback = await startSummaryServer({ chatAdapter: failing });
  try {
    const result = await fallback.call('compact.summarize', { texts });
    assert.equal(result.strategy, 'mechanical');
    assert.match(result.summary, /^\[mechanical summary\]/);
    assert.match(result.summary, /files: \/work\/src\/a\.ts/);
    assert.match(result.summary, /commands: npm test/);

    const noAdapter = new EhabiServer();
    await noAdapter.handle({
      jsonrpc: '2.0',
      id: 1,
      method: 'ehabi.initialize',
      params: { protocolVersion: '1', kernelVersion: '0.0.25', sessionId: 'ses_ctx', capabilities: [] },
    });
    const response = (await noAdapter.handle({
      jsonrpc: '2.0',
      id: 2,
      method: 'compact.summarize',
      params: { texts },
    })) as JsonRpcSuccess;
    assert.equal((response.result as any).strategy, 'mechanical');
    const bad = (await noAdapter.handle({
      jsonrpc: '2.0',
      id: 3,
      method: 'compact.summarize',
      params: { texts: [] },
    })) as JsonRpcFailure;
    assert.equal(bad.error.code, JSON_RPC_ERRORS.invalidParams);
    noAdapter.close();
  } finally {
    fallback.server.close();
    fallback.store.close();
  }
});

test('TS token-meter math matches kernel/compaction.blood defaults and calibration', async () => {
  const { readFileSync } = await import('node:fs');
  const { join } = await import('node:path');
  const {
    DEFAULT_CONTEXT_WINDOW,
    DEFAULT_COMPACTION_THRESHOLD_RATIO,
    calibrateCharsPerToken,
    compactionThresholdTokens,
    estimateTokens,
    shouldCompact,
  } = await import('../src/context/token-meter.ts');

  const bloodSrc = readFileSync(join(import.meta.dirname, '../../kernel/compaction.blood'), 'utf8');
  assert.ok(bloodSrc.includes(String(DEFAULT_CONTEXT_WINDOW)));
  assert.ok(bloodSrc.includes(`${Math.round(DEFAULT_COMPACTION_THRESHOLD_RATIO * 100)}`));
  assert.ok(bloodSrc.includes('event_type != "system/message"'));

  assert.equal(estimateTokens(''), 0);
  assert.equal(estimateTokens('abcd'), 1);
  assert.equal(estimateTokens('abcde'), 2);
  assert.equal(compactionThresholdTokens(128_000, 0.75), 96_000);
  assert.equal(shouldCompact(95_999, 128_000, 0.75), false);
  assert.equal(shouldCompact(96_000, 128_000, 0.75), true);
  assert.equal(Math.round(calibrateCharsPerToken(100, 100, 4) * 100), 325);
  assert.equal(Math.round(calibrateCharsPerToken(100, 1000, 4) * 100), 520);
  assert.equal(Math.round(calibrateCharsPerToken(100, 400, 4) * 100), 400);
});
