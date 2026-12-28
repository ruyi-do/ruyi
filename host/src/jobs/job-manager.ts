import { randomUUID } from 'node:crypto';
import type { ChildProcess } from 'node:child_process';
import type { CallId, SessionId } from '../../../protocol/src/core.ts';
import { BlobStore } from '../blob/blob-store.ts';
import type { EventStore } from '../session/event-store.ts';

export const MAX_JOBS_PER_SESSION = 4;
export const MAX_BACKGROUND_OUTPUT_BYTES = 16 * 1024 * 1024;
export const MAX_JOB_INPUT_BYTES = 64 * 1024;

export interface JobManagerOptions {
  store: EventStore;
  blobStore?: BlobStore;
  blobRoot?: string;
  /** Hard-capped at 4 background jobs per session (§5.9). */
  maxJobsPerSession?: number;
  /** Hard-capped at 16 MiB retained output per job (§5.9). */
  maxOutputBytes?: number;
  now?: () => number;
}

export interface StartShellJobParams {
  sessionId: SessionId;
  callId?: string;
  kind: 'shell' | 'pty';
  command: string;
  workdir: string;
  child: ChildProcess;
  pgid: number;
  timeoutMs: number;
}

export interface JobStatusRecord {
  jobId: string;
  sessionId: string;
  callId: string;
  kind: 'shell' | 'pty';
  command?: string;
  workdir?: string;
  pid: number | null;
  pgid: number | null;
  startedAt: number;
  status: 'running' | 'exited' | 'killed';
}

export interface JobOutputSlice {
  content: string;
  offset: number;
  nextOffset: number;
  totalBytes: number;
  truncated: boolean;
  eof: boolean;
}

interface ActiveJob {
  jobId: string;
  sessionId: SessionId;
  callId: string;
  kind: 'shell' | 'pty';
  child: ChildProcess;
  pid: number;
  pgid: number;
  startedAt: number;
  timer: NodeJS.Timeout;
  chunks: Buffer[];
  bytes: number;
  truncated: boolean;
  timedOut: boolean;
  killed: boolean;
  closed: boolean;
}

/**
 * Background shell / PTY job lifecycle (§5.9). Jobs are detached process
 * groups sharing the shell sandbox; output is captured (hard-capped 16 MiB)
 * into content-addressed blobs on exit; completion appends `job/exited` and
 * enqueues a `kind: system, source.kind: job-notice` input. At most 4 active
 * jobs per session. Graceful shutdown appends `job/killed` after TERM/KILL.
 */
export class JobManager {
  private readonly store: EventStore;
  readonly blobs: BlobStore;
  readonly maxJobsPerSession: number;
  readonly maxOutputBytes: number;
  private readonly now: () => number;
  private readonly active = new Map<string, ActiveJob>();

  constructor(options: JobManagerOptions) {
    this.store = options.store;
    this.blobs = options.blobStore ?? new BlobStore(options.blobRoot !== undefined ? { rootDir: options.blobRoot } : {});
    this.maxJobsPerSession = Math.max(1, Math.min(options.maxJobsPerSession ?? MAX_JOBS_PER_SESSION, MAX_JOBS_PER_SESSION));
    this.maxOutputBytes = Math.max(1, Math.min(options.maxOutputBytes ?? MAX_BACKGROUND_OUTPUT_BYTES, MAX_BACKGROUND_OUTPUT_BYTES));
    this.now = options.now ?? Date.now;
  }

  activeCount(sessionId: SessionId): number {
    let count = 0;
    for (const job of this.active.values()) {
      if (job.sessionId === sessionId) count += 1;
    }
    return count;
  }

  get(jobId: string): JobStatusRecord | undefined {
    const job = this.active.get(jobId);
    if (job === undefined) return undefined;
    return {
      jobId: job.jobId,
      sessionId: job.sessionId,
      callId: job.callId,
      kind: job.kind,
      pid: job.pid,
      pgid: job.pgid,
      startedAt: job.startedAt,
      status: 'running',
    };
  }

  /**
   * Read a byte slice from a live running job's in-memory capture buffer.
   * Returns `undefined` when the job is not currently active in this manager.
   */
  peekOutput(jobId: string, offset = 0, limit = 65_536): JobOutputSlice | undefined {
    const job = this.active.get(jobId);
    if (job === undefined) return undefined;
    const safeOffset = Number.isFinite(offset) ? Math.max(0, Math.floor(offset)) : 0;
    const safeLimit = Number.isFinite(limit) ? Math.max(1, Math.min(Math.floor(limit), 1_048_576)) : 65_536;
    const combined = job.chunks.length === 0
      ? Buffer.alloc(0)
      : job.chunks.length === 1
        ? job.chunks[0]!
        : Buffer.concat(job.chunks);
    if (job.chunks.length > 1) {
      job.chunks = [combined];
    }
    const totalBytes = combined.length;
    const start = Math.min(safeOffset, totalBytes);
    const end = Math.min(start + safeLimit, totalBytes);
    const slice = combined.subarray(start, end);
    return {
      content: slice.toString('utf8'),
      offset: start,
      nextOffset: end,
      totalBytes,
      truncated: job.truncated,
      eof: end >= totalBytes && job.closed,
    };
  }

  startShellJob(params: StartShellJobParams): { ok: true; jobId: string } | { ok: false; error: { code: string; message: string } } {
    if (this.activeCount(params.sessionId) >= this.maxJobsPerSession) {
      return {
        ok: false,
        error: {
          code: 'JOB_LIMIT',
          message: `session already has ${this.maxJobsPerSession} active background jobs`,
        },
      };
    }
    if (params.child.pid === undefined) {
      return { ok: false, error: { code: 'SPAWN_FAILED', message: 'background process has no pid' } };
    }
    if (
      !Number.isInteger(params.pgid) ||
      params.pgid <= 1 ||
      params.pgid === process.pid ||
      params.pgid === process.ppid
    ) {
      return { ok: false, error: { code: 'INVALID_PGID', message: `refusing unsafe process group id: ${params.pgid}` } };
    }
    const jobId = `job_${randomUUID()}`;
    const callId = params.callId ?? `call_${jobId}`;
    const startedAt = this.now();
    const timeoutMs = Number.isFinite(params.timeoutMs) ? Math.max(1, Math.floor(params.timeoutMs)) : 120_000;
    const chunks: Buffer[] = [];
    const job: ActiveJob = {
      jobId,
      sessionId: params.sessionId,
      callId,
      kind: params.kind,
      child: params.child,
      pid: params.child.pid,
      pgid: params.pgid,
      startedAt,
      timer: setTimeout(() => {
        job.timedOut = true;
        this.signalGroup(job.pgid, 'SIGKILL');
      }, timeoutMs),
      chunks,
      bytes: 0,
      truncated: false,
      timedOut: false,
      killed: false,
      closed: false,
    };
    job.timer.unref?.();

    const appendChunk = (chunk: Buffer): void => {
      if (job.bytes >= this.maxOutputBytes) {
        job.truncated = true;
        return;
      }
      const remaining = this.maxOutputBytes - job.bytes;
      const part = chunk.length > remaining ? chunk.subarray(0, remaining) : chunk;
      job.chunks.push(part);
      job.bytes += part.length;
      if (part.length < chunk.length) job.truncated = true;
    };
    params.child.stdin?.on('error', () => {
      // Child may exit while stdin write is in flight; avoid EPIPE host crashes.
    });
    params.child.stdout?.on('data', (chunk: Buffer) => appendChunk(Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk)));
    params.child.stderr?.on('data', (chunk: Buffer) => appendChunk(Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk)));

    try {
      this.store.insertJob({
        jobId,
        sessionId: params.sessionId,
        callId,
        kind: params.kind,
        pid: job.pid,
        pgid: job.pgid,
        status: 'running',
        startedAt,
      });
      this.store.append(params.sessionId, [
        {
          type: 'job/started',
          data: {
            jobId: jobId as never,
            callId: callId as CallId,
            kind: params.kind,
            command: params.command,
            workdir: params.workdir,
          },
        },
      ]);
    } catch (error) {
      clearTimeout(job.timer);
      this.signalGroup(job.pgid, 'SIGKILL');
      return { ok: false, error: { code: 'JOB_PERSIST_FAILED', message: (error as Error).message } };
    }
    this.active.set(jobId, job);
    params.child.once('error', (error) => {
      this.finalize(job, -1, null, 'spawn_error', error.message);
    });
    params.child.once('close', (code, signal) => {
      this.finalize(job, typeof code === 'number' ? code : null, signal ?? null);
    });
    return { ok: true, jobId };
  }

  private finalize(
    job: ActiveJob,
    exitCode: number | null,
    signal: NodeJS.Signals | null,
    reason?: string,
    errorMessage?: string,
  ): void {
    if (job.closed) return;
    job.closed = true;
    clearTimeout(job.timer);
    this.active.delete(job.jobId);
    if (job.killed) return;
    const output = job.chunks.length === 1 ? job.chunks[0]! : Buffer.concat(job.chunks);
    job.chunks = [];
    let blob: { hash: string; size: number; quotaWarning?: string } | null = null;
    let blobError: string | undefined;
    try {
      const saved = this.blobs.putWithStore(this.store, output, 'job-output', { createdAt: this.now() });
      blob = saved;
    } catch (error) {
      blobError = error instanceof Error ? error.message : String(error);
    }
    const finalReason = reason ?? (job.timedOut ? 'timeout' : undefined);
    const finalMessage =
      errorMessage ?? (blobError !== undefined ? `output blob persist failed: ${blobError}` : undefined);
    try {
      this.store.append(job.sessionId, [
        {
          type: 'job/exited',
          data: {
            jobId: job.jobId as never,
            ...(exitCode !== null ? { exitCode } : {}),
            ...(signal !== null ? { signal: signal ?? undefined } : {}),
            ...(blob !== null ? { outputBlob: blob.hash } : {}),
            ...(finalReason !== undefined ? { reason: finalReason } : {}),
            ...(job.truncated ? { truncated: true } : {}),
            ...(finalMessage !== undefined ? { message: finalMessage } : {}),
          } as never,
        },
      ]);
      this.store.finishJob(job.jobId, job.timedOut ? 'failed' : 'exited', this.now(), exitCode, blob?.hash ?? null);
      const outputSummary =
        blob !== null
          ? ` output blob sha256:${blob.hash} size=${blob.size}${job.truncated ? ' truncated' : ''}${blob.quotaWarning ? ` quota_warning=${blob.quotaWarning}` : ''}`
          : ` output blob unavailable${blobError !== undefined ? ` (${blobError})` : ''}`;
      const summary =
        `[job ${job.jobId}] ${job.kind} ${job.timedOut ? 'timed out' : 'exited'}` +
        (exitCode !== null ? ` code=${exitCode}` : '') +
        (signal !== null ? ` signal=${signal}` : '') +
        (finalReason !== undefined ? ` reason=${finalReason}` : '') +
        outputSummary;
      this.store.admitInput(job.sessionId, {
        delivery: 'queue',
        kind: 'system',
        idempotencyKey: `job_notice_${job.jobId}`,
        content: { text: summary },
        source: { kind: 'job-notice', jobId: job.jobId },
      });
    } catch {
      // The job already exited; avoid crashing the host on a persistence race.
    }
  }

  private signalGroup(pgid: number, signal: NodeJS.Signals): void {
    if (!Number.isInteger(pgid) || pgid <= 1 || pgid === process.pid || pgid === process.ppid) return;
    try {
      process.kill(-pgid, signal);
    } catch {
      // process group already gone
    }
  }

  writeInput(
    jobId: string,
    data: string,
  ): { ok: true; bytes: number } | { ok: false; status: number; code: string; message: string } {
    const job = this.active.get(jobId);
    if (job === undefined || job.closed) {
      return { ok: false, status: 409, code: 'JOB_NOT_RUNNING', message: `job is not running: ${jobId}` };
    }
    const bytes = Buffer.byteLength(data, 'utf8');
    if (bytes > MAX_JOB_INPUT_BYTES) {
      return {
        ok: false,
        status: 413,
        code: 'INPUT_TOO_LARGE',
        message: `job input exceeds ${MAX_JOB_INPUT_BYTES} bytes`,
      };
    }
    const stdin = job.child.stdin;
    if (stdin === null || stdin === undefined || stdin.destroyed || !stdin.writable) {
      return {
        ok: false,
        status: 409,
        code: 'STDIN_NOT_WRITABLE',
        message: `job ${jobId} stdin is not writable (start with pty:true)`,
      };
    }
    try {
      stdin.write(data, 'utf8');
      return { ok: true, bytes };
    } catch (error) {
      return { ok: false, status: 409, code: 'STDIN_WRITE_FAILED', message: (error as Error).message };
    }
  }

  killJob(jobId: string, reason = 'killed'): boolean {
    const job = this.active.get(jobId);
    if (job === undefined || job.closed) return false;
    this.finishKilled(job, reason);
    return true;
  }

  killSession(sessionId: SessionId, reason = 'shutdown'): string[] {
    const killed: string[] = [];
    for (const job of [...this.active.values()]) {
      if (job.sessionId !== sessionId || job.closed) continue;
      this.finishKilled(job, reason);
      killed.push(job.jobId);
    }
    return killed;
  }

  killAll(reason = 'shutdown'): string[] {
    const killed: string[] = [];
    for (const job of [...this.active.values()]) {
      if (job.closed) continue;
      this.finishKilled(job, reason);
      killed.push(job.jobId);
    }
    return killed;
  }

  private finishKilled(job: ActiveJob, reason: string): void {
    job.killed = true;
    job.closed = true;
    clearTimeout(job.timer);
    this.active.delete(job.jobId);
    job.chunks = [];
    try {
      this.store.append(job.sessionId, [
        { type: 'job/killed', data: { jobId: job.jobId as never, reason } },
      ]);
      this.store.finishJob(job.jobId, 'killed', this.now(), null, null);
    } catch {
      // ignore persistence errors during shutdown
    }
    this.signalGroup(job.pgid, 'SIGTERM');
    const killTimer = setTimeout(() => this.signalGroup(job.pgid, 'SIGKILL'), 120);
    killTimer.unref?.();
  }

  waitForExit(jobId: string, timeoutMs = 5000): Promise<void> {
    const sessionId = this.active.get(jobId)?.sessionId ?? (this.store.getJob(jobId)?.sessionId as SessionId | undefined);
    if (sessionId !== undefined) {
      const already = this.store
        .readAll(sessionId)
        .some(
          (event) =>
            (event.type === 'job/exited' || event.type === 'job/killed') &&
            (event.data as { jobId?: unknown }).jobId === jobId,
        );
      if (already) return Promise.resolve();
    }
    return new Promise<void>((resolve, reject) => {
      const timer = setTimeout(() => {
        unsubscribe();
        reject(new Error(`timed out waiting for job ${jobId}`));
      }, timeoutMs);
      const unsubscribe = this.store.onEvent((_sid, event) => {
        if (
          (event.type === 'job/exited' || event.type === 'job/killed') &&
          (event.data as { jobId?: unknown }).jobId === jobId
        ) {
          clearTimeout(timer);
          unsubscribe();
          resolve();
        }
      });
    });
  }
}
