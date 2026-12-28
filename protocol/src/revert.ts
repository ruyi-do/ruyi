/**
 * Revert projection semantics (§5.7). The event log is never rewritten:
 * `revert/staged` and `revert/cancelled` only restore workspace files;
 * `revert/committed {targetSeq, snapshotId}` records that conversation events
 * with `targetSeq < seq < committedSeq` are hidden from the model/human
 * projection. Events appended after the commit (a new prompt/assistant reply)
 * are visible again.
 */
export interface RevertRange {
  targetSeq: number;
  committedSeq: number;
}

export interface RevertEventLike {
  seq: number;
  type: string;
  data?: unknown;
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

export function foldRevertRanges(events: readonly RevertEventLike[]): RevertRange[] {
  const staged = new Set<number>();
  const ranges: RevertRange[] = [];
  for (const event of events) {
    if (!isRecord(event.data)) continue;
    const targetSeq = event.data['targetSeq'];
    if (typeof targetSeq !== 'number' || !Number.isInteger(targetSeq)) continue;
    if (event.type === 'revert/staged') {
      staged.add(targetSeq);
    } else if (event.type === 'revert/committed') {
      staged.delete(targetSeq);
      ranges.push({ targetSeq, committedSeq: event.seq });
    } else if (event.type === 'revert/cancelled') {
      staged.delete(targetSeq);
    }
  }
  return ranges;
}

export function isHiddenByRevert(seq: number, ranges: readonly RevertRange[]): boolean {
  return ranges.some((range) => seq > range.targetSeq && seq < range.committedSeq);
}

const CONVERSATION_EVENT_TYPES: ReadonlySet<string> = new Set([
  'turn/start',
  'turn/end',
  'step/start',
  'step/end',
  'system/message',
  'user/message',
  'assistant/message',
  'assistant/attempt',
  'tool/call',
  'tool/result',
  'compaction/summary',
  'request/header',
  'request/context',
  'request/dispatch',
]);

export function isConversationEventType(type: string): boolean {
  return CONVERSATION_EVENT_TYPES.has(type);
}

/** Conversation events visible in the model/human projection after reverts. */
export function projectConversationEvents<T extends RevertEventLike & { type: string }>(events: readonly T[]): T[] {
  const ranges = foldRevertRanges(events);
  return events.filter((event) => !(isConversationEventType(event.type) && isHiddenByRevert(event.seq, ranges)));
}
