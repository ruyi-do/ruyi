import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { mkdtempSync, realpathSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import type { SessionId } from '../../protocol/src/core.ts';
import type { EventInput } from '../../protocol/src/events.ts';
import { EhabiServer } from '../src/ehabi/server.ts';
import { EventStore, EventStoreError } from '../src/session/event-store.ts';
import { recoverSession } from '../src/session/recovery.ts';

function sha(text: string): string {
  return createHash('sha256').update(text).digest('hex');
}

function intent(effectId: string, kind: string, extra: Record<string, unknown> = {}): EventInput {
  return {
    type: 'effect/intent',
    data: { effectId, kind, argsHash: `hash_${effectId}`, mode: 'real', ...extra } as never,
  } as EventInput;
}

function outcome(effectId: string, status: string): EventInput {
  return { type: 'effect/outcome', data: { effectId, status } as never } as EventInput;
}

test('recoverSession reconciles open turn, unresolved effects, approvals, jobs and notices idempotently', () => {
  const dir = mkdtempSync(join(tmpdir(), 'ruyi-recovery-'));
  const root = realpathSync(dir);
  const store = new EventStore();
  const sessionId = 'ses_recover' as SessionId;
  try {
    store.openSession(sessionId, [root]);
    const afterPath = join(root, 'after.txt');
    const beforePath = join(root, 'before.txt');
    const conflictPath = join(root, 'conflict.txt');
    const createdPath = join(root, 'created.txt');
    const absentPath = join(root, 'absent.txt');
    writeFileSync(afterPath, 'after');
    writeFileSync(beforePath, 'before');
    writeFileSync(conflictPath, 'conflict');
    writeFileSync(createdPath, 'created');
    const beforeHash = sha('before');
    const afterHash = sha('after');
    const files = (filePath: string, before: string, after: string) => ({
      files: [{ path: filePath, beforeHash: before, afterHash: after }],
    });

    store.insertJob({
      jobId: 'job_run',
      sessionId,
      callId: 'call_job',
      kind: 'shell',
      pid: 4242,
      pgid: 4242,
      status: 'running',
      startedAt: 10,
    });
    const pending = store.admitInput(sessionId, {
      delivery: 'queue',
      kind: 'prompt',
      idempotencyKey: 'pending_queue',
      content: { text: 'queued before crash' },
      source: { kind: 'user' },
    });

    const initial: EventInput[] = [
      { type: 'turn/start', data: { turn: 1 } },
      {
        type: 'snapshot/created',
        data: { snapshotId: 'snap_1' as never, turn: 1, step: 1, phase: 'pre', repoOid: 'oid' },
      },
      intent('eff_write_after', 'FsWrite', { recovery: files(afterPath, beforeHash, afterHash) }),
      intent('eff_write_before', 'FsWrite', { recovery: files(beforePath, beforeHash, afterHash) }),
      intent('eff_write_conflict', 'FsWrite', { recovery: files(conflictPath, beforeHash, afterHash) }),
      intent('eff_write_created', 'FsWrite', { recovery: files(createdPath, '', sha('created')) }),
      intent('eff_write_absent', 'FsWrite', { recovery: files(absentPath, '', sha('new')) }),
      intent('eff_write_norecovery', 'FsWrite'),
      intent('eff_llm', 'LLMCall'),
      intent('eff_read', 'FsRead'),
      intent('eff_shell', 'ShellExec', {
        capability: { kind: 'ShellExec', resources: ['rm -rf /tmp/x'], write: true },
      }),
      intent('eff_ask', 'AskPermission'),
      intent('eff_clock', 'ClockNow'),
      intent('eff_snap_done', 'Snapshot', { recovery: { snapshotId: 'snap_1' } }),
      intent('eff_snap_missing', 'Snapshot', { recovery: { snapshotId: 'snap_missing' } }),
      intent('eff_done', 'ShellExec'),
      outcome('eff_done', 'ok'),
      {
        type: 'approval/asked',
        data: { approvalId: 'apr_open' as never, toolName: 'shell' },
      },
      {
        type: 'approval/asked',
        data: { approvalId: 'apr_done' as never, toolName: 'shell' },
      },
      {
        type: 'approval/decided',
        data: { approvalId: 'apr_done' as never, outcome: 'allowed-once' },
      },
      { type: 'job/started', data: { jobId: 'job_run' as never, callId: 'call_job' as never, kind: 'shell' } },
      { type: 'job/started', data: { jobId: 'job_done' as never, callId: 'call_job2' as never, kind: 'shell' } },
      { type: 'job/exited', data: { jobId: 'job_done' as never, exitCode: 0 } },
    ];
    store.append(sessionId, initial);
    const beforeRecovery = store.readAll(sessionId);
    const intentCountBefore = beforeRecovery.filter((event) => event.type === 'effect/intent').length;

    const killed: number[] = [];
    const report = recoverSession(store, sessionId, {
      now: () => 1234,
      killProcessGroup: (pgid) => killed.push(pgid),
    });
    assert.equal(report.recovered, true);
    assert.equal(report.closedTurn, 1);
    assert.deepEqual(killed, [4242]);
    assert.deepEqual(report.approvalsClosed, ['apr_open']);
    assert.deepEqual(report.jobsClosed, ['job_run']);

    const statuses = Object.fromEntries(report.outcomes.map((item) => [item.effectId, item.status]));
    assert.deepEqual(statuses, {
      eff_write_after: 'ok',
      eff_write_before: 'not_applied',
      eff_write_conflict: 'unknown',
      eff_write_created: 'ok',
      eff_write_absent: 'not_applied',
      eff_write_norecovery: 'unknown',
      eff_llm: 'unknown',
      eff_read: 'unknown',
      eff_shell: 'unknown',
      eff_ask: 'cancelled',
      eff_clock: 'unknown',
      eff_snap_done: 'ok',
      eff_snap_missing: 'unknown',
    });
    const shellOutcome = report.outcomes.find((item) => item.effectId === 'eff_shell');
    assert.match(shellOutcome?.reason ?? '', /ShellExec may have executed: rm -rf \/tmp\/x/);
    const conflictOutcome = report.outcomes.find((item) => item.effectId === 'eff_write_conflict');
    assert.match(conflictOutcome?.reason ?? '', /conflict\.txt/);

    // Every unresolved intent got exactly one outcome; nothing was re-dispatched.
    const events = store.readAll(sessionId);
    const newlyAppended = events.slice(beforeRecovery.length);
    assert.equal(newlyAppended[0]?.type, 'turn/end');
    assert.deepEqual(newlyAppended[0]?.data, { turn: 1, reason: 'interrupted' });
    assert.equal(events.filter((event) => event.type === 'effect/intent').length, intentCountBefore);
    const outcomesByEffect = new Map<string, { status: string; error?: { code: string; message: string } }[]>();
    for (const event of events) {
      if (event.type !== 'effect/outcome') continue;
      const data = event.data as any;
      const list = outcomesByEffect.get(data.effectId) ?? [];
      list.push({ status: data.status, ...(data.error ? { error: data.error } : {}) });
      outcomesByEffect.set(data.effectId, list);
    }
    for (const [effectId, status] of Object.entries(statuses)) {
      const list = outcomesByEffect.get(effectId) ?? [];
      assert.equal(list.length, 1, `${effectId} must have exactly one outcome`);
      assert.equal(list[0]?.status, status, effectId);
      if (status === 'unknown') {
        assert.equal(list[0]?.error?.code, 'RECOVERY_UNKNOWN', effectId);
      }
    }
    assert.equal(outcomesByEffect.get('eff_done')?.length, 1);

    const decided = events.filter((event) => event.type === 'approval/decided') as any[];
    assert.equal(decided.filter((event) => event.data.approvalId === 'apr_open' && event.data.outcome === 'cancelled').length, 1);
    assert.equal(decided.filter((event) => event.data.approvalId === 'apr_done').length, 1);
    assert.equal(decided.filter((event) => event.data.approvalId === 'apr_done' && event.data.outcome === 'allowed-once').length, 1);
    const jobExited = events.filter((event) => event.type === 'job/exited') as any[];
    assert.equal(jobExited.filter((event) => event.data.jobId === 'job_run' && event.data.reason === 'host_restart').length, 1);
    assert.equal(store.getJob('job_run')?.status, 'unknown');
    assert.equal(store.getJob('job_run')?.endedAt, 1234);

    // Admitted input stays admitted; notices are queued as system inputs.
    assert.equal(store.getInput(sessionId, pending.input.inputId)?.status, 'admitted');
    assert.equal(report.notices.length, report.outcomes.length + 1);
    const shellNotice = report.notices.find((notice) => notice.key === 'recovery_effect_eff_shell');
    assert.match(shellNotice?.text ?? '', /ShellExec eff_shell reconciled as unknown/);
    const conflictNotice = report.notices.find((notice) => notice.key === 'recovery_effect_eff_write_conflict');
    assert.match(conflictNotice?.text ?? '', /reconciled as unknown: FsWrite conflict/);
    const jobNotice = report.notices.find((notice) => notice.key === 'recovery_job_job_run');
    assert.match(jobNotice?.text ?? '', /background job job_run status is unknown/);
    const admittedInputs = store.listInputs(sessionId, 'admitted');
    assert.ok(
      admittedInputs.some((input) => input.kind === 'system' && input.delivery === 'queue' && input.inputId === jobNotice?.inputId),
      'job notice input should be queued as a system input',
    );
    for (const notice of report.notices) {
      const input = store.getInput(sessionId, notice.inputId ?? '');
      assert.ok(input, `notice input missing: ${notice.key}`);
      assert.equal(input?.kind, 'system');
      assert.equal(input?.delivery, 'queue');
      assert.equal(input?.status, 'admitted');
    }

    // Second run is a pure no-op (idempotent reconciliation).
    const eventCount = store.readAll(sessionId).length;
    const second = recoverSession(store, sessionId, { now: () => 2000, killProcessGroup: (pgid) => killed.push(pgid) });
    assert.equal(second.recovered, false);
    assert.deepEqual(second.outcomes, []);
    assert.deepEqual(second.approvalsClosed, []);
    assert.deepEqual(second.jobsClosed, []);
    assert.deepEqual(second.notices, []);
    assert.equal(store.readAll(sessionId).length, eventCount);
    assert.deepEqual(killed, [4242]);

    assert.throws(
      () => recoverSession(store, 'ses_missing' as SessionId),
      (error: unknown) => error instanceof EventStoreError && /unknown session/.test((error as Error).message),
    );
  } finally {
    store.close();
    rmSync(dir, { recursive: true, force: true });
  }
});

test('EhabiServer.initialize runs recovery once on a reopened SQLite log', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'ruyi-recovery-init-'));
  const root = realpathSync(dir);
  const dbPath = join(dir, 'session.sqlite');
  const sessionId = 'ses_recover_init' as SessionId;
  try {
    const firstStore = new EventStore(dbPath);
    firstStore.openSession(sessionId, [root]);
    firstStore.append(sessionId, [
      { type: 'turn/start', data: { turn: 1 } },
      intent('eff_llm_crash', 'LLMCall'),
      {
        type: 'approval/asked',
        data: { approvalId: 'apr_crash' as never, toolName: 'shell' },
      },
    ]);
    firstStore.close();

    const store = new EventStore(dbPath);
    const server = new EhabiServer({ workspaceRoots: [root], eventStore: store });
    const init = (await server.handle({
      jsonrpc: '2.0',
      id: 1,
      method: 'ehabi.initialize',
      params: { protocolVersion: '1', kernelVersion: '0.0.25', sessionId, capabilities: ['ndjson'] },
    })) as any;
    assert.equal(init.result.ok, true);
    assert.equal(server.lastRecovery?.recovered, true);
    assert.equal(server.lastRecovery?.closedTurn, 1);
    assert.deepEqual(
      server.lastRecovery?.outcomes.map((item) => [item.effectId, item.kind, item.status]),
      [['eff_llm_crash', 'LLMCall', 'unknown']],
    );
    assert.deepEqual(server.lastRecovery?.approvalsClosed, ['apr_crash']);
    const events = store.readAll(sessionId);
    assert.ok(events.some((event) => event.type === 'turn/end' && (event.data as any).reason === 'interrupted'));
    assert.ok(events.some((event) => event.type === 'effect/outcome' && (event.data as any).status === 'unknown'));
    assert.ok(
      events.some(
        (event) =>
          event.type === 'approval/decided' &&
          (event.data as any).approvalId === 'apr_crash' &&
          (event.data as any).outcome === 'cancelled',
      ),
    );
    server.close();

    const store2 = new EventStore(dbPath);
    const second = new EhabiServer({ workspaceRoots: [root], eventStore: store2 });
    await second.handle({
      jsonrpc: '2.0',
      id: 1,
      method: 'ehabi.initialize',
      params: { protocolVersion: '1', kernelVersion: '0.0.25', sessionId, capabilities: ['ndjson'] },
    });
    assert.equal(second.lastRecovery?.recovered, false);
    assert.equal(store2.readAll(sessionId).length, events.length);
    second.close();
    store2.close();
    store.close();
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test('TS recoverSession matches kernel/recovery.blood exhaustive EffectKind matrix', async () => {
  const { readFileSync } = await import('node:fs');
  const { join } = await import('node:path');
  const bloodSrc = readFileSync(join(import.meta.dirname, '../../kernel/recovery.blood'), 'utf8');

  const expected: Array<{ kind: string; status: string; reasonPrefix: string }> = [
    { kind: 'LLMCall', status: 'unknown', reasonPrefix: 'LLMCall may have been billed' },
    { kind: 'FsRead', status: 'unknown', reasonPrefix: 'FsRead outcome is unknown' },
    { kind: 'FsWrite', status: 'unknown', reasonPrefix: 'FsWrite intent has no recovery.files hashes' },
    { kind: 'ShellExec', status: 'unknown', reasonPrefix: 'ShellExec may have executed' },
    { kind: 'NetFetch', status: 'unknown', reasonPrefix: 'NetFetch may have reached the external service' },
    { kind: 'LspQuery', status: 'unknown', reasonPrefix: 'LspQuery outcome is unknown' },
    { kind: 'Snapshot', status: 'unknown', reasonPrefix: 'Snapshot intent has no matching snapshot/created event' },
    { kind: 'AskPermission', status: 'cancelled', reasonPrefix: '' },
    { kind: 'AskUser', status: 'cancelled', reasonPrefix: '' },
    { kind: 'Blob', status: 'unknown', reasonPrefix: 'Blob outcome is unknown' },
    { kind: 'ClockNow', status: 'unknown', reasonPrefix: 'ClockNow outcome is unknown' },
    { kind: 'Random', status: 'unknown', reasonPrefix: 'Random outcome is unknown' },
  ];

  const store = new EventStore(':memory:');
  const sessionId = 'ses_parity' as SessionId;
  store.openSession(sessionId, ['/tmp']);
  store.append(sessionId, [
    { type: 'turn/start', data: { turn: 1 } },
    ...expected.map((item, idx) => ({
      type: 'effect/intent' as const,
      data: {
        effectId: `eff_p_${idx}`,
        callId: `call_p_${idx}`,
        kind: item.kind,
        op: 'op',
        idempotencyKey: `idem_p_${idx}`,
      } as never,
    })),
  ]);

  const report = recoverSession(store, sessionId, { skipJobKill: true });
  const byKind = new Map(report.outcomes.map((o) => [o.kind, o]));
  for (const item of expected) {
    assert.ok(bloodSrc.includes(`EffectKind.${item.kind} =>`), `kernel/recovery.blood missing ${item.kind}`);
    const outcome = byKind.get(item.kind);
    assert.ok(outcome, `missing TS outcome for ${item.kind}`);
    assert.equal(outcome.status, item.status, `status mismatch for ${item.kind}`);
    if (item.reasonPrefix.length > 0) {
      assert.ok((outcome.reason ?? '').startsWith(item.reasonPrefix), `reason mismatch for ${item.kind}: ${outcome.reason}`);
      assert.ok(bloodSrc.includes(item.reasonPrefix), `kernel/recovery.blood reason drift for ${item.kind}`);
    }
  }
  store.close();
});
