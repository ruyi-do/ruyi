import assert from 'node:assert/strict';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import type { SessionId } from '../../protocol/src/core.ts';
import type { EhabiReadResult, JsonRpcSuccess } from '../../protocol/src/ehabi.ts';
import { BlobStore } from '../src/blob/blob-store.ts';
import { EhabiServer } from '../src/ehabi/server.ts';
import { sha256Text } from '../src/exec/workspace.ts';
import { HostHttpServer } from '../src/server/http-api.ts';
import { EventStore } from '../src/session/event-store.ts';

test('EhabiServer spills oversized model fs.read while keeping full fs/observed and intact pre-reads', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'ruyi-spill-srv-'));
  const store = new EventStore(':memory:');
  const blobStore = new BlobStore({ rootDir: join(dir, 'blobs') });
  const ws = join(dir, 'ws');
  const { mkdirSync, realpathSync } = await import('node:fs');
  mkdirSync(ws, { recursive: true });
  const realWs = realpathSync(ws);
  const bigText = Array.from({ length: 40 }, (_, i) => `row ${i + 1}`).join('\n');
  const filePath = join(realWs, 'big.txt');
  writeFileSync(filePath, bigText, 'utf8');

  const server = new EhabiServer({
    workspaceRoots: [realWs],
    eventStore: store,
    blobStore,
    spillMaxLines: 10,
    spillMaxBytes: 10000,
  });
  try {
    const sid = 'ses_spill' as SessionId;
    const init = (await server.handle({
      jsonrpc: '2.0',
      id: 1,
      method: 'ehabi.initialize',
      params: { protocolVersion: '1', kernelVersion: '0.1.0', sessionId: sid, capabilities: [] },
    })) as JsonRpcSuccess;
    const digest = (init.result as { policyDigest: string }).policyDigest;
    const now = Date.now();
    const mkToken = (capId: string) => ({
      capId,
      sessionId: sid,
      turn: 1,
      step: 1,
      effectKind: 'FsRead',
      ops: ['read'],
      resources: [filePath],
      write: false,
      preset: 'build',
      policyDigest: digest,
      issuedAt: now,
      expiresAt: now + 60_000,
    });

    // Internal pre-read omits callId -> NOT spilled
    const pre = (await server.handle({
      jsonrpc: '2.0',
      id: 2,
      method: 'fs.read',
      params: { path: filePath, token: mkToken('cap_pre') },
    })) as JsonRpcSuccess;
    assert.equal((pre.result as unknown as EhabiReadResult).content, bigText);

    // Model read includes callId -> fs/observed uses full contentHash, returned content is spilled handle
    const modelRead = (await server.handle({
      jsonrpc: '2.0',
      id: 3,
      method: 'fs.read',
      params: { path: filePath, callId: 'call_big', token: mkToken('cap_model') },
    })) as JsonRpcSuccess;
    const readRes = modelRead.result as unknown as EhabiReadResult;
    assert.equal(readRes.ok, true);
    assert.ok(readRes.content?.includes('read handle: blob:'));
    const obs = store.readAll(sid).find((e) => e.type === 'fs/observed');
    assert.equal((obs?.data as { contentHash: string }).contentHash, sha256Text(bigText));
    assert.equal(store.listBlobs().length, 1);
  } finally {
    server.close();
    store.close();
    rmSync(dir, { recursive: true, force: true });
  }
});

test('blob_ref index tracks explicit references without false positives from unrelated sha256 hashes', () => {
  const dir = mkdtempSync(join(tmpdir(), 'ruyi-blobref-'));
  const store = new EventStore(':memory:');
  const blobs = new BlobStore({ rootDir: dir, gracePeriodMs: 0, now: () => 5000 });
  try {
    const sid = 'ses_ref' as SessionId;
    store.openSession(sid, [dir]);
    const keep = blobs.putWithStore(store, 'kept-by-explicit-ref', 'spill', { createdAt: 100 });
    const orphan = blobs.putWithStore(store, 'only-mentioned-as-file-hash', 'spill', { createdAt: 100 });

    // Mention keep via explicit resultRef, mention orphan only inside an unrelated field (argsHash).
    store.append(sid, [
      { type: 'effect/outcome', data: { effectId: 'e1' as never, status: 'ok', resultRef: keep.hash } },
      { type: 'effect/intent', data: { effectId: 'e2' as never, kind: 'FsRead', argsHash: orphan.hash, mode: 'real' } },
    ]);

    const gc = blobs.collectGarbage(store, { gracePeriodMs: 0, now: 5000 });
    assert.equal(gc.keptReferenced, 1);
    assert.deepEqual(gc.deleted, [orphan.hash]);
  } finally {
    store.close();
    rmSync(dir, { recursive: true, force: true });
  }
});

test('POST /sessions/:id/mode records a promoted control inbox input', async () => {
  const store = new EventStore(':memory:');
  const http = new HostHttpServer({ store, defaultWorkspaceRoots: ['/tmp'] });
  const { url } = await http.start(0);
  try {
    const sid = 'ses_mode_ctrl' as SessionId;
    store.openSession(sid, ['/tmp']);
    const res = await fetch(`${url}/sessions/${sid}/mode`, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ preset: 'plan' }),
    });
    assert.equal(res.status, 200);
    const body = (await res.json()) as { ok: boolean; inputId: string; policy: { preset: string } };
    assert.equal(body.ok, true);
    assert.equal(body.policy.preset, 'plan');
    const input = store.getInput(sid, body.inputId);
    assert.equal(input?.kind, 'control');
    assert.equal(input?.status, 'promoted');
  } finally {
    await http.close();
    store.close();
  }
});

test('forkSession copies blob_ref rows so GC preserves blobs after parent deletion', () => {
  const dir = mkdtempSync(join(tmpdir(), 'ruyi-fork-blob-'));
  const store = new EventStore(':memory:');
  const blobs = new BlobStore({ rootDir: dir, gracePeriodMs: 0, now: () => 5000 });
  try {
    const parent = 'ses_fb_parent' as SessionId;
    const child = 'ses_fb_child' as SessionId;
    store.openSession(parent, [dir]);
    const shared = blobs.putWithStore(store, 'shared-fork-blob', 'spill', { createdAt: 100 });
    store.append(parent, [
      { type: 'effect/outcome', data: { effectId: 'eff_fb' as never, status: 'ok', resultRef: shared.hash } },
    ]);
    store.forkSession(parent, child);
    assert.equal(store.deleteSession(parent), true);

    const gc = blobs.collectGarbage(store, { gracePeriodMs: 0, now: 5000 });
    assert.equal(gc.keptReferenced, 1);
    assert.deepEqual(gc.deleted, []);
    assert.equal(blobs.has(shared.hash), true);
  } finally {
    store.close();
    rmSync(dir, { recursive: true, force: true });
  }
});
