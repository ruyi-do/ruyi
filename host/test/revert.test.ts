import assert from 'node:assert/strict';
import { existsSync, mkdtempSync, readFileSync, realpathSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import type { SessionId } from '../../protocol/src/core.ts';
import type { EventInput } from '../../protocol/src/events.ts';
import { foldRevertRanges, projectConversationEvents } from '../../protocol/src/revert.ts';
import { HostHttpServer } from '../src/server/http-api.ts';
import { EventStore } from '../src/session/event-store.ts';
import { ShadowGitSnapshots } from '../src/snapshot/shadow-git.ts';

async function startHarness() {
  const dir = mkdtempSync(join(tmpdir(), 'ruyi-revert-ws-'));
  const root = realpathSync(dir);
  const snapshotRoot = mkdtempSync(join(tmpdir(), 'ruyi-revert-snap-'));
  const store = new EventStore();
  const snapshots = new ShadowGitSnapshots(store, { rootDir: snapshotRoot });
  const http = new HostHttpServer({ store, snapshotService: snapshots, defaultWorkspaceRoots: [root] });
  const { url } = await http.start(0, '127.0.0.1');
  return {
    dir,
    root,
    snapshotRoot,
    store,
    snapshots,
    http,
    url,
    async close() {
      await http.close();
      store.close();
      rmSync(dir, { recursive: true, force: true });
      rmSync(snapshotRoot, { recursive: true, force: true });
    },
  };
}

async function requestJson(url: string, method: string, path: string, body?: unknown): Promise<{ status: number; body: any }> {
  const response = await fetch(`${url}${path}`, {
    method,
    headers: body === undefined ? undefined : { 'content-type': 'application/json' },
    ...(body === undefined ? {} : { body: JSON.stringify(body) }),
  });
  return { status: response.status, body: await response.json() };
}

const userMessage = (text: string): EventInput =>
  ({
    type: 'user/message',
    data: { content: [{ type: 'text', text }], source: { kind: 'user' } },
    surfaceOp: 'append',
  }) as EventInput;

const assistantMessage = (text: string): EventInput =>
  ({
    type: 'assistant/message',
    data: {
      message: {
        id: 'msg_assistant',
        role: 'assistant',
        provider: 'deepseek',
        model: 'deepseek-chat',
        content: [{ type: 'text', text }],
      },
      stream: [],
    },
    surfaceOp: 'append',
  }) as EventInput;

test('undo stages file restore, commits on next prompt, and projection hides the reverted range', async () => {
  const h = await startHarness();
  const sessionId = 'ses_revert' as SessionId;
  try {
    writeFileSync(join(h.root, 'a.txt'), 'v1');
    writeFileSync(join(h.root, 'c.txt'), 'keep');
    const created = await requestJson(h.url, 'POST', '/sessions', {
      sessionId,
      workspaceRoots: [h.root],
    });
    assert.equal(created.status, 201);

    h.store.append(sessionId, [
      { type: 'turn/start', data: { turn: 1 } },
      userMessage('first prompt'),
    ]);
    const pre = h.snapshots.createSnapshot(sessionId, { turn: 1, step: 1, phase: 'pre' });
    assert.equal(pre.ok, true);
    h.store.append(sessionId, [assistantMessage('first reply')]);
    writeFileSync(join(h.root, 'a.txt'), 'v2');
    writeFileSync(join(h.root, 'b.txt'), 'new file');
    const post = h.snapshots.createSnapshot(sessionId, { turn: 1, step: 1, phase: 'post' });
    assert.equal(post.ok, true);
    h.store.append(sessionId, [{ type: 'turn/end', data: { turn: 1, reason: 'completed' } }]);

    const snapshotsList = await requestJson(h.url, 'GET', `/sessions/${sessionId}/snapshots`);
    assert.equal(snapshotsList.status, 200);
    assert.equal(snapshotsList.body.snapshots.length, 2);

    const staged = await requestJson(h.url, 'POST', `/sessions/${sessionId}/revert/stage`, {});
    assert.equal(staged.status, 200);
    assert.equal(staged.body.ok, true);
    assert.equal(staged.body.staged.targetSeq, 0);
    assert.equal(staged.body.staged.snapshotId, pre.snapshotId);
    assert.match(staged.body.staged.redoSnapshotId ?? '', /^snap_/);
    assert.deepEqual(staged.body.staged.touchedPaths, ['a.txt', 'b.txt']);
    assert.deepEqual(staged.body.staged.restored, ['a.txt']);
    assert.deepEqual(staged.body.staged.deleted, ['b.txt']);
    assert.match(staged.body.staged.warning, /ShellExec, NetFetch, background jobs/);
    assert.equal(readFileSync(join(h.root, 'a.txt'), 'utf8'), 'v1');
    assert.equal(existsSync(join(h.root, 'b.txt')), false);
    assert.equal(readFileSync(join(h.root, 'c.txt'), 'utf8'), 'keep');
    assert.equal(h.store.getRevert(sessionId, 0)?.status, 'staged');

    // Staging does not hide conversation until committed.
    const beforeCommit = projectConversationEvents(h.store.readAll(sessionId));
    assert.ok(beforeCommit.some((event) => event.type === 'user/message' && (event.data as any).content[0].text === 'first prompt'));
    assert.ok(beforeCommit.some((event) => event.type === 'assistant/message'));

    const duplicateStage = await requestJson(h.url, 'POST', `/sessions/${sessionId}/revert/stage`, {});
    assert.equal(duplicateStage.status, 409);
    assert.equal(duplicateStage.body.error.code, 'REVERT_ALREADY_STAGED');

    // The next admitted prompt commits the staged revert before input/admitted.
    const prompt = await requestJson(h.url, 'POST', `/sessions/${sessionId}/prompt`, {
      text: 'second prompt',
      delivery: 'steer',
      idempotencyKey: 'second',
    });
    assert.equal(prompt.status, 202);
    assert.equal(prompt.body.committedRevert?.targetSeq, 0);
    assert.equal(prompt.body.committedRevert?.snapshotId, pre.snapshotId);
    assert.equal(prompt.body.admittedSeq > prompt.body.committedRevert.committedSeq, true);
    assert.equal(h.store.getRevert(sessionId, 0)?.status, 'committed');

    const events = h.store.readAll(sessionId);
    const committed = events.find((event) => event.type === 'revert/committed') as any;
    assert.equal(committed.data.targetSeq, 0);
    assert.equal(committed.data.snapshotId, pre.snapshotId);
    assert.equal(prompt.body.committedRevert.committedSeq, committed.seq);
    assert.deepEqual(foldRevertRanges(events), [{ targetSeq: 0, committedSeq: committed.seq }]);

    // Simulate the kernel promoting the new prompt and replying after the commit.
    h.store.append(sessionId, [
      {
        type: 'user/message',
        data: { content: [{ type: 'text', text: 'second prompt' }], source: { kind: 'steer' } },
        surfaceOp: 'append',
      },
      assistantMessage('second reply'),
    ]);
    const visible = projectConversationEvents(h.store.readAll(sessionId));
    const userTexts = visible
      .filter((event) => event.type === 'user/message')
      .map((event) => (event.data as any).content[0].text);
    const assistantTexts = visible
      .filter((event) => event.type === 'assistant/message')
      .map((event) => (event.data as any).message.content[0].text);
    assert.deepEqual(userTexts, ['second prompt'], 'reverted user message is hidden in projection');
    assert.deepEqual(assistantTexts, ['second reply']);
    assert.ok(visible.some((event) => event.seq === 0 && event.type === 'turn/start'), 'targetSeq boundary itself stays visible');

    const reverts = await requestJson(h.url, 'GET', `/sessions/${sessionId}/reverts`);
    assert.equal(reverts.status, 200);
    assert.equal(reverts.body.staged, null);
    assert.deepEqual(reverts.body.ranges, [{ targetSeq: 0, committedSeq: committed.seq }]);
    assert.equal(reverts.body.reverts[0].status, 'committed');
  } finally {
    await h.close();
  }
});

test('redo cancels a staged revert and restores the workspace to the pre-undo state', async () => {
  const h = await startHarness();
  const sessionId = 'ses_redo' as SessionId;
  try {
    writeFileSync(join(h.root, 'a.txt'), 'v1');
    await requestJson(h.url, 'POST', '/sessions', { sessionId, workspaceRoots: [h.root] });
    h.store.append(sessionId, [{ type: 'turn/start', data: { turn: 1 } }, userMessage('change it')]);
    const pre = h.snapshots.createSnapshot(sessionId, { turn: 1, step: 1, phase: 'pre' });
    h.store.append(sessionId, [assistantMessage('changed')]);
    writeFileSync(join(h.root, 'a.txt'), 'v2');
    writeFileSync(join(h.root, 'b.txt'), 'created');
    h.snapshots.createSnapshot(sessionId, { turn: 1, step: 1, phase: 'post' });

    const staged = await requestJson(h.url, 'POST', `/sessions/${sessionId}/revert/stage`, {});
    assert.equal(staged.status, 200);
    assert.equal(readFileSync(join(h.root, 'a.txt'), 'utf8'), 'v1');
    assert.equal(existsSync(join(h.root, 'b.txt')), false);

    const redo = await requestJson(h.url, 'POST', `/sessions/${sessionId}/revert/cancel`, {});
    assert.equal(redo.status, 200);
    assert.equal(redo.body.ok, true);
    assert.equal(redo.body.cancelled.targetSeq, 0);
    assert.equal(redo.body.cancelled.snapshotId, pre.snapshotId);
    assert.deepEqual(redo.body.cancelled.restored.sort(), ['a.txt', 'b.txt']);
    assert.equal(readFileSync(join(h.root, 'a.txt'), 'utf8'), 'v2');
    assert.equal(readFileSync(join(h.root, 'b.txt'), 'utf8'), 'created');
    assert.equal(h.store.getRevert(sessionId, 0)?.status, 'cancelled');
    const cancelled = h.store.readAll(sessionId).find((event) => event.type === 'revert/cancelled') as any;
    assert.equal(cancelled.data.targetSeq, 0);
    assert.deepEqual(foldRevertRanges(h.store.readAll(sessionId)), []);
    const visible = projectConversationEvents(h.store.readAll(sessionId));
    assert.ok(visible.some((event) => event.type === 'user/message'));

    const again = await requestJson(h.url, 'POST', `/sessions/${sessionId}/revert/cancel`, {});
    assert.equal(again.status, 409);
    assert.equal(again.body.error.code, 'NO_STAGED_REVERT');
  } finally {
    await h.close();
  }
});

test('revert validates targets, snapshots, and explicit path restrictions', async () => {
  const h = await startHarness();
  const emptySession = 'ses_empty' as SessionId;
  const noSnapshotSession = 'ses_nosnap' as SessionId;
  const explicitSession = 'ses_explicit' as SessionId;
  try {
    await requestJson(h.url, 'POST', '/sessions', { sessionId: emptySession, workspaceRoots: [h.root] });
    const noTarget = await requestJson(h.url, 'POST', `/sessions/${emptySession}/revert/stage`, {});
    assert.equal(noTarget.status, 409);
    assert.equal(noTarget.body.error.code, 'NO_REVERT_TARGET');

    await requestJson(h.url, 'POST', '/sessions', { sessionId: noSnapshotSession, workspaceRoots: [h.root] });
    h.store.append(noSnapshotSession, [{ type: 'turn/start', data: { turn: 1 } }, userMessage('hello')]);
    const noSnapshot = await requestJson(h.url, 'POST', `/sessions/${noSnapshotSession}/revert/stage`, {});
    assert.equal(noSnapshot.status, 409);
    assert.equal(noSnapshot.body.error.code, 'NO_SNAPSHOT');

    writeFileSync(join(h.root, 'a.txt'), 'v1');
    writeFileSync(join(h.root, 'keep.txt'), 'keep');
    await requestJson(h.url, 'POST', '/sessions', { sessionId: explicitSession, workspaceRoots: [h.root] });
    h.store.append(explicitSession, [{ type: 'turn/start', data: { turn: 1 } }, userMessage('edit both')]);
    h.snapshots.createSnapshot(explicitSession, { turn: 1, step: 1, phase: 'pre' });
    writeFileSync(join(h.root, 'a.txt'), 'v2');
    writeFileSync(join(h.root, 'b.txt'), 'new');
    h.snapshots.createSnapshot(explicitSession, { turn: 1, step: 1, phase: 'post' });

    const explicit = await requestJson(h.url, 'POST', `/sessions/${explicitSession}/revert/stage`, {
      paths: ['a.txt'],
    });
    assert.equal(explicit.status, 200);
    assert.deepEqual(explicit.body.staged.touchedPaths, ['a.txt']);
    assert.equal(readFileSync(join(h.root, 'a.txt'), 'utf8'), 'v1');
    assert.equal(readFileSync(join(h.root, 'b.txt'), 'utf8'), 'new', 'unlisted path is not restored');

    const badTarget = await requestJson(h.url, 'POST', `/sessions/${explicitSession}/revert/commit`, {
      targetSeq: 99,
    });
    assert.equal(badTarget.status, 400);
    assert.equal(badTarget.body.error.code, 'INVALID_TARGET_SEQ');

    const committed = await requestJson(h.url, 'POST', `/sessions/${explicitSession}/revert/commit`, {});
    assert.equal(committed.status, 200);
    assert.equal(committed.body.committed.targetSeq, 0);
    assert.equal(h.store.getRevert(explicitSession, 0)?.status, 'committed');
    const badCommit = await requestJson(h.url, 'POST', `/sessions/${explicitSession}/revert/commit`, {});
    assert.equal(badCommit.status, 409);
    assert.equal(badCommit.body.error.code, 'NO_STAGED_REVERT');
  } finally {
    await h.close();
  }
});

test('TS revert projection matches kernel/revert.blood conversation event set and open interval', async () => {
  const { readFileSync } = await import('node:fs');
  const { join } = await import('node:path');
  const { isConversationEventType, isHiddenByRevert } = await import('../../protocol/src/revert.ts');

  const bloodSrc = readFileSync(join(import.meta.dirname, '../../kernel/revert.blood'), 'utf8');
  const convFn = bloodSrc.slice(bloodSrc.indexOf('pub fn is_conversation_event_type'), bloodSrc.indexOf('pub fn is_visible_after_revert'));
  const bloodTypes = [...convFn.matchAll(/event_type == "([^"]+)"/g)].map((m) => m[1]!);
  assert.equal(bloodTypes.length, 14);
  for (const eventType of bloodTypes) {
    assert.equal(isConversationEventType(eventType), true, `TS missing conversation event type ${eventType}`);
  }
  assert.equal(isConversationEventType('snapshot/created'), false);
  assert.equal(isConversationEventType('policy/set'), false);

  const ranges = [{ targetSeq: 5, committedSeq: 10 }];
  assert.equal(isHiddenByRevert(5, ranges), false);
  assert.equal(isHiddenByRevert(6, ranges), true);
  assert.equal(isHiddenByRevert(9, ranges), true);
  assert.equal(isHiddenByRevert(10, ranges), false);
});
