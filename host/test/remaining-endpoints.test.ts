import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import type { SessionId } from '../../protocol/src/core.ts';
import { BlobStore } from '../src/blob/blob-store.ts';
import { calibrateCharsPerToken } from '../src/context/token-meter.ts';
import { FixtureStore } from '../src/ehabi/fixtures.ts';
import { HostHttpServer } from '../src/server/http-api.ts';
import { EventStore } from '../src/session/event-store.ts';
import { ShadowGitSnapshots } from '../src/snapshot/shadow-git.ts';

test('calibrateCharsPerToken smoothly adjusts ratio within safe bounds', () => {
  assert.equal(calibrateCharsPerToken(0, 100, 4), 4);
  const tighter = calibrateCharsPerToken(100, 200, 4); // sample=2 -> 4*0.7+2*0.3=3.4
  assert.equal(tighter, 3.4);
  const clampedLow = calibrateCharsPerToken(1000, 10, 4); // sample clamped to 1.5
  assert.equal(clampedLow, 3.25);
});

test('HTTP snapshot GC, job list/kill, and fixture export/import endpoints work end to end', async () => {
  const store = new EventStore(':memory:');
  const snapshots = new ShadowGitSnapshots(store);
  const fixtures = new FixtureStore();
  fixtures.recordClock(12345);
  const blobDir = mkdtempSync(join(tmpdir(), 'ruyi-rem-blobs-'));
  const blobStore = new BlobStore({ rootDir: blobDir });
  const http = new HostHttpServer({ store, defaultWorkspaceRoots: ['/tmp'], snapshotService: snapshots, fixtures, blobStore });
  const { url } = await http.start(0);
  try {
    const sid = 'ses_rem' as SessionId;
    store.openSession(sid, ['/tmp']);
    for (let step = 1; step <= 5; step += 1) {
      store.insertSnapshot({ snapshotId: `snap_${step}`, sessionId: sid, turn: 1, step, phase: 'pre', repoOid: `oid_${step}` });
    }
    // Pin snap_1 via revert row so GC must keep it.
    store.upsertRevert(sid, 0, 'snap_1', 'committed');

    const gcRes = (await (
      await fetch(`${url}/sessions/${sid}/snapshots/gc`, {
        method: 'POST',
        body: JSON.stringify({ retainSteps: 2 }),
      })
    ).json()) as { scanned: number; keptRecent: number; keptRevertRef: number; deleted: string[] };
    assert.equal(gcRes.scanned, 5);
    assert.equal(gcRes.keptRecent, 2);
    assert.equal(gcRes.keptRevertRef, 1);
    assert.deepEqual(gcRes.deleted.sort(), ['snap_2', 'snap_3']);

    // Job HTTP API
    store.insertJob({
      jobId: 'job_x',
      sessionId: sid,
      callId: 'c1',
      kind: 'shell',
      pid: 999999,
      pgid: 999999,
      status: 'running',
      startedAt: Date.now(),
    });
    const jobsRes = (await (await fetch(`${url}/sessions/${sid}/jobs`)).json()) as { jobs: { jobId: string }[] };
    assert.equal(jobsRes.jobs.length, 1);
    assert.equal(jobsRes.jobs[0]?.jobId, 'job_x');
    const killRes = (await (await fetch(`${url}/sessions/${sid}/jobs/job_x/kill`, { method: 'POST' })).json()) as { ok: boolean; killed: boolean };
    assert.equal(killRes.ok, true);
    assert.equal(killRes.killed, true);
    assert.equal(store.getJob('job_x')?.status, 'killed');

    // Job with missing pgid still transitions cleanly to killed (and never kills host pid/ppid)
    store.insertJob({
      jobId: 'job_null_pgid',
      sessionId: sid,
      callId: 'c2',
      kind: 'shell',
      pid: null,
      pgid: null,
      status: 'running',
      startedAt: Date.now(),
    });
    const nullKill = (await (await fetch(`${url}/sessions/${sid}/jobs/job_null_pgid/kill`, { method: 'POST' })).json()) as {
      ok: boolean;
      killed: boolean;
    };
    assert.equal(nullKill.ok, true);
    assert.equal(nullKill.killed, true);
    assert.equal(store.getJob('job_null_pgid')?.status, 'killed');

    // Job detail + ranged output over persisted blob
    const outBlob = blobStore.put('0123456789abcdef', 'job-output');
    store.insertJob({
      jobId: 'job_out',
      sessionId: sid,
      callId: 'c3',
      kind: 'shell',
      pid: 12345,
      pgid: 12345,
      status: 'running',
      startedAt: Date.now(),
    });
    store.finishJob('job_out', 'exited', Date.now(), 0, outBlob.hash);

    const detailRes = await fetch(`${url}/sessions/${sid}/jobs/job_out`);
    assert.equal(detailRes.status, 200);
    const detail = (await detailRes.json()) as { job: { jobId: string; status: string; outputBlob: string } };
    assert.equal(detail.job.jobId, 'job_out');
    assert.equal(detail.job.status, 'exited');
    assert.equal(detail.job.outputBlob, outBlob.hash);

    const missingJobRes = await fetch(`${url}/sessions/${sid}/jobs/no_such_job`);
    assert.equal(missingJobRes.status, 404);

    const sliceRes = await fetch(`${url}/sessions/${sid}/jobs/job_out/output?offset=4&limit=6`);
    assert.equal(sliceRes.status, 200);
    const slice = (await sliceRes.json()) as {
      available: boolean;
      live: boolean;
      content: string;
      offset: number;
      nextOffset: number;
      totalBytes: number;
      truncated: boolean;
      eof: boolean;
    };
    assert.equal(slice.available, true);
    assert.equal(slice.live, false);
    assert.equal(slice.content, '456789');
    assert.equal(slice.offset, 4);
    assert.equal(slice.nextOffset, 10);
    assert.equal(slice.totalBytes, 16);
    assert.equal(slice.truncated, true);
    assert.equal(slice.eof, false);

    const badOffset = await fetch(`${url}/sessions/${sid}/jobs/job_out/output?offset=-1`);
    assert.equal(badOffset.status, 400);
    const badLimit = await fetch(`${url}/sessions/${sid}/jobs/job_out/output?limit=0`);
    assert.equal(badLimit.status, 400);

    const emptyOut = (await (await fetch(`${url}/sessions/${sid}/jobs/job_null_pgid/output`)).json()) as {
      available: boolean;
      content: string;
      eof: boolean;
    };
    assert.equal(emptyOut.available, false);
    assert.equal(emptyOut.content, '');
    assert.equal(emptyOut.eof, true);

    // POST /sessions/:id/jobs/:jobId/input validation
    const inputMissing = await fetch(`${url}/sessions/${sid}/jobs/no_such/input`, {
      method: 'POST',
      body: JSON.stringify({ data: 'hi\n' }),
    });
    assert.equal(inputMissing.status, 404);
    const inputBadBody = await fetch(`${url}/sessions/${sid}/jobs/job_out/input`, {
      method: 'POST',
      body: JSON.stringify({ data: 123 }),
    });
    assert.equal(inputBadBody.status, 400);
    const inputEnded = await fetch(`${url}/sessions/${sid}/jobs/job_out/input`, {
      method: 'POST',
      body: JSON.stringify({ data: 'hi\n' }),
    });
    assert.equal(inputEnded.status, 409);

    // Fixtures export / import
    const exported = (await (await fetch(`${url}/fixtures`)).json()) as { version: number; clock: number[] };
    assert.equal(exported.version, 1);
    assert.deepEqual(exported.clock, [12345]);
    const impRes = (await (
      await fetch(`${url}/fixtures/import`, {
        method: 'POST',
        body: JSON.stringify({ version: 1, llm: [], effects: { 'clock.now:{}': { nowMs: 7 } }, clock: [999] }),
      })
    ).json()) as { ok: boolean; imported: { effects: number; clock: number } };
    assert.equal(impRes.ok, true);
    assert.equal(impRes.imported.effects, 1);
    assert.equal(impRes.imported.clock, 1);

    // Unsupported fixture version and prototype-polluting keys are ignored safely
    const badVer = FixtureStore.fromFile({ version: 99, clock: [123], effects: { 'x:{}': 1 } });
    assert.equal(badVer.clockLength(), 0);
    const protoSafe = FixtureStore.fromFile(
      JSON.parse('{"version":1,"effects":{"__proto__":{"polluted":true},"ok:{}":2}}'),
    );
    const exportedProto = protoSafe.exportFile();
    assert.equal(({} as Record<string, unknown>)['polluted'], undefined);
    assert.equal(Object.prototype.hasOwnProperty.call(exportedProto.effects, '__proto__'), false);
    assert.equal(exportedProto.effects['ok:{}'], 2);

    // NaN / non-finite retainSteps must fall back safely instead of wiping all snapshots
    const nanGc = snapshots.collectGarbage(sid, { retainSteps: Number.NaN });
    assert.deepEqual(nanGc.deleted, []);
  } finally {
    await http.close();
    store.close();
    rmSync(blobDir, { recursive: true, force: true });
  }
});
