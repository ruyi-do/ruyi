import assert from 'node:assert/strict';
import { mkdtempSync, realpathSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { HostHttpServer } from '../../host/src/server/http-api.ts';
import { SessionManager } from '../../host/src/session/session-manager.ts';
import { EventStore } from '../../host/src/session/event-store.ts';

const binary = process.argv[2];
if (!binary) {
  console.error('usage: node http-live-session-integration.mjs <ruyi_kernel-binary>');
  process.exit(2);
}

const dir = mkdtempSync(join(tmpdir(), 'ruyi-live-'));
const root = realpathSync(dir);
const snapRoot = mkdtempSync(join(tmpdir(), 'ruyi-live-snap-'));
const store = new EventStore();

const adapterCalls = [];
const chatAdapter = {
  async *stream(call) {
    adapterCalls.push(call);
    const index = adapterCalls.length;
    const text = `Live reply ${index}.`;
    yield { type: 'block-start', index: 0, blockType: 'text' };
    yield { type: 'text-delta', index: 0, text };
    yield { type: 'block-end', index: 0, block: { type: 'text', text } };
    yield { type: 'usage', usage: { inputTokens: 10 * index, cacheReadTokens: 0, cacheWriteTokens: 0, outputTokens: 3 } };
    yield { type: 'finish', reason: 'stop' };
  },
};

const manager = new SessionManager({ store, kernelBinaryPath: binary, chatAdapter, model: 'deepseek-chat', snapshotRoot: snapRoot });
const http = new HostHttpServer({
  store,
  sessionManager: manager,
  defaultWorkspaceRoots: [root],
  heartbeatMs: 100,
});
const { url } = await http.start(0, '127.0.0.1');

async function jsonPost(path, body) {
  const response = await fetch(`${url}${path}`, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify(body),
  });
  return { status: response.status, body: await response.json() };
}

async function waitFor(predicate, timeoutMs = 3000) {
  const deadline = Date.now() + timeoutMs;
  while (!predicate()) {
    if (Date.now() > deadline) throw new Error('waitFor timeout');
    await new Promise((resolve) => setTimeout(resolve, 10));
  }
}

async function nextSseChunk(reader, state, predicate, timeoutMs = 6000) {
  const deadline = Date.now() + timeoutMs;
  while (!predicate(state.buffer)) {
    const remaining = deadline - Date.now();
    if (remaining <= 0) throw new Error(`SSE timeout; buffer=${state.buffer.slice(0, 500)}`);
    const read = await Promise.race([
      reader.read(),
      new Promise((_, reject) => setTimeout(() => reject(new Error('SSE read timeout')), remaining)),
    ]);
    if (read.done) throw new Error('SSE stream ended unexpectedly');
    state.buffer += new TextDecoder().decode(read.value, { stream: true });
  }
}

function parseSseEvents(buffer) {
  return buffer
    .split('\n\n')
    .filter((block) => block.includes('event: session.event'))
    .map((block) => {
      const lines = block.split('\n');
      const id = Number(lines.find((line) => line.startsWith('id: '))?.slice(4));
      const dataLine = lines.find((line) => line.startsWith('data: '))?.slice(6) ?? 'null';
      return { id, data: JSON.parse(dataLine) };
    });
}

let exitInfo = null;
let stderrText = '';
let sessionRef = null;
const abort = new AbortController();
try {
  const created = await jsonPost('/sessions', { sessionId: 'ses_live', workspaceRoots: [root] });
  assert.equal(created.status, 201);
  const live = manager.get('ses_live');
  assert.ok(live, 'SessionManager should hold a live session');
  sessionRef = live;
  await waitFor(() => live.server.state.initialized || live.errors.length > 0);
  assert.deepEqual(live.errors, []);
  assert.equal(live.server.state.initialized, true);

  const sse = await fetch(`${url}/sessions/ses_live/stream?after=-1`, { signal: abort.signal });
  assert.equal(sse.status, 200);
  assert.match(sse.headers.get('content-type') ?? '', /^text\/event-stream/);
  const reader = sse.body.getReader();
  const state = { buffer: '' };

  const prompt1 = await jsonPost('/sessions/ses_live/prompt', {
    text: 'First live prompt',
    delivery: 'steer',
    idempotencyKey: 'live1',
  });
  assert.equal(prompt1.status, 202);
  assert.equal(prompt1.body.delivery, 'steer');
  const input1Id = prompt1.body.inputId;
  const input1Seq = prompt1.body.admittedSeq;

  const completedCount = (buffer) =>
    parseSseEvents(buffer).filter((item) => item.data.type === 'turn/end' && item.data.data.reason === 'completed').length;
  await nextSseChunk(reader, state, (buffer) => completedCount(buffer) >= 1);
  const phase1 = parseSseEvents(state.buffer);
  const firstTurnEndIndex = phase1.findIndex((item) => item.data.type === 'turn/end');
  assert.ok(firstTurnEndIndex > 0);
  const firstTurnEvents = phase1.slice(0, firstTurnEndIndex + 1).map((item) => item.data);
  assert.deepEqual(
    firstTurnEvents.map((event) => event.type),
    [
      'input/admitted',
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
      'effect/intent',
      'snapshot/created',
      'effect/outcome',
      'step/end',
      'turn/end',
    ],
  );
  assert.deepEqual(firstTurnEvents.map((event) => event.seq), firstTurnEvents.map((_e, i) => i));
  const admitted1 = firstTurnEvents[0];
  assert.equal(admitted1.data.inputId, input1Id);
  assert.equal(admitted1.data.delivery, 'steer');
  const turnStart1 = firstTurnEvents[1];
  assert.equal(turnStart1.data.turn, 1);
  const user1 = firstTurnEvents[4];
  assert.equal(user1.data.content[0].text, 'First live prompt');
  assert.equal(user1.data.source.kind, 'steer');
  assert.equal(user1.data.source.inputId, input1Id);
  assert.deepEqual(user1.sourceEventSeqs, [input1Seq]);
  assert.equal(user1.surfaceOp, 'append');
  const assistant1 = firstTurnEvents.find((event) => event.type === 'assistant/message');
  assert.deepEqual(assistant1.data.message.content, [{ type: 'text', text: 'Live reply 1.' }]);
  const turnEnd1 = firstTurnEvents.at(-1);
  assert.equal(turnEnd1.data.reason, 'completed');

  const input1Row = store.getInput('ses_live', input1Id);
  assert.equal(input1Row.status, 'promoted');
  assert.equal(input1Row.promotedSeq, user1.seq);

  // Kernel is back in inbox.claim long-poll; deliver a queued prompt as turn 2.
  const prompt2 = await jsonPost('/sessions/ses_live/prompt', {
    text: 'Second live prompt',
    delivery: 'queue',
    idempotencyKey: 'live2',
  });
  assert.equal(prompt2.status, 202);
  assert.equal(prompt2.body.delivery, 'queue');
  const input2Id = prompt2.body.inputId;

  await nextSseChunk(reader, state, (buffer) => completedCount(buffer) >= 2);
  const allEvents = parseSseEvents(state.buffer).map((item) => item.data);
  const firstEndIndex = allEvents.findIndex((event) => event.type === 'turn/end');
  const secondTurn = allEvents.slice(firstEndIndex + 1);
  assert.deepEqual(
    secondTurn.map((event) => event.type),
    [
      'input/admitted',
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
      'effect/intent',
      'snapshot/created',
      'effect/outcome',
      'step/end',
      'turn/end',
    ],
  );
  assert.equal(secondTurn[1].data.turn, 2);
  const user2 = secondTurn[4];
  assert.equal(user2.data.content[0].text, 'Second live prompt');
  assert.equal(user2.data.source.kind, 'queue');
  assert.equal(user2.data.source.inputId, input2Id);
  const assistant2 = secondTurn.find((event) => event.type === 'assistant/message');
  assert.deepEqual(assistant2.data.message.content, [{ type: 'text', text: 'Live reply 2.' }]);
  assert.equal(secondTurn.at(-1).data.reason, 'completed');
  const input2Row = store.getInput('ses_live', input2Id);
  assert.equal(input2Row.status, 'promoted');
  assert.equal(input2Row.promotedSeq, user2.seq);

  assert.equal(allEvents.filter((event) => event.type === 'snapshot/created').length, 4, 'each step gets pre+post snapshots');
  assert.equal(adapterCalls.length, 2);
  assert.equal(adapterCalls[0].messages.filter((m) => m.role === 'user')[0].content[0].text, 'First live prompt');
  assert.equal(adapterCalls[1].messages.filter((m) => m.role === 'user')[0].content[0].text, 'Second live prompt');
  assert.deepEqual(live.errors, []);
  assert.equal(live.server.state.sessionId, 'ses_live');

  abort.abort();
  await reader.cancel().catch(() => undefined);
  await http.close();
  exitInfo = live.exitInfo();
  stderrText = live.stderrText();
  assert.equal(manager.list().length, 0, 'closeAll should stop live kernel sessions');
  assert.ok(exitInfo !== null, 'kernel child should have exited');

  console.log(
    JSON.stringify(
      {
        ok: true,
        session: created.body.sessionId,
        turns: [
          { turn: 1, types: firstTurnEvents.map((e) => e.type), input: { id: input1Id, delivery: 'steer', promotedSeq: input1Row.promotedSeq } },
          { turn: 2, types: secondTurn.map((e) => e.type), input: { id: input2Id, delivery: 'queue', promotedSeq: input2Row.promotedSeq } },
        ],
        adapterCalls: adapterCalls.length,
        kernelExit: exitInfo,
        kernelStderr: stderrText.trim(),
        sessionErrors: live.errors,
      },
      null,
      2,
    ),
  );
} catch (error) {
  console.error('integration failed:', error);
  console.error('kernel stderr:', stderrText || sessionRef?.stderrText());
  console.error('session errors:', sessionRef?.errors);
  abort.abort();
  await http.close().catch(() => undefined);
  process.exitCode = 1;
} finally {
  store.close();
  rmSync(dir, { recursive: true, force: true });
  rmSync(snapRoot, { recursive: true, force: true });
}
