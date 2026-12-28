import { spawn } from 'node:child_process';
import type { ChildProcessWithoutNullStreams } from 'node:child_process';
import type { SessionId } from '../../../protocol/src/core.ts';
import type { ChatAdapter } from '../adapter/deepseek/adapter.ts';
import { NdjsonDecoder, encodeFrame } from '../ehabi/framing.ts';
import { EhabiServer, HOST_VERSION } from '../ehabi/server.ts';
import type { ToolExecutor } from '../exec/tool-executor.ts';
import { FixtureStore, parseEffectMode } from '../ehabi/fixtures.ts';
import type { EffectMode } from '../ehabi/fixtures.ts';
import type { EventStore } from './event-store.ts';
import { recoverSession } from './recovery.ts';
import type { RecoveryReport } from './recovery.ts';
import { ShadowGitSnapshots } from '../snapshot/shadow-git.ts';

export interface SessionManagerOptions {
  store: EventStore;
  kernelBinaryPath: string;
  model?: string;
  chatAdapter?: ChatAdapter;
  createChatAdapter?: (sessionId: SessionId) => ChatAdapter | undefined;
  toolExecutorFactory?: (workspaceRoots: string[]) => ToolExecutor;
  newGrantId?: (sessionId: SessionId) => string;
  /** Default handler binding mode for new sessions (§3.7). */
  mode?: EffectMode;
  /** Shared fixture store used for recording and Replay mode. */
  fixtures?: FixtureStore;
  /** Shared shadow-git snapshot service. */
  snapshots?: ShadowGitSnapshots;
  /** Root directory for the default shadow snapshot service. */
  snapshotRoot?: string;
  /** Blob store root for background job output blobs. */
  blobRoot?: string;
  maxJobsPerSession?: number;
  jobMaxOutputBytes?: number;
}

export interface LiveSession {
  sessionId: SessionId;
  mode: EffectMode;
  workspaceRoots: string[];
  /** Reconciliation report from resuming an existing session (null for fresh sessions). */
  recovery: RecoveryReport | null;
  server: EhabiServer;
  child: ChildProcessWithoutNullStreams;
  errors: string[];
  stderrText(): string;
  exitInfo(): { code: number | null; signal: NodeJS.Signals | null } | null;
  stop(): Promise<void>;
}

function cleanupDelay(ms: number): Promise<void> {
  return new Promise((resolve) => {
    const timer = setTimeout(resolve, ms);
    timer.unref?.();
  });
}

/**
 * Spawns one Blood kernel child process per live session and connects its
 * stdio NDJSON stream to a per-session EhabiServer + shared EventStore.
 * HTTP-created sessions with a SessionManager are driven by the real kernel:
 * prompt admission wakes the kernel's `inbox.claim` long-poll, the kernel logs
 * events via `log.append`, and clients observe them through SSE.
 */
export class SessionManager {
  private readonly store: EventStore;
  private readonly kernelBinaryPath: string;
  private readonly model: string;
  private readonly chatAdapter?: ChatAdapter;
  private readonly createChatAdapter?: (sessionId: SessionId) => ChatAdapter | undefined;
  private readonly toolExecutorFactory?: (workspaceRoots: string[]) => ToolExecutor;
  private readonly newGrantId?: (sessionId: SessionId) => string;
  private readonly defaultMode: EffectMode;
  private readonly blobRoot?: string;
  private readonly maxJobsPerSession?: number;
  private readonly jobMaxOutputBytes?: number;
  readonly fixtures: FixtureStore;
  readonly snapshots: ShadowGitSnapshots;
  private readonly sessions = new Map<SessionId, LiveSession>();

  constructor(options: SessionManagerOptions) {
    this.store = options.store;
    this.kernelBinaryPath = options.kernelBinaryPath;
    this.model = options.model ?? 'deepseek-chat';
    this.chatAdapter = options.chatAdapter;
    this.createChatAdapter = options.createChatAdapter;
    this.toolExecutorFactory = options.toolExecutorFactory;
    this.newGrantId = options.newGrantId;
    this.defaultMode = options.mode ?? 'real';
    this.fixtures = options.fixtures ?? new FixtureStore();
    this.snapshots =
      options.snapshots ??
      new ShadowGitSnapshots(this.store, options.snapshotRoot !== undefined ? { rootDir: options.snapshotRoot } : {});
    this.blobRoot = options.blobRoot;
    this.maxJobsPerSession = options.maxJobsPerSession;
    this.jobMaxOutputBytes = options.jobMaxOutputBytes;
  }

  get(sessionId: SessionId): LiveSession | undefined {
    return this.sessions.get(sessionId);
  }

  list(): SessionId[] {
    return [...this.sessions.keys()];
  }

  async createSession(
    sessionId: SessionId,
    workspaceRoots: string[],
    options: { mode?: EffectMode } = {},
  ): Promise<LiveSession> {
    if (this.sessions.has(sessionId)) {
      throw new Error(`session is already running: ${sessionId}`);
    }
    const existed = this.store.hasSession(sessionId);
    if (!existed) {
      this.store.openSession(sessionId, workspaceRoots, {
        header: { mode: options.mode ?? this.defaultMode },
      });
    }
    const recovery = existed ? recoverSession(this.store, sessionId) : null;
    const stored = this.store.getSession(sessionId);
    const storedHeader = stored?.header;
    const storedMode =
      typeof storedHeader === 'object' && storedHeader !== null && !Array.isArray(storedHeader)
        ? parseEffectMode((storedHeader as Record<string, unknown>)['mode'])
        : undefined;
    const mode: EffectMode = storedMode ?? options.mode ?? this.defaultMode;
    const store = this.store;
    const chatAdapter = this.createChatAdapter?.(sessionId) ?? this.chatAdapter;
    const toolExecutor = this.toolExecutorFactory?.(workspaceRoots);
    const errors: string[] = [];
    let stderr = '';
    let exited: { code: number | null; signal: NodeJS.Signals | null } | null = null;
    let child!: ChildProcessWithoutNullStreams;
    const server = new EhabiServer({
      hostVersion: HOST_VERSION,
      workspaceRoots,
      eventStore: store,
      ...(chatAdapter !== undefined ? { chatAdapter } : {}),
      ...(toolExecutor !== undefined ? { toolExecutor } : {}),
      mode,
      fixtures: this.fixtures,
      snapshots: this.snapshots,
      ...(this.blobRoot !== undefined ? { blobRoot: this.blobRoot } : {}),
      ...(this.maxJobsPerSession !== undefined ? { maxJobsPerSession: this.maxJobsPerSession } : {}),
      ...(this.jobMaxOutputBytes !== undefined ? { jobMaxOutputBytes: this.jobMaxOutputBytes } : {}),
      newGrantId: () => this.newGrantId?.(sessionId) ?? `grant_${sessionId}`,
      sendNotification: (note) => {
        if (!child.stdin.destroyed && child.stdin.writable) {
          child.stdin.write(encodeFrame(note));
        }
      },
    });
    try {
      child = spawn(this.kernelBinaryPath, ['serve', sessionId, this.model], {
        stdio: ['pipe', 'pipe', 'pipe'],
      });
    } catch (error) {
      server.close();
      throw error;
    }
    const decoder = new NdjsonDecoder();
    let chain = Promise.resolve();
    child.stdout.on('data', (chunk: Buffer) => {
      let messages: unknown[];
      try {
        messages = decoder.push(chunk);
      } catch (error) {
        errors.push(`kernel framing: ${String(error)}`);
        child.kill('SIGKILL');
        return;
      }
      for (const message of messages) {
        chain = chain
          .then(async () => {
            const response = await server.handle(message);
            if (response !== null && !child.stdin.destroyed && child.stdin.writable) {
              child.stdin.write(encodeFrame(response));
            }
          })
          .catch((error) => {
            errors.push(`ehabi handle: ${String(error)}`);
          });
      }
    });
    child.stderr.setEncoding('utf8');
    child.stderr.on('data', (chunk: string) => {
      stderr += chunk;
    });
    child.stdin.on('error', (error) => {
      errors.push(`kernel stdin: ${error.message}`);
    });
    child.once('error', (error) => {
      errors.push(`kernel process: ${error.message}`);
    });
    const exitPromise = new Promise<void>((resolve) => {
      child.once('exit', (code, signal) => {
        exited = { code, signal };
        resolve();
      });
    });
    const session: LiveSession = {
      sessionId,
      mode,
      workspaceRoots: [...workspaceRoots],
      recovery,
      server,
      child,
      errors,
      stderrText: () => stderr,
      exitInfo: () => exited,
      stop: async () => {
        try {
          server.close();
        } catch {
          // ignore server cleanup errors
        }
        try {
          child.stdin.end();
        } catch {
          // stdin may already be closed
        }
        if (exited === null) {
          child.kill('SIGTERM');
          await Promise.race([exitPromise, cleanupDelay(300)]);
        }
        if (exited === null) {
          child.kill('SIGKILL');
          await Promise.race([exitPromise, cleanupDelay(300)]);
        }
        this.sessions.delete(sessionId);
      },
    };
    this.sessions.set(sessionId, session);
    return session;
  }

  /**
   * Simulate a host/kernel crash for a session: SIGKILL the kernel child,
   * discard in-memory pending approvals/active calls WITHOUT writing fail-closed
   * events, and remove it from the live map so a later createSession resumes
   * from the log and runs crash reconciliation.
   */
  async detachSession(sessionId: SessionId, options: { signal?: NodeJS.Signals } = {}): Promise<void> {
    const session = this.sessions.get(sessionId);
    if (session === undefined) return;
    try {
      session.server.close({ cancelPending: false, abortActive: true, killJobs: false });
    } catch {
      // ignore server cleanup errors
    }
    try {
      session.child.stdin.end();
    } catch {
      // stdin may already be closed
    }
    if (session.exitInfo() === null) {
      try {
        session.child.kill(options.signal ?? 'SIGKILL');
      } catch {
        // process may already be gone
      }
      for (let i = 0; i < 100 && session.exitInfo() === null; i += 1) {
        await cleanupDelay(10);
      }
    }
    this.sessions.delete(sessionId);
  }

  async closeAll(): Promise<void> {
    const active = [...this.sessions.values()];
    await Promise.all(active.map((session) => session.stop()));
  }
}
