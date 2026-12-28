import assert from 'node:assert/strict';
import { test } from 'node:test';
import type { SessionId } from '../../protocol/src/core.ts';
import type { SessionEvent } from '../../protocol/src/events.ts';
import { EventStore, EventStoreError } from '../src/session/event-store.ts';

const S1 = 'ses_inbox_1' as SessionId;
const S2 = 'ses_inbox_2' as SessionId;

function setup(): EventStore {
  const store = new EventStore();
  store.openSession(S1, ['/work']);
  store.openSession(S2, ['/work']);
  return store;
}

test('admitInput persists input/admitted before acknowledgement and lists rows', () => {
  const store = setup();
  const steer = store.admitInput(S1, {
    delivery: 'steer',
    idempotencyKey: 'k-steer',
    content: { text: 'look at the test' },
    time: 100,
  });
  const queue = store.admitInput(S1, {
    delivery: 'queue',
    idempotencyKey: 'k-queue',
    content: { text: 'later task' },
    time: 101,
  });
  assert.equal(steer.duplicate, false);
  assert.equal(queue.duplicate, false);
  assert.equal(steer.input.status, 'admitted');
  assert.equal(steer.input.admittedSeq, 0);
  assert.equal(queue.input.admittedSeq, 1);
  assert.deepEqual(steer.input.content, { text: 'look at the test' });

  const events = store.readAll(S1);
  assert.deepEqual(events.map((event) => event.type), ['input/admitted', 'input/admitted']);
  const first = events[0] as Extract<SessionEvent, { type: 'input/admitted' }>;
  assert.equal(first.data.inputId, steer.input.inputId);
  assert.equal(first.data.delivery, 'steer');
  assert.equal(first.data.idempotencyKey, 'k-steer');

  const admitted = store.listInputs(S1, 'admitted');
  assert.deepEqual(
    admitted.map((row) => row.inputId),
    [steer.input.inputId, queue.input.inputId],
  );
  assert.equal(store.listInputs(S1, 'promoted').length, 0);
  store.close();
});

test('idempotencyKey deduplicates admission per session without extra events', () => {
  const store = setup();
  const first = store.admitInput(S1, {
    delivery: 'steer',
    idempotencyKey: 'same-key',
    content: { text: 'once' },
  });
  const second = store.admitInput(S1, {
    delivery: 'queue',
    idempotencyKey: 'same-key',
    content: { text: 'ignored' },
  });
  assert.equal(second.duplicate, true);
  assert.equal(second.input.inputId, first.input.inputId);
  assert.equal(second.input.delivery, 'steer');
  assert.equal(store.readAll(S1).length, 1);

  const otherSession = store.admitInput(S2, {
    delivery: 'queue',
    idempotencyKey: 'same-key',
    content: { text: 'other session' },
  });
  assert.equal(otherSession.duplicate, false);
  assert.notEqual(otherSession.input.inputId, first.input.inputId);
  assert.equal(store.readAll(S2).length, 1);

  const generated = store.admitInput(S1, { delivery: 'steer', content: { text: 'auto key' } });
  assert.match(generated.input.idempotencyKey, /^idem_/);
  assert.equal(generated.duplicate, false);
  store.close();
});

test('step boundary promotes steer inputs FIFO and ignores queue inputs', () => {
  const store = setup();
  const q1 = store.admitInput(S1, { delivery: 'queue', idempotencyKey: 'q1', content: { text: 'q1' }, time: 1 });
  const s1 = store.admitInput(S1, { delivery: 'steer', idempotencyKey: 's1', content: { text: 's1' }, time: 2 });
  const q2 = store.admitInput(S1, { delivery: 'queue', idempotencyKey: 'q2', content: { text: 'q2' }, time: 3 });
  const s2 = store.admitInput(S1, { delivery: 'steer', idempotencyKey: 's2', content: { text: 's2' }, time: 4 });

  const first = store.claimInput(S1, 'step');
  assert.ok(first !== null);
  assert.equal(first.input.inputId, s1.input.inputId);
  assert.equal(first.input.status, 'promoted');
  assert.equal(first.input.promotedSeq, first.eventSeq);

  const events = store.readAll(S1);
  const promotedEvent = events.find((event) => event.seq === first.eventSeq) as Extract<
    SessionEvent,
    { type: 'user/message' }
  >;
  assert.equal(promotedEvent.type, 'user/message');
  assert.equal(promotedEvent.surfaceOp, 'append');
  assert.deepEqual(promotedEvent.sourceEventSeqs, [s1.input.admittedSeq]);
  assert.deepEqual(promotedEvent.data.content, [{ type: 'text', text: 's1' }]);
  assert.equal(promotedEvent.data.source.kind, 'steer');
  assert.equal(promotedEvent.data.inputId, s1.input.inputId);

  const second = store.claimInput(S1, 'step');
  assert.equal(second?.input.inputId, s2.input.inputId);
  assert.equal(store.claimInput(S1, 'step'), null);

  const leftover = store.listInputs(S1, 'admitted').map((row) => row.inputId);
  assert.deepEqual(leftover, [q1.input.inputId, q2.input.inputId]);

  const idle1 = store.claimInput(S1, 'idle');
  assert.equal(idle1?.input.inputId, q1.input.inputId);
  assert.equal(idle1?.input.promotedSeq, idle1?.eventSeq);
  const idle2 = store.claimInput(S1, 'idle');
  assert.equal(idle2?.input.inputId, q2.input.inputId);
  assert.equal(store.claimInput(S1, 'idle'), null);

  const idleEvent = store.readAll(S1).find((event) => event.seq === idle1?.eventSeq) as Extract<
    SessionEvent,
    { type: 'user/message' }
  >;
  assert.equal(idleEvent.data.source.kind, 'queue');
  store.close();
});

test('idle boundary delivers steers before queue inputs', () => {
  const store = setup();
  const queue = store.admitInput(S1, { delivery: 'queue', idempotencyKey: 'q', content: { text: 'q' }, time: 1 });
  const steer = store.admitInput(S1, { delivery: 'steer', idempotencyKey: 's', content: { text: 's' }, time: 2 });
  const first = store.claimInput(S1, 'idle');
  assert.equal(first?.input.inputId, steer.input.inputId);
  const second = store.claimInput(S1, 'idle');
  assert.equal(second?.input.inputId, queue.input.inputId);
  assert.equal(store.claimInput(S1, 'idle'), null);
  store.close();
});

test('cancelInput only cancels admitted inputs and appends input/cancelled', () => {
  const store = setup();
  const steer = store.admitInput(S1, { delivery: 'steer', idempotencyKey: 's', content: { text: 's' }, time: 1 });
  const queue = store.admitInput(S1, { delivery: 'queue', idempotencyKey: 'q', content: { text: 'q' }, time: 2 });

  assert.equal(store.cancelInput(S1, queue.input.inputId, 'user cancelled'), true);
  assert.equal(store.cancelInput(S1, queue.input.inputId), false);
  const cancelled = store.getInput(S1, queue.input.inputId);
  assert.equal(cancelled?.status, 'cancelled');
  assert.equal(cancelled?.reason, 'user cancelled');
  const cancelEvent = store.readAll(S1).at(-1) as Extract<SessionEvent, { type: 'input/cancelled' }>;
  assert.equal(cancelEvent.type, 'input/cancelled');
  assert.equal(cancelEvent.data.inputId, queue.input.inputId);
  assert.equal(cancelEvent.data.reason, 'user cancelled');

  const claimed = store.claimInput(S1, 'step');
  assert.equal(claimed?.input.inputId, steer.input.inputId);
  assert.equal(store.cancelInput(S1, steer.input.inputId), false, 'promoted input cannot be cancelled');
  assert.equal(store.claimInput(S1, 'idle'), null, 'cancelled queue input is never delivered');
  store.close();
});

test('inbox rejects invalid input and unknown sessions', () => {
  const store = setup();
  assert.throws(
    () => store.admitInput(S1, { delivery: 'later' as never, content: {} }),
    /invalid delivery/,
  );
  assert.throws(
    () => store.admitInput(S1, { delivery: 'steer', kind: 'bogus' as never, content: {} }),
    /invalid input kind/,
  );
  assert.throws(
    () => store.admitInput(S1, { delivery: 'steer', idempotencyKey: '', content: {} }),
    /idempotencyKey/,
  );
  const cyclic: Record<string, unknown> = {};
  cyclic['self'] = cyclic;
  assert.throws(
    () => store.admitInput(S1, { delivery: 'steer', content: cyclic }),
    /JSON-serializable/,
  );
  assert.throws(() => store.admitInput('ses_missing' as SessionId, { delivery: 'steer', content: {} }), EventStoreError);
  assert.throws(() => store.claimInput('ses_missing' as SessionId, 'step'), EventStoreError);
  assert.equal(store.readAll(S1).length, 0, 'failed admissions must not append events');
  store.close();
});

test('onEvent observers receive admitted, promoted and cancelled events; unsubscribe works', () => {
  const store = setup();
  const seen: string[] = [];
  const unsubscribe = store.onEvent((sessionId, event) => {
    if (sessionId === S1) seen.push(`${event.type}:${event.seq}`);
  });
  const admitted = store.admitInput(S1, { delivery: 'steer', idempotencyKey: 'evt', content: { text: 'hi' } });
  store.claimInput(S1, 'step');
  const second = store.admitInput(S1, { delivery: 'queue', idempotencyKey: 'evt2', content: { text: 'bye' } });
  store.cancelInput(S1, second.input.inputId);
  unsubscribe();
  store.admitInput(S1, { delivery: 'steer', idempotencyKey: 'evt3', content: { text: 'after' } });
  assert.equal(admitted.input.inputId.startsWith('inp_'), true);
  assert.deepEqual(seen.slice(0, 4), [
    'input/admitted:0',
    'user/message:1',
    'input/admitted:2',
    'input/cancelled:3',
  ]);
  assert.equal(seen.length, 4);
  store.close();
});
