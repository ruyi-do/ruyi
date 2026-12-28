import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import type { SessionId } from '../../../protocol/src/core.ts';
import type { EventInput } from '../../../protocol/src/events.ts';
import { EventStore, EventStoreError } from './event-store.ts';

export interface RecoveryOutcome {
  effectId: string;
  kind: string;
  status: 'ok' | 'not_applied' | 'unknown' | 'cancelled';
  reason?: string;
}

export interface RecoveryNotice {
  key: string;
  text: string;
  inputId?: string;
  duplicate?: boolean;
}

export interface RecoveryReport {
  sessionId: SessionId;
  recovered: boolean;
  closedTurn?: number;
  outcomes: RecoveryOutcome[];
  approvalsClosed: string[];
  jobsClosed: string[];
  notices: RecoveryNotice[];
  eventsAppended: number[];
}

export interface RecoverSessionOptions {
  now?: () => number;
  /** Injectable process-group terminator for tests; defaults to `process.kill(-pgid, 'SIGTERM')`. */
  killProcessGroup?: (pgid: number) => void;
  /** Disable the default OS kill attempt. */
  skipJobKill?: boolean;
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

function currentFileHash(path: string): string {
  try {
    return createHash('sha256').update(readFileSync(path)).digest('hex');
  } catch {
    // Missing/unreadable file is represented as the empty hash (consistent with beforeHash "").
    return '';
  }
}

function reconcileFsWrite(data: Record<string, unknown>): {
  status: 'ok' | 'not_applied' | 'unknown';
  reason?: string;
} {
  const recovery = isRecord(data['recovery']) ? data['recovery'] : undefined;
  const filesRaw = recovery?.['files'];
  const files: { path: string; beforeHash: string; afterHash: string }[] = [];
  if (Array.isArray(filesRaw)) {
    for (const item of filesRaw) {
      if (
        isRecord(item) &&
        typeof item['path'] === 'string' &&
        typeof item['beforeHash'] === 'string' &&
        typeof item['afterHash'] === 'string'
      ) {
        files.push({ path: item['path'], beforeHash: item['beforeHash'], afterHash: item['afterHash'] });
      }
    }
  }
  if (files.length === 0) {
    return { status: 'unknown', reason: 'FsWrite intent has no recovery.files hashes' };
  }
  const observed = files.map((file) => ({ ...file, current: currentFileHash(file.path) }));
  if (observed.every((file) => file.current === file.afterHash)) {
    return { status: 'ok' };
  }
  if (observed.every((file) => file.current === file.beforeHash)) {
    return { status: 'not_applied' };
  }
  const conflict = observed
    .filter((file) => file.current !== file.beforeHash && file.current !== file.afterHash)
    .map((file) => file.path)
    .join(', ');
  return {
    status: 'unknown',
    reason: conflict.length > 0 ? `FsWrite conflict on ${conflict}` : 'FsWrite content matches neither hash on some files',
  };
}

function reconcileEffect(
  data: Record<string, unknown>,
  snapshotIds: Set<string>,
): { status: RecoveryOutcome['status']; reason?: string } {
  const kind = typeof data['kind'] === 'string' ? data['kind'] : 'unknown';
  if (kind === 'FsWrite') return reconcileFsWrite(data);
  if (kind === 'AskPermission' || kind === 'AskUser') return { status: 'cancelled' };
  if (kind === 'ShellExec') {
    const capability = isRecord(data['capability']) ? data['capability'] : undefined;
    const resources = Array.isArray(capability?.['resources'])
      ? capability['resources'].filter((item): item is string => typeof item === 'string')
      : [];
    const command = resources[0];
    const recovery = isRecord(data['recovery']) ? data['recovery'] : undefined;
    const snapshotId = typeof recovery?.['snapshotId'] === 'string' ? recovery['snapshotId'] : undefined;
    return {
      status: 'unknown',
      reason:
        `ShellExec may have executed${command !== undefined ? `: ${command}` : ''}` +
        (snapshotId !== undefined ? ` (pre-step snapshot ${snapshotId} may allow rollback)` : ''),
    };
  }
  if (kind === 'Snapshot') {
    const recovery = isRecord(data['recovery']) ? data['recovery'] : undefined;
    const snapshotId = typeof recovery?.['snapshotId'] === 'string' ? recovery['snapshotId'] : undefined;
    if (snapshotId !== undefined && snapshotIds.has(snapshotId)) return { status: 'ok' };
    return { status: 'unknown', reason: 'Snapshot intent has no matching snapshot/created event' };
  }
  if (kind === 'LLMCall') return { status: 'unknown', reason: 'LLMCall may have been billed' };
  if (kind === 'FsRead') return { status: 'unknown', reason: 'FsRead outcome is unknown; re-request in the next step if needed' };
  if (kind === 'NetFetch') return { status: 'unknown', reason: 'NetFetch may have reached the external service' };
  if (kind === 'LspQuery') return { status: 'unknown', reason: 'LspQuery outcome is unknown' };
  if (kind === 'ClockNow' || kind === 'Random') {
    return { status: 'unknown', reason: `${kind} outcome is unknown; next step will re-sample` };
  }
  if (kind === 'Blob') return { status: 'unknown', reason: 'Blob outcome is unknown' };
  return { status: 'unknown', reason: `${kind} outcome is unknown` };
}

/**
 * Crash recovery & reconciliation (§2.4): append-only, idempotent, never
 * re-dispatches effects. Called before the kernel reaches Idle (session resume
 * / EhabiServer.initialize). It closes an open turn with `turn/end
 * {reason:'interrupted'}`, fills missing `effect/outcome` rows by reconciling
 * FsWrite hashes / cancelling meta effects / marking others unknown, closes
 * running jobs with `job/exited {reason:'host_restart'}` (attempting to kill
 * the recorded pgid), cancels unresolved `approval/asked` pairs, and enqueues
 * system notices at the next safe boundary. Admitted inputs are left alone.
 */
export function recoverSession(
  store: EventStore,
  sessionId: SessionId,
  options: RecoverSessionOptions = {},
): RecoveryReport {
  const now = options.now ?? Date.now;
  const session = store.getSession(sessionId);
  if (session === undefined) {
    throw new EventStoreError(`unknown session: ${sessionId}`);
  }
  const events = store.readAll(sessionId);
  for (let i = 0; i < events.length; i += 1) {
    if (events[i]?.seq !== i) {
      throw new EventStoreError(`corrupt event log for ${sessionId}: expected seq ${i}, got ${events[i]?.seq}`);
    }
  }

  // Track open turn, effect intents/outcomes, approvals, jobs and snapshots.
  let openTurn: number | undefined;
  const intents = new Map<string, { data: Record<string, unknown>; seq: number }>();
  const outcomes = new Set<string>();
  const askedApprovals = new Set<string>();
  const decidedApprovals = new Set<string>();
  const startedJobs = new Map<string, { data: Record<string, unknown>; seq: number }>();
  const endedJobs = new Set<string>();
  const snapshotIds = new Set<string>();

  for (const event of events) {
    const data = isRecord(event.data) ? (event.data as Record<string, unknown>) : {};
    if (event.type === 'turn/start') {
      if (typeof data['turn'] === 'number') openTurn = data['turn'];
    } else if (event.type === 'turn/end') {
      openTurn = undefined;
    } else if (event.type === 'effect/intent') {
      if (typeof data['effectId'] === 'string' && !intents.has(data['effectId'])) {
        intents.set(data['effectId'], { data, seq: event.seq });
      }
    } else if (event.type === 'effect/outcome') {
      if (typeof data['effectId'] === 'string') outcomes.add(data['effectId']);
    } else if (event.type === 'approval/asked') {
      if (typeof data['approvalId'] === 'string') askedApprovals.add(data['approvalId']);
    } else if (event.type === 'approval/decided') {
      if (typeof data['approvalId'] === 'string') decidedApprovals.add(data['approvalId']);
    } else if (event.type === 'job/started') {
      if (typeof data['jobId'] === 'string' && !startedJobs.has(data['jobId'])) {
        startedJobs.set(data['jobId'], { data, seq: event.seq });
      }
    } else if (event.type === 'job/exited' || event.type === 'job/killed') {
      if (typeof data['jobId'] === 'string') endedJobs.add(data['jobId']);
    } else if (event.type === 'snapshot/created') {
      if (typeof data['snapshotId'] === 'string') snapshotIds.add(data['snapshotId']);
    }
  }

  const pendingEvents: EventInput[] = [];
  const report: RecoveryReport = {
    sessionId,
    recovered: false,
    outcomes: [],
    approvalsClosed: [],
    jobsClosed: [],
    notices: [],
    eventsAppended: [],
  };

  if (openTurn !== undefined) {
    report.closedTurn = openTurn;
    pendingEvents.push({
      type: 'turn/end',
      data: { turn: openTurn, reason: 'interrupted' },
    });
  }

  // Missing effect/outcome rows (intent order).
  const unresolvedOutcomes: RecoveryOutcome[] = [];
  for (const [effectId, entry] of intents) {
    if (outcomes.has(effectId)) continue;
    const kind = typeof entry.data['kind'] === 'string' ? entry.data['kind'] : 'unknown';
    const reconciled = reconcileEffect(entry.data, snapshotIds);
    const outcome: RecoveryOutcome = { effectId, kind, status: reconciled.status };
    if (reconciled.reason !== undefined) outcome.reason = reconciled.reason;
    unresolvedOutcomes.push(outcome);
    pendingEvents.push({
      type: 'effect/outcome',
      data: {
        effectId: effectId as never,
        status: reconciled.status,
        ...(reconciled.status === 'unknown'
          ? { error: { code: 'RECOVERY_UNKNOWN', message: reconciled.reason ?? 'outcome unknown after crash' } }
          : {}),
      },
    });
  }
  report.outcomes = unresolvedOutcomes;

  // Unresolved approval/asked rows close fail-closed as cancelled.
  for (const approvalId of askedApprovals) {
    if (decidedApprovals.has(approvalId)) continue;
    report.approvalsClosed.push(approvalId);
    pendingEvents.push({
      type: 'approval/decided',
      data: { approvalId: approvalId as never, outcome: 'cancelled' },
    });
  }

  // Running jobs: mark unknown, append job/exited(host_restart), terminate pgid if recorded.
  const jobsToUpdate: { jobId: string; pgid?: number }[] = [];
  for (const [jobId] of startedJobs) {
    if (endedJobs.has(jobId)) continue;
    report.jobsClosed.push(jobId);
    pendingEvents.push({
      type: 'job/exited',
      data: { jobId: jobId as never, reason: 'host_restart' },
    });
    const row = store.getJob(jobId);
    const pgid = row?.pgid ?? undefined;
    jobsToUpdate.push({ jobId, ...(pgid !== null && pgid !== undefined ? { pgid } : {}) });
  }

  // Notices: one queued system input per reconciled outcome and per interrupted job.
  const noticePlans: { key: string; text: string; source: Record<string, unknown> }[] = [];
  for (const outcome of unresolvedOutcomes) {
    const text =
      `[recovery] ${outcome.kind} ${outcome.effectId} reconciled as ${outcome.status}` +
      (outcome.reason !== undefined ? `: ${outcome.reason}` : '');
    noticePlans.push({
      key: `recovery_effect_${outcome.effectId}`,
      text,
      source: { kind: 'recovery-notice', effectId: outcome.effectId, status: outcome.status },
    });
  }
  for (const jobId of report.jobsClosed) {
    noticePlans.push({
      key: `recovery_job_${jobId}`,
      text: `[recovery] background job ${jobId} status is unknown after host restart; it was not reconnected`,
      source: { kind: 'job-notice', jobId },
    });
  }

  if (pendingEvents.length === 0 && noticePlans.length === 0) {
    return report;
  }

  // Apply reconciliation outcomes atomically, then terminate pgids / update job rows / enqueue notices.
  if (pendingEvents.length > 0) {
    report.eventsAppended.push(...store.append(sessionId, pendingEvents));
    report.recovered = true;
  }

  for (const job of jobsToUpdate) {
    store.markJobStatus(job.jobId, 'unknown', now());
    if (job.pgid !== undefined && !options.skipJobKill) {
      if (options.killProcessGroup !== undefined) {
        try {
          options.killProcessGroup(job.pgid);
        } catch {
          // process already gone or not permitted
        }
      } else if (job.pgid > 1 && job.pgid !== process.pid && job.pgid !== process.ppid) {
        try {
          process.kill(-job.pgid, 'SIGTERM');
        } catch {
          // process group already gone
        }
      }
    }
  }

  for (const plan of noticePlans) {
    const admitted = store.admitInput(sessionId, {
      delivery: 'queue',
      kind: 'system',
      idempotencyKey: plan.key,
      content: { text: plan.text },
      source: plan.source,
    });
    report.notices.push({
      key: plan.key,
      text: plan.text,
      inputId: admitted.input.inputId,
      duplicate: admitted.duplicate,
    });
    if (!admitted.duplicate) report.recovered = true;
  }

  return report;
}
