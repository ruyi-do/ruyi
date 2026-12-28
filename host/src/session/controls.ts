import type { SessionId } from '../../../protocol/src/core.ts';
import { isSurfaceEventType } from '../../../protocol/src/events.ts';
import { buildMechanicalSummary } from '../context/compaction.ts';
import type { ShadowGitSnapshots } from '../snapshot/shadow-git.ts';
import type { EventStore, InputRecord } from './event-store.ts';
import { cancelRevert, commitRevert, RevertError, stageRevert } from './revert.ts';

export type ControlAction = 'mode.set' | 'compact' | 'revert';

export interface ControlExecutionResult {
  ok: boolean;
  action?: ControlAction;
  inputId: string;
  eventSeqs?: number[];
  result?: Record<string, unknown>;
  error?: { code: string; message: string; status: number };
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

function textFromSurfaceEvent(data: unknown): string {
  if (!isRecord(data)) return '';
  if (typeof data['summary'] === 'string') return data['summary'];
  const content = data['content'];
  if (Array.isArray(content)) {
    return content
      .map((item) => {
        if (!isRecord(item)) return '';
        if (typeof item['text'] === 'string') return item['text'];
        if (typeof item['thinking'] === 'string') return item['thinking'];
        return JSON.stringify(item);
      })
      .filter((s) => s.length > 0)
      .join('\n');
  }
  const message = data['message'];
  if (isRecord(message)) return textFromSurfaceEvent(message);
  return '';
}

function parseControlPayload(raw: unknown): { action: ControlAction; params: Record<string, unknown> } | { error: string } {
  if (!isRecord(raw)) return { error: 'control content must be an object' };
  const action = raw['action'];
  if (action !== 'mode.set' && action !== 'compact' && action !== 'revert') {
    return { error: `unsupported control action: ${String(action)}` };
  }
  const params = isRecord(raw['params']) ? raw['params'] : raw;
  return { action, params };
}

/**
 * Execute one admitted `kind: 'control'` inbox input (`mode.set`, `compact`,
 * `revert`) and mark it promoted atomically with its resulting event seq.
 * Invalid controls fail closed and cancel the input row.
 */
export function applyControlInput(
  store: EventStore,
  snapshots: ShadowGitSnapshots,
  sessionId: SessionId,
  input: InputRecord,
): ControlExecutionResult {
  const parsed = parseControlPayload(input.content);
  if ('error' in parsed) {
    store.cancelInput(sessionId, input.inputId, parsed.error);
    return {
      ok: false,
      inputId: input.inputId,
      error: { code: 'INVALID_CONTROL', message: parsed.error, status: 400 },
    };
  }
  const { action, params } = parsed;

  if (action === 'mode.set') {
    const events: Array<{ type: 'policy/set'; data: { key: 'preset' | 'approval' | 'route'; value: string } }> = [];
    if (params['preset'] !== undefined) {
      if (params['preset'] !== 'build' && params['preset'] !== 'plan') {
        const msg = 'mode.set preset must be "build" or "plan"';
        store.cancelInput(sessionId, input.inputId, msg);
        return { ok: false, action, inputId: input.inputId, error: { code: 'INVALID_PRESET', message: msg, status: 400 } };
      }
      events.push({ type: 'policy/set', data: { key: 'preset', value: params['preset'] } });
    }
    if (params['approval'] !== undefined) {
      if (params['approval'] !== 'ask' && params['approval'] !== 'never') {
        const msg = 'mode.set approval must be "ask" or "never"';
        store.cancelInput(sessionId, input.inputId, msg);
        return { ok: false, action, inputId: input.inputId, error: { code: 'INVALID_APPROVAL', message: msg, status: 400 } };
      }
      events.push({ type: 'policy/set', data: { key: 'approval', value: params['approval'] } });
    }
    if (params['route'] !== undefined) {
      if (typeof params['route'] !== 'string' || params['route'].length === 0) {
        const msg = 'mode.set route must be a non-empty string';
        store.cancelInput(sessionId, input.inputId, msg);
        return { ok: false, action, inputId: input.inputId, error: { code: 'INVALID_ROUTE', message: msg, status: 400 } };
      }
      events.push({ type: 'policy/set', data: { key: 'route', value: params['route'] } });
    }
    if (events.length === 0) {
      const msg = 'mode.set requires preset, approval, or route';
      store.cancelInput(sessionId, input.inputId, msg);
      return { ok: false, action, inputId: input.inputId, error: { code: 'INVALID_CONTROL', message: msg, status: 400 } };
    }
    const seqs = store.append(sessionId, events);
    store.promoteControlInput(sessionId, input.inputId, seqs[seqs.length - 1] as number);
    return { ok: true, action, inputId: input.inputId, eventSeqs: seqs, result: { updated: events.map((e) => e.data) } };
  }

  if (action === 'compact') {
    const allEvents = store.readAll(sessionId);
    const surfaceEvents = allEvents.filter((event) => isSurfaceEventType(event.type));
    // Never compact system header or the latest user message (preserve working set, §6.3).
    const compactable = surfaceEvents.filter((event) => event.type !== 'system/message');
    const lastUserIdx = compactable.reduce((acc, ev, idx) => (ev.type === 'user/message' ? idx : acc), -1);
    const candidates = lastUserIdx > 0 ? compactable.slice(0, lastUserIdx) : compactable.slice(0, -1);

    if (params['startSeq'] !== undefined && (typeof params['startSeq'] !== 'number' || !Number.isInteger(params['startSeq']))) {
      const msg = 'compact startSeq must be an integer';
      store.cancelInput(sessionId, input.inputId, msg);
      return { ok: false, action, inputId: input.inputId, error: { code: 'INVALID_RANGE', message: msg, status: 400 } };
    }
    if (params['endSeq'] !== undefined && (typeof params['endSeq'] !== 'number' || !Number.isInteger(params['endSeq']))) {
      const msg = 'compact endSeq must be an integer';
      store.cancelInput(sessionId, input.inputId, msg);
      return { ok: false, action, inputId: input.inputId, error: { code: 'INVALID_RANGE', message: msg, status: 400 } };
    }
    let startSeq = params['startSeq'] as number | undefined;
    let endSeq = params['endSeq'] as number | undefined;

    if (candidates.length === 0 && (startSeq === undefined || endSeq === undefined)) {
      const msg = 'no compactable surface events available';
      store.cancelInput(sessionId, input.inputId, msg);
      return { ok: false, action, inputId: input.inputId, error: { code: 'NOTHING_TO_COMPACT', message: msg, status: 409 } };
    }
    if (startSeq === undefined) startSeq = candidates[0]!.seq;
    if (endSeq === undefined) endSeq = candidates[candidates.length - 1]!.seq;
    if (startSeq < 0 || endSeq < startSeq) {
      const msg = `invalid compact range [${startSeq}, ${endSeq}]`;
      store.cancelInput(sessionId, input.inputId, msg);
      return { ok: false, action, inputId: input.inputId, error: { code: 'INVALID_RANGE', message: msg, status: 400 } };
    }
    const rangeEvents = allEvents.filter((ev) => ev.seq >= startSeq! && ev.seq <= endSeq! && isSurfaceEventType(ev.type));
    if (rangeEvents.length === 0) {
      const msg = `no surface events in compact range [${startSeq}, ${endSeq}]`;
      store.cancelInput(sessionId, input.inputId, msg);
      return { ok: false, action, inputId: input.inputId, error: { code: 'NOTHING_TO_COMPACT', message: msg, status: 409 } };
    }
    if (rangeEvents.some((ev) => ev.type === 'system/message')) {
      const msg = `compact range [${startSeq}, ${endSeq}] cannot include system/message`;
      store.cancelInput(sessionId, input.inputId, msg);
      return { ok: false, action, inputId: input.inputId, error: { code: 'INVALID_RANGE', message: msg, status: 400 } };
    }
    const replacedSeqs = rangeEvents.map((ev) => ev.seq);
    const strategy: 'model' | 'mechanical' = params['strategy'] === 'model' ? 'model' : 'mechanical';
    const summary =
      typeof params['summary'] === 'string' && params['summary'].trim().length > 0
        ? params['summary'].trim()
        : buildMechanicalSummary(rangeEvents.map((ev) => textFromSurfaceEvent(ev.data)));

    const seqs = store.append(sessionId, [
      {
        type: 'compaction/summary',
        surfaceOp: { op: 'replace', startSeq, endSeq },
        sourceEventSeqs: replacedSeqs,
        data: { summary, replacedSeqs, sourceEventSeqs: replacedSeqs, strategy },
      },
    ]);
    store.promoteControlInput(sessionId, input.inputId, seqs[0] as number);
    return {
      ok: true,
      action,
      inputId: input.inputId,
      eventSeqs: seqs,
      result: { summary, strategy, startSeq, endSeq, replacedSeqs },
    };
  }

  // revert
  const op = params['op'];
  try {
    let outcome: Record<string, unknown>;
    if (op === 'stage') {
      outcome = stageRevert({
        store,
        snapshots,
        sessionId,
        targetSeq: params['targetSeq'],
        snapshotId: params['snapshotId'],
        paths: params['paths'],
      }) as unknown as Record<string, unknown>;
    } else if (op === 'commit') {
      outcome = commitRevert({ store, sessionId, targetSeq: params['targetSeq'] }) as unknown as Record<string, unknown>;
    } else if (op === 'cancel' || op === 'redo') {
      outcome = cancelRevert({ store, snapshots, sessionId, targetSeq: params['targetSeq'] }) as unknown as Record<string, unknown>;
    } else {
      const msg = 'revert op must be stage, commit, cancel, or redo';
      store.cancelInput(sessionId, input.inputId, msg);
      return { ok: false, action, inputId: input.inputId, error: { code: 'INVALID_REVERT_OP', message: msg, status: 400 } };
    }
    const lastSeq = store.nextSeq(sessionId) - 1;
    store.promoteControlInput(sessionId, input.inputId, Math.max(0, lastSeq));
    return { ok: true, action, inputId: input.inputId, result: outcome };
  } catch (error) {
    if (error instanceof RevertError) {
      store.cancelInput(sessionId, input.inputId, error.message);
      return {
        ok: false,
        action,
        inputId: input.inputId,
        error: { code: error.code, message: error.message, status: error.status },
      };
    }
    throw error;
  }
}

/** Drain all admitted `control` inputs for a session in admission order. */
export function drainControlInputs(
  store: EventStore,
  snapshots: ShadowGitSnapshots,
  sessionId: SessionId,
): ControlExecutionResult[] {
  const pending = store.listInputs(sessionId, 'admitted').filter((item) => item.kind === 'control');
  return pending.map((input) => applyControlInput(store, snapshots, sessionId, input));
}
