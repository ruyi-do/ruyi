import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { existsSync, mkdtempSync, realpathSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { requestHash as computeRequestHash } from '../../protocol/src/canonical.ts';
import type { RuleId, SessionId, StreamChunk } from '../../protocol/src/core.ts';
import type {
  EhabiApprovalResult,
  EhabiLlmCallResult,
  EhabiShellResult,
  EhabiWriteResult,
  JsonRpcFailure,
  JsonRpcNotification,
  JsonRpcSuccess,
} from '../../protocol/src/ehabi.ts';
import type { ChatAdapter } from '../src/adapter/deepseek/adapter.ts';
import { EhabiServer, genesisPolicyDigest } from '../src/ehabi/server.ts';
import { FixtureStore, effectFixtureKey } from '../src/ehabi/fixtures.ts';
import { EventStore } from '../src/session/event-store.ts';

function makeToken(root: string, overrides: Record<string, unknown> = {}) {
  const now = Date.now();
  return {
    capId: `cap_${randomUUID()}`,
    sessionId: 'ses_modes',
    turn: 1,
    step: 1,
    callId: 'call_modes',
    effectKind: 'FsWrite',
    ops: ['write'],
    resources: [join(root, 'dry.txt')],
    write: true,
    preset: 'build',
    policyDigest: genesisPolicyDigest([root]),
    issuedAt: now,
    expiresAt: now + 60_000,
    ...overrides,
  };
}

async function startServer(options: {
  store: EventStore;
  root: string;
  sessionId: SessionId;
  mode?: 'real' | 'dry-run' | 'replay';
  fixtures?: FixtureStore;
  chatAdapter?: ChatAdapter;
  notifications?: JsonRpcNotification[];
}) {
  const server = new EhabiServer({
    workspaceRoots: [options.root],
    eventStore: options.store,
    ...(options.mode !== undefined ? { mode: options.mode } : {}),
    ...(options.fixtures !== undefined ? { fixtures: options.fixtures } : {}),
    ...(options.chatAdapter !== undefined ? { chatAdapter: options.chatAdapter } : {}),
    sendNotification: (note) => options.notifications?.push(note),
  });
  const init = (await server.handle({
    jsonrpc: '2.0',
    id: 1,
    method: 'ehabi.initialize',
    params: { protocolVersion: '1', kernelVersion: '0.0.25', sessionId: options.sessionId, capabilities: ['ndjson'] },
  })) as JsonRpcSuccess;
  let nextId = 2;
  const call = async (method: string, params: unknown): Promise<any> => {
    const response = (await server.handle({ jsonrpc: '2.0', id: nextId++, method, params })) as JsonRpcSuccess;
    return response.result;
  };
  return { server, init, call };
}

test('DryRun simulates write/shell/approval without OS side effects and stamps events', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'ruyi-modes-dry-'));
  const root = realpathSync(dir);
  const store = new EventStore();
  const fixtures = new FixtureStore();
  try {
    const { server, call } = await startServer({ store, root, sessionId: 'ses_modes_dry' as SessionId, mode: 'dry-run', fixtures });
    try {
      const digest = genesisPolicyDigest([root]);
      const target = join(root, 'dry.txt');
      const write = (await call('fs.write', {
        path: target,
        content: 'hello',
        token: makeToken(root, { sessionId: 'ses_modes_dry', resources: [target], policyDigest: digest }),
      })) as EhabiWriteResult;
      assert.equal(write.ok, true);
      assert.equal(write.simulated, true);
      assert.equal(write.path, target);
      assert.equal(write.size, 5);
      assert.match(write.preview?.summary ?? '', /would write 5 bytes/);
      assert.equal(write.preview?.target, target);
      assert.equal(write.preview?.pathConclusion, 'within-workspace');
      assert.equal(existsSync(target), false, 'dry-run must not create the file');

      const command = 'printf dry-run > dry-shell.txt';
      const shell = (await call('shell.exec', {
        command,
        workdir: '.',
        timeoutMs: 5000,
        token: makeToken(root, {
          sessionId: 'ses_modes_dry',
          effectKind: 'ShellExec',
          ops: ['exec'],
          resources: [command],
          policyDigest: digest,
        }),
      })) as EhabiShellResult;
      assert.equal(shell.ok, true);
      assert.equal(shell.simulated, true);
      assert.equal(shell.exitCode, 0);
      assert.deepEqual(shell.preview?.argv, ['/bin/sh', '-c', command]);
      assert.equal(shell.preview?.policyDecision, 'would_ask');
      assert.match(shell.stdout, /^\[dry-run\] would run:/);
      assert.equal(existsSync(join(root, 'dry-shell.txt')), false, 'dry-run must not execute shell');

      const approvalResponse = (await server.handle({
        jsonrpc: '2.0',
        id: 90,
        method: 'permission.ask',
        params: {
          callId: 'call_shell',
          toolName: 'shell',
          action: 'shell',
          resource: 'printf hi',
          suggestedRule: { action: 'shell', resource: 'printf *' },
        },
      })) as JsonRpcSuccess;
      const approval = approvalResponse.result as unknown as EhabiApprovalResult;
      assert.equal(approval.simulated, true);
      assert.equal(approval.simulatedDecision, 'would_ask');
      assert.equal(approval.outcome, 'allowed-once');
      assert.equal(approval.policyDigest, digest);
      assert.equal(server.listPendingApprovals().length, 0, 'dry-run must not wait for a UI answer');
      const decided = store.readAll('ses_modes_dry' as SessionId).find((event) => event.type === 'approval/decided') as any;
      assert.equal(decided.data.simulatedDecision, 'would_ask');

      const questionResponse = (await server.handle({
        jsonrpc: '2.0',
        id: 91,
        method: 'question.ask',
        params: { questions: [{ question: 'Proceed?' }] },
      })) as JsonRpcSuccess;
      const question = questionResponse.result as any;
      assert.equal(question.answered, false);
      assert.equal(question.reason, 'dry-run');

      await call('log.append', {
        events: [
          {
            type: 'effect/intent',
            data: { effectId: 'eff_kernel_1', kind: 'FsWrite', argsHash: 'abc', mode: 'real' },
          },
          { type: 'effect/outcome', data: { effectId: 'eff_kernel_1', status: 'ok' } },
        ],
      });
      const stamped = store.readAll('ses_modes_dry' as SessionId).slice(-2);
      assert.equal((stamped[0] as any).data.mode, 'dry-run');
      assert.equal((stamped[1] as any).data.status, 'simulated');

      // Scripted fixtures are recorded in DryRun too (effect key strips tokens).
      const key = effectFixtureKey('fs.write', {
        path: target,
        content: 'hello',
        token: { ignored: true },
      });
      const recorded = fixtures.getEffect(key) as any;
      assert.equal(recorded.simulated, true);
    } finally {
      server.close();
    }
  } finally {
    store.close();
    rmSync(dir, { recursive: true, force: true });
  }
});

test('DryRun approval respects saved rules and the plan preset', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'ruyi-modes-dry2-'));
  const root = realpathSync(dir);
  const store = new EventStore();
  try {
    store.openSession('ses_dry_saved' as SessionId, [root]);
    store.append('ses_dry_saved' as SessionId, [
      {
        type: 'permission/rule-added',
        data: { ruleId: 'rule_dry' as RuleId, action: 'shell', resource: 'printf *', scope: 'project', createdAt: 1 },
      },
    ]);
    const saved = await startServer({ store, root, sessionId: 'ses_dry_saved' as SessionId, mode: 'dry-run' });
    try {
      const allowed = (await saved.server.handle({
        jsonrpc: '2.0',
        id: 10,
        method: 'permission.ask',
        params: { callId: 'c1', toolName: 'shell', action: 'shell', resource: 'printf ok' },
      })) as JsonRpcSuccess;
      const result = allowed.result as unknown as EhabiApprovalResult;
      assert.equal(result.simulatedDecision, 'would_allow');
      assert.equal(result.outcome, 'allowed-once');
      // Saved rule did not add another rule in DryRun.
      assert.equal(
        store.readAll('ses_dry_saved' as SessionId).filter((event) => event.type === 'permission/rule-added').length,
        1,
      );
    } finally {
      saved.server.close();
    }

    store.openSession('ses_dry_plan' as SessionId, [root]);
    store.append('ses_dry_plan' as SessionId, [{ type: 'policy/set', data: { key: 'preset', value: 'plan' } }]);
    const plan = await startServer({ store, root, sessionId: 'ses_dry_plan' as SessionId, mode: 'dry-run' });
    try {
      const denied = (await plan.server.handle({
        jsonrpc: '2.0',
        id: 11,
        method: 'permission.ask',
        params: { callId: 'c2', toolName: 'shell', action: 'shell', resource: 'echo hi' },
      })) as JsonRpcSuccess;
      const result = denied.result as unknown as EhabiApprovalResult;
      assert.equal(result.simulatedDecision, 'would_deny');
      assert.equal(result.outcome, 'rejected');
    } finally {
      plan.server.close();
    }
  } finally {
    store.close();
    rmSync(dir, { recursive: true, force: true });
  }
});

test('Replay reuses recorded LLM streams by requestHash, recorded effects, and fails closed on mismatch', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'ruyi-modes-replay-'));
  const root = realpathSync(dir);
  const store = new EventStore();
  const fixtures = new FixtureStore();
  const notifications: JsonRpcNotification[] = [];
  const adapterChunks: StreamChunk[] = [
    { type: 'block-start', index: 0, blockType: 'text' },
    { type: 'text-delta', index: 0, text: 'hello replay' },
    { type: 'block-end', index: 0, block: { type: 'text', text: 'hello replay' } },
    { type: 'usage', usage: { inputTokens: 8, cacheReadTokens: 0, cacheWriteTokens: 0, outputTokens: 3 } },
    { type: 'finish', reason: 'stop' },
  ];
  let realAdapterCalls = 0;
  const realAdapter: ChatAdapter = {
    async *stream() {
      realAdapterCalls += 1;
      for (const chunk of adapterChunks) yield chunk;
    },
  };
  const header = {
    config: { provider: 'deepseek', model: 'deepseek-chat', thinkingMode: 'auto' },
    tools: [],
    adapterVersion: 'deepseek-adapter/0.0.1',
    projectionVersion: '0',
    profileVersion: '0-unverified',
  };
  const messages = [
    {
      id: 'msg_sys',
      role: 'system',
      content: [{ type: 'text', text: 'You are ruyi.' }],
      source: { kind: 'system-prompt', sections: [{ name: 'base', text: 'You are ruyi.' }] },
    },
    {
      id: 'msg_user',
      role: 'user',
      content: [{ type: 'text', text: 'say hello' }],
      source: { kind: 'user' },
    },
  ];
  const requestBody = { config: header.config, messages, tools: [], replayPolicy: 'normal' };
  const hash = computeRequestHash({
    header,
    messages,
    adapterVersion: header.adapterVersion,
    projectionVersion: header.projectionVersion,
  });
  const approvalParams = {
    callId: 'call_shell',
    toolName: 'shell',
    action: 'shell',
    resource: 'printf approved',
    suggestedRule: { action: 'shell', resource: 'printf *' },
  };

  try {
    const source = await startServer({
      store,
      root,
      sessionId: 'ses_replay_src' as SessionId,
      fixtures,
      chatAdapter: realAdapter,
      notifications,
    });
    let recordedNow = 0;
    let recordedWrite: EhabiWriteResult;
    let recordedApprovalId = '';
    const target = join(root, 'recorded.txt');
    try {
      await source.call('log.append', {
        events: [
          { type: 'request/header', data: { header, reason: 'initial', startsSeries: true } },
          { type: 'request/dispatch', data: { turn: 1, step: 1, attempt: 0, seriesId: 's1', headerSeq: 0, requestHash: hash } },
        ],
      });
      recordedNow = (await source.call('clock.now', {})) as number & { nowMs: number };
      const nowMs = (recordedNow as any).nowMs as number;

      const llm = await source.call('llm.call', { effectId: 'eff_llm_1', request: requestBody });
      assert.equal((llm as EhabiLlmCallResult).finishReason, 'stop');
      assert.deepEqual((llm as EhabiLlmCallResult).blocks, [{ type: 'text', text: 'hello replay' }]);
      assert.equal(realAdapterCalls, 1);
      assert.equal(notifications.length, adapterChunks.length);
      const fixture = fixtures.getLlm(hash);
      assert.ok(fixture, 'real mode records the LLM stream keyed by requestHash');
      assert.equal(fixture?.chunks.length, adapterChunks.length);
      assert.equal(fixture?.result.finishReason, 'stop');

      recordedWrite = (await source.call('fs.write', {
        path: target,
        content: 'recorded',
        token: makeToken(root, {
          sessionId: 'ses_replay_src',
          resources: [target],
          policyDigest: genesisPolicyDigest([root]),
          issuedAt: nowMs,
          expiresAt: nowMs + 60_000,
        }),
      })) as EhabiWriteResult;
      assert.equal(recordedWrite.ok, true);
      assert.equal(existsSync(target), true);

      const approvalPromise = source.server.handle({
        jsonrpc: '2.0',
        id: 500,
        method: 'permission.ask',
        params: approvalParams,
      });
      const deadline = Date.now() + 1000;
      while (source.server.listPendingApprovals().length === 0) {
        if (Date.now() > deadline) throw new Error('approval did not become pending');
        await new Promise((resolve) => setTimeout(resolve, 5));
      }
      const entry = source.server.listPendingApprovals()[0]!;
      recordedApprovalId = entry.approvalId;
      assert.equal(source.server.respondApproval(entry.approvalId, { decision: 'allow' }).ok, true);
      const recordedApproval = ((await approvalPromise) as JsonRpcSuccess).result as unknown as EhabiApprovalResult;
      assert.equal(recordedApproval.outcome, 'allowed-once');
    } finally {
      source.server.close();
    }

    // Remove the file so replay can prove it does not touch the OS.
    rmSync(target, { force: true });

    let replayAdapterCalls = 0;
    const replayAdapter: ChatAdapter = {
      async *stream() {
        replayAdapterCalls += 1;
        throw new Error('replay must not call the chat adapter');
      },
    };
    const replayNotifications: JsonRpcNotification[] = [];
    const replay = await startServer({
      store,
      root,
      sessionId: 'ses_replay_dst' as SessionId,
      mode: 'replay',
      fixtures,
      chatAdapter: replayAdapter,
      notifications: replayNotifications,
    });
    try {
      const replayClock = (await replay.call('clock.now', {})) as { nowMs: number };
      assert.equal(replayClock.nowMs, (recordedNow as any).nowMs);

      await replay.call('log.append', {
        events: [
          { type: 'request/header', data: { header, reason: 'initial', startsSeries: true } },
          {
            type: 'request/dispatch',
            data: { turn: 1, step: 1, attempt: 0, seriesId: 's1', headerSeq: 0, requestHash: hash },
          },
        ],
      });
      const replayedLlm = (await replay.call('llm.call', { effectId: 'eff_llm_1', request: requestBody })) as EhabiLlmCallResult;
      assert.equal(replayedLlm.finishReason, 'stop');
      assert.deepEqual(replayedLlm.blocks, [{ type: 'text', text: 'hello replay' }]);
      assert.deepEqual(replayedLlm.usage, {
        inputTokens: 8,
        cacheReadTokens: 0,
        cacheWriteTokens: 0,
        outputTokens: 3,
      });
      assert.equal(replayAdapterCalls, 0);
      assert.equal(replayNotifications.length, adapterChunks.length);
      assert.deepEqual(
        replayNotifications.map((note) => (note.params as any).chunk),
        adapterChunks,
      );

      const replayedWrite = (await replay.call('fs.write', {
        path: target,
        content: 'recorded',
        token: { capId: 'ignored-in-replay' },
      })) as EhabiWriteResult;
      assert.equal(replayedWrite.ok, true);
      assert.equal(replayedWrite.path, recordedWrite.path);
      assert.equal(replayedWrite.contentHash, recordedWrite.contentHash);
      assert.equal(existsSync(target), false, 'replay must not create files');

      const replayedApproval = (await replay.server.handle({
        jsonrpc: '2.0',
        id: 501,
        method: 'permission.ask',
        params: approvalParams,
      })) as JsonRpcSuccess;
      const replayApproval = replayedApproval.result as unknown as EhabiApprovalResult;
      assert.equal(replayApproval.approvalId, recordedApprovalId);
      assert.equal(replayApproval.outcome, 'allowed-once');
      assert.equal(replay.server.listPendingApprovals().length, 0, 'replay must not prompt');

      await replay.call('log.append', {
        events: [
          { type: 'effect/intent', data: { effectId: 'eff_r', kind: 'FsWrite', argsHash: 'h', mode: 'real' } },
          { type: 'effect/outcome', data: { effectId: 'eff_r', status: 'ok' } },
        ],
      });
      const replayStamped = store.readAll('ses_replay_dst' as SessionId).slice(-2);
      assert.equal((replayStamped[0] as any).data.mode, 'replay');
      assert.equal((replayStamped[1] as any).data.status, 'replayed');

      // Missing effect fixture fails closed with REPLAY_MISMATCH.
      const missingEffect = (await replay.call('fs.write', {
        path: join(root, 'unknown.txt'),
        content: 'x',
        token: { capId: 'ignored' },
      })) as { ok: boolean; error?: { code: string } };
      assert.equal(missingEffect.ok, false);
      assert.equal(missingEffect.error?.code, 'REPLAY_MISMATCH');

      // Tampered messages with the same logged requestHash fail hard.
      const tampered = (await replay.call('llm.call', {
        effectId: 'eff_llm_tampered',
        request: {
          ...requestBody,
          messages: [messages[0], { ...messages[1], content: [{ type: 'text', text: 'tampered' }] }],
        },
      })) as EhabiLlmCallResult;
      assert.equal(tampered.finishReason, 'error');
      assert.equal(tampered.failure?.code, 'REPLAY_MISMATCH');
      assert.match(tampered.failure?.message ?? '', /requestHash mismatch/);

      // New requestHash with no fixture also returns REPLAY_MISMATCH.
      const newHash = computeRequestHash({
        header,
        messages: [messages[0], { ...messages[1], content: [{ type: 'text', text: 'changed' }] }],
        adapterVersion: header.adapterVersion,
        projectionVersion: header.projectionVersion,
      });
      assert.notEqual(newHash, hash);
      await replay.call('log.append', {
        events: [
          {
            type: 'request/dispatch',
            data: { turn: 1, step: 2, attempt: 0, seriesId: 's1', headerSeq: 0, requestHash: newHash },
          },
        ],
      });
      const missingFixture = (await replay.call('llm.call', {
        effectId: 'eff_llm_new',
        request: {
          ...requestBody,
          messages: [messages[0], { ...messages[1], content: [{ type: 'text', text: 'changed' }] }],
        },
      })) as EhabiLlmCallResult;
      assert.equal(missingFixture.finishReason, 'error');
      assert.equal(missingFixture.failure?.code, 'REPLAY_MISMATCH');
      assert.match(missingFixture.failure?.message ?? '', /no recorded LLMCall fixture/);
    } finally {
      replay.server.close();
    }
  } finally {
    store.close();
    rmSync(dir, { recursive: true, force: true });
  }
});

test('Replay validates requestHash even without an event store', async () => {
  const fixtures = new FixtureStore();
  const server = new EhabiServer({ mode: 'replay', fixtures });
  await server.handle({
    jsonrpc: '2.0',
    id: 1,
    method: 'ehabi.initialize',
    params: { protocolVersion: '1', kernelVersion: '0.0.25', sessionId: 'ses_replay_nostore', capabilities: [] },
  });
  const response = (await server.handle({
    jsonrpc: '2.0',
    id: 2,
    method: 'llm.call',
    params: {
      effectId: 'eff_llm_1',
      request: {
        config: { provider: 'deepseek', model: 'deepseek-chat', thinkingMode: 'auto' },
        messages: [],
        tools: [],
      },
    },
  })) as JsonRpcSuccess;
  const result = response.result as unknown as EhabiLlmCallResult;
  assert.equal(result.finishReason, 'error');
  assert.equal(result.failure?.code, 'REPLAY_MISMATCH');
  server.close();
});

test('initialize validates mode via HTTP and exposes session mode metadata', async () => {
  const { HostHttpServer } = await import('../src/server/http-api.ts');
  const store = new EventStore();
  const http = new HostHttpServer({ store });
  const { url } = await http.start(0, '127.0.0.1');
  try {
    const bad = await fetch(`${url}/sessions`, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ sessionId: 'ses_bad_mode', mode: 'fake' }),
    });
    assert.equal(bad.status, 400);
    assert.equal(((await bad.json()) as any).error.code, 'INVALID_MODE');

    const created = await fetch(`${url}/sessions`, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ sessionId: 'ses_dry_http', mode: 'dry-run' }),
    });
    assert.equal(created.status, 201);
    assert.equal(((await created.json()) as any).mode, 'dry-run');
    const one = await fetch(`${url}/sessions/ses_dry_http`);
    const body = (await one.json()) as any;
    assert.equal(body.mode, 'dry-run');
  } finally {
    await http.close();
    store.close();
  }
});
