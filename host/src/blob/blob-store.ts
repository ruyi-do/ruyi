import { createHash, randomUUID } from 'node:crypto';
import { existsSync, mkdirSync, readdirSync, readFileSync, renameSync, unlinkSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';
import type { EventStore } from '../session/event-store.ts';

export const DEFAULT_BLOB_GRACE_PERIOD_MS = 7 * 24 * 60 * 60 * 1000;
export const DEFAULT_SESSION_BLOB_QUOTA_BYTES = 1024 * 1024 * 1024;
export const DEFAULT_TOTAL_BLOB_QUOTA_BYTES = 10 * 1024 * 1024 * 1024;

const SHA256_HEX = /^[a-f0-9]{64}$/;

export interface BlobRecord {
  hash: string;
  size: number;
  kind: string;
  path: string;
}

export interface BlobPutResult extends BlobRecord {
  deduplicated: boolean;
  quotaWarning?: string;
}

export interface BlobGcResult {
  scanned: number;
  keptReferenced: number;
  keptGracePeriod: number;
  deleted: string[];
  freedBytes: number;
}

export interface BlobStoreOptions {
  rootDir?: string;
  gracePeriodMs?: number;
  sessionQuotaBytes?: number;
  totalQuotaBytes?: number;
  now?: () => number;
}

export class BlobQuotaError extends Error {
  readonly code = 'BLOB_QUOTA_EXCEEDED';

  constructor(message: string) {
    super(message);
    this.name = 'BlobQuotaError';
  }
}

/**
 * Content-addressed local blob store (§6.2/§8.3). Bytes are stored under
 * `<rootDir>/<sha256>` with atomic writes; event logs only carry references.
 * Includes quota checks and reference-aware garbage collection.
 */
export class BlobStore {
  private readonly rootDir: string;
  private readonly gracePeriodMs: number;
  private readonly sessionQuotaBytes: number;
  private readonly totalQuotaBytes: number;
  private readonly now: () => number;

  constructor(options: BlobStoreOptions = {}) {
    this.rootDir = options.rootDir ?? join(homedir(), '.local', 'state', 'ruyi', 'blobs');
    this.gracePeriodMs = options.gracePeriodMs ?? DEFAULT_BLOB_GRACE_PERIOD_MS;
    this.sessionQuotaBytes = options.sessionQuotaBytes ?? DEFAULT_SESSION_BLOB_QUOTA_BYTES;
    this.totalQuotaBytes = options.totalQuotaBytes ?? DEFAULT_TOTAL_BLOB_QUOTA_BYTES;
    this.now = options.now ?? Date.now;
  }

  get directory(): string {
    return this.rootDir;
  }

  pathFor(hash: string): string {
    return join(this.rootDir, hash);
  }

  has(hash: string): boolean {
    if (!SHA256_HEX.test(hash)) return false;
    return existsSync(this.pathFor(hash));
  }

  put(data: Buffer | string, kind = 'blob'): BlobRecord {
    const buffer = Buffer.isBuffer(data) ? data : Buffer.from(data, 'utf8');
    const hash = createHash('sha256').update(buffer).digest('hex');
    mkdirSync(this.rootDir, { recursive: true });
    const target = this.pathFor(hash);
    if (!existsSync(target)) {
      const temp = `${target}.tmp-${randomUUID()}`;
      try {
        writeFileSync(temp, buffer);
        renameSync(temp, target);
      } catch (error) {
        try {
          if (existsSync(temp)) unlinkSync(temp);
        } catch {
          // ignore cleanup error after primary failure
        }
        throw error;
      }
    }
    return { hash, size: buffer.length, kind, path: target };
  }

  /**
   * Store a blob, enforcing the per-session quota and recording metadata in
   * the EventStore `blob` table (§8.3). Emits a warning when the host total
   * soft limit is exceeded.
   */
  putWithStore(
    store: EventStore,
    data: Buffer | string,
    kind = 'blob',
    options: { createdAt?: number } = {},
  ): BlobPutResult {
    const buffer = Buffer.isBuffer(data) ? data : Buffer.from(data, 'utf8');
    const hash = createHash('sha256').update(buffer).digest('hex');
    const existing = store.getBlob(hash);
    const alreadyOnDisk = this.has(hash);
    if (!alreadyOnDisk && buffer.length > this.sessionQuotaBytes) {
      throw new BlobQuotaError(
        `blob size ${buffer.length} exceeds session quota ${this.sessionQuotaBytes}; run /compact or clean blobs`,
      );
    }
    const record = this.put(buffer, kind);
    const createdAt = options.createdAt ?? this.now();
    if (existing === undefined) {
      store.insertBlob(record.hash, record.size, record.kind, createdAt);
    }
    const totalBytes = store.totalBlobBytes();
    const quotaWarning =
      totalBytes > this.totalQuotaBytes
        ? `blob store total ${totalBytes} bytes exceeds soft limit ${this.totalQuotaBytes}`
        : undefined;
    return {
      ...record,
      deduplicated: existing !== undefined && alreadyOnDisk,
      ...(quotaWarning !== undefined ? { quotaWarning } : {}),
    };
  }

  get(hash: string): Buffer {
    if (!SHA256_HEX.test(hash)) {
      throw new Error(`invalid blob hash: ${hash}`);
    }
    return readFileSync(this.pathFor(hash));
  }

  delete(hash: string): boolean {
    if (!SHA256_HEX.test(hash)) return false;
    const target = this.pathFor(hash);
    if (!existsSync(target)) return false;
    unlinkSync(target);
    return true;
  }

  listFiles(): string[] {
    if (!existsSync(this.rootDir)) return [];
    return readdirSync(this.rootDir).filter((name) => SHA256_HEX.test(name)).sort();
  }

  /**
   * Garbage-collect unreferenced blobs older than `gracePeriodMs` (§8.3).
   * Any hash referenced by an event, an unfinished effect intent, or a job row
   * is preserved. Both the SQLite metadata row and the disk file are removed.
   */
  collectGarbage(
    store: EventStore,
    options: { gracePeriodMs?: number; now?: number } = {},
  ): BlobGcResult {
    const gracePeriodMs = options.gracePeriodMs ?? this.gracePeriodMs;
    const now = options.now ?? this.now();
    const referenced = store.listReferencedBlobHashes();
    const rows = store.listBlobs();
    let keptReferenced = 0;
    let keptGracePeriod = 0;
    let freedBytes = 0;
    const deleted: string[] = [];

    for (const row of rows) {
      if (referenced.has(row.hash)) {
        keptReferenced += 1;
        continue;
      }
      if (now - row.createdAt < gracePeriodMs) {
        keptGracePeriod += 1;
        continue;
      }
      this.delete(row.hash);
      store.deleteBlob(row.hash);
      deleted.push(row.hash);
      freedBytes += row.size;
    }

    return {
      scanned: rows.length,
      keptReferenced,
      keptGracePeriod,
      deleted,
      freedBytes,
    };
  }
}
