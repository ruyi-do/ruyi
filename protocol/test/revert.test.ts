import assert from 'node:assert/strict';
import { test } from 'node:test';
import { foldRevertRanges, isHiddenByRevert, projectConversationEvents } from '../src/revert.ts';

const events = [
  { seq: 0, type: 'turn/start', data: { turn: 1 } },
  { seq: 1, type: 'user/message', data: { content: [{ type: 'text', text: 'first' }] } },
  { seq: 2, type: 'snapshot/created', data: { snapshotId: 'snap_pre' } },
  { seq: 3, type: 'assistant/message', data: { message: { content: [{ type: 'text', text: 'reply' }] } } },
  { seq: 4, type: 'revert/staged', data: { targetSeq: 0, snapshotId: 'snap_pre' } },
  { seq: 5, type: 'revert/committed', data: { targetSeq: 0, snapshotId: 'snap_pre' } },
  { seq: 6, type: 'user/message', data: { content: [{ type: 'text', text: 'second' }] } },
  { seq: 7, type: 'assistant/message', data: { message: { content: [{ type: 'text', text: 'second reply' }] } } },
];

test('committed revert hides conversation events in (targetSeq, committedSeq) only', () => {
  const ranges = foldRevertRanges(events);
  assert.deepEqual(ranges, [{ targetSeq: 0, committedSeq: 5 }]);
  assert.equal(isHiddenByRevert(0, ranges), false, 'targetSeq boundary stays visible');
  assert.equal(isHiddenByRevert(1, ranges), true);
  assert.equal(isHiddenByRevert(3, ranges), true);
  assert.equal(isHiddenByRevert(5, ranges), false, 'commit event itself visible');
  assert.equal(isHiddenByRevert(6, ranges), false, 'events after commit are visible again');

  const visible = projectConversationEvents(events);
  const visibleSeqs = visible.map((event) => event.seq);
  assert.deepEqual(visibleSeqs, [0, 2, 4, 5, 6, 7]);
  assert.ok(visible.some((event) => event.type === 'snapshot/created'), 'audit snapshot events remain visible');
  assert.equal(visible.some((event) => event.type === 'user/message' && event.seq === 1), false);
});

test('staged or cancelled reverts do not hide conversation events', () => {
  const stagedOnly = events.slice(0, 5);
  assert.deepEqual(foldRevertRanges(stagedOnly), []);
  const cancelled = [
    ...events.slice(0, 5),
    { seq: 5, type: 'revert/cancelled', data: { targetSeq: 0 } },
    { seq: 6, type: 'user/message' },
  ];
  assert.deepEqual(foldRevertRanges(cancelled), []);
  assert.equal(projectConversationEvents(cancelled).filter((event) => event.type === 'user/message').length, 2);
});
