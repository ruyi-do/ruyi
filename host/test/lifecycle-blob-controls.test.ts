import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import type { SessionId } from '../../protocol/src/core.ts';
import { BlobQuotaError, BlobStore } from '../src/blob/blob-store.ts';
import { EventStore } from '../src/session/event-store.ts';
import { recoverSession } from '../src/session/recovery.ts';
import { HostHttpServer } from '../src/server/http-api.ts';
import { ShadowGitSnapshots } from '../src/snapshot/shadow-git.ts';
import { readBlobRange } from '../src/context/spill.ts';

test('session archive, export (JSON/JSONL with blob manifest), delete, and trigger restoration', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'ruyi-life-'));
  const store = new EventStore(join(dir, 'events.db'));
  const blobStore = new BlobStore({ rootDir: join(dir, 'blobs') });
  const http = new HostHttpServer({ store, defaultWorkspaceRoots: [dir], blobStore });
  const { url } = await http.start(0);
  try {
    const s1 = 'ses_life_1' as SessionId;
    const s2 = 'ses_life_2' as SessionId;
    store.openSession(s1, [dir]);
    store.openSession(s2, [dir]);
    const refBlob = blobStore.putWithStore(store, 'referenced content', 'tool-output', { createdAt: 1000 });
    store.append(s1, [
      { type: 'turn/start', data: { turn: 1 } },
      { type: 'effect/outcome', data: { effectId: 'eff_1' as never, status: 'ok', resultRef: refBlob.hash } },
      { type: 'turn/end', data: { turn: 1, reason: 'completed' } },
    ]);
    store.append(s2, [{ type: 'turn/start', data: { turn: 1 } }]);

    // Archive hides session when includeArchived=false
    const archRes = await fetch(`${url}/sessions/${s1}/archive`, { method: 'POST', body: '{}' });
    assert.equal(archRes.status, 200);
    const activeOnly = (await (await fetch(`${url}/sessions?includeArchived=false`)).json()) as { sessions: { sessionId: string }[] };
    assert.deepEqual(activeOnly.sessions.map((s) => s.sessionId), [s2]);

    // Unarchive restores it
    await fetch(`${url}/sessions/${s1}/archive`, { method: 'POST', body: JSON.stringify({ archived: false }) });
    const withUnarchived = (await (await fetch(`${url}/sessions?includeArchived=false`)).json()) as { sessions: { sessionId: string }[] };
    assert.equal(withUnarchived.sessions.length, 2);

    // Export JSON and JSONL with blob manifest
    const exported = (await (await fetch(`${url}/sessions/${s1}/export`)).json()) as {
      events: unknown[];
      blobs: { hash: string }[];
    };
    assert.equal(exported.events.length, 3);
    assert.deepEqual(exported.blobs.map((b) => b.hash), [refBlob.hash]);
    const jsonl = await (await fetch(`${url}/sessions/${s1}/export?format=jsonl`)).text();
    const jsonlLines = jsonl.trim().split('\n').map((line) => JSON.parse(line) as { record: string });
    assert.equal(jsonlLines[0]?.record, 'session');
    assert.equal(jsonlLines[jsonlLines.length - 1]?.record, 'blobs');

    // Delete removes s1 and preserves append-only protection on s2
    const delRes = await fetch(`${url}/sessions/${s1}`, { method: 'DELETE' });
    assert.equal(delRes.status, 200);
    assert.equal(store.hasSession(s1), false);
    assert.equal(store.hasSession(s2), true);
    assert.equal((await fetch(`${url}/sessions/${s1}`)).status, 404);
    assert.throws(() => store.append(s1, [{ type: 'turn/start', data: { turn: 2 } }]));
  } finally {
    await http.close();
    store.close();
    rmSync(dir, { recursive: true, force: true });
  }
});

test('BlobStore enforces quotas, deduplicates, serves HTTP, and GC keeps referenced/grace-period blobs', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'ruyi-blob-'));
  const store = new EventStore(':memory:');
  const blobStore = new BlobStore({
    rootDir: join(dir, 'blobs'),
    gracePeriodMs: 1000,
    sessionQuotaBytes: 100,
    totalQuotaBytes: 40,
    now: () => 5000,
  });
  const http = new HostHttpServer({ store, defaultWorkspaceRoots: [dir], blobStore });
  const { url } = await http.start(0);
  try {
    const sid = 'ses_blob' as SessionId;
    store.openSession(sid, [dir]);

    const a1 = blobStore.putWithStore(store, 'alpha-content-123456', 'tool-output', { createdAt: 100 });
    const a2 = blobStore.putWithStore(store, 'alpha-content-123456', 'tool-output', { createdAt: 200 });
    assert.equal(a1.hash, a2.hash);
    assert.equal(a2.deduplicated, true);

    const oldUnref = blobStore.putWithStore(store, 'old-unreferenced-12345678', 'spill', { createdAt: 100 });
    assert.ok(oldUnref.quotaWarning, 'expected soft total quota warning');

    const freshUnref = blobStore.putWithStore(store, 'fresh-unref', 'spill', { createdAt: 4500 });

    assert.throws(
      () => blobStore.putWithStore(store, 'x'.repeat(101), 'spill'),
      BlobQuotaError,
    );

    // Reference a1 from an event so GC must keep it.
    store.append(sid, [{ type: 'effect/outcome', data: { effectId: 'eff_b' as never, status: 'ok', resultRef: a1.hash } }]);

    // HTTP blob listing & download & validation
    const listRes = (await (await fetch(`${url}/blobs`)).json()) as { blobs: unknown[]; totalBytes: number };
    assert.equal(listRes.blobs.length, 3);
    assert.equal(await (await fetch(`${url}/blobs/${a1.hash}`)).text(), 'alpha-content-123456');
    assert.equal((await fetch(`${url}/blobs/not-a-hash`)).status, 400);

    // GC deletes only oldUnref (now=5000, grace=1000)
    const gc = (await (await fetch(`${url}/blobs/gc`, { method: 'POST', body: '{}' })).json()) as {
      scanned: number;
      keptReferenced: number;
      keptGracePeriod: number;
      deleted: string[];
      freedBytes: number;
    };
    assert.equal(gc.scanned, 3);
    assert.equal(gc.keptReferenced, 1);
    assert.equal(gc.keptGracePeriod, 1);
    assert.deepEqual(gc.deleted, [oldUnref.hash]);
    assert.equal(gc.freedBytes, oldUnref.size);
    assert.equal(blobStore.has(oldUnref.hash), false);
    assert.equal(blobStore.has(a1.hash), true);
    assert.equal(blobStore.has(freshUnref.hash), true);
  } finally {
    await http.close();
    store.close();
    rmSync(dir, { recursive: true, force: true });
  }
});

test('control inputs (mode.set, compact, revert) run through HTTP/inbox and never promote as user/message', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'ruyi-ctrl-'));
  const ws = join(dir, 'ws');
  mkdirSync(ws, { recursive: true });
  const store = new EventStore(':memory:');
  const snapshots = new ShadowGitSnapshots(store, { rootDir: join(dir, 'snaps') });
  const http = new HostHttpServer({ store, defaultWorkspaceRoots: [ws], snapshotService: snapshots });
  const { url } = await http.start(0);
  try {
    const sid = 'ses_ctrl' as SessionId;
    store.openSession(sid, [ws]);
    writeFileSync(join(ws, 'a.txt'), 'v1\n', 'utf8');
    const pre = snapshots.createSnapshot(sid, { turn: 1, step: 1, phase: 'pre' });
    assert.equal(pre.ok, true);
    const preSeq = snapshots.listSnapshotEvents(sid)[0]!.seq;
    store.append(sid, [
      { type: 'user/message', surfaceOp: 'append', data: { content: [{ type: 'text', text: 'first turn' }], source: { kind: 'user' } } },
      {
        type: 'assistant/message',
        surfaceOp: 'append',
        data: {
          message: { id: 'm1', role: 'assistant', provider: 'deepseek', model: 'deepseek-chat', content: [{ type: 'text', text: 'edited a.txt' }] },
          stream: [],
        },
      },
      { type: 'user/message', surfaceOp: 'append', data: { content: [{ type: 'text', text: 'latest turn' }], source: { kind: 'user' } } },
    ]);
    writeFileSync(join(ws, 'a.txt'), 'v2\n', 'utf8');

    // Deferred control input is skipped by claimInput at both step and idle boundaries
    const deferred = (await (
      await fetch(`${url}/sessions/${sid}/control`, {
        method: 'POST',
        body: JSON.stringify({ action: 'mode.set', params: { preset: 'plan' }, apply: false }),
      })
    ).json()) as { applied: boolean; inputId: string };
    assert.equal(deferred.applied, false);
    assert.equal(store.claimInput(sid, 'step'), null);
    assert.equal(store.claimInput(sid, 'idle'), null);

    // Drain applies the queued control input
    const drained = (await (await fetch(`${url}/sessions/${sid}/controls/drain`, { method: 'POST' })).json()) as {
      processed: number;
      results: { ok: boolean; action: string }[];
    };
    assert.equal(drained.processed, 1);
    assert.equal(drained.results[0]?.ok, true);
    const pol = (await (await fetch(`${url}/sessions/${sid}/policy`)).json()) as { preset: string };
    assert.equal(pol.preset, 'plan');

    // compact control
    const compactRes = await fetch(`${url}/sessions/${sid}/control`, {
      method: 'POST',
      body: JSON.stringify({ action: 'compact', params: { strategy: 'mechanical' } }),
    });
    assert.equal(compactRes.status, 200);
    const compacted = store.readAll(sid).filter((e) => e.type === 'compaction/summary');
    assert.equal(compacted.length, 1);

    // revert control (stage + cancel)
    const stageRes = await fetch(`${url}/sessions/${sid}/control`, {
      method: 'POST',
      body: JSON.stringify({ action: 'revert', params: { op: 'stage', targetSeq: preSeq } }),
    });
    assert.equal(stageRes.status, 200);
    const cancelRes = await fetch(`${url}/sessions/${sid}/control`, {
      method: 'POST',
      body: JSON.stringify({ action: 'revert', params: { op: 'cancel', targetSeq: preSeq } }),
    });
    assert.equal(cancelRes.status, 200);

    // invalid control fails closed (cancelled input, HTTP 400)
    const badRes = await fetch(`${url}/sessions/${sid}/control`, {
      method: 'POST',
      body: JSON.stringify({ action: 'mode.set', params: { preset: 'invalid' } }),
    });
    assert.equal(badRes.status, 400);
  } finally {
    await http.close();
    store.close();
    rmSync(dir, { recursive: true, force: true });
  }
});

test('recovery notices stay queued as system inputs and are never injected mid-turn as runtime-context', () => {
  const store = new EventStore(':memory:');
  const sid = 'ses_rec_sys' as SessionId;
  store.openSession(sid, ['/tmp/ws']);
  store.append(sid, [
    { type: 'turn/start', data: { turn: 1 } },
    {
      type: 'effect/intent',
      data: { effectId: 'eff_s' as never, kind: 'ShellExec', argsHash: 'h1', mode: 'real' },
    },
    {
      type: 'job/started',
      data: { jobId: 'job_1' as never, callId: 'c1' as never, kind: 'shell', command: 'sleep 10' },
    },
  ]);

  const report = recoverSession(store, sid, { skipJobKill: true });
  assert.equal(report.recovered, true);
  assert.equal(report.notices.length, 2);

  // Never injected at mid-turn `step` boundary
  assert.equal(store.claimInput(sid, 'step'), null);

  // Promoted at `idle` boundary with honest source kind (NOT runtime-context)
  const first = store.claimInput(sid, 'idle');
  const second = store.claimInput(sid, 'idle');
  assert.ok(first && second);
  const kinds = [
    ((first.input as unknown) && (store.readAll(sid).find((e) => e.seq === first.eventSeq)?.data as { source: { kind: string } }).source.kind),
    ((second.input as unknown) && (store.readAll(sid).find((e) => e.seq === second.eventSeq)?.data as { source: { kind: string } }).source.kind),
  ].sort();
  assert.deepEqual(kinds, ['job-notice', 'policy-notice']);
  assert.equal(kinds.includes('runtime-context'), false);
  store.close();
});

test('compact control rejects empty surface ranges and ranges containing system/message', async () => {
  const store = new EventStore(':memory:');
  const snapshots = new ShadowGitSnapshots(store);
  const http = new HostHttpServer({ store, defaultWorkspaceRoots: ['/tmp'], snapshotService: snapshots });
  const { url } = await http.start(0);
  try {
    const sid = 'ses_ctrl_guard' as SessionId;
    store.openSession(sid, ['/tmp']);
    store.append(sid, [
      {
        type: 'system/message',
        surfaceOp: 'append',
        data: {
          message: {
            id: 'sys_1',
            role: 'system',
            content: [{ type: 'text', text: 'You are ruyi.' }],
            source: { kind: 'system-prompt', sections: [{ name: 'base', text: 'You are ruyi.' }] },
          },
          source: { kind: 'system-prompt' },
        },
      },
      { type: 'turn/start', data: { turn: 1 } },
      { type: 'user/message', surfaceOp: 'append', data: { content: [{ type: 'text', text: 'hi' }], source: { kind: 'user' } } },
    ]);

    const sysOverlap = await fetch(`${url}/sessions/${sid}/control`, {
      method: 'POST',
      body: JSON.stringify({ action: 'compact', params: { startSeq: 0, endSeq: 2 } }),
    });
    assert.equal(sysOverlap.status, 400);

    const emptyRange = await fetch(`${url}/sessions/${sid}/control`, {
      method: 'POST',
      body: JSON.stringify({ action: 'compact', params: { startSeq: 1, endSeq: 1 } }),
    });
    assert.equal(emptyRange.status, 409);

    const badBound = await fetch(`${url}/sessions/${sid}/control`, {
      method: 'POST',
      body: JSON.stringify({ action: 'compact', params: { startSeq: 1.5, endSeq: 2 } }),
    });
    assert.equal(badBound.status, 400);

    assert.equal(store.readAll(sid).filter((e) => e.type === 'compaction/summary').length, 0);
  } finally {
    await http.close();
    store.close();
  }
});

test('readBlobRange rejects malformed hashes explicitly', () => {
  const dir = mkdtempSync(join(tmpdir(), 'ruyi-blob-val-'));
  try {
    const blobs = new BlobStore({ rootDir: dir });
    const res = readBlobRange(blobs, '../etc/passwd');
    assert.equal(res.ok, false);
    if (!res.ok) assert.match(res.error, /invalid blob hash/i);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
