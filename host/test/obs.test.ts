import assert from 'node:assert/strict';
import test from 'node:test';
import type { SessionId } from '../../protocol/src/core.ts';
import { EventStore } from '../src/session/event-store.ts';
import {
  computeSessionMetrics,
  exportMetricsJsonl,
  exportOtelTraces,
  PRICE_TABLE_VERSION,
  pushOtlpTraces,
} from '../src/obs/metrics.ts';

test('computeSessionMetrics aggregates latency, cache, cost, and quality counts', () => {
  const store = new EventStore(':memory:');
  const sid = 'ses_obs_1' as SessionId;
  store.openSession(sid, ['/tmp/ws']);
  const admitted = store.admitInput(sid, { delivery: 'steer', content: { text: 'hi' }, time: 100 });
  store.append(sid, [
    { type: 'turn/start', time: 110, data: { turn: 1 } },
    {
      type: 'user/message',
      time: 150,
      surfaceOp: 'append',
      data: {
        content: [{ type: 'text', text: 'hi' }],
        source: { kind: 'user', inputId: admitted.input.inputId as never },
        inputId: admitted.input.inputId as never,
        delivery: 'steer',
      },
    },
    { type: 'step/start', time: 160, data: { turn: 1, step: 1 } },
    {
      type: 'request/header',
      time: 165,
      data: {
        reason: 'initial',
        startsSeries: true,
        header: {
          config: { provider: 'deepseek', model: 'deepseek-chat', thinkingMode: 'off' },
          tools: [],
          adapterVersion: '1',
          projectionVersion: '0',
        },
      },
    },
    {
      type: 'request/dispatch',
      time: 170,
      data: { turn: 1, step: 1, attempt: 1, seriesId: 's1', headerSeq: 4, requestHash: 'abc' },
    },
    {
      type: 'assistant/message',
      time: 300,
      surfaceOp: 'append',
      data: {
        message: { id: 'm1', role: 'assistant', provider: 'deepseek', model: 'deepseek-chat', content: [{ type: 'text', text: 'ok' }] },
        stream: [],
        usage: { inputTokens: 1000, cacheReadTokens: 3000, cacheWriteTokens: 0, outputTokens: 500 },
      },
    },
    { type: 'tool/call', time: 310, data: { turn: 1, step: 1, callId: 'c1' as never, name: 'read', argumentsRaw: '{}' } },
    { type: 'effect/outcome', time: 320, data: { effectId: 'e1' as never, status: 'not_applied' } },
    { type: 'approval/asked', time: 330, data: { approvalId: 'a1' as never, toolName: 'shell' } },
    { type: 'approval/decided', time: 340, data: { approvalId: 'a1' as never, outcome: 'rejected' } },
    { type: 'loop/tripped', time: 350, data: { rule: 'repeat_call', detail: 'x', action: 'L1' } },
    { type: 'step/end', time: 360, data: { turn: 1, step: 1 } },
    { type: 'turn/end', time: 400, data: { turn: 1, reason: 'completed' } },
  ]);

  const events = store.readAll(sid);
  const metrics = computeSessionMetrics(sid, events);
  assert.equal(metrics.priceTableVersion, PRICE_TABLE_VERSION);
  assert.equal(metrics.latency.queueWait.p50Ms, 50);
  assert.equal(metrics.latency.step.p50Ms, 200);
  assert.equal(metrics.latency.turn.p50Ms, 290);
  assert.equal(metrics.cache.inputTokens, 1000);
  assert.equal(metrics.cache.cacheReadTokens, 3000);
  assert.equal(metrics.cache.hitRate, 0.75);
  assert.equal(metrics.cache.coldStartCount, 1);
  assert.equal(metrics.cache.startsSeriesByReason['initial'], 1);
  assert.ok(metrics.cost.totalUsd > 0);
  assert.equal(metrics.quality.toolCalls, 1);
  assert.equal(metrics.quality.effectNotApplied, 1);
  assert.equal(metrics.quality.approvalsAsked, 1);
  assert.equal(metrics.quality.approvalsRejected, 1);
  assert.equal(metrics.quality.approvalRejectionRate, 1);
  assert.equal(metrics.quality.loopTripped, 1);

  const jsonlLines = exportMetricsJsonl(sid, events).trim().split('\n');
  assert.equal(jsonlLines.length, 3); // session + turn + step

  const otel = exportOtelTraces(sid, events);
  const spans = otel.resourceSpans[0]!.scopeSpans[0]!.spans;
  assert.equal(spans.some((s) => s.name === 'turn.1'), true);
  assert.equal(spans.some((s) => s.name === 'turn.1.step.1'), true);
  store.close();
});

test('pushOtlpTraces sends JSON payload to collector endpoint', async () => {
  let seenUrl = '';
  let seenBody = '';
  const payload = exportOtelTraces('ses_push' as SessionId, []);
  const res = await pushOtlpTraces('http://collector.local/v1/traces', payload, (async (url, init) => {
    seenUrl = String(url);
    seenBody = String(init?.body ?? '');
    return new Response('', { status: 200 });
  }) as typeof fetch);
  assert.equal(res.ok, true);
  assert.equal(seenUrl, 'http://collector.local/v1/traces');
  assert.ok(seenBody.includes('resourceSpans'));
});

test('EventStore.forkSession copies events up to cursor and appends session/end-seed', () => {
  const store = new EventStore(':memory:');
  const parent = 'ses_parent' as SessionId;
  const child = 'ses_child' as SessionId;
  store.openSession(parent, ['/tmp/ws']);
  store.append(parent, [
    { type: 'turn/start', data: { turn: 1 } },
    { type: 'user/message', surfaceOp: 'append', data: { content: [{ type: 'text', text: 'a' }], source: { kind: 'user' } } },
    { type: 'turn/end', data: { turn: 1, reason: 'completed' } },
  ]);

  const forked = store.forkSession(parent, child, { upToSeq: 1 });
  assert.equal(forked.copiedEvents, 2);
  assert.equal(forked.endSeedSeq, 2);

  const childSession = store.getSession(child);
  assert.equal(childSession?.parentId, parent);

  const childEvents = store.readAll(child);
  assert.equal(childEvents.length, 3);
  assert.equal(childEvents[2]?.type, 'session/end-seed');
  assert.deepEqual(childEvents[2]?.data, { inherited: true });
  store.close();
});

test('computeSessionMetrics avoids incremental rounding loss on small steps', () => {
  const store = new EventStore(':memory:');
  const sid = 'ses_round' as SessionId;
  store.openSession(sid, ['/tmp']);
  const events = Array.from({ length: 10 }, (_, i) => ({
    type: 'assistant/message' as const,
    time: 100 + i,
    surfaceOp: 'append' as const,
    data: {
      message: {
        id: `m${i}`,
        role: 'assistant' as const,
        provider: 'deepseek',
        model: 'deepseek-chat',
        content: [{ type: 'text' as const, text: 'x' }],
      },
      stream: [],
      // 5 * $0.07 / 1M = $0.00000035 per step; 10 steps = $0.0000035 -> rounds to $0.000004
      usage: { inputTokens: 0, cacheReadTokens: 5, cacheWriteTokens: 0, outputTokens: 0 },
    },
  }));
  store.append(sid, events);
  const metrics = computeSessionMetrics(sid, store.readAll(sid));
  assert.equal(metrics.cost.cacheReadUsd, 0.000004);
  assert.equal(metrics.cost.totalUsd, 0.000004);
  store.close();
});
