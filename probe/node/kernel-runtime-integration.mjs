import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { mkdtempSync, realpathSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { NdjsonDecoder, encodeFrame } from '../../host/src/ehabi/framing.ts';
import { EhabiServer } from '../../host/src/ehabi/server.ts';
import { LlmRequestError } from '../../host/src/adapter/deepseek/adapter.ts';
import { EventStore } from '../../host/src/session/event-store.ts';

const binary = process.argv[2];
const snapRoot = mkdtempSync(join(tmpdir(), 'ruyi-rt-snap-'));
if (!binary) {
  console.error('usage: node kernel-runtime-integration.mjs <ruyi_kernel-binary>');
  process.exit(2);
}

function spawnRuntime({ sessionId, prompt, workspaceRoots, chatAdapter, notifications }) {
  const store = new EventStore();
  let child;
  const server = new EhabiServer({
    hostVersion: '0.1.0',
    workspaceRoots,
    newGrantId: () => `grant_${sessionId}`,
    eventStore: store,
    snapshotRoot: snapRoot,
    chatAdapter,
    sendNotification: (note) => {
      notifications?.push(note);
      child.stdin.write(encodeFrame(note));
    },
  });
  child = spawn(binary, ['runtime', sessionId, prompt, 'deepseek-chat'], { stdio: ['pipe', 'pipe', 'pipe'] });
  const decoder = new NdjsonDecoder();
  const errors = [];
  let stderr = '';
  let chain = Promise.resolve();
  child.stderr.setEncoding('utf8');
  child.stderr.on('data', (chunk) => {
    stderr += chunk;
  });
  child.stdout.on('data', (chunk) => {
    let messages;
    try {
      messages = decoder.push(chunk);
    } catch (error) {
      errors.push(String(error));
      child.kill('SIGKILL');
      return;
    }
    for (const message of messages) {
      chain = chain
        .then(async () => {
          const response = await server.handle(message);
          if (response !== null) child.stdin.write(encodeFrame(response));
        })
        .catch((error) => errors.push(String(error)));
    }
  });
  const exited = new Promise((resolve, reject) => {
    child.once('error', reject);
    child.once('exit', (code, signal) => resolve({ code, signal }));
  });
  return { store, server, child, exited, chain, errors, getStderr: () => stderr, decoder, sessionId };
}

function effectSequence(events) {
  const intents = events.filter((event) => event.type === 'effect/intent');
  const outcomes = events.filter((event) => event.type === 'effect/outcome');
  return {
    intentKinds: intents.map((event) => event.data.kind),
    intentIds: intents.map((event) => event.data.effectId),
    outcomeIds: outcomes.map((event) => event.data.effectId),
    outcomeStatuses: outcomes.map((event) => event.data.status),
  };
}

// ---- Scenario 1: prompt -> reasoning + text + read tool call -> follow-up text.
const dir = mkdtempSync(join(tmpdir(), 'ruyi-runtime-'));
const root = realpathSync(dir);
writeFileSync(join(root, 'a.txt'), 'hello from a.txt\n');
const file = join(root, 'a.txt');

const notifications = [];
const adapterCalls = [];
const readArgs = JSON.stringify({ path: file });
const scriptedAdapter = {
  async *stream(call) {
    adapterCalls.push(call);
    if (adapterCalls.length === 1) {
      yield { type: 'block-start', index: 0, blockType: 'reasoning' };
      yield { type: 'reasoning-delta', index: 0, text: 'Need to read a.txt.' };
      yield { type: 'block-end', index: 0, block: { type: 'reasoning', thinking: 'Need to read a.txt.' } };
      yield { type: 'block-start', index: 1, blockType: 'text' };
      yield { type: 'text-delta', index: 1, text: 'Reading a.txt.' };
      yield { type: 'block-end', index: 1, block: { type: 'text', text: 'Reading a.txt.' } };
      yield { type: 'block-start', index: 2, blockType: 'tool-call' };
      yield { type: 'tool-call-delta', index: 2, id: 'call_read_1', name: 'read', argumentsDelta: readArgs };
      yield { type: 'block-end', index: 2, block: { type: 'tool-call', id: 'call_read_1', name: 'read', argumentsRaw: readArgs } };
      yield {
        type: 'usage',
        usage: { inputTokens: 100, cacheReadTokens: 0, cacheWriteTokens: 0, outputTokens: 20, reasoningTokens: 8 },
      };
      yield { type: 'finish', reason: 'tool_calls' };
    } else {
      yield { type: 'block-start', index: 0, blockType: 'text' };
      yield { type: 'text-delta', index: 0, text: 'All done.' };
      yield { type: 'block-end', index: 0, block: { type: 'text', text: 'All done.' } };
      yield { type: 'usage', usage: { inputTokens: 120, cacheReadTokens: 100, cacheWriteTokens: 0, outputTokens: 4 } };
      yield { type: 'finish', reason: 'stop' };
    }
  },
};

const run = spawnRuntime({
  sessionId: 'ses_rt',
  prompt: 'Read a.txt and finish',
  workspaceRoots: [root],
  chatAdapter: scriptedAdapter,
  notifications,
});
const exit = await run.exited;
await run.chain;
run.decoder.end();
const events = run.store.readAll(run.sessionId);
const types = events.map((event) => event.type);

assert.equal(exit.code, 0, `kernel exit ${exit.code}: ${run.getStderr()}`);
assert.deepEqual(run.errors, []);
assert.match(run.getStderr(), /runtime ok session=ses_rt model=deepseek-chat/);
assert.deepEqual(events.map((event) => event.seq), events.map((_event, index) => index));
assert.deepEqual(types, [
  'turn/start',
  'effect/intent',
  'effect/outcome',
  'user/message',
  'step/start',
  'request/header',
  'effect/intent',
  'snapshot/created',
  'effect/outcome',
  'request/dispatch',
  'effect/intent',
  'effect/outcome',
  'assistant/message',
  'tool/call',
  'effect/intent',
  'fs/observed',
  'effect/outcome',
  'tool/result',
  'effect/intent',
  'snapshot/created',
  'effect/outcome',
  'step/end',
  'step/start',
  'effect/intent',
  'snapshot/created',
  'effect/outcome',
  'request/dispatch',
  'effect/intent',
  'effect/outcome',
  'assistant/message',
  'effect/intent',
  'snapshot/created',
  'effect/outcome',
  'step/end',
  'turn/end',
]);

const effects = effectSequence(events);
assert.deepEqual(effects.intentKinds, ['ClockNow', 'Snapshot', 'LLMCall', 'FsRead', 'Snapshot', 'Snapshot', 'LLMCall', 'Snapshot']);
assert.deepEqual(effects.outcomeIds, effects.intentIds);
assert.deepEqual(effects.outcomeStatuses, ['ok', 'ok', 'ok', 'ok', 'ok', 'ok', 'ok', 'ok']);
const snapshotEvents = events.filter((event) => event.type === 'snapshot/created');
assert.equal(snapshotEvents.length, 4);
assert.deepEqual(snapshotEvents.map((event) => [event.data.turn, event.data.step, event.data.phase]), [
  [1, 1, 'pre'],
  [1, 1, 'post'],
  [1, 2, 'pre'],
  [1, 2, 'post'],
]);
assert.ok(snapshotEvents.every((event) => /^[0-9a-f]{40,64}$/.test(event.data.repoOid)));
assert.equal(run.store.listSnapshots(run.sessionId).length, 4);
const snapshotTokens = events.filter((event) => event.type === 'effect/intent' && event.data.kind === 'Snapshot');
assert.equal(snapshotTokens.length, 4);
assert.ok(snapshotTokens.every((event) => event.data.capability.effectKind === 'Snapshot'));
assert.ok(snapshotTokens.every((event) => event.data.capability.ops[0] === 'create'));
assert.ok(snapshotTokens.every((event) => event.data.capability.resources[0] === root));

const headers = events.filter((event) => event.type === 'request/header');
assert.equal(headers.length, 1);
assert.equal(headers[0].data.reason, 'initial');
assert.equal(headers[0].data.startsSeries, true);
assert.equal(headers[0].data.header.tools[0].name, 'read');
const dispatches = events.filter((event) => event.type === 'request/dispatch');
assert.equal(dispatches.length, 2);
assert.equal(dispatches[0].data.headerSeq, headers[0].seq);
assert.match(dispatches[0].data.requestHash, /^[0-9a-f]{64}$/);
assert.match(dispatches[1].data.requestHash, /^[0-9a-f]{64}$/);
assert.notEqual(dispatches[0].data.requestHash, dispatches[1].data.requestHash);

const assistants = events.filter((event) => event.type === 'assistant/message');
assert.equal(assistants.length, 2);
assert.deepEqual(assistants[0].data.message.content.map((block) => block.type), ['reasoning', 'text', 'tool-call']);
assert.equal(assistants[0].data.message.content[2].id, 'call_read_1');
assert.equal(assistants[0].data.usage.outputTokens, 20);
assert.deepEqual(assistants[1].data.message.content, [{ type: 'text', text: 'All done.' }]);
assert.equal(assistants[1].data.usage.cacheReadTokens, 100);
assert.equal(assistants[0].surfaceOp, 'append');

const toolResults = events.filter((event) => event.type === 'tool/result');
assert.equal(toolResults.length, 1);
assert.equal(toolResults[0].data.message.content[0].text, 'hello from a.txt\n');
const observedEvents = events.filter((event) => event.type === 'fs/observed');
assert.equal(observedEvents.length, 1);
assert.equal(observedEvents[0].data.path, file);
assert.equal(observedEvents[0].data.callId, 'call_read_1');
assert.equal(observedEvents[0].data.size, Buffer.byteLength('hello from a.txt\n'));
assert.match(observedEvents[0].data.contentHash, /^[0-9a-f]{64}$/);
const turnEnd = events.find((event) => event.type === 'turn/end');
assert.equal(turnEnd.data.reason, 'completed');
assert.equal(events.filter((event) => event.type === 'step/start').length, 2);

assert.equal(notifications.length, 16);
assert.ok(notifications.every((note) => note.method === '$/stream'));
const firstCallNotifications = notifications.filter((note) => note.params.effectId === 'eff_llm_3');
const secondCallNotifications = notifications.filter((note) => note.params.effectId === 'eff_llm_7');
assert.equal(firstCallNotifications.length, 11);
assert.equal(secondCallNotifications.length, 5);
assert.equal(firstCallNotifications.at(-1).params.chunk.type, 'finish');
assert.equal(secondCallNotifications.at(-1).params.chunk.type, 'finish');

assert.equal(adapterCalls.length, 2);
assert.deepEqual(adapterCalls[0].messages.map((message) => message.role), ['system', 'user']);
assert.deepEqual(adapterCalls[1].messages.map((message) => message.role), ['system', 'user', 'assistant', 'tool-result']);
assert.equal(adapterCalls[1].messages[3].content[0].text, 'hello from a.txt\n');
assert.equal(adapterCalls[1].replayPolicy, 'normal');
assert.ok(adapterCalls[0].signal instanceof AbortSignal);
run.store.close();

// ---- Scenario 2: client cancel aborts the in-flight llm.call; kernel logs aborted failure.
const cancelNotifications = [];
let cancelFirstChunk;
const firstChunk = new Promise((resolve) => {
  cancelFirstChunk = resolve;
});
const cancelAdapter = {
  async *stream(call) {
    yield { type: 'block-start', index: 0, blockType: 'text' };
    cancelFirstChunk();
    await new Promise((_resolve, reject) => {
      call.signal.addEventListener(
        'abort',
        () => reject(new LlmRequestError({ code: 'ABORTED', message: 'cancelled by client' })),
        { once: true },
      );
    });
    yield { type: 'finish', reason: 'stop' };
  },
};
const cancelRun = spawnRuntime({
  sessionId: 'ses_cancel',
  prompt: 'Cancel me',
  workspaceRoots: [root],
  chatAdapter: cancelAdapter,
  notifications: cancelNotifications,
});
await firstChunk;
await cancelRun.server.handle({
  jsonrpc: '2.0',
  method: '$/cancelRequest',
  params: { effectId: 'eff_llm_3', reason: 'user interrupt' },
});
const cancelExit = await cancelRun.exited;
await cancelRun.chain;
cancelRun.decoder.end();
const cancelEvents = cancelRun.store.readAll(cancelRun.sessionId);
assert.equal(cancelExit.code, 0, cancelRun.getStderr());
assert.deepEqual(
  cancelEvents.map((event) => event.type),
  [
    'turn/start',
    'effect/intent',
    'effect/outcome',
    'user/message',
    'step/start',
    'request/header',
    'effect/intent',
    'snapshot/created',
    'effect/outcome',
    'request/dispatch',
    'effect/intent',
    'effect/outcome',
    'assistant/attempt',
    'step/end',
    'turn/end',
  ],
);
const cancelEffects = effectSequence(cancelEvents);
assert.deepEqual(cancelEffects.intentKinds, ['ClockNow', 'Snapshot', 'LLMCall']);
assert.deepEqual(cancelEffects.outcomeStatuses, ['ok', 'ok', 'error']);
const cancelOutcome = cancelEvents.find(
  (event) => event.type === 'effect/outcome' && event.data.effectId === 'eff_llm_3',
);
assert.equal(cancelOutcome.data.error.code, 'ABORTED');
const cancelAttempt = cancelEvents.find((event) => event.type === 'assistant/attempt');
assert.equal(cancelAttempt.data.failure.code, 'ABORTED');
const cancelTurnEnd = cancelEvents.find((event) => event.type === 'turn/end');
assert.equal(cancelTurnEnd.data.reason, 'error');
assert.ok(cancelRun.server.cancelRequests.some((item) => item.effectId === 'eff_llm_3'));
assert.match(cancelRun.getStderr(), /runtime ok session=ses_cancel/);
cancelRun.store.close();
rmSync(dir, { recursive: true, force: true });

console.log(
  JSON.stringify(
    {
      ok: true,
      scenario1: {
        exitCode: exit.code,
        events: events.length,
        types,
        intentKinds: effects.intentKinds,
        notifications: notifications.length,
        adapterCalls: adapterCalls.length,
        requestHashes: dispatches.map((event) => event.data.requestHash.slice(0, 12)),
        stderr: run.getStderr().trim(),
      },
      scenario2_cancel: {
        exitCode: cancelExit.code,
        events: cancelEvents.length,
        types: cancelEvents.map((event) => event.type),
        outcomeStatus: cancelOutcome.data.status,
        failureCode: cancelAttempt.data.failure.code,
        turnEndReason: cancelTurnEnd.data.reason,
        stderr: cancelRun.getStderr().trim(),
      },
    },
    null,
    2,
  ),
);
rmSync(snapRoot, { recursive: true, force: true });
