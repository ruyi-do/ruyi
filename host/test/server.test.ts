import assert from 'node:assert/strict';
import { test } from 'node:test';
import { EHABI_PROTOCOL_VERSION, JSON_RPC_ERRORS } from '../../protocol/src/ehabi.ts';
import type { EhabiInitializeParams, JsonRpcFailure, JsonRpcSuccess } from '../../protocol/src/ehabi.ts';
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
  const unknown = (await server.handle({ jsonrpc: '2.0', id: 2, method: 'llm.call', params: {} })) as JsonRpcFailure;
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
