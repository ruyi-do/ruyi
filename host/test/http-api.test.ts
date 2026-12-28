import assert from 'node:assert/strict';
import { test } from 'node:test';
import type { SessionId } from '../../protocol/src/core.ts';
import { HostHttpServer } from '../src/server/http-api.ts';
import { EventStore } from '../src/session/event-store.ts';

async function startServer(): Promise<{ store: EventStore; http: HostHttpServer; url: string }> {
  const store = new EventStore();
  const http = new HostHttpServer({ store, defaultWorkspaceRoots: ['/work'], heartbeatMs: 40 });
  const { url } = await http.start(0, '127.0.0.1');
  return { store, http, url };
}

async function post(url: string, body: unknown): Promise<Response> {
  return fetch(url, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify(body),
  });
}

async function readJson(response: Response): Promise<any> {
  return (await response.json()) as any;
}

test('health and session creation endpoints', async () => {
  const { store, http, url } = await startServer();
  try {
    const health = await fetch(`${url}/health`);
    assert.equal(health.status, 200);
    assert.deepEqual(await readJson(health), { ok: true, service: 'ruyi-host', version: '0.1.0' });

    const created = await post(`${url}/sessions`, { workspaceRoots: ['/tmp/ws'], sessionId: 'ses_http_1' });
    assert.equal(created.status, 201);
    const createdBody = await readJson(created);
    assert.equal(createdBody.sessionId, 'ses_http_1');
    assert.deepEqual(createdBody.workspaceRoots, ['/tmp/ws']);
    assert.equal(createdBody.formatVersion, 1);
    assert.equal(store.hasSession('ses_http_1' as SessionId), true);

    const duplicate = await post(`${url}/sessions`, { sessionId: 'ses_http_1' });
    assert.equal(duplicate.status, 409);
    assert.equal((await readJson(duplicate)).error.code, 'SESSION_EXISTS');

    const generated = await post(`${url}/sessions`, {});
    assert.equal(generated.status, 201);
    const generatedBody = await readJson(generated);
    assert.match(generatedBody.sessionId, /^ses_/);
    assert.deepEqual(generatedBody.workspaceRoots, ['/work']);

    const badRoots = await post(`${url}/sessions`, { workspaceRoots: ['ok', 7] });
    assert.equal(badRoots.status, 400);
    assert.equal((await readJson(badRoots)).error.code, 'INVALID_WORKSPACE_ROOTS');

    const badId = await post(`${url}/sessions`, { sessionId: 'bad id with spaces' });
    assert.equal(badId.status, 400);
    assert.equal((await readJson(badId)).error.code, 'INVALID_SESSION_ID');

    const list = await fetch(`${url}/sessions`);
    assert.equal(list.status, 200);
    const listBody = await readJson(list);
    assert.equal(listBody.sessions.length, 2);
    const one = await fetch(`${url}/sessions/ses_http_1`);
    assert.equal(one.status, 200);
    assert.equal((await readJson(one)).sessionId, 'ses_http_1');
    const missing = await fetch(`${url}/sessions/ses_missing`);
    assert.equal(missing.status, 404);
  } finally {
    await http.close();
    store.close();
  }
});

test('prompt admission is durable, idempotent, and reflected in inbox queries', async () => {
  const { store, http, url } = await startServer();
  try {
    const created = await post(`${url}/sessions`, { sessionId: 'ses_http_p' });
    assert.equal(created.status, 201);

    const first = await post(`${url}/sessions/ses_http_p/prompt`, {
      text: 'hello queue',
      delivery: 'queue',
      idempotencyKey: 'k1',
    });
    assert.equal(first.status, 202);
    const firstBody = await readJson(first);
    assert.equal(firstBody.delivery, 'queue');
    assert.equal(firstBody.status, 'admitted');
    assert.equal(firstBody.admittedSeq, 0);
    assert.equal(firstBody.duplicate, false);
    assert.match(firstBody.inputId, /^inp_/);

    const duplicate = await post(`${url}/sessions/ses_http_p/prompt`, {
      text: 'hello queue again',
      delivery: 'steer',
      idempotencyKey: 'k1',
    });
    assert.equal(duplicate.status, 202);
    const duplicateBody = await readJson(duplicate);
    assert.equal(duplicateBody.duplicate, true);
    assert.equal(duplicateBody.inputId, firstBody.inputId);
    assert.equal(duplicateBody.delivery, 'queue');
    assert.equal(store.readAll('ses_http_p' as SessionId).length, 1);

    const second = await post(`${url}/sessions/ses_http_p/prompt`, { text: 'steer now' });
    const secondBody = await readJson(second);
    assert.equal(second.status, 202);
    assert.equal(secondBody.delivery, 'steer');
    assert.equal(secondBody.admittedSeq, 1);
    assert.equal(secondBody.duplicate, false);

    const inputs = await fetch(`${url}/sessions/ses_http_p/inputs?status=admitted`);
    assert.equal(inputs.status, 200);
    const inputRows = (await readJson(inputs)).inputs as { inputId: string; idempotencyKey: string }[];
    assert.equal(inputRows.length, 2);
    assert.match(inputRows[1]?.idempotencyKey ?? '', /^idem_/);
    const badStatus = await fetch(`${url}/sessions/ses_http_p/inputs?status=bogus`);
    assert.equal(badStatus.status, 400);
    assert.equal((await readJson(badStatus)).error.code, 'INVALID_STATUS');

    const missingText = await post(`${url}/sessions/ses_http_p/prompt`, { delivery: 'steer' });
    assert.equal(missingText.status, 400);
    assert.equal((await readJson(missingText)).error.code, 'INVALID_TEXT');
    const blankText = await post(`${url}/sessions/ses_http_p/prompt`, { text: '   ' });
    assert.equal(blankText.status, 400);
    const badDelivery = await post(`${url}/sessions/ses_http_p/prompt`, { text: 'x', delivery: 'later' });
    assert.equal(badDelivery.status, 400);
    assert.equal((await readJson(badDelivery)).error.code, 'INVALID_DELIVERY');
    const badJson = await fetch(`${url}/sessions/ses_http_p/prompt`, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: '{oops',
    });
    assert.equal(badJson.status, 400);
    assert.equal((await readJson(badJson)).error.code, 'INVALID_JSON');
    const unknownSession = await post(`${url}/sessions/ses_nope/prompt`, { text: 'x' });
    assert.equal(unknownSession.status, 404);

    // Cancel the queue input; promoted steer input cannot be cancelled.
    const cancel = await post(`${url}/sessions/ses_http_p/inputs/${firstBody.inputId}/cancel`, {
      reason: 'changed my mind',
    });
    assert.equal(cancel.status, 200);
    assert.deepEqual(await readJson(cancel), { cancelled: true, inputId: firstBody.inputId });
    const cancelAgain = await post(`${url}/sessions/ses_http_p/inputs/${firstBody.inputId}/cancel`, {});
    assert.equal(cancelAgain.status, 409);
    const cancelMissing = await post(`${url}/sessions/ses_http_p/inputs/inp_missing/cancel`, {});
    assert.equal(cancelMissing.status, 404);

    const promoted = store.claimInput('ses_http_p' as SessionId, 'step');
    assert.equal(promoted?.input.inputId, secondBody.inputId);
    const cancelPromoted = await post(`${url}/sessions/ses_http_p/inputs/${secondBody.inputId}/cancel`, {});
    assert.equal(cancelPromoted.status, 409);
    assert.equal((await readJson(cancelPromoted)).error.code, 'INPUT_NOT_ADMITTED');

    const afterPromotion = await fetch(`${url}/sessions/ses_http_p/inputs?status=promoted`);
    assert.equal(((await readJson(afterPromotion)).inputs as unknown[]).length, 1);
    const cancelled = await fetch(`${url}/sessions/ses_http_p/inputs?status=cancelled`);
    assert.equal(((await readJson(cancelled)).inputs as unknown[]).length, 1);
  } finally {
    await http.close();
    store.close();
  }
});

test('concurrent prompts with the same idempotencyKey admit exactly once', async () => {
  const { store, http, url } = await startServer();
  try {
    await post(`${url}/sessions`, { sessionId: 'ses_race' });
    const [a, b] = await Promise.all([
      post(`${url}/sessions/ses_race/prompt`, { text: 'race', idempotencyKey: 'same' }),
      post(`${url}/sessions/ses_race/prompt`, { text: 'race', idempotencyKey: 'same' }),
    ]);
    const [bodyA, bodyB] = [await readJson(a), await readJson(b)];
    assert.equal(a.status, 202);
    assert.equal(b.status, 202);
    assert.equal(bodyA.inputId, bodyB.inputId);
    assert.equal([bodyA.duplicate, bodyB.duplicate].filter(Boolean).length, 1);
    assert.equal(store.readAll('ses_race' as SessionId).length, 1);
  } finally {
    await http.close();
    store.close();
  }
});

test('events endpoint supports cursor reads', async () => {
  const { store, http, url } = await startServer();
  try {
    await post(`${url}/sessions`, { sessionId: 'ses_ev' });
    const empty = await fetch(`${url}/sessions/ses_ev/events?after=-1`);
    assert.deepEqual(await readJson(empty), { events: [] });
    await post(`${url}/sessions/ses_ev/prompt`, { text: 'one', idempotencyKey: 'e1' });
    await post(`${url}/sessions/ses_ev/prompt`, { text: 'two', idempotencyKey: 'e2' });
    const all = await readJson(await fetch(`${url}/sessions/ses_ev/events`));
    assert.deepEqual(all.events.map((event: any) => event.seq), [0, 1]);
    const tail = await readJson(await fetch(`${url}/sessions/ses_ev/events?after=0`));
    assert.deepEqual(tail.events.map((event: any) => event.seq), [1]);
    const bad = await fetch(`${url}/sessions/ses_ev/events?after=abc`);
    assert.equal(bad.status, 400);
    assert.equal((await readJson(bad)).error.code, 'INVALID_CURSOR');
    const missing = await fetch(`${url}/sessions/ses_ghost/events`);
    assert.equal(missing.status, 404);
  } finally {
    await http.close();
    store.close();
  }
});

async function nextSseChunk(
  reader: ReadableStreamDefaultReader<Uint8Array>,
  state: { buffer: string },
  predicate: (buffer: string) => boolean,
  timeoutMs = 3000,
): Promise<void> {
  const deadline = Date.now() + timeoutMs;
  while (!predicate(state.buffer)) {
    const remaining = deadline - Date.now();
    if (remaining <= 0) throw new Error(`SSE wait timed out; buffer=${state.buffer.slice(0, 400)}`);
    const read = await Promise.race([
      reader.read(),
      new Promise<never>((_, reject) => setTimeout(() => reject(new Error('SSE read timeout')), remaining)),
    ]);
    if (read.done) throw new Error('SSE stream ended unexpectedly');
    state.buffer += new TextDecoder().decode(read.value, { stream: true });
  }
}

function parseSseEvents(buffer: string): { id: number; event: string; data: any }[] {
  return buffer
    .split('\n\n')
    .filter((block) => block.includes('event: session.event'))
    .map((block) => {
      const lines = block.split('\n');
      const id = Number(lines.find((line) => line.startsWith('id: '))?.slice(4));
      const event = lines.find((line) => line.startsWith('event: '))?.slice(7) ?? '';
      const dataLine = lines.find((line) => line.startsWith('data: '))?.slice(6) ?? 'null';
      return { id, event, data: JSON.parse(dataLine) };
    });
}

test('SSE stream replays cursor baseline and pushes live session events', async () => {
  const { store, http, url } = await startServer();
  try {
    const sessionId = 'ses_sse' as SessionId;
    store.openSession(sessionId, ['/work']);
    store.admitInput(sessionId, { delivery: 'steer', idempotencyKey: 'sse0', content: { text: 'baseline' } });

    const abort = new AbortController();
    const response = await fetch(`${url}/sessions/ses_sse/stream?after=-1`, { signal: abort.signal });
    assert.equal(response.status, 200);
    assert.match(response.headers.get('content-type') ?? '', /^text\/event-stream/);
    const reader = response.body!.getReader();
    const state = { buffer: '' };

    await nextSseChunk(reader, state, (buffer) => parseSseEvents(buffer).some((item) => item.id === 0));
    const baseline = parseSseEvents(state.buffer).find((item) => item.id === 0);
    assert.equal(baseline?.event, 'session.event');
    assert.equal(baseline?.data.type, 'input/admitted');
    assert.equal(baseline?.data.data.idempotencyKey, 'sse0');

    const live = await post(`${url}/sessions/ses_sse/prompt`, {
      text: 'live input',
      delivery: 'steer',
      idempotencyKey: 'sse1',
    });
    assert.equal(live.status, 202);
    await nextSseChunk(reader, state, (buffer) => parseSseEvents(buffer).some((item) => item.id === 1));
    const admitted = parseSseEvents(state.buffer).find((item) => item.id === 1);
    assert.equal(admitted?.data.type, 'input/admitted');
    assert.equal(admitted?.data.data.content.text, 'live input');

    const claimed = store.claimInput(sessionId, 'step');
    assert.equal(claimed?.eventSeq, 2);
    await nextSseChunk(reader, state, (buffer) => parseSseEvents(buffer).some((item) => item.id === 2));
    const events = parseSseEvents(state.buffer);
    assert.deepEqual(events.map((item) => item.id), [0, 1, 2]);
    assert.equal(events[2]?.data.type, 'user/message');
    assert.equal(events[2]?.data.data.content[0].text, 'baseline');
    assert.equal(events[2]?.data.surfaceOp, 'append');

    abort.abort();
    await reader.cancel().catch(() => undefined);

    const badCursor = await fetch(`${url}/sessions/ses_sse/stream?after=nope`);
    assert.equal(badCursor.status, 400);
    const missing = await fetch(`${url}/sessions/ses_ghost/stream`);
    assert.equal(missing.status, 404);
  } finally {
    await http.close();
    store.close();
  }
});
