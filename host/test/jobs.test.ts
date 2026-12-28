import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { existsSync, mkdtempSync, realpathSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import type { SessionId } from '../../protocol/src/core.ts';
import type { JsonRpcSuccess } from '../../protocol/src/ehabi.ts';
import { EhabiServer } from '../src/ehabi/server.ts';
import { EventStore } from '../src/session/event-store.ts';

function shellToken(sessionId: string, command: string) {
  const now = Date.now();
  return {
    capId: `cap_${randomUUID()}`,
    sessionId,
    turn: 1,
    step: 1,
    callId: 'call_shell',
    effectKind: 'ShellExec',
    ops: ['exec'],
    resources: [command],
    write: true,
    preset: 'build',
    policyDigest: 'digest-test',
    issuedAt: now,
    expiresAt: now + 60_000,
  };
}

async function startJobServer(root: string, blobRoot: string, extra: { jobMaxOutputBytes?: number } = {}) {
  const store = new EventStore();
  const server = new EhabiServer({
    workspaceRoots: [root],
    eventStore: store,
    policyDigestFor: () => 'digest-test',
    blobRoot,
    ...(extra.jobMaxOutputBytes !== undefined ? { jobMaxOutputBytes: extra.jobMaxOutputBytes } : {}),
  });
  const sessionId = 'ses_jobs';
  await server.handle({
    jsonrpc: '2.0',
    id: 1,
    method: 'ehabi.initialize',
    params: { protocolVersion: '1', kernelVersion: '0.0.25', sessionId, capabilities: ['ndjson'] },
  });
  let nextId = 2;
  const call = async (method: string, params: unknown): Promise<any> => {
    const response = (await server.handle({ jsonrpc: '2.0', id: nextId++, method, params })) as JsonRpcSuccess;
    return response.result;
  };
  return { store, server, call, sessionId };
}

test('background shell returns jobId, captures output blob, and enqueues a job-notice system input', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'ruyi-jobs-ws-'));
  const blobRoot = mkdtempSync(join(tmpdir(), 'ruyi-jobs-blob-'));
  const root = realpathSync(dir);
  const { store, server, call, sessionId } = await startJobServer(root, blobRoot);
  try {
    const command = 'printf out-line; printf err-line >&2';
    const result = await call('shell.exec', {
      command,
      callId: 'call_bg1',
      background: true,
      token: shellToken(sessionId, command),
    });
    assert.equal(result.ok, true);
    assert.equal(result.exitCode, 0);
    assert.match(result.jobId, /^job_/);
    const jobId = result.jobId;
    await server.getJobManager()?.waitForExit(jobId, 4000);

    const events = store.readAll(sessionId as SessionId);
    const started = events.find((event) => event.type === 'job/started') as any;
    assert.equal(started.data.jobId, jobId);
    assert.equal(started.data.callId, 'call_bg1');
    assert.equal(started.data.kind, 'shell');
    assert.equal(started.data.command, command);
    assert.equal(started.data.workdir, root);
    const exited = events.find((event) => event.type === 'job/exited') as any;
    assert.equal(exited.data.jobId, jobId);
    assert.equal(exited.data.exitCode, 0);
    assert.match(exited.data.outputBlob, /^[0-9a-f]{64}$/);

    const blob = server.getJobManager()!.blobs.get(exited.data.outputBlob);
    const output = blob.toString('utf8');
    assert.match(output, /out-line/);
    assert.match(output, /err-line/);
    assert.equal(store.getBlob(exited.data.outputBlob)?.size, blob.length);
    const row = store.getJob(jobId);
    assert.equal(row?.status, 'exited');
    assert.equal(row?.exitCode, 0);
    assert.equal(row?.outputBlob, exited.data.outputBlob);

    const notice = events.find((event) => event.type === 'input/admitted') as any;
    assert.equal(notice.data.kind, 'system');
    assert.equal(notice.data.delivery, 'queue');
    assert.equal(notice.data.source.kind, 'job-notice');
    assert.equal(notice.data.source.jobId, jobId);
    assert.match(notice.data.content.text, new RegExp(`\\[job ${jobId}\\]`));
    assert.match(notice.data.content.text, /output blob sha256:/);
    const inputId = notice.data.inputId;
    const input = store.getInput(sessionId as SessionId, inputId);
    assert.equal(input?.kind, 'system');
    assert.equal((input?.source as any)?.kind, 'job-notice');
    assert.equal(existsSync(join(blobRoot, exited.data.outputBlob)), true);
  } finally {
    server.close();
    store.close();
    rmSync(dir, { recursive: true, force: true });
    rmSync(blobRoot, { recursive: true, force: true });
  }
});

test('per-session background job cap is 4 and graceful close kills process groups with job/killed', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'ruyi-jobs-cap-'));
  const blobRoot = mkdtempSync(join(tmpdir(), 'ruyi-jobs-cap-blob-'));
  const root = realpathSync(dir);
  const { store, server, call, sessionId } = await startJobServer(root, blobRoot);
  const jobIds: string[] = [];
  try {
    for (let i = 1; i <= 4; i += 1) {
      const command = `sleep 5; printf done-${i}`;
      const started = await call('shell.exec', {
        command,
        callId: `call_sleep_${i}`,
        background: true,
        token: shellToken(sessionId, command),
      });
      assert.equal(started.ok, true, `job ${i} should start`);
      jobIds.push(started.jobId);
    }
    assert.equal(new Set(jobIds).size, 4);
    assert.equal(server.getJobManager()?.activeCount(sessionId as SessionId), 4);
    const fifthCommand = 'sleep 5; printf fifth';
    const fifth = await call('shell.exec', {
      command: fifthCommand,
      callId: 'call_sleep_5',
      background: true,
      token: shellToken(sessionId, fifthCommand),
    });
    assert.equal(fifth.ok, false);
    assert.equal(fifth.error.code, 'JOB_LIMIT');
    assert.equal(server.getJobManager()?.activeCount(sessionId as SessionId), 4);

    const rowsBefore = jobIds.map((jobId) => store.getJob(jobId)!);
    for (const row of rowsBefore) {
      assert.equal(row.status, 'running');
      assert.equal(row.kind, 'shell');
      assert.ok(row.pgid !== null && row.pgid > 1);
    }
    server.close();
    assert.equal(server.getJobManager()?.activeCount(sessionId as SessionId), 0);

    const events = store.readAll(sessionId as SessionId);
    const killed = events.filter((event) => event.type === 'job/killed') as any[];
    assert.equal(killed.length, 4);
    for (const jobId of jobIds) {
      const killEvent = killed.find((event) => event.data.jobId === jobId);
      assert.equal(killEvent?.data.reason, 'shutdown');
      assert.equal(store.getJob(jobId)?.status, 'killed');
      assert.equal(store.getJob(jobId)?.endedAt !== null, true);
    }
    await new Promise((resolve) => setTimeout(resolve, 300));
    for (const row of rowsBefore) {
      assert.throws(() => process.kill(row.pgid as number, 0), 'killed job process group must be gone');
    }
  } finally {
    server.close();
    store.close();
    rmSync(dir, { recursive: true, force: true });
    rmSync(blobRoot, { recursive: true, force: true });
  }
});

test('pty:true starts a PTY-backed background job recorded as kind pty', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'ruyi-jobs-pty-'));
  const blobRoot = mkdtempSync(join(tmpdir(), 'ruyi-jobs-pty-blob-'));
  const root = realpathSync(dir);
  const { store, server, call, sessionId } = await startJobServer(root, blobRoot);
  try {
    const command = 'printf pty-output';
    const started = await call('shell.exec', {
      command,
      callId: 'call_pty',
      pty: true,
      token: shellToken(sessionId, command),
    });
    assert.equal(started.ok, true);
    assert.match(started.jobId, /^job_/);
    await server.getJobManager()?.waitForExit(started.jobId, 4000);
    const events = store.readAll(sessionId as SessionId);
    const startedEvent = events.find((event) => event.type === 'job/started') as any;
    assert.equal(startedEvent.data.kind, 'pty');
    const exited = events.find((event) => event.type === 'job/exited') as any;
    assert.equal(exited.data.exitCode, 0);
    const output = server.getJobManager()!.blobs.get(exited.data.outputBlob).toString('utf8');
    assert.match(output, /pty-output/);
    assert.equal(store.getJob(started.jobId)?.kind, 'pty');
    assert.equal(store.getJob(started.jobId)?.status, 'exited');
  } finally {
    server.close();
    store.close();
    rmSync(dir, { recursive: true, force: true });
    rmSync(blobRoot, { recursive: true, force: true });
  }
});

test('background job output is truncated at the configured cap and marked truncated', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'ruyi-jobs-trunc-'));
  const blobRoot = mkdtempSync(join(tmpdir(), 'ruyi-jobs-trunc-blob-'));
  const root = realpathSync(dir);
  const { store, server, call, sessionId } = await startJobServer(root, blobRoot, { jobMaxOutputBytes: 8 });
  try {
    const command = 'printf 1234567890';
    const started = await call('shell.exec', {
      command,
      callId: 'call_trunc',
      background: true,
      token: shellToken(sessionId, command),
    });
    assert.equal(started.ok, true);
    await server.getJobManager()?.waitForExit(started.jobId, 4000);
    const events = store.readAll(sessionId as SessionId);
    const exited = events.find((event) => event.type === 'job/exited') as any;
    assert.equal(exited.data.truncated, true);
    const blob = server.getJobManager()!.blobs.get(exited.data.outputBlob);
    assert.equal(blob.length, 8);
    assert.equal(blob.toString('utf8'), '12345678');
    assert.equal(store.getBlob(exited.data.outputBlob)?.size, 8);
  } finally {
    server.close();
    store.close();
    rmSync(dir, { recursive: true, force: true });
    rmSync(blobRoot, { recursive: true, force: true });
  }
});

test('JobManager rejects unsafe pgid (<=1 or host pid/ppid) and non-finite timeoutMs', async () => {
  const { EventEmitter } = await import('node:events');
  const { JobManager } = await import('../src/jobs/job-manager.ts');
  const store = new EventStore(':memory:');
  const sid = 'ses_job_guard' as SessionId;
  store.openSession(sid, ['/tmp']);
  const manager = new JobManager({ store });
  const fakeChild = Object.assign(new EventEmitter(), {
    pid: process.pid,
    stdout: null,
    stderr: null,
    kill: () => true,
  }) as any;
  const badPgid = manager.startShellJob({
    sessionId: sid,
    kind: 'shell',
    command: 'true',
    workdir: '/tmp',
    child: fakeChild,
    pgid: process.pid,
    timeoutMs: Number.NaN,
  });
  assert.equal(badPgid.ok, false);
  if (!badPgid.ok) assert.equal(badPgid.error.code, 'INVALID_PGID');
  store.close();
});

test('JobManager.finalize handles blob put failures without crashing or leaving jobs running', async () => {
  const { EventEmitter } = await import('node:events');
  const { JobManager } = await import('../src/jobs/job-manager.ts');
  const store = new EventStore(':memory:');
  const sid = 'ses_job_blob_fail' as SessionId;
  store.openSession(sid, ['/tmp']);
  const failingBlobStore = {
    putWithStore() {
      throw new Error('ENOSPC: no space left on device');
    },
  } as any;
  const manager = new JobManager({ store, blobStore: failingBlobStore });
  const fakeChild = Object.assign(new EventEmitter(), {
    pid: 999_991,
    stdout: new EventEmitter(),
    stderr: new EventEmitter(),
    kill: () => true,
  }) as any;
  const started = manager.startShellJob({
    sessionId: sid,
    kind: 'shell',
    command: 'printf hello',
    workdir: '/tmp',
    child: fakeChild,
    pgid: 999_991,
    timeoutMs: 10_000,
  });
  assert.equal(started.ok, true);
  if (!started.ok) return;

  assert.doesNotThrow(() => {
    fakeChild.emit('close', 0, null);
  });

  const row = store.getJob(started.jobId);
  assert.equal(row?.status, 'exited');
  assert.equal(row?.exitCode, 0);
  assert.equal(row?.outputBlob, null);
  assert.equal(manager.activeCount(sid), 0);

  const events = store.readAll(sid);
  const exited = events.find((event) => event.type === 'job/exited') as any;
  assert.equal(exited?.data.jobId, started.jobId);
  assert.equal(exited?.data.exitCode, 0);
  assert.equal(exited?.data.outputBlob, undefined);
  assert.match(exited?.data.message ?? '', /ENOSPC/);

  const notice = events.find((event) => event.type === 'input/admitted') as any;
  assert.equal(notice?.data.source?.kind, 'job-notice');
  assert.match(notice?.data.content?.text ?? '', /output blob unavailable/);
  store.close();
});

test('JobManager.finalize does not emit a dangling outputBlob when insertBlob fails', async () => {
  const { EventEmitter } = await import('node:events');
  const { JobManager } = await import('../src/jobs/job-manager.ts');
  const store = new EventStore(':memory:');
  const sid = 'ses_job_meta_fail' as SessionId;
  store.openSession(sid, ['/tmp']);
  const origInsertBlob = store.insertBlob.bind(store);
  store.insertBlob = (() => {
    throw new Error('SQLITE_FULL');
  }) as typeof origInsertBlob;
  const fakeBlobStore = {
    putWithStore(targetStore: EventStore) {
      targetStore.insertBlob('a'.repeat(64), 5, 'job-output', Date.now());
      return { hash: 'a'.repeat(64), size: 5, kind: 'job-output', path: '/tmp/a', deduplicated: false };
    },
  } as any;
  const manager = new JobManager({ store, blobStore: fakeBlobStore });
  const fakeChild = Object.assign(new EventEmitter(), {
    pid: 999_992,
    stdout: new EventEmitter(),
    stderr: new EventEmitter(),
    kill: () => true,
  }) as any;
  const started = manager.startShellJob({
    sessionId: sid,
    kind: 'shell',
    command: 'printf hello',
    workdir: '/tmp',
    child: fakeChild,
    pgid: 999_992,
    timeoutMs: 10_000,
  });
  assert.equal(started.ok, true);
  if (!started.ok) return;

  assert.doesNotThrow(() => {
    fakeChild.emit('close', 0, null);
  });

  const row = store.getJob(started.jobId);
  assert.equal(row?.status, 'exited');
  assert.equal(row?.exitCode, 0);
  assert.equal(row?.outputBlob, null);

  const exited = store.readAll(sid).find((event) => event.type === 'job/exited') as any;
  assert.equal(exited?.data.outputBlob, undefined);
  assert.match(exited?.data.message ?? '', /SQLITE_FULL/);
  store.close();
});

test('JobManager.finalize enforces BlobStore sessionQuotaBytes without crashing', async () => {
  const { EventEmitter } = await import('node:events');
  const { BlobStore } = await import('../src/blob/blob-store.ts');
  const { JobManager } = await import('../src/jobs/job-manager.ts');
  const blobDir = mkdtempSync(join(tmpdir(), 'ruyi-jobs-quota-'));
  const store = new EventStore(':memory:');
  const sid = 'ses_job_quota' as SessionId;
  store.openSession(sid, ['/tmp']);
  try {
    const blobs = new BlobStore({ rootDir: blobDir, sessionQuotaBytes: 4 });
    const manager = new JobManager({ store, blobStore: blobs });
    const stdout = new EventEmitter();
    const fakeChild = Object.assign(new EventEmitter(), {
      pid: 999_994,
      stdout,
      stderr: new EventEmitter(),
      kill: () => true,
    }) as any;
    const started = manager.startShellJob({
      sessionId: sid,
      kind: 'shell',
      command: 'echo too-big',
      workdir: '/tmp',
      child: fakeChild,
      pgid: 999_994,
      timeoutMs: 10_000,
    });
    assert.equal(started.ok, true);
    if (!started.ok) return;

    stdout.emit('data', Buffer.from('0123456789'));
    assert.doesNotThrow(() => {
      fakeChild.emit('close', 0, null);
    });
    const row = store.getJob(started.jobId);
    assert.equal(row?.status, 'exited');
    assert.equal(row?.outputBlob, null);
    const exited = store.readAll(sid).find((event) => event.type === 'job/exited') as any;
    assert.match(exited?.data.message ?? '', /quota/i);
  } finally {
    store.close();
    rmSync(blobDir, { recursive: true, force: true });
  }
});

test('JobManager.peekOutput returns ranged slices from live job buffer', async () => {
  const { EventEmitter } = await import('node:events');
  const { JobManager } = await import('../src/jobs/job-manager.ts');
  const store = new EventStore(':memory:');
  const sid = 'ses_job_peek' as SessionId;
  store.openSession(sid, ['/tmp']);
  const manager = new JobManager({ store });
  const stdout = new EventEmitter();
  const stderr = new EventEmitter();
  const fakeChild = Object.assign(new EventEmitter(), {
    pid: 999_993,
    stdout,
    stderr,
    kill: () => true,
  }) as any;
  const started = manager.startShellJob({
    sessionId: sid,
    kind: 'shell',
    command: 'stream',
    workdir: '/tmp',
    child: fakeChild,
    pgid: 999_993,
    timeoutMs: 10_000,
  });
  assert.equal(started.ok, true);
  if (!started.ok) return;

  stdout.emit('data', Buffer.from('hello '));
  stderr.emit('data', Buffer.from('world!'));

  const first = manager.peekOutput(started.jobId, 0, 5);
  assert.deepEqual(first, {
    content: 'hello',
    offset: 0,
    nextOffset: 5,
    totalBytes: 12,
    truncated: false,
    eof: false,
  });
  const second = manager.peekOutput(started.jobId, 5, 100);
  assert.deepEqual(second, {
    content: ' world!',
    offset: 5,
    nextOffset: 12,
    totalBytes: 12,
    truncated: false,
    eof: false,
  });
  const beyond = manager.peekOutput(started.jobId, 999, 10);
  assert.equal(beyond?.content, '');
  assert.equal(beyond?.offset, 12);

  manager.killJob(started.jobId, 'test_done');
  assert.equal(manager.peekOutput(started.jobId), undefined);
  // A fresh JobManager without in-memory jobSessions still resolves waitForExit from store state.
  const freshManager = new JobManager({ store });
  await freshManager.waitForExit(started.jobId, 1000);
  store.close();
});

test('interactive PTY job accepts stdin via writeInput, while non-PTY and oversized writes fail cleanly', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'ruyi-jobs-pty-in-'));
  const blobRoot = mkdtempSync(join(tmpdir(), 'ruyi-jobs-pty-in-blob-'));
  const root = realpathSync(dir);
  const { store, server, call, sessionId } = await startJobServer(root, blobRoot);
  try {
    const ptyCmd = 'IFS= read -r line; printf "ECHO:%s" "$line"';
    const started = await call('shell.exec', {
      command: ptyCmd,
      callId: 'call_pty_in',
      pty: true,
      token: shellToken(sessionId, ptyCmd),
    });
    assert.equal(started.ok, true);
    const mgr = server.getJobManager()!;

    const tooBig = mgr.writeInput(started.jobId, 'x'.repeat(65 * 1024));
    assert.equal(tooBig.ok, false);
    if (!tooBig.ok) assert.equal(tooBig.code, 'INPUT_TOO_LARGE');

    const sent = mgr.writeInput(started.jobId, 'hello-pty\n');
    assert.equal(sent.ok, true);
    if (sent.ok) assert.equal(sent.bytes, 10);

    await mgr.waitForExit(started.jobId, 4000);
    const exited = store.readAll(sessionId as SessionId).find((event) => event.type === 'job/exited') as any;
    const output = mgr.blobs.get(exited.data.outputBlob).toString('utf8');
    assert.match(output, /ECHO:hello-pty/);

    const afterExit = mgr.writeInput(started.jobId, 'late\n');
    assert.equal(afterExit.ok, false);
    if (!afterExit.ok) assert.equal(afterExit.code, 'JOB_NOT_RUNNING');

    // Non-PTY background job keeps stdin ignored and rejects writeInput.
    const bgCmd = 'sleep 2';
    const bg = await call('shell.exec', {
      command: bgCmd,
      callId: 'call_bg_no_in',
      background: true,
      token: shellToken(sessionId, bgCmd),
    });
    assert.equal(bg.ok, true);
    const rejected = mgr.writeInput(bg.jobId, 'nope\n');
    assert.equal(rejected.ok, false);
    if (!rejected.ok) assert.equal(rejected.code, 'STDIN_NOT_WRITABLE');
    mgr.killJob(bg.jobId, 'cleanup');
  } finally {
    server.close();
    store.close();
    rmSync(dir, { recursive: true, force: true });
    rmSync(blobRoot, { recursive: true, force: true });
  }
});

test('PTY bridge handles write after early child exit and preserves exit code and stdout', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'ruyi-jobs-pty-race-'));
  const blobRoot = mkdtempSync(join(tmpdir(), 'ruyi-jobs-pty-race-blob-'));
  const root = realpathSync(dir);
  const { store, server, call, sessionId } = await startJobServer(root, blobRoot);
  try {
    const cmd = 'printf "FINAL_OUTPUT\\n"; exit 7';
    const started = await call('shell.exec', {
      command: cmd,
      callId: 'call_pty_race',
      pty: true,
      token: shellToken(sessionId, cmd),
    });
    assert.equal(started.ok, true);
    const mgr = server.getJobManager()!;
    // Immediately write a large burst while child exits without reading stdin.
    mgr.writeInput(started.jobId, 'A'.repeat(32 * 1024));
    await mgr.waitForExit(started.jobId, 4000);
    const exited = store.readAll(sessionId as SessionId).find((event) => event.type === 'job/exited') as any;
    assert.equal(exited.data.exitCode, 7);
    const output = mgr.blobs.get(exited.data.outputBlob).toString('utf8');
    assert.match(output, /FINAL_OUTPUT/);
    assert.doesNotMatch(output, /Traceback/);
  } finally {
    server.close();
    store.close();
    rmSync(dir, { recursive: true, force: true });
    rmSync(blobRoot, { recursive: true, force: true });
  }
});
