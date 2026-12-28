import assert from 'node:assert/strict';
import { test } from 'node:test';
import { EHABI_PROTOCOL_VERSION, JSON_RPC_ERRORS } from '../../protocol/src/ehabi.ts';
import type { EhabiInitializeParams, JsonRpcFailure, JsonRpcSuccess } from '../../protocol/src/ehabi.ts';
import type { SessionId } from '../../protocol/src/core.ts';
import { EventStore } from '../src/session/event-store.ts';
import { EhabiServer, genesisPolicyDigest } from '../src/ehabi/server.ts';

function initParams(overrides: Partial<EhabiInitializeParams> = {}): EhabiInitializeParams {
  return {
    protocolVersion: EHABI_PROTOCOL_VERSION,
    kernelVersion: '0.0.25',
    sessionId: 'ses_test' as EhabiInitializeParams['sessionId'],
    capabilities: ['ndjson'],
    ...overrides,
  };
}

function initRequest(id: number, params: unknown) {
  return { jsonrpc: '2.0', id, method: 'ehabi.initialize', params };
}

test('initialize handshake returns grant, workspace roots and policy digest', async () => {
  const server = new EhabiServer({
    hostVersion: '0.1.0-test',
    workspaceRoots: ['/work'],
    newGrantId: () => 'grant_test',
  });
  const response = (await server.handle(initRequest(1, initParams()))) as JsonRpcSuccess;
  assert.equal(response.id, 1);
  assert.deepEqual(response.result, {
    ok: true,
    protocolVersion: '1',
    hostVersion: '0.1.0-test',
    sessionGrantId: 'grant_test',
    workspaceRoots: ['/work'],
    policyDigest: genesisPolicyDigest(['/work']),
    savedRules: [],
    preset: 'build',
    contextWindow: 128000,
  });
  assert.equal(server.state.initialized, true);
  assert.equal(server.state.sessionGrantId, 'grant_test');
  assert.equal(server.state.sessionId, 'ses_test');
});

test('requests before initialize and repeated initialize are rejected', async () => {
  const server = new EhabiServer();
  const before = (await server.handle({ jsonrpc: '2.0', id: 1, method: 'log.append', params: {} })) as JsonRpcFailure;
  assert.equal(before.error.code, JSON_RPC_ERRORS.invalidRequest);
  assert.equal((before.error.data as { code?: string } | undefined)?.code, 'NOT_INITIALIZED');

  assert.equal((await server.handle(initRequest(2, initParams())))?.hasOwnProperty('result'), true);
  const again = (await server.handle(initRequest(3, initParams()))) as JsonRpcFailure;
  assert.equal(again.id, 3);
  assert.equal(again.error.code, JSON_RPC_ERRORS.invalidRequest);
});

test('protocol version mismatch fails the handshake and keeps server uninitialized', async () => {
  const server = new EhabiServer();
  const response = (await server.handle(initRequest(7, initParams({ protocolVersion: '2' })))) as JsonRpcFailure;
  assert.equal(response.error.code, JSON_RPC_ERRORS.invalidParams);
  assert.equal((response.error.data as { code?: string } | undefined)?.code, 'PROTOCOL_VIOLATION');
  assert.equal(server.state.initialized, false);
});

test('invalid initialize params and malformed requests produce JSON-RPC errors', async () => {
  const server = new EhabiServer();
  const badParams = (await server.handle(initRequest(1, { protocolVersion: '1' }))) as JsonRpcFailure;
  assert.equal(badParams.error.code, JSON_RPC_ERRORS.invalidParams);

  const notObject = (await server.handle('hello')) as JsonRpcFailure;
  assert.equal(notObject.error.code, JSON_RPC_ERRORS.invalidRequest);
  assert.equal(notObject.id, null);

  const badId = (await server.handle({ jsonrpc: '2.0', id: true, method: 'x' })) as JsonRpcFailure;
  assert.equal(badId.error.code, JSON_RPC_ERRORS.invalidRequest);

  const badVersion = (await server.handle({ jsonrpc: '1.0', id: 2, method: 'x' })) as JsonRpcFailure;
  assert.equal(badVersion.error.code, JSON_RPC_ERRORS.invalidRequest);
});

test('unknown methods return methodNotFound after initialize', async () => {
  const server = new EhabiServer();
  await server.handle(initRequest(1, initParams()));
  const unknown = (await server.handle({ jsonrpc: '2.0', id: 2, method: 'unknown.method', params: {} })) as JsonRpcFailure;
  assert.equal(unknown.id, 2);
  assert.equal(unknown.error.code, JSON_RPC_ERRORS.methodNotFound);
});

test('$/cancelRequest is a notification sink and produces no response', async () => {
  const server = new EhabiServer();
  await server.handle(initRequest(1, initParams()));
  const reply = await server.handle({
    jsonrpc: '2.0',
    method: '$/cancelRequest',
    params: { effectId: 'eff_1', reason: 'user interrupt' },
  });
  assert.equal(reply, null);
  assert.deepEqual(server.cancelRequests, [{ effectId: 'eff_1', reason: 'user interrupt' }]);
});

test('initialize as a notification returns no response', async () => {
  const server = new EhabiServer();
  const reply = await server.handle({
    jsonrpc: '2.0',
    method: 'ehabi.initialize',
    params: initParams(),
  });
  assert.equal(reply, null);
  assert.equal(server.state.initialized, true);
});

test('initialize opens the session and log.append persists contiguous events', async () => {
  const store = new EventStore();
  const server = new EhabiServer({
    workspaceRoots: ['/work'],
    newGrantId: () => 'grant_log',
    eventStore: store,
  });
  const init = (await server.handle(initRequest(1, initParams()))) as JsonRpcSuccess;
  assert.equal(init.result !== null && typeof init.result === 'object' && (init.result as { ok?: boolean }).ok, true);
  const sessionId = 'ses_test' as SessionId;
  assert.equal(store.hasSession(sessionId), true);

  const first = (await server.handle({
    jsonrpc: '2.0',
    id: 2,
    method: 'log.append',
    params: { events: [{ type: 'turn/start', data: { turn: 1 }, time: 10 }], barrier: true },
  })) as JsonRpcSuccess;
  assert.deepEqual(first.result, { seqs: [0] });

  const second = (await server.handle({
    jsonrpc: '2.0',
    id: 3,
    method: 'log.append',
    params: {
      events: [
        {
          type: 'user/message',
          data: { content: [{ type: 'text', text: 'hi' }], source: { kind: 'user' } },
          surfaceOp: 'append',
        },
        { type: 'turn/end', data: { turn: 1, reason: 'completed' } },
      ],
    },
  })) as JsonRpcSuccess;
  assert.deepEqual(second.result, { seqs: [1, 2] });
  const events = store.readAll(sessionId);
  assert.deepEqual(events.map((event) => event.type), ['turn/start', 'user/message', 'turn/end']);
  assert.equal(events[0]?.seq, 0);
  assert.equal(events[2]?.seq, 2);
  store.close();
});

test('log.append rejects invalid events without advancing seq', async () => {
  const store = new EventStore();
  const server = new EhabiServer({ workspaceRoots: ['/work'], eventStore: store });
  await server.handle(initRequest(1, initParams()));

  const bad = (await server.handle({
    jsonrpc: '2.0',
    id: 2,
    method: 'log.append',
    params: {
      events: [
        { type: 'turn/start', data: { turn: 1 } },
        { type: 'user/message', data: { content: [], source: { kind: 'user' } } },
      ],
    },
  })) as JsonRpcFailure;
  assert.equal(bad.error.code, JSON_RPC_ERRORS.invalidParams);
  assert.equal((bad.error.data as { code?: string } | undefined)?.code, 'INVALID_EVENT');
  const sessionId = 'ses_test' as SessionId;
  assert.equal(store.readAll(sessionId).length, 0);
  assert.equal(store.nextSeq(sessionId), 0);

  const malformed = (await server.handle({
    jsonrpc: '2.0',
    id: 3,
    method: 'log.append',
    params: { events: [{ nope: true }] },
  })) as JsonRpcFailure;
  assert.equal(malformed.error.code, JSON_RPC_ERRORS.invalidParams);

  const good = (await server.handle({
    jsonrpc: '2.0',
    id: 4,
    method: 'log.append',
    params: { events: [{ type: 'turn/start', data: { turn: 1 } }] },
  })) as JsonRpcSuccess;
  assert.deepEqual(good.result, { seqs: [0] });
  store.close();
});

test('log.append reports a missing event store', async () => {
  const server = new EhabiServer();
  await server.handle(initRequest(1, initParams()));
  const response = (await server.handle({
    jsonrpc: '2.0',
    id: 2,
    method: 'log.append',
    params: { events: [] },
  })) as JsonRpcFailure;
  assert.equal(response.error.code, JSON_RPC_ERRORS.internalError);
  assert.equal((response.error.data as { code?: string } | undefined)?.code, 'EVENT_STORE_UNAVAILABLE');
});
