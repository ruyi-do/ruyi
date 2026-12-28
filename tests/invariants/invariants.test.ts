import assert from 'node:assert/strict';
import { mkdtempSync, rmSync, symlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import type { SessionId } from '../../protocol/src/core.ts';
import { canonicalJson, requestHash } from '../../protocol/src/canonical.ts';
import { LIMITS, isShellWildcardAllowed, isWriteWildcardAllowed } from '../../protocol/src/limits.ts';
import { projectConversationEvents } from '../../protocol/src/revert.ts';
import { BlobStore } from '../../host/src/blob/blob-store.ts';
import { maybeSpillOutput, readBlobRange } from '../../host/src/context/spill.ts';
import { resolveWorkspacePath } from '../../host/src/exec/workspace.ts';
import { EventStore } from '../../host/src/session/event-store.ts';
import { recoverSession } from '../../host/src/session/recovery.ts';

test('invariant: event log enforces append-only on direct UPDATE/DELETE', () => {
  const store = new EventStore(':memory:');
  const sid = 'ses_inv_log' as SessionId;
  store.openSession(sid, ['/tmp']);
  store.append(sid, [{ type: 'turn/start', data: { turn: 1 } }]);
  const db = (store as unknown as { db: { exec: (sql: string) => void } }).db;
  assert.throws(() => db.exec("UPDATE event SET type = 'turn/end'"), /append-only/);
  assert.throws(() => db.exec('DELETE FROM event'), /append-only/);
  store.close();
});

test('invariant: workspace path confinement blocks traversal, symlinks, and sensitive dirs', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'ruyi-inv-path-'));
  const outside = mkdtempSync(join(tmpdir(), 'ruyi-inv-out-'));
  try {
    writeFileSync(join(outside, 'secret.txt'), 'nope');
    symlinkSync(join(outside, 'secret.txt'), join(dir, 'link.txt'));
    const cases = ['../escape.txt', '/etc/shadow', 'link.txt', '.ssh/id_rsa', '.aws/credentials'];
    for (const candidate of cases) {
      const res = await resolveWorkspacePath([dir], candidate, { allowMissing: true });
      assert.equal(res.ok, false, `expected ${candidate} to be denied`);
    }
  } finally {
    rmSync(dir, { recursive: true, force: true });
    rmSync(outside, { recursive: true, force: true });
  }
});

test('invariant: canonicalJson and requestHash are deterministic across key order', () => {
  const a = requestHash({
    header: { config: { model: 'deepseek-chat', provider: 'deepseek' }, tools: [] },
    messages: [{ b: 2, a: 1 }],
    adapterVersion: '1',
    projectionVersion: '0',
  });
  const b = requestHash({
    projectionVersion: '0',
    adapterVersion: '1',
    messages: [{ a: 1, b: 2 }],
    header: { tools: [], config: { provider: 'deepseek', model: 'deepseek-chat' } },
  });
  assert.equal(a, b);
  assert.equal(canonicalJson({ z: 1, a: 2 }), '{"a":2,"z":1}');
});

test('invariant: saved-rule wildcard hard limits reject bare * and **', () => {
  assert.equal(isShellWildcardAllowed('*'), false);
  assert.equal(isShellWildcardAllowed(' * '), false);
  assert.equal(isShellWildcardAllowed('printf *'), true);
  assert.equal(isWriteWildcardAllowed('*'), false);
  assert.equal(isWriteWildcardAllowed('**'), false);
  assert.equal(isWriteWildcardAllowed('src/**'), false);
  assert.equal(isWriteWildcardAllowed('src/app.ts'), true);
});

test('invariant: recovery is strictly idempotent and never re-dispatches effects', () => {
  const store = new EventStore(':memory:');
  const sid = 'ses_inv_rec' as SessionId;
  store.openSession(sid, ['/tmp']);
  store.append(sid, [
    { type: 'turn/start', data: { turn: 1 } },
    { type: 'effect/intent', data: { effectId: 'eff_1' as never, kind: 'ShellExec', argsHash: 'abc', mode: 'real' } },
    { type: 'approval/asked', data: { approvalId: 'apr_1' as never, toolName: 'shell' } },
  ]);
  const first = recoverSession(store, sid, { skipJobKill: true });
  const second = recoverSession(store, sid, { skipJobKill: true });
  assert.equal(first.recovered, true);
  assert.equal(second.recovered, false);
  assert.equal(second.eventsAppended.length, 0);
  store.close();
});

test('invariant: spill externalization is deterministic and bounded by §12.4 limits', () => {
  const dir = mkdtempSync(join(tmpdir(), 'ruyi-inv-spill-'));
  try {
    const store = new EventStore(':memory:');
    const blobs = new BlobStore({ rootDir: dir });
    const big = Array.from({ length: LIMITS.spillMaxLines + 10 }, (_, i) => `line ${i + 1}`).join('\n');
    const r1 = maybeSpillOutput(blobs, store, big);
    const r2 = maybeSpillOutput(blobs, store, big);
    assert.equal(r1.spilled, true);
    assert.equal(r1.text, r2.text);
    assert.equal(r1.blobHash, r2.blobHash);
    assert.ok(r1.text.includes('read handle: blob:'));
    const slice = readBlobRange(blobs, r1.blobHash!, 10, 5);
    assert.equal(slice.ok, true);
    if (slice.ok) assert.equal(slice.content.split('\n')[0], 'line 10');
    store.close();
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test('invariant: revert projection hides only committed ranges', () => {
  const events = [
    { seq: 0, type: 'user/message', data: {} },
    { seq: 1, type: 'assistant/message', data: {} },
    { seq: 2, type: 'revert/committed', data: { targetSeq: 0, snapshotId: 'snap_1' } },
    { seq: 3, type: 'user/message', data: {} },
  ];
  const projected = projectConversationEvents(events);
  assert.deepEqual(projected.map((e) => e.seq), [0, 2, 3]);
});
