import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { existsSync, lstatSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync, symlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import type { SessionId } from '../../protocol/src/core.ts';
import type { JsonRpcFailure, JsonRpcSuccess } from '../../protocol/src/ehabi.ts';
import { JSON_RPC_ERRORS } from '../../protocol/src/ehabi.ts';
import { EhabiServer, genesisPolicyDigest } from '../src/ehabi/server.ts';
import { FixtureStore } from '../src/ehabi/fixtures.ts';
import { EventStore } from '../src/session/event-store.ts';
import { ShadowGitSnapshots } from '../src/snapshot/shadow-git.ts';

function makeToken(sessionId: string, root: string, target: string, overrides: Record<string, unknown> = {}) {
  const now = Date.now();
  return {
    capId: `cap_${randomUUID()}`,
    sessionId,
    turn: 1,
    step: 1,
    callId: 'call_snap',
    effectKind: 'FsWrite',
    ops: ['write'],
    resources: [target],
    write: true,
    preset: 'build',
    policyDigest: genesisPolicyDigest([root]),
    issuedAt: now,
    expiresAt: now + 60_000,
    ...overrides,
  };
}

function makeSnapshotToken(sessionId: string, root: string, op: 'create' | 'restore', resource: string) {
  const now = Date.now();
  return {
    capId: `cap_${randomUUID()}`,
    sessionId,
    turn: 1,
    step: 1,
    callId: op === 'create' ? 'snapshot_create' : 'snapshot_restore',
    effectKind: 'Snapshot',
    ops: [op],
    resources: [resource],
    write: false,
    preset: 'build',
    policyDigest: genesisPolicyDigest([root]),
    issuedAt: now,
    expiresAt: now + 60_000,
  };
}

async function startSnapshotServer(options: {
  sessionId: string;
  root: string;
  snapshotRoot: string;
  maxFileBytes?: number;
  fixtures?: FixtureStore;
  mode?: 'real' | 'dry-run' | 'replay';
  gitBinary?: string;
}) {
  const store = new EventStore();
  const snapshots = new ShadowGitSnapshots(store, {
    rootDir: options.snapshotRoot,
    ...(options.maxFileBytes !== undefined ? { maxFileBytes: options.maxFileBytes } : {}),
    ...(options.gitBinary !== undefined ? { gitBinary: options.gitBinary } : {}),
  });
  const server = new EhabiServer({
    workspaceRoots: [options.root],
    eventStore: store,
    snapshots,
    ...(options.fixtures !== undefined ? { fixtures: options.fixtures } : {}),
    ...(options.mode !== undefined ? { mode: options.mode } : {}),
  });
  await server.handle({
    jsonrpc: '2.0',
    id: 1,
    method: 'ehabi.initialize',
    params: {
      protocolVersion: '1',
      kernelVersion: '0.0.25',
      sessionId: options.sessionId,
      capabilities: ['ndjson'],
    },
  });
  let nextId = 2;
  const call = async (method: string, params: unknown): Promise<any> => {
    const response = (await server.handle({
      jsonrpc: '2.0',
      id: nextId++,
      method,
      params,
    })) as JsonRpcSuccess;
    return response.result;
  };
  return { store, snapshots, server, call };
}

test('snapshot.create/restore EHABI endpoints snapshot workspace and restore only requested paths', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'ruyi-snap-ws-'));
  const root = realpathSync(dir);
  const snapRoot = mkdtempSync(join(tmpdir(), 'ruyi-snap-store-'));
  const sessionId = 'ses_snap';
  writeFileSync(join(root, 'a.txt'), 'v1');
  writeFileSync(join(root, 'c.txt'), 'keep');
  const { store, snapshots, server, call } = await startSnapshotServer({ sessionId, root, snapshotRoot: snapRoot });
  try {
    const pre = await call('snapshot.create', {
      turn: 1,
      step: 1,
      phase: 'pre',
      token: makeSnapshotToken(sessionId, root, 'create', root),
    });
    assert.equal(pre.ok, true);
    assert.match(pre.snapshotId, /^snap_/);
    assert.match(pre.repoOid, /^[0-9a-f]{40,64}$/);
    const eventsAfterPre = store.readAll(sessionId as SessionId);
    const created = eventsAfterPre.find((event) => event.type === 'snapshot/created') as any;
    assert.equal(created.data.snapshotId, pre.snapshotId);
    assert.equal(created.data.turn, 1);
    assert.equal(created.data.step, 1);
    assert.equal(created.data.phase, 'pre');
    assert.equal(created.data.repoOid, pre.repoOid);
    assert.equal(store.getSnapshot(sessionId as SessionId, pre.snapshotId)?.repoOid, pre.repoOid);

    const aTarget = join(root, 'a.txt');
    const bTarget = join(root, 'b.txt');
    const writeA = await call('fs.write', {
      path: aTarget,
      content: 'v2',
      token: makeToken(sessionId, root, aTarget),
    });
    assert.equal(writeA.ok, true);
    const writeB = await call('fs.write', {
      path: bTarget,
      content: 'new file',
      token: makeToken(sessionId, root, bTarget),
    });
    assert.equal(writeB.ok, true);
    assert.equal(readFileSync(aTarget, 'utf8'), 'v2');
    assert.equal(readFileSync(bTarget, 'utf8'), 'new file');

    const post = await call('snapshot.create', {
      turn: 1,
      step: 1,
      phase: 'post',
      token: makeSnapshotToken(sessionId, root, 'create', root),
    });
    assert.equal(post.ok, true);
    assert.notEqual(post.repoOid, pre.repoOid);
    assert.equal(snapshots.listSnapshotEvents(sessionId as SessionId).length, 2);
    assert.deepEqual(
      snapshots.diffPaths(sessionId as SessionId, pre.repoOid, post.repoOid),
      ['a.txt', 'b.txt'],
    );

    const restored = await call('snapshot.restore', {
      snapshotId: pre.snapshotId,
      paths: ['a.txt', 'b.txt'],
      token: makeSnapshotToken(sessionId, root, 'restore', pre.snapshotId),
    });
    assert.equal(restored.ok, true);
    assert.equal(restored.snapshotId, pre.snapshotId);
    assert.deepEqual(restored.restored, ['a.txt']);
    assert.deepEqual(restored.deleted, ['b.txt']);
    assert.equal(readFileSync(aTarget, 'utf8'), 'v1');
    assert.equal(existsSync(bTarget), false);
    assert.equal(readFileSync(join(root, 'c.txt'), 'utf8'), 'keep', 'unrequested paths are untouched');

    const missing = await call('snapshot.restore', {
      snapshotId: 'snap_missing',
      paths: ['a.txt'],
      token: makeSnapshotToken(sessionId, root, 'restore', 'snap_missing'),
    });
    assert.equal(missing.ok, false);
    assert.equal(missing.error.code, 'SNAPSHOT_NOT_FOUND');

    const badCreate = (await server.handle({
      jsonrpc: '2.0',
      id: 90,
      method: 'snapshot.create',
      params: { turn: 1, step: 0, phase: 'pre' },
    })) as JsonRpcFailure;
    assert.equal(badCreate.error.code, JSON_RPC_ERRORS.invalidParams);
    const badRestore = (await server.handle({
      jsonrpc: '2.0',
      id: 91,
      method: 'snapshot.restore',
      params: { snapshotId: pre.snapshotId, paths: 'a.txt' },
    })) as JsonRpcFailure;
    assert.equal(badRestore.error.code, JSON_RPC_ERRORS.invalidParams);
  } finally {
    server.close();
    store.close();
    rmSync(dir, { recursive: true, force: true });
    rmSync(snapRoot, { recursive: true, force: true });
  }
});

test('shadow-git snapshots respect .gitignore and exclude oversized files', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'ruyi-snap-ignore-'));
  const root = realpathSync(dir);
  const snapRoot = mkdtempSync(join(tmpdir(), 'ruyi-snap-store2-'));
  const sessionId = 'ses_snap_filter';
  writeFileSync(join(root, '.gitignore'), 'ignored.txt\n');
  writeFileSync(join(root, 'tracked.txt'), 't1');
  writeFileSync(join(root, 'ignored.txt'), 'ig1');
  writeFileSync(join(root, 'big.bin'), 'x'.repeat(200));
  const { store, snapshots, server, call } = await startSnapshotServer({
    sessionId,
    root,
    snapshotRoot: snapRoot,
    maxFileBytes: 64,
  });
  try {
    const pre = await call('snapshot.create', {
      turn: 1,
      step: 1,
      phase: 'pre',
      token: makeSnapshotToken(sessionId, root, 'create', root),
    });
    assert.equal(pre.ok, true);
    writeFileSync(join(root, 'tracked.txt'), 't2');
    writeFileSync(join(root, 'ignored.txt'), 'ig2');
    writeFileSync(join(root, 'big.bin'), 'y'.repeat(200));
    writeFileSync(join(root, 'new-tracked.txt'), 'n');
    const post = await call('snapshot.create', {
      turn: 1,
      step: 1,
      phase: 'post',
      token: makeSnapshotToken(sessionId, root, 'create', root),
    });
    assert.equal(post.ok, true);
    const changed = snapshots.diffPaths(sessionId as SessionId, pre.repoOid, post.repoOid).sort();
    assert.deepEqual(changed, ['new-tracked.txt', 'tracked.txt']);

    const restored = await call('snapshot.restore', {
      snapshotId: pre.snapshotId,
      paths: changed,
      token: makeSnapshotToken(sessionId, root, 'restore', pre.snapshotId),
    });
    assert.equal(restored.ok, true);
    assert.equal(readFileSync(join(root, 'tracked.txt'), 'utf8'), 't1');
    assert.equal(existsSync(join(root, 'new-tracked.txt')), false);
    assert.equal(readFileSync(join(root, 'ignored.txt'), 'utf8'), 'ig2', 'ignored file is not snapshotted or rolled back');
    assert.equal(readFileSync(join(root, 'big.bin'), 'utf8'), 'y'.repeat(200), 'oversized file is excluded');
  } finally {
    server.close();
    store.close();
    rmSync(dir, { recursive: true, force: true });
    rmSync(snapRoot, { recursive: true, force: true });
  }
});

test('persistent shadow index handles unchanged reuse, deletions, and files growing past maxFileBytes', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'ruyi-snap-persist-'));
  const root = realpathSync(dir);
  const snapRoot = mkdtempSync(join(tmpdir(), 'ruyi-snap-persist-store-'));
  const sessionId = 'ses_snap_persist';
  writeFileSync(join(root, 'keep.txt'), 'k1');
  writeFileSync(join(root, 'grow.txt'), 'small');
  const { store, snapshots, server, call } = await startSnapshotServer({
    sessionId,
    root,
    snapshotRoot: snapRoot,
    maxFileBytes: 64,
  });
  try {
    const s1 = await call('snapshot.create', {
      turn: 1,
      step: 1,
      phase: 'pre',
      token: makeSnapshotToken(sessionId, root, 'create', root),
    });
    assert.equal(s1.ok, true);

    // Unchanged workspace reuses parent OID cleanly.
    const s2 = await call('snapshot.create', {
      turn: 1,
      step: 1,
      phase: 'post',
      token: makeSnapshotToken(sessionId, root, 'create', root),
    });
    assert.equal(s2.ok, true);
    assert.equal(s2.repoOid, s1.repoOid);

    // Delete keep.txt and grow grow.txt past maxFileBytes.
    rmSync(join(root, 'keep.txt'));
    writeFileSync(join(root, 'grow.txt'), 'g'.repeat(200));
    const s3 = await call('snapshot.create', {
      turn: 1,
      step: 2,
      phase: 'pre',
      token: makeSnapshotToken(sessionId, root, 'create', root),
    });
    assert.equal(s3.ok, true);
    assert.notEqual(s3.repoOid, s1.repoOid);
    assert.deepEqual(
      snapshots.diffPaths(sessionId as SessionId, s1.repoOid, s3.repoOid).sort(),
      ['grow.txt', 'keep.txt'],
    );

    // Restoring s1 brings back keep.txt and original small grow.txt.
    const restored = await call('snapshot.restore', {
      snapshotId: s1.snapshotId,
      paths: ['keep.txt', 'grow.txt'],
      token: makeSnapshotToken(sessionId, root, 'restore', s1.snapshotId),
    });
    assert.equal(restored.ok, true);
    assert.equal(readFileSync(join(root, 'keep.txt'), 'utf8'), 'k1');
    assert.equal(readFileSync(join(root, 'grow.txt'), 'utf8'), 'small');
  } finally {
    server.close();
    store.close();
    rmSync(dir, { recursive: true, force: true });
    rmSync(snapRoot, { recursive: true, force: true });
  }
});

test('snapshot failures are returned as best-effort errors and DryRun never creates repos', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'ruyi-snap-fail-'));
  const root = realpathSync(dir);
  const snapRoot = mkdtempSync(join(tmpdir(), 'ruyi-snap-store3-'));
  writeFileSync(join(root, 'a.txt'), 'v1');
  const broken = await startSnapshotServer({
    sessionId: 'ses_snap_broken',
    root,
    snapshotRoot: snapRoot,
    gitBinary: join(snapRoot, 'missing-git-binary'),
  });
  try {
    const result = await broken.call('snapshot.create', {
      turn: 1,
      step: 1,
      phase: 'pre',
      token: makeSnapshotToken('ses_snap_broken', root, 'create', root),
    });
    assert.equal(result.ok, false);
    assert.equal(result.error.code, 'SNAPSHOT_FAILED');
    assert.equal(
      broken.store.readAll('ses_snap_broken' as SessionId).filter((event) => event.type === 'snapshot/created').length,
      0,
    );
  } finally {
    broken.server.close();
    broken.store.close();
  }

  const dry = await startSnapshotServer({
    sessionId: 'ses_snap_dry',
    root,
    snapshotRoot: snapRoot,
    mode: 'dry-run',
    fixtures: new FixtureStore(),
  });
  try {
    const simulated = await dry.call('snapshot.create', { turn: 1, step: 1, phase: 'pre' });
    assert.equal(simulated.ok, true);
    assert.equal(simulated.simulated, true);
    assert.match(simulated.snapshotId, /^snap_sim_/);
    assert.equal(
      dry.store.readAll('ses_snap_dry' as SessionId).filter((event) => event.type === 'snapshot/created').length,
      0,
      'DryRun must not create snapshots',
    );
  } finally {
    dry.server.close();
    dry.store.close();
    rmSync(dir, { recursive: true, force: true });
    rmSync(snapRoot, { recursive: true, force: true });
  }
});

test('restorePaths deletes dangling symlinks, replaces dirs with files, and blocks escaping parent symlinks', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'ruyi-snap-edge-'));
  const outsideDir = mkdtempSync(join(tmpdir(), 'ruyi-snap-outside-'));
  const root = realpathSync(dir);
  const outside = realpathSync(outsideDir);
  const snapRoot = mkdtempSync(join(tmpdir(), 'ruyi-snap-edge-store-'));
  const sessionId = 'ses_snap_edge';
  mkdirSync(join(root, 'escape', 'nested'), { recursive: true });
  writeFileSync(join(root, 'escape', 'nested', 'f.txt'), 'inside');
  writeFileSync(join(root, 'was-file'), 'original-content');
  const { store, snapshots, server, call } = await startSnapshotServer({ sessionId, root, snapshotRoot: snapRoot });
  try {
    const pre = await call('snapshot.create', {
      turn: 1,
      step: 1,
      phase: 'pre',
      token: makeSnapshotToken(sessionId, root, 'create', root),
    });
    assert.equal(pre.ok, true);

    // 1. Add a dangling symlink absent from snapshot.
    const dangling = join(root, 'dangling-link');
    symlinkSync(join(outside, 'does-not-exist'), dangling);
    const rmDangling = snapshots.restorePaths(sessionId as SessionId, pre.repoOid, ['dangling-link']);
    assert.equal(rmDangling.ok, true);
    assert.deepEqual(rmDangling.deleted, ['dangling-link']);
    assert.throws(() => lstatSync(dangling));

    // 2. Replace a snapshotted file with a directory and restore the file.
    rmSync(join(root, 'was-file'));
    mkdirSync(join(root, 'was-file', 'child'), { recursive: true });
    const replaceDir = snapshots.restorePaths(sessionId as SessionId, pre.repoOid, ['was-file']);
    assert.equal(replaceDir.ok, true);
    assert.equal(readFileSync(join(root, 'was-file'), 'utf8'), 'original-content');

    // 3. Replace parent dir with symlink escaping workspace — mkdirSync must NOT create outside/nested.
    rmSync(join(root, 'escape'), { recursive: true, force: true });
    symlinkSync(outside, join(root, 'escape'));
    const blocked = snapshots.restorePaths(sessionId as SessionId, pre.repoOid, ['escape/nested/f.txt']);
    assert.equal(blocked.ok, false);
    assert.equal(blocked.error?.code, 'PATH_DENIED');
    assert.equal(existsSync(join(outside, 'nested')), false, 'must not create directories outside workspace');
  } finally {
    server.close();
    store.close();
    rmSync(dir, { recursive: true, force: true });
    rmSync(outsideDir, { recursive: true, force: true });
    rmSync(snapRoot, { recursive: true, force: true });
  }
});
