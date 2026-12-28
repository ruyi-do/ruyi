import { spawnSync } from 'node:child_process';
import { createHash, randomUUID } from 'node:crypto';
import {
  chmodSync,
  existsSync,
  lstatSync,
  mkdirSync,
  readFileSync,
  realpathSync,
  renameSync,
  rmSync,
  statSync,
  symlinkSync,
  unlinkSync,
  writeFileSync,
} from 'node:fs';
import { homedir, tmpdir } from 'node:os';
import { dirname, join, resolve, sep } from 'node:path';
import type { SessionId } from '../../../protocol/src/core.ts';
import type { EhabiOpError, EhabiSnapshotCreateResult } from '../../../protocol/src/ehabi.ts';
import type { EventStore } from '../session/event-store.ts';

export interface ShadowGitSnapshotOptions {
  /** Root directory for per-session bare shadow repositories. */
  rootDir?: string;
  /** Files larger than this are excluded from snapshots (best-effort §5.7). */
  maxFileBytes?: number;
  gitBinary?: string;
  now?: () => number;
}

export interface ShadowSnapshotRecord {
  snapshotId: string;
  repoOid: string;
  turn: number;
  step: number;
  phase: 'pre' | 'post';
  /** Event seq of the `snapshot/created` event when derived from the log. */
  seq?: number;
}

export interface SnapshotRestoreOutcome {
  ok: boolean;
  restored: string[];
  deleted: string[];
  error?: EhabiOpError;
}

interface GitResult {
  status: number | null;
  stdout: Buffer;
  stderr: string;
  error?: Error;
}

const DEFAULT_MAX_FILE_BYTES = 5 * 1024 * 1024;

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

function safeRelativePath(raw: string): string | undefined {
  if (raw.length === 0 || raw.includes('\0')) return undefined;
  if (raw.startsWith('/') || raw.startsWith('\\')) return undefined;
  const parts = raw.split(/[\\/]+/);
  if (parts.some((part) => part === '..' || part === '' || part === '.git')) return undefined;
  return parts.join('/');
}

/**
 * Shadow-git snapshot service (§5.7). Each session gets a bare shadow repo
 * outside the workspace; snapshots commit the non-ignored workspace files
 * (excluding `.git` and oversized files) and append `snapshot/created` events.
 * Restores touch only the requested paths (deleting files absent from the
 * target snapshot) and never rewrite the workspace wholesale.
 */
export class ShadowGitSnapshots {
  private readonly store: EventStore;
  private readonly rootDir: string;
  private readonly maxFileBytes: number;
  private readonly gitBinary: string;
  private readonly now: () => number;
  private readonly repoDirs = new Map<string, string>();

  constructor(store: EventStore, options: ShadowGitSnapshotOptions = {}) {
    this.store = store;
    this.rootDir = options.rootDir ?? join(homedir(), '.local', 'state', 'ruyi', 'snapshots');
    this.maxFileBytes = options.maxFileBytes ?? DEFAULT_MAX_FILE_BYTES;
    this.gitBinary = options.gitBinary ?? 'git';
    this.now = options.now ?? Date.now;
  }

  private workspaceRoot(sessionId: SessionId): string {
    const session = this.store.getSession(sessionId);
    if (session === undefined) throw new Error(`unknown session: ${sessionId}`);
    const root = session.workspaceRoots[0];
    if (root === undefined || root.length === 0) throw new Error(`session ${sessionId} has no workspace root`);
    try {
      return realpathSync(root);
    } catch {
      return root;
    }
  }

  private repoKey(sessionId: SessionId, root: string): string {
    return createHash('sha256').update(`${sessionId}\0${root}`).digest('hex').slice(0, 32);
  }

  private ensureRepo(sessionId: SessionId, root: string): string {
    const cached = this.repoDirs.get(sessionId);
    if (cached !== undefined && existsSync(cached)) return cached;
    const repoDir = join(this.rootDir, this.repoKey(sessionId, root));
    if (!existsSync(join(repoDir, 'HEAD'))) {
      mkdirSync(repoDir, { recursive: true });
      const init = spawnSync(this.gitBinary, ['init', '--bare', repoDir], {
        encoding: 'utf8',
        env: this.baseEnv(),
      });
      if (init.error !== undefined || init.status !== 0) {
        throw new Error(`git init failed: ${init.error?.message ?? init.stderr ?? 'unknown error'}`);
      }
    }
    this.repoDirs.set(sessionId, repoDir);
    return repoDir;
  }

  private baseEnv(): NodeJS.ProcessEnv {
    return {
      PATH: process.env.PATH ?? '/usr/bin:/bin',
      LANG: process.env.LANG ?? 'C.UTF-8',
      GIT_CONFIG_NOSYSTEM: '1',
      GIT_CONFIG_GLOBAL: '/dev/null',
      GIT_TERMINAL_PROMPT: '0',
      GIT_OPTIONAL_LOCKS: '0',
      GIT_AUTHOR_NAME: 'ruyi',
      GIT_AUTHOR_EMAIL: 'ruyi@localhost',
      GIT_COMMITTER_NAME: 'ruyi',
      GIT_COMMITTER_EMAIL: 'ruyi@localhost',
    };
  }

  private runGit(
    repoDir: string,
    root: string,
    args: string[],
    options: { input?: Buffer | string; indexFile?: string; allowedFail?: boolean; writeTree?: boolean } = {},
  ): GitResult {
    const date = new Date(this.now()).toISOString();
    const env: NodeJS.ProcessEnv = {
      ...this.baseEnv(),
      GIT_DIR: repoDir,
      ...(options.writeTree === true || options.indexFile !== undefined ? { GIT_WORK_TREE: root } : {}),
      GIT_AUTHOR_DATE: date,
      GIT_COMMITTER_DATE: date,
      ...(options.indexFile !== undefined ? { GIT_INDEX_FILE: options.indexFile } : {}),
    };
    const result = spawnSync(this.gitBinary, ['--git-dir', repoDir, ...args], {
      cwd: root,
      env,
      input: options.input,
      maxBuffer: 128 * 1024 * 1024,
      encoding: options.input === undefined ? 'utf8' : undefined,
    });
    if (result.error !== undefined) {
      return { status: null, stdout: Buffer.alloc(0), stderr: '', error: result.error as Error };
    }
    const stdout = Buffer.isBuffer(result.stdout) ? result.stdout : Buffer.from(result.stdout ?? '', 'utf8');
    const stderr = typeof result.stderr === 'string' ? result.stderr : (result.stderr?.toString('utf8') ?? '');
    if (!options.allowedFail && result.status !== 0) {
      throw new Error(`git ${args[0] ?? ''} failed (${result.status}): ${stderr.trim() || stdout.toString('utf8').trim()}`);
    }
    return { status: result.status, stdout, stderr };
  }

  private updatePersistentIndex(repoDir: string, root: string, indexFile: string): { changed: boolean } {
    const isNewIndex = !existsSync(indexFile);
    if (isNewIndex) {
      this.runGit(repoDir, root, ['read-tree', '--empty'], { indexFile, writeTree: true });
    }
    const listed = this.runGit(
      repoDir,
      root,
      ['ls-files', '--modified', '--deleted', '--others', '--exclude-standard', '-z'],
      { indexFile, writeTree: true },
    );
    const seen = new Set<string>();
    const raw = listed.stdout.toString('utf8').split('\0');
    const toAdd: string[] = [];
    const toRemove: string[] = [];
    const rootPrefix = root.endsWith(sep) ? root : root + sep;
    for (const rel of raw) {
      if (rel.length === 0 || seen.has(rel)) continue;
      seen.add(rel);
      const safe = safeRelativePath(rel);
      if (safe === undefined) continue;
      if (safe === '.git' || safe.startsWith('.git/')) continue;
      const full = resolve(root, safe);
      if (!full.startsWith(rootPrefix)) continue;
      try {
        const info = lstatSync(full);
        if (info.isDirectory()) {
          if (!isNewIndex) toRemove.push(safe);
          continue;
        }
        if (!info.isSymbolicLink() && info.size > this.maxFileBytes) {
          if (!isNewIndex) toRemove.push(safe);
          continue;
        }
        toAdd.push(safe);
      } catch {
        // Vanished or deleted since last snapshot.
        if (!isNewIndex) toRemove.push(safe);
      }
    }
    if (toRemove.length > 0) {
      const input = Buffer.from(`${toRemove.join('\0')}\0`, 'utf8');
      this.runGit(repoDir, root, ['update-index', '--force-remove', '-z', '--stdin'], {
        indexFile,
        writeTree: true,
        input,
      });
    }
    if (toAdd.length > 0) {
      const input = Buffer.from(`${toAdd.join('\0')}\0`, 'utf8');
      this.runGit(repoDir, root, ['add', '-f', '--pathspec-from-file=-', '--pathspec-file-nul'], {
        indexFile,
        writeTree: true,
        input,
      });
    }
    return { changed: isNewIndex || toAdd.length > 0 || toRemove.length > 0 };
  }

  private workspaceRootPath(root: string, rel: string): string | undefined {
    const safe = safeRelativePath(rel);
    if (safe === undefined) return undefined;
    const target = resolve(root, safe);
    const prefix = root.endsWith(sep) ? root : root + sep;
    if (target !== root && !target.startsWith(prefix)) return undefined;
    return target;
  }

  createSnapshot(
    sessionId: SessionId,
    params: { turn: number; step: number; phase: 'pre' | 'post' },
  ): EhabiSnapshotCreateResult {
    try {
      const root = this.workspaceRoot(sessionId);
      const repoDir = this.ensureRepo(sessionId, root);
      const indexFile = join(repoDir, 'index');
      const { changed } = this.updatePersistentIndex(repoDir, root, indexFile);
      const parentResult = this.runGit(repoDir, root, ['rev-parse', '--verify', '-q', 'refs/ruyi/shadow'], {
        allowedFail: true,
      });
      const parent = parentResult.status === 0 ? parentResult.stdout.toString('utf8').trim() : '';
      let repoOid: string;
      if (!changed && parent.length > 0) {
        repoOid = parent;
      } else {
        const tree = this.runGit(repoDir, root, ['write-tree'], { indexFile, writeTree: true }).stdout.toString('utf8').trim();
        const message = `snapshot ${sessionId} turn=${params.turn} step=${params.step} phase=${params.phase}`;
        const commitArgs = ['commit-tree', tree, ...(parent.length > 0 ? ['-p', parent] : []), '-m', message];
        repoOid = this.runGit(repoDir, root, commitArgs).stdout.toString('utf8').trim();
        if (!/^[0-9a-f]{40,64}$/.test(repoOid)) {
          throw new Error(`unexpected commit oid: ${repoOid}`);
        }
        this.runGit(repoDir, root, ['update-ref', 'refs/ruyi/shadow', repoOid, ...(parent.length > 0 ? [parent] : [])]);
      }
      {
        const snapshotId = `snap_${randomUUID()}`;
        this.store.append(sessionId, [
          {
            type: 'snapshot/created',
            data: {
              snapshotId: snapshotId as never,
              turn: params.turn,
              step: params.step,
              phase: params.phase,
              repoOid,
            },
          },
        ]);
        this.store.insertSnapshot({
          snapshotId,
          sessionId,
          turn: params.turn,
          step: params.step,
          phase: params.phase,
          repoOid,
        });
        return { ok: true, snapshotId, repoOid };
      }
    } catch (error) {
      return {
        ok: false,
        error: { code: 'SNAPSHOT_FAILED', message: (error as Error).message },
      };
    }
  }

  getSnapshot(sessionId: SessionId, snapshotId: string): ShadowSnapshotRecord | undefined {
    const row = this.store.getSnapshot(sessionId, snapshotId);
    if (row !== undefined) {
      return {
        snapshotId: row.snapshotId,
        repoOid: row.repoOid,
        turn: row.turn,
        step: row.step,
        phase: row.phase,
      };
    }
    for (const event of this.store.readAll(sessionId)) {
      if (event.type !== 'snapshot/created') continue;
      const data = event.data as { snapshotId?: unknown; repoOid?: unknown; turn?: unknown; step?: unknown; phase?: unknown };
      if (
        data.snapshotId === snapshotId &&
        typeof data.repoOid === 'string' &&
        typeof data.turn === 'number' &&
        typeof data.step === 'number' &&
        (data.phase === 'pre' || data.phase === 'post')
      ) {
        return {
          snapshotId,
          repoOid: data.repoOid,
          turn: data.turn,
          step: data.step,
          phase: data.phase,
          seq: event.seq,
        };
      }
    }
    return undefined;
  }

  listSnapshotEvents(sessionId: SessionId): ShadowSnapshotRecord[] {
    const out: ShadowSnapshotRecord[] = [];
    for (const event of this.store.readAll(sessionId)) {
      if (event.type !== 'snapshot/created') continue;
      const data = event.data as Record<string, unknown>;
      if (
        typeof data['snapshotId'] === 'string' &&
        typeof data['repoOid'] === 'string' &&
        typeof data['turn'] === 'number' &&
        typeof data['step'] === 'number' &&
        (data['phase'] === 'pre' || data['phase'] === 'post')
      ) {
        out.push({
          snapshotId: data['snapshotId'],
          repoOid: data['repoOid'],
          turn: data['turn'],
          step: data['step'],
          phase: data['phase'],
          seq: event.seq,
        });
      }
    }
    return out;
  }

  diffPaths(sessionId: SessionId, fromOid: string, toOid: string): string[] {
    if (fromOid === toOid) return [];
    const root = this.workspaceRoot(sessionId);
    const repoDir = this.ensureRepo(sessionId, root);
    const result = this.runGit(repoDir, root, ['diff', '--name-only', '-z', fromOid, toOid]);
    return [...new Set(result.stdout.toString('utf8').split('\0').filter((item) => item.length > 0))];
  }

  restorePaths(sessionId: SessionId, repoOid: string, paths: string[]): SnapshotRestoreOutcome {
    const restored: string[] = [];
    const deleted: string[] = [];
    try {
      const root = this.workspaceRoot(sessionId);
      const repoDir = this.ensureRepo(sessionId, root);
      const seen = new Set<string>();
      for (const rawPath of paths) {
        const rel = safeRelativePath(rawPath);
        if (rel === undefined) {
          return {
            ok: false,
            restored,
            deleted,
            error: { code: 'INVALID_PATH', message: `invalid snapshot path: ${rawPath}` },
          };
        }
        if (seen.has(rel)) continue;
        seen.add(rel);
        const target = resolve(root, rel);
        const tracked = this.runGit(repoDir, root, ['ls-tree', '-z', repoOid, '--', rel]);
        const entries = tracked.stdout
          .toString('utf8')
          .split('\0')
          .filter((item) => item.length > 0)
          .map((line) => {
            const tab = line.indexOf('\t');
            const meta = tab >= 0 ? line.slice(0, tab) : line;
            const name = tab >= 0 ? line.slice(tab + 1) : rel;
            const [mode, type, oid] = meta.split(' ');
            return { mode, type, oid, name };
          })
          .filter((entry) => entry.name === rel && entry.type === 'blob');

        const prefix = root.endsWith(sep) ? root : root + sep;
        if (entries.length === 0) {
          let info: ReturnType<typeof lstatSync> | undefined;
          try {
            info = lstatSync(target);
          } catch {
            // target absent
          }
          if (info !== undefined) {
            if (info.isDirectory()) {
              rmSync(target, { recursive: true, force: true });
            } else {
              unlinkSync(target);
            }
            deleted.push(rel);
          }
          continue;
        }
        const entry = entries[0]!;
        const blob = this.runGit(repoDir, root, ['cat-file', 'blob', entry.oid!]).stdout;
        // Verify the nearest existing ancestor stays inside workspace BEFORE mkdirSync.
        let ancestor = dirname(target);
        while (ancestor !== root && !existsSync(ancestor)) {
          const parent = dirname(ancestor);
          if (parent === ancestor) break;
          ancestor = parent;
        }
        const ancestorReal = realpathSync(ancestor);
        if (ancestorReal !== root && !ancestorReal.startsWith(prefix)) {
          return {
            ok: false,
            restored,
            deleted,
            error: { code: 'PATH_DENIED', message: `snapshot restore escapes workspace: ${rel}` },
          };
        }
        mkdirSync(dirname(target), { recursive: true });
        const parentReal = realpathSync(dirname(target));
        if (parentReal !== root && !parentReal.startsWith(prefix)) {
          return {
            ok: false,
            restored,
            deleted,
            error: { code: 'PATH_DENIED', message: `snapshot restore escapes workspace: ${rel}` },
          };
        }
        let existing: ReturnType<typeof lstatSync> | undefined;
        try {
          existing = lstatSync(target);
        } catch {
          // target absent
        }
        if (existing !== undefined) {
          if (existing.isDirectory()) {
            rmSync(target, { recursive: true, force: true });
          } else {
            unlinkSync(target);
          }
        }
        if (entry.mode === '120000') {
          symlinkSync(blob.toString('utf8'), target);
        } else {
          const temp = `${target}.ruyi-restore-${randomUUID()}`;
          try {
            writeFileSync(temp, blob);
            renameSync(temp, target);
            chmodSync(target, entry.mode === '100755' ? 0o755 : 0o644);
          } catch (error) {
            try {
              unlinkSync(temp);
            } catch {
              // ignore cleanup failure after primary error
            }
            throw error;
          }
        }
        restored.push(rel);
      }
      return { ok: true, restored, deleted };
    } catch (error) {
      return {
        ok: false,
        restored,
        deleted,
        error: { code: 'SNAPSHOT_FAILED', message: (error as Error).message },
      };
    }
  }

  /**
   * Prune old snapshot metadata rows beyond the latest `retainSteps` unique
   * `(turn, step)` pairs per session, preserving any snapshot referenced by
   * the `revert` table (§8.3).
   */
  collectGarbage(
    sessionId: SessionId,
    options: { retainSteps?: number } = {},
  ): { scanned: number; keptRecent: number; keptRevertRef: number; deleted: string[] } {
    const rawRetain = options.retainSteps;
    const retainSteps =
      rawRetain !== undefined && Number.isFinite(rawRetain) ? Math.max(1, Math.floor(rawRetain)) : 20;
    const snapshots = this.store.listSnapshots(sessionId);
    const revertRefs = new Set(this.store.listReverts(sessionId).map((r) => r.snapshotId));

    const uniqueSteps: string[] = [];
    for (let i = snapshots.length - 1; i >= 0; i -= 1) {
      const key = `${snapshots[i]!.turn}:${snapshots[i]!.step}`;
      if (!uniqueSteps.includes(key)) uniqueSteps.push(key);
    }
    const recentStepKeys = new Set(uniqueSteps.slice(0, retainSteps));

    let keptRecent = 0;
    let keptRevertRef = 0;
    const deleted: string[] = [];

    for (const snap of snapshots) {
      const key = `${snap.turn}:${snap.step}`;
      if (recentStepKeys.has(key)) {
        keptRecent += 1;
        continue;
      }
      if (revertRefs.has(snap.snapshotId)) {
        keptRevertRef += 1;
        continue;
      }
      if (this.store.deleteSnapshot(sessionId, snap.snapshotId)) {
        deleted.push(snap.snapshotId);
      }
    }
    return { scanned: snapshots.length, keptRecent, keptRevertRef, deleted };
  }
}

export function snapshotTempDir(prefix = 'ruyi-snapshots-'): string {
  return join(tmpdir(), `${prefix}${randomUUID()}`);
}
