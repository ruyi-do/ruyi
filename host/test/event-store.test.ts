import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { test } from 'node:test';
import type { EventInput, SessionEvent, SessionEventType } from '../../protocol/src/events.ts';
import type { SessionId } from '../../protocol/src/core.ts';
import { EventStore, EventStoreError } from '../src/session/event-store.ts';

const S1 = 'ses_1' as SessionId;
const S2 = 'ses_2' as SessionId;

const userMessage = (text: string): EventInput => ({
  type: 'user/message',
  data: { content: [{ type: 'text', text }], source: { kind: 'user' } },
  surfaceOp: 'append',
});

test('append assigns contiguous seq numbers and readAll reconstructs events', () => {
  const store = new EventStore();
  store.openSession(S1, ['/work']);
  const seqs = store.append(S1, [
    { type: 'turn/start', data: { turn: 1 }, time: 100 },
    userMessage('hello'),
  ]);
  assert.deepEqual(seqs, [0, 1]);
  assert.equal(store.nextSeq(S1), 2);
  const events = store.readAll(S1);
  assert.equal(events.length, 2);
  assert.deepEqual(events[0], { seq: 0, time: 100, type: 'turn/start', data: { turn: 1 } });
  const second = events[1] as Extract<SessionEvent, { type: 'user/message' }>;
  assert.equal(second.seq, 1);
  assert.equal(second.surfaceOp, 'append');
  assert.deepEqual(second.data.content, [{ type: 'text', text: 'hello' }]);
  store.close();
});

test('sessions are isolated and unknown sessions are rejected', () => {
  const store = new EventStore();
  store.openSession(S1, ['/work']);
  store.openSession(S2, ['/other']);
  store.append(S1, [{ type: 'turn/start', data: { turn: 1 } }]);
  store.append(S2, [{ type: 'turn/start', data: { turn: 9 } }]);
  const first = store.readAll(S1)[0] as Extract<SessionEvent, { type: 'turn/start' }>;
  const second = store.readAll(S2)[0] as Extract<SessionEvent, { type: 'turn/start' }>;
  assert.equal(first.data.turn, 1);
  assert.equal(second.data.turn, 9);
  assert.throws(
    () => store.append('ses_missing' as SessionId, [{ type: 'turn/start', data: { turn: 1 } }]),
    EventStoreError,
  );
  store.close();
});

test('invalid surface metadata rejects the whole batch without advancing seq', () => {
  const store = new EventStore();
  store.openSession(S1, ['/work']);
  assert.throws(
    () =>
      store.append(S1, [
        { type: 'turn/start', data: { turn: 1 } },
        {
          type: 'user/message',
          data: { content: [], source: { kind: 'user' } },
        } as unknown as EventInput,
      ]),
    /requires surfaceOp/,
  );
  assert.equal(store.readAll(S1).length, 0);
  assert.equal(store.nextSeq(S1), 0);

  assert.throws(
    () =>
      store.append(S1, [
        {
          type: 'turn/start',
          data: { turn: 1 },
          surfaceOp: 'append',
        } as unknown as EventInput,
      ]),
    /must not carry surface metadata/,
  );
  assert.equal(store.readAll(S1).length, 0);
  store.close();
});

test('surface events store replace ops and sourceEventSeqs', () => {
  const store = new EventStore();
  store.openSession(S1, ['/work']);
  store.append(S1, [userMessage('a'), userMessage('b')]);
  const seqs = store.append(S1, [
    {
      type: 'compaction/summary',
      data: { summary: 'sum', replacedSeqs: [0, 1], sourceEventSeqs: [0, 1], strategy: 'mechanical' },
      surfaceOp: { op: 'replace', startSeq: 0, endSeq: 1 },
      sourceEventSeqs: [0, 1],
    },
  ]);
  assert.deepEqual(seqs, [2]);
  const last = store.readAll(S1)[2] as Extract<SessionEvent, { type: 'compaction/summary' }>;
  assert.deepEqual(last.surfaceOp, { op: 'replace', startSeq: 0, endSeq: 1 });
  assert.deepEqual(last.sourceEventSeqs, [0, 1]);
  store.close();
});

test('only INSERT is possible on event rows; persisted events survive reopen', () => {
  const dir = mkdtempSync(join(tmpdir(), 'ruyi-event-store-'));
  const path = join(dir, 'ruyi.sqlite');
  try {
    const store = new EventStore(path);
    store.openSession(S1, ['/work']);
    store.append(S1, [{ type: 'turn/start', data: { turn: 1 }, time: 5 }, userMessage('persist')]);
    store.close();

    const reopened = new EventStore(path);
    assert.equal(reopened.readAll(S1).length, 2);
    reopened.close();

    const raw = new DatabaseSync(path);
    assert.throws(
      () => raw.exec(`UPDATE event SET type = 'turn/end' WHERE session_id = '${S1}'`),
      /append-only/,
    );
    assert.throws(() => raw.exec(`DELETE FROM event WHERE session_id = '${S1}'`), /append-only/);
    raw.close();
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test('boundary, surface and log-only events round-trip with types preserved', () => {
  const store = new EventStore();
  store.openSession(S1, ['/work']);
  const seqs = store.append(S1, [
    { type: 'turn/start', data: { turn: 1 } },
    userMessage('x'),
    { type: 'tool/call', data: { turn: 1, step: 1, callId: 'c1' as never, name: 'read', argumentsRaw: '{}' } },
  ]);
  assert.deepEqual(seqs, [0, 1, 2]);
  const types: SessionEventType[] = store.readAll(S1).map((event) => event.type);
  assert.deepEqual(types, ['turn/start', 'user/message', 'tool/call']);
  store.close();
});
