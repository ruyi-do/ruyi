import type { SessionId } from '../../../protocol/src/core.ts';
import type { EventInput } from '../../../protocol/src/events.ts';
import { foldRevertRanges, projectConversationEvents } from '../../../protocol/src/revert.ts';
import type { RevertRange } from '../../../protocol/src/revert.ts';
import type { ShadowGitSnapshots, ShadowSnapshotRecord } from '../snapshot/shadow-git.ts';
import type { EventStore } from './event-store.ts';

export class RevertError extends Error {
  readonly status: number;
  readonly code: string;

  constructor(status: number, code: string, message: string) {
    super(message);
    this.name = 'RevertError';
    this.status = status;
    this.code = code;
  }
}

export interface StagedRevertState {
  targetSeq: number;
  snapshotId: string;
  stagedSeq: number;
}

export interface RevertState {
  staged: StagedRevertState | null;
  ranges: RevertRange[];
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

export function foldRevertState(events: readonly { seq: number; type: string; data?: unknown }[]): RevertState {
  const stagedByTarget = new Map<number, StagedRevertState>();
  const ranges = foldRevertRanges(events);
  for (const event of events) {
    if (!isRecord(event.data)) continue;
    const targetSeq = event.data['targetSeq'];
    if (typeof targetSeq !== 'number' || !Number.isInteger(targetSeq)) continue;
    if (event.type === 'revert/staged') {
      const snapshotId = event.data['snapshotId'];
      if (typeof snapshotId !== 'string') continue;
      stagedByTarget.set(targetSeq, { targetSeq, snapshotId, stagedSeq: event.seq });
    } else if (event.type === 'revert/committed' || event.type === 'revert/cancelled') {
      stagedByTarget.delete(targetSeq);
    }
  }
  const staged = [...stagedByTarget.values()].sort((a, b) => b.stagedSeq - a.stagedSeq)[0] ?? null;
  return { staged, ranges };
}

function fsWritePathsAfter(events: readonly { seq: number; type: string; data?: unknown }[], targetSeq: number): string[] {
  const paths = new Set<string>();
  for (const event of events) {
    if (event.seq <= targetSeq || event.type !== 'effect/intent' || !isRecord(event.data)) continue;
    if (event.data['kind'] !== 'FsWrite') continue;
    const recovery = isRecord(event.data['recovery']) ? event.data['recovery'] : undefined;
    const files = recovery?.['files'];
    if (Array.isArray(files)) {
      for (const file of files) {
        if (isRecord(file) && typeof file['path'] === 'string') paths.add(file['path']);
      }
    }
    const capability = isRecord(event.data['capability']) ? event.data['capability'] : undefined;
    const resources = capability?.['resources'];
    if (Array.isArray(resources)) {
      for (const resource of resources) {
        if (typeof resource === 'string' && resource.length > 0) paths.add(resource);
      }
    }
  }
  return [...paths];
}

function toRelativePath(workspaceRoot: string, rawPath: string): string | undefined {
  const root = workspaceRoot.endsWith('/') ? workspaceRoot : `${workspaceRoot}/`;
  if (rawPath.startsWith(root)) return rawPath.slice(root.length);
  if (rawPath.startsWith('/')) return undefined;
  return rawPath;
}

function workspaceRootOf(store: EventStore, sessionId: SessionId): string {
  const session = store.getSession(sessionId);
  const root = session?.workspaceRoots[0];
  if (root === undefined) throw new RevertError(404, 'SESSION_NOT_FOUND', `unknown session: ${sessionId}`);
  return root;
}

function mergeTouchedPaths(
  store: EventStore,
  snapshots: ShadowGitSnapshots,
  sessionId: SessionId,
  events: readonly { seq: number; type: string; data?: unknown }[],
  targetSeq: number,
  fromOid: string,
  toOid: string | undefined,
  explicitPaths: unknown,
): string[] {
  if (explicitPaths !== undefined) {
    if (!Array.isArray(explicitPaths) || !explicitPaths.every((item) => typeof item === 'string' && item.length > 0)) {
      throw new RevertError(400, 'INVALID_PATHS', 'paths must be an array of non-empty strings');
    }
    return [...new Set(explicitPaths as string[])];
  }
  const root = workspaceRootOf(store, sessionId);
  const touched = new Set<string>();
  if (toOid !== undefined) {
    if (toOid !== fromOid) {
      for (const rel of snapshots.diffPaths(sessionId, fromOid, toOid)) touched.add(rel);
    }
  } else {
    for (const abs of fsWritePathsAfter(events, targetSeq)) {
      const rel = toRelativePath(root, abs);
      if (rel !== undefined) touched.add(rel);
    }
  }
  return [...touched].sort();
}

function lastTurnAndStep(events: readonly { type: string; data?: unknown }[], snapshots: ShadowSnapshotRecord[]): { turn: number; step: number } {
  let turn = 0;
  let step = 1;
  for (const event of events) {
    if (event.type === 'turn/start' && isRecord(event.data) && typeof event.data['turn'] === 'number') {
      turn = event.data['turn'];
    }
    if (event.type === 'step/start' && isRecord(event.data) && typeof event.data['step'] === 'number') {
      step = event.data['step'];
    }
  }
  const latest = snapshots.at(-1);
  if (latest !== undefined) {
    turn = Math.max(turn, latest.turn);
    step = Math.max(step, latest.step);
  }
  return { turn, step };
}

function selectTargetSnapshot(
  snapshots: ShadowGitSnapshots,
  sessionId: SessionId,
  events: readonly { seq: number; type: string; data?: unknown }[],
  targetSeq: number,
  explicitSnapshotId: unknown,
): ShadowSnapshotRecord {
  if (explicitSnapshotId !== undefined) {
    if (typeof explicitSnapshotId !== 'string' || explicitSnapshotId.length === 0) {
      throw new RevertError(400, 'INVALID_SNAPSHOT_ID', 'snapshotId must be a non-empty string');
    }
    const record = snapshots.getSnapshot(sessionId, explicitSnapshotId);
    if (record === undefined) throw new RevertError(404, 'SNAPSHOT_NOT_FOUND', `unknown snapshot: ${explicitSnapshotId}`);
    return record;
  }
  const list = snapshots.listSnapshotEvents(sessionId);
  const firstPreInRange = list.find((item) => (item.seq ?? -1) > targetSeq && item.phase === 'pre');
  if (firstPreInRange !== undefined) return firstPreInRange;
  const latestPreBefore = [...list].reverse().find((item) => (item.seq ?? -1) <= targetSeq && item.phase === 'pre');
  if (latestPreBefore !== undefined) return latestPreBefore;
  const latestBefore = [...list].reverse().find((item) => (item.seq ?? -1) <= targetSeq);
  if (latestBefore !== undefined) return latestBefore;
  const earliestAny = list[0];
  if (earliestAny !== undefined) return earliestAny;
  void events;
  throw new RevertError(409, 'NO_SNAPSHOT', 'no snapshot is available for revert');
}

export interface StageRevertResult {
  ok: true;
  staged: {
    targetSeq: number;
    snapshotId: string;
    stagedSeq: number;
    redoSnapshotId?: string;
    touchedPaths: string[];
    restored: string[];
    deleted: string[];
    warning: string;
  };
}

export function stageRevert(options: {
  store: EventStore;
  snapshots: ShadowGitSnapshots;
  sessionId: SessionId;
  targetSeq?: unknown;
  snapshotId?: unknown;
  paths?: unknown;
}): StageRevertResult {
  const { store, snapshots, sessionId } = options;
  const events = store.readAll(sessionId);
  if (store.getSession(sessionId) === undefined) {
    throw new RevertError(404, 'SESSION_NOT_FOUND', `unknown session: ${sessionId}`);
  }
  const state = foldRevertState(events);
  if (state.staged !== null) {
    throw new RevertError(409, 'REVERT_ALREADY_STAGED', `revert already staged at targetSeq ${state.staged.targetSeq}`);
  }
  const lastSeq = events.at(-1)?.seq ?? -1;
  let targetSeq: number;
  if (options.targetSeq !== undefined) {
    if (typeof options.targetSeq !== 'number' || !Number.isInteger(options.targetSeq) || options.targetSeq < -1 || options.targetSeq > lastSeq) {
      throw new RevertError(400, 'INVALID_TARGET_SEQ', `targetSeq must be an integer in -1..${lastSeq}`);
    }
    targetSeq = options.targetSeq;
  } else {
    const visible = projectConversationEvents(events);
    const lastUser = [...visible].reverse().find((event) => event.type === 'user/message');
    if (lastUser === undefined) throw new RevertError(409, 'NO_REVERT_TARGET', 'no user message to revert');
    targetSeq = lastUser.seq - 1;
  }
  const target = selectTargetSnapshot(snapshots, sessionId, events, targetSeq, options.snapshotId);

  // Capture the current workspace state for redo (best-effort; redo fails cleanly if impossible).
  const { turn, step } = lastTurnAndStep(events, snapshots.listSnapshotEvents(sessionId));
  const redoCapture = snapshots.createSnapshot(sessionId, { turn, step, phase: 'post' });
  const redoOid = redoCapture.ok ? redoCapture.repoOid : undefined;
  const afterCapture = store.readAll(sessionId);
  const touchedPaths = mergeTouchedPaths(
    store,
    snapshots,
    sessionId,
    afterCapture,
    targetSeq,
    target.repoOid,
    redoOid,
    options.paths,
  );
  const restoredOutcome = snapshots.restorePaths(sessionId, target.repoOid, touchedPaths);
  if (!restoredOutcome.ok) {
    throw new RevertError(500, restoredOutcome.error?.code ?? 'RESTORE_FAILED', restoredOutcome.error?.message ?? 'restore failed');
  }
  const stagedSeqs = store.append(sessionId, [
    {
      type: 'revert/staged',
      data: { targetSeq, snapshotId: target.snapshotId as never },
    },
  ]);
  store.upsertRevert(sessionId, targetSeq, target.snapshotId, 'staged');
  return {
    ok: true,
    staged: {
      targetSeq,
      snapshotId: target.snapshotId,
      stagedSeq: stagedSeqs[0] as number,
      ...(redoCapture.ok && redoCapture.snapshotId !== undefined ? { redoSnapshotId: redoCapture.snapshotId } : {}),
      touchedPaths,
      restored: restoredOutcome.restored,
      deleted: restoredOutcome.deleted,
      warning:
        'Only workspace file paths are restored; ShellExec, NetFetch, background jobs and other external side effects cannot be rolled back.',
    },
  };
}

export interface CommitRevertResult {
  ok: true;
  committed: { targetSeq: number; snapshotId: string; committedSeq: number };
}

export function commitRevert(options: {
  store: EventStore;
  sessionId: SessionId;
  targetSeq?: unknown;
}): CommitRevertResult {
  const { store, sessionId } = options;
  const events = store.readAll(sessionId);
  const state = foldRevertState(events);
  if (state.staged === null) throw new RevertError(409, 'NO_STAGED_REVERT', 'no staged revert to commit');
  if (options.targetSeq !== undefined) {
    if (typeof options.targetSeq !== 'number' || !Number.isInteger(options.targetSeq) || options.targetSeq !== state.staged.targetSeq) {
      throw new RevertError(400, 'INVALID_TARGET_SEQ', 'targetSeq does not match the staged revert');
    }
  }
  const staged = state.staged;
  const seqs = store.append(sessionId, [
    {
      type: 'revert/committed',
      data: { targetSeq: staged.targetSeq, snapshotId: staged.snapshotId as never },
    },
  ]);
  store.upsertRevert(sessionId, staged.targetSeq, staged.snapshotId, 'committed');
  return {
    ok: true,
    committed: { targetSeq: staged.targetSeq, snapshotId: staged.snapshotId, committedSeq: seqs[0] as number },
  };
}

export interface CancelRevertResult {
  ok: true;
  cancelled: {
    targetSeq: number;
    snapshotId: string;
    cancelledSeq: number;
    restored: string[];
    deleted: string[];
  };
}

export function cancelRevert(options: {
  store: EventStore;
  snapshots: ShadowGitSnapshots;
  sessionId: SessionId;
  targetSeq?: unknown;
}): CancelRevertResult {
  const { store, snapshots, sessionId } = options;
  const events = store.readAll(sessionId);
  const state = foldRevertState(events);
  if (state.staged === null) throw new RevertError(409, 'NO_STAGED_REVERT', 'no staged revert to cancel');
  const staged = state.staged;
  if (options.targetSeq !== undefined) {
    if (typeof options.targetSeq !== 'number' || !Number.isInteger(options.targetSeq) || options.targetSeq !== staged.targetSeq) {
      throw new RevertError(400, 'INVALID_TARGET_SEQ', 'targetSeq does not match the staged revert');
    }
  }
  const target = snapshots.getSnapshot(sessionId, staged.snapshotId);
  if (target === undefined) throw new RevertError(409, 'NO_SNAPSHOT', `snapshot ${staged.snapshotId} is missing`);
  const snapshotsList = snapshots.listSnapshotEvents(sessionId);
  const redo = [...snapshotsList]
    .reverse()
    .find(
      (item) =>
        (item.seq ?? -1) > staged.targetSeq &&
        (item.seq ?? -1) < staged.stagedSeq &&
        item.snapshotId !== staged.snapshotId,
    );
  if (redo === undefined) throw new RevertError(409, 'NO_REDO_SNAPSHOT', 'no redo snapshot is available');
  const touchedPaths = mergeTouchedPaths(
    store,
    snapshots,
    sessionId,
    events,
    staged.targetSeq,
    target.repoOid,
    redo.repoOid,
    undefined,
  );
  const outcome = snapshots.restorePaths(sessionId, redo.repoOid, touchedPaths);
  if (!outcome.ok) {
    throw new RevertError(500, outcome.error?.code ?? 'RESTORE_FAILED', outcome.error?.message ?? 'redo restore failed');
  }
  const seqs = store.append(sessionId, [
    { type: 'revert/cancelled', data: { targetSeq: staged.targetSeq } },
  ]);
  store.upsertRevert(sessionId, staged.targetSeq, staged.snapshotId, 'cancelled');
  return {
    ok: true,
    cancelled: {
      targetSeq: staged.targetSeq,
      snapshotId: staged.snapshotId,
      cancelledSeq: seqs[0] as number,
      restored: outcome.restored,
      deleted: outcome.deleted,
    },
  };
}
