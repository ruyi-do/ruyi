import assert from 'node:assert/strict';
import { test } from 'node:test';
import type { SessionId } from '../../protocol/src/core.ts';
import type { JsonRpcSuccess } from '../../protocol/src/ehabi.ts';
import { JSON_RPC_ERRORS } from '../../protocol/src/ehabi.ts';
import type { JsonRpcFailure } from '../../protocol/src/ehabi.ts';
import { EhabiServer } from '../src/ehabi/server.ts';
import { EventStore } from '../src/session/event-store.ts';

const SESSION = 'ses_claim' as SessionId;

async function setup() {
  const store = new EventStore();
  const server = new EhabiServer({
    workspaceRoots: ['/work'],
    eventStore: store,
    newGrantId: () => 'grant_claim',
  });
  await server.handle({
    jsonrpc: '2.0',
    id: 1,
    method: 'ehabi.initialize',
    params: { protocolVersion: '1', kernelVersion: '0.0.25', sessionId: SESSION, capabilities: ['ndjson'] },
  });
  let nextId = 2;
  const call = async (method: string, params: unknown): Promise<JsonRpcSuccess['result']> => {
    const response = (await server.handle({ jsonrpc: '2.0', id: nextId++, method, params })) as JsonRpcSuccess;
    return response.result;
  };
  const request = (method: string, params: unknown) => {
    const id = nextId++;
    return { id, promise: server.handle({ jsonrpc: '2.0', id, method, params }) };
  };
  return { store, server, call, request };
}

test('inbox.claim returns eligible inputs read-only and log.append promotes atomically', async () => {
  const { store, server, call, request } = await setup();
  try {
    assert.deepEqual(await call('inbox.claim', { boundary: 'idle', waitMs: 0 }), {});

    const queue = store.admitInput(SESSION, {
      delivery: 'queue',
      idempotencyKey: 'q1',
      content: { text: 'queued' },
      time: 1,
    });
    const steer = store.admitInput(SESSION, {
      delivery: 'steer',
      idempotencyKey: 's1',
      content: { text: 'steered' },
      time: 2,
    });

    // step boundary ignores queue and picks the oldest steer.
    const stepClaim = await call('inbox.claim', { boundary: 'step', waitMs: 0 });
    assert.equal((stepClaim as any).input.inputId, steer.input.inputId);
    assert.equal((stepClaim as any).input.delivery, 'steer');
    assert.equal((stepClaim as any).input.text, 'steered');
    assert.equal((stepClaim as any).input.admittedSeq, steer.input.admittedSeq);
    assert.equal(store.getInput(SESSION, steer.input.inputId)?.status, 'admitted', 'claim is read-only');

    // kernel logs user/message with inputId; the row is promoted in that transaction.
    const seqs = (await call('log.append', {
      barrier: true,
      events: [
        { type: 'turn/start', data: { turn: 1 } },
        {
          type: 'user/message',
          data: {
            content: [{ type: 'text', text: 'steered' }],
            source: { kind: 'steer', inputId: steer.input.inputId },
            inputId: steer.input.inputId,
            delivery: 'steer',
          },
          surfaceOp: 'append',
          sourceEventSeqs: [steer.input.admittedSeq],
        },
      ],
    })) as { seqs: number[] };
    assert.equal(seqs.seqs.length, 2);
    const promoted = store.getInput(SESSION, steer.input.inputId);
    assert.equal(promoted?.status, 'promoted');
    assert.equal(promoted?.promotedSeq, seqs.seqs[1]);

    // Re-logging the same inputId is rejected and does not append.
    const duplicate = (await server.handle({
      jsonrpc: '2.0',
      id: 50,
      method: 'log.append',
      params: {
        events: [
          {
            type: 'user/message',
            data: {
              content: [{ type: 'text', text: 'again' }],
              source: { kind: 'steer', inputId: steer.input.inputId },
              inputId: steer.input.inputId,
              delivery: 'steer',
            },
            surfaceOp: 'append',
          },
        ],
      },
    })) as JsonRpcFailure;
    assert.equal(duplicate.error.code, JSON_RPC_ERRORS.invalidParams);
    assert.equal(store.readAll(SESSION).length, 4);

    // Unknown inputId in user/message is rejected without appending.
    const unknown = (await server.handle({
      jsonrpc: '2.0',
      id: 51,
      method: 'log.append',
      params: {
        events: [
          {
            type: 'user/message',
            data: {
              content: [{ type: 'text', text: 'ghost' }],
              source: { kind: 'steer', inputId: 'inp_ghost' },
              inputId: 'inp_ghost',
              delivery: 'steer',
            },
            surfaceOp: 'append',
          },
        ],
      },
    })) as JsonRpcFailure;
    assert.equal(unknown.error.code, JSON_RPC_ERRORS.invalidParams);
    assert.equal(store.readAll(SESSION).length, 4);

    // idle boundary now picks the queued input.
    const idleClaim = await call('inbox.claim', { boundary: 'idle', waitMs: 0 });
    assert.equal((idleClaim as any).input.inputId, queue.input.inputId);
    assert.equal((idleClaim as any).input.delivery, 'queue');
  } finally {
    server.close();
    store.close();
  }
});

test('inbox.claim long-polls until an eligible input is admitted', async () => {
  const { store, server, request } = await setup();
  try {
    const started = Date.now();
    const pending = request('inbox.claim', { boundary: 'step', waitMs: 2000 });
    // A queue input is not eligible at the step boundary and must not wake the claim.
    store.admitInput(SESSION, { delivery: 'queue', idempotencyKey: 'q', content: { text: 'not yet' } });
    const steer = store.admitInput(SESSION, {
      delivery: 'steer',
      idempotencyKey: 's',
      content: { text: 'wake up' },
      time: Date.now() + 5,
    });
    const response = (await pending.promise) as JsonRpcSuccess;
    assert.equal(response.id, pending.id);
    assert.equal((response.result as any).input.inputId, steer.input.inputId);
    assert.ok(Date.now() - started < 1500, 'claim should wake on input/admitted, not wait for timeout');

    // Promote the claimed steer so the next step-boundary claim sees no eligible input.
    const seqs = (await (await server.handle({
      jsonrpc: '2.0',
      id: 40,
      method: 'log.append',
      params: {
        events: [
          {
            type: 'user/message',
            data: {
              content: [{ type: 'text', text: 'wake up' }],
              source: { kind: 'steer', inputId: steer.input.inputId },
              inputId: steer.input.inputId,
              delivery: 'steer',
            },
            surfaceOp: 'append',
          },
        ],
      },
    })) as JsonRpcSuccess).result as { seqs: number[] };
    assert.equal(seqs.seqs.length, 1);
    assert.equal(store.getInput(SESSION, steer.input.inputId)?.status, 'promoted');

    const timeoutStarted = Date.now();
    const empty = (await request('inbox.claim', { boundary: 'step', waitMs: 80 }).promise) as JsonRpcSuccess;
    assert.deepEqual(empty.result, {});
    assert.ok(Date.now() - timeoutStarted >= 60);
  } finally {
    server.close();
    store.close();
  }
});

test('inbox.claim validates params and requires an event store', async () => {
  const { store, server } = await setup();
  try {
  const badBoundary = (await server.handle({
    jsonrpc: '2.0',
    id: 60,
    method: 'inbox.claim',
    params: { boundary: 'later' },
  })) as JsonRpcFailure;
  assert.equal(badBoundary.error.code, JSON_RPC_ERRORS.invalidParams);
  const badWait = (await server.handle({
    jsonrpc: '2.0',
    id: 61,
    method: 'inbox.claim',
    params: { boundary: 'idle', waitMs: 30001 },
  })) as JsonRpcFailure;
  assert.equal(badWait.error.code, JSON_RPC_ERRORS.invalidParams);
  } finally {
    server.close();
    store.close();
  }

  const noStore = new EhabiServer();
  await noStore.handle({
    jsonrpc: '2.0',
    id: 1,
    method: 'ehabi.initialize',
    params: { protocolVersion: '1', kernelVersion: '0.0.25', sessionId: 'ses_no_store', capabilities: [] },
  });
  const missing = (await noStore.handle({
    jsonrpc: '2.0',
    id: 2,
    method: 'inbox.claim',
    params: { boundary: 'idle' },
  })) as JsonRpcFailure;
  assert.equal(missing.error.code, JSON_RPC_ERRORS.internalError);
});
