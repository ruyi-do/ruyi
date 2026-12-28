import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { mkdtempSync, realpathSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import type { RuleId, SessionId } from '../../protocol/src/core.ts';
import type { EhabiApprovalResult, EhabiInitializeResult, EhabiPolicyState, JsonRpcSuccess } from '../../protocol/src/ehabi.ts';
import { foldPolicySnapshot, policyDigestOf, savedRulesOf } from '../../protocol/src/policy.ts';
import { EhabiServer, genesisPolicyDigest } from '../src/ehabi/server.ts';
import { HostHttpServer } from '../src/server/http-api.ts';
import { EventStore } from '../src/session/event-store.ts';

function makeToken(root: string, overrides: Record<string, unknown> = {}) {
  const now = Date.now();
  const resource = join(root, 'policy.txt');
  return {
    capId: `cap_${randomUUID()}`,
    sessionId: 'ses_policy',
    turn: 1,
    step: 1,
    callId: 'call_policy',
    effectKind: 'FsWrite',
    ops: ['write'],
    resources: [resource],
    write: true,
    preset: 'build',
    policyDigest: genesisPolicyDigest([root]),
    issuedAt: now,
    expiresAt: now + 60_000,
    ...overrides,
  };
}

async function initServer(store: EventStore, root: string, sessionId = 'ses_policy' as SessionId) {
  const server = new EhabiServer({ workspaceRoots: [root], eventStore: store });
  const init = (await server.handle({
    jsonrpc: '2.0',
    id: 1,
    method: 'ehabi.initialize',
    params: { protocolVersion: '1', kernelVersion: '0.0.25', sessionId, capabilities: ['ndjson'] },
  })) as JsonRpcSuccess;
  let nextId = 2;
  const call = async (method: string, params: unknown): Promise<JsonRpcSuccess['result']> => {
    const response = (await server.handle({ jsonrpc: '2.0', id: nextId++, method, params })) as JsonRpcSuccess;
    return response.result;
  };
  return { server, initResult: init.result as unknown as EhabiInitializeResult, call };
}

test('initialize folds policy/set and permission rules from the persisted log', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'ruyi-policy-'));
  const root = realpathSync(dir);
  const store = new EventStore();
  const sessionId = 'ses_policy_restart' as SessionId;
  try {
    store.openSession(sessionId, [root]);
    store.append(sessionId, [
      { type: 'policy/set', data: { key: 'preset', value: 'plan' } },
      { type: 'policy/set', data: { key: 'approval', value: 'never' } },
      {
        type: 'permission/rule-added',
        data: {
          ruleId: 'rule_b' as RuleId,
          action: 'shell',
          resource: 'git *',
          scope: 'project',
          createdAt: 1,
        },
      },
      {
        type: 'permission/rule-added',
        data: {
          ruleId: 'rule_a' as RuleId,
          action: 'shell',
          resource: 'npm test *',
          scope: 'project',
          createdAt: 2,
        },
      },
      { type: 'permission/rule-removed', data: { ruleId: 'rule_b' as RuleId } },
    ]);

    const { server, initResult, call } = await initServer(store, root, sessionId);
    try {
      const expectedSnapshot = foldPolicySnapshot([root], store.readAll(sessionId));
      assert.equal(initResult.policyDigest, policyDigestOf(expectedSnapshot));
      assert.deepEqual(initResult.savedRules, savedRulesOf(expectedSnapshot));
      assert.deepEqual(initResult.savedRules, [{ action: 'shell', resource: 'npm test *' }]);
      assert.notEqual(initResult.policyDigest, genesisPolicyDigest([root]));

      const state = (await call('policy.get', {})) as unknown as EhabiPolicyState;
      assert.equal(state.policyDigest, initResult.policyDigest);
      assert.equal(state.preset, 'plan');
      assert.equal(state.approval, 'never');
      assert.deepEqual(state.savedRules, [{ action: 'shell', resource: 'npm test *' }]);
    } finally {
      server.close();
    }
  } finally {
    store.close();
    rmSync(dir, { recursive: true, force: true });
  }
});

test('savedRule approval updates the folded digest, policy.get, and capability verification', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'ruyi-policy-'));
  const root = realpathSync(dir);
  const store = new EventStore();
  try {
    const { server, initResult } = await initServer(store, root);
    try {
      const initialDigest = initResult.policyDigest;
      assert.equal(initialDigest, genesisPolicyDigest([root]));
      assert.deepEqual(initResult.savedRules, []);

      const pending = server.handle({
        jsonrpc: '2.0',
        id: 10,
        method: 'permission.ask',
        params: {
          callId: 'call_shell',
          toolName: 'shell',
          action: 'shell',
          resource: 'echo hi',
          suggestedRule: { action: 'shell', resource: 'echo *' },
        },
      });
      const deadline = Date.now() + 1000;
      while (server.listPendingApprovals().length === 0) {
        if (Date.now() > deadline) throw new Error('approval did not become pending');
        await new Promise((resolve) => setTimeout(resolve, 5));
      }
      const entry = server.listPendingApprovals()[0];
      assert.ok(entry !== undefined);
      const allowed = server.respondApproval(entry.approvalId, {
        decision: 'allow',
        savedRule: { action: 'shell', resource: 'echo *' },
      });
      assert.equal(allowed.ok, true);
      const approvalResult = ((await pending) as JsonRpcSuccess).result as unknown as EhabiApprovalResult;
      assert.equal(approvalResult.outcome, 'allowed-once');
      assert.notEqual(approvalResult.policyDigest, undefined);
      assert.equal(approvalResult.policyDigest, server.currentPolicyDigest());
      assert.notEqual(approvalResult.policyDigest, initialDigest);

      const state = server.getPolicyState();
      assert.equal(state.policyDigest, approvalResult.policyDigest);
      assert.deepEqual(state.savedRules, [{ action: 'shell', resource: 'echo *' }]);
      const view = server.getPolicyView();
      assert.equal(view.rules.length, 1);
      const ruleId = view.rules[0]?.ruleId ?? '';
      assert.equal(view.rules[0]?.action, 'shell');

      const target = join(root, 'policy.txt');
      // Old digest is rejected; the new folded digest is accepted.
      const stale = await server.handle({
        jsonrpc: '2.0',
        id: 20,
        method: 'fs.write',
        params: { path: target, content: 'stale', token: makeToken(root, { policyDigest: initialDigest }) },
      });
      const staleResult = (stale as JsonRpcSuccess).result as any;
      assert.equal(staleResult.ok, false);
      assert.equal(staleResult.error.code, 'CAPABILITY_DENIED');

      const fresh = await server.handle({
        jsonrpc: '2.0',
        id: 21,
        method: 'fs.write',
        params: {
          path: target,
          content: 'fresh',
          token: makeToken(root, { policyDigest: approvalResult.policyDigest }),
        },
      });
      assert.equal(((fresh as JsonRpcSuccess).result as any).ok, true);

      // Removing the saved rule returns the digest to genesis and logs rule-removed.
      assert.equal(server.removeSavedRule('rule_missing').ok, false);
      const removed = server.removeSavedRule(ruleId);
      assert.equal(removed.ok, true);
      if (removed.ok) assert.equal(removed.policyDigest, initialDigest);
      assert.deepEqual(server.getPolicyState().savedRules, []);
      assert.deepEqual(
        store.readAll('ses_policy' as SessionId).filter((event) => event.type === 'permission/rule-removed').length,
        1,
      );
    } finally {
      server.close();
    }
  } finally {
    store.close();
    rmSync(dir, { recursive: true, force: true });
  }
});

test('restarting a server on the same session restores saved rules and digest', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'ruyi-policy-'));
  const root = realpathSync(dir);
  const store = new EventStore();
  const sessionId = 'ses_policy_restart' as SessionId;
  try {
    const first = await initServer(store, root, sessionId);
    const pending = first.server.handle({
      jsonrpc: '2.0',
      id: 10,
      method: 'permission.ask',
      params: {
        callId: 'call_shell',
        toolName: 'shell',
        action: 'shell',
        resource: 'printf hi',
        suggestedRule: { action: 'shell', resource: 'printf *' },
      },
    });
    const deadline = Date.now() + 1000;
    while (first.server.listPendingApprovals().length === 0) {
      if (Date.now() > deadline) throw new Error('approval did not become pending');
      await new Promise((resolve) => setTimeout(resolve, 5));
    }
    const entry = first.server.listPendingApprovals()[0];
    assert.ok(entry !== undefined);
    const allowed = first.server.respondApproval(entry.approvalId, {
      decision: 'allow',
      savedRule: { action: 'shell', resource: 'printf *' },
    });
    assert.equal(allowed.ok, true);
    await pending;
    const digestAfter = first.server.currentPolicyDigest();
    first.server.close();

    const second = await initServer(store, root, sessionId);
    try {
      assert.equal(second.initResult.policyDigest, digestAfter);
      assert.deepEqual(second.initResult.savedRules, [{ action: 'shell', resource: 'printf *' }]);
      const state = (await second.call('policy.get', {})) as unknown as EhabiPolicyState;
      assert.deepEqual(state.savedRules, [{ action: 'shell', resource: 'printf *' }]);
      assert.equal(state.policyDigest, digestAfter);
    } finally {
      second.server.close();
    }
  } finally {
    store.close();
    rmSync(dir, { recursive: true, force: true });
  }
});

test('HTTP policy endpoints expose folded policy and remove saved rules', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'ruyi-policy-http-'));
  const root = realpathSync(dir);
  const store = new EventStore();
  const sessionId = 'ses_policy_http' as SessionId;
  store.openSession(sessionId, [root]);
  store.append(sessionId, [
    {
      type: 'permission/rule-added',
      data: { ruleId: 'rule_http' as RuleId, action: 'shell', resource: 'git *', scope: 'project', createdAt: 1 },
    },
  ]);
  const http = new HostHttpServer({ store, defaultWorkspaceRoots: [root] });
  const { url } = await http.start(0, '127.0.0.1');
  try {
    const policy = await fetch(`${url}/sessions/${sessionId}/policy`);
    assert.equal(policy.status, 200);
    const payload = (await policy.json()) as any;
    assert.deepEqual(payload.savedRules, [{ action: 'shell', resource: 'git *' }]);
    assert.equal(payload.rules[0].ruleId, 'rule_http');
    assert.equal(payload.policyDigest, policyDigestOf(foldPolicySnapshot([root], store.readAll(sessionId))));

    const missing = await fetch(`${url}/sessions/${sessionId}/rules/rule_missing/remove`, { method: 'POST' });
    assert.equal(missing.status, 404);

    const removed = await fetch(`${url}/sessions/${sessionId}/rules/rule_http/remove`, { method: 'POST' });
    assert.equal(removed.status, 200);
    const removedBody = (await removed.json()) as any;
    assert.equal(removedBody.ok, true);
    assert.deepEqual(removedBody.policy.savedRules, []);

    const after = await fetch(`${url}/sessions/${sessionId}/policy`);
    const afterBody = (await after.json()) as any;
    assert.deepEqual(afterBody.savedRules, []);
    assert.equal(afterBody.policyDigest, genesisPolicyDigest([root]));

    const resume = await fetch(`${url}/sessions/${sessionId}/resume`, { method: 'POST' });
    assert.equal(resume.status, 409);
    const resumeBody = (await resume.json()) as any;
    assert.equal(resumeBody.error.code, 'SESSION_MANAGER_UNAVAILABLE');
  } finally {
    await http.close();
    store.close();
    rmSync(dir, { recursive: true, force: true });
  }
});

test('TS foldPolicySnapshot matches kernel/policy_fold.blood rules and defaults', async () => {
  const { readFileSync } = await import('node:fs');
  const { join } = await import('node:path');
  const bloodSrc = readFileSync(join(import.meta.dirname, '../../kernel/policy_fold.blood'), 'utf8');
  assert.ok(bloodSrc.includes('approval: "ask"'));
  assert.ok(bloodSrc.includes('preset: "build"'));
  assert.ok(bloodSrc.includes('value == "ask" || value == "never"'));

  const snap = foldPolicySnapshot(['/tmp'], [
    { type: 'policy/set', data: { key: 'preset', value: 'plan' } },
    { type: 'policy/set', data: { key: 'approval', value: 'never' } },
    { type: 'policy/set', data: { key: 'approval', value: 'allow-all' } },
    { type: 'permission/rule-added', data: { ruleId: 'r1', action: 'shell', resource: 'git status' } },
    { type: 'permission/rule-added', data: { ruleId: 'r2', action: 'shell', resource: 'npm test' } },
    { type: 'permission/rule-added', data: { ruleId: 'r1', action: 'shell', resource: 'git diff' } },
    { type: 'permission/rule-removed', data: { ruleId: 'r2' } },
  ]);
  assert.equal(snap.preset, 'plan');
  assert.equal(snap.approval, 'never');
  assert.deepEqual(snap.savedRules, [{ ruleId: 'r1', action: 'shell', resource: 'git diff' }]);
});
