import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import test from 'node:test';
import { canonicalJson, requestHash } from '../../protocol/src/canonical.ts';
import { isShellWildcardAllowed, isWriteWildcardAllowed } from '../../protocol/src/limits.ts';
import { projectConversationEvents } from '../../protocol/src/revert.ts';

const ROOT = resolve(import.meta.dirname, '..', '..');

function loadGoSchemaSQL(): string {
  const src = readFileSync(join(ROOT, 'host-go', 'eventstore', 'store.go'), 'utf8');
  const match = src.match(/const\s+SchemaSQL\s*=\s*`([\s\S]*?)`/);
  assert.ok(match?.[1], 'SchemaSQL constant not found in host-go/eventstore/store.go');
  return match[1];
}

function runGoInvariant(pkg: string, pattern: string): void {
  const res = spawnSync('go', ['test', '-count=1', `./${pkg}`, '-run', pattern], {
    cwd: join(ROOT, 'host-go'),
    encoding: 'utf8',
  });
  assert.equal(res.status, 0, `host-go ${pkg} ${pattern} failed:\n${res.stdout}\n${res.stderr}`);
}

test('invariant: event log enforces append-only on direct UPDATE/DELETE', () => {
  const db = new DatabaseSync(':memory:');
  try {
    db.exec(loadGoSchemaSQL());
    db.prepare(
      "INSERT INTO session (id, format_version, header_json, workspace_roots_json, created_at, updated_at) VALUES (?, 1, '{}', '[]', 0, 0)",
    ).run('ses_inv_log');
    db.prepare(
      "INSERT INTO event (session_id, seq, type, time, payload_json) VALUES (?, 0, 'turn/start', 0, '{}')",
    ).run('ses_inv_log');
    assert.throws(() => db.exec("UPDATE event SET type = 'turn/end'"), /append-only/);
    assert.throws(() => db.exec('DELETE FROM event'), /append-only/);
  } finally {
    db.close();
  }
});

test('invariant: workspace path confinement blocks traversal, symlinks, and sensitive dirs', () => {
  runGoInvariant('workspace', 'TestResolvePathConfinementAndAtomicWrite');
});

test('invariant: canonicalJson and requestHash are deterministic across key order', () => {
  assert.equal(canonicalJson({ b: 1, a: 2 }), canonicalJson({ a: 2, b: 1 }));
  assert.equal(requestHash({ b: 1, a: { d: 4, c: 3 } }), requestHash({ a: { c: 3, d: 4 }, b: 1 }));
});

test('invariant: saved-rule wildcard hard limits reject bare * and **', () => {
  assert.equal(isShellWildcardAllowed('*'), false);
  assert.equal(isShellWildcardAllowed('npm *'), true);
  assert.equal(isWriteWildcardAllowed('*'), false);
  assert.equal(isWriteWildcardAllowed('**'), false);
  assert.equal(isWriteWildcardAllowed('/ws/src/*'), true);
});

test('invariant: recovery is strictly idempotent and never re-dispatches effects', () => {
  runGoInvariant('ehabi', 'TestRecoverSessionIsIdempotentAndReconcilesHashes');
});

test('invariant: blob store enforces dedup, quota, and referenced GC', () => {
  runGoInvariant('blob', 'TestBlobStorePutGetDedupQuotaDelete');
});

test('invariant: revert projection hides only committed ranges', () => {
  const events = [
    { seq: 0, type: 'turn/start', data: { turn: 1 } },
    { seq: 1, type: 'user/message', data: { text: 'first' } },
    { seq: 2, type: 'assistant/message', data: { text: 'reply' } },
    { seq: 3, type: 'revert/staged', data: { targetSeq: 1, snapshotId: 's1' } },
    { seq: 4, type: 'revert/committed', data: { targetSeq: 1, snapshotId: 's1' } },
    { seq: 5, type: 'user/message', data: { text: 'after' } },
  ];
  const projected = projectConversationEvents(events as never);
  const seqs = projected.map((e) => e.seq);
  // Committed revert hides conversation events strictly inside (targetSeq, committedSeq).
  assert.ok(seqs.includes(0));
  assert.ok(seqs.includes(1));
  assert.ok(seqs.includes(5));
  assert.ok(!seqs.includes(2));
});
