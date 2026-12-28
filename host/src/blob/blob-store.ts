import { createHash, randomUUID } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';

export interface BlobRecord {
  hash: string;
  size: number;
  kind: string;
  path: string;
}

export interface BlobStoreOptions {
  rootDir?: string;
}

/**
 * Content-addressed local blob store (§6.2/§8.3). Bytes are stored under
 * `<rootDir>/<sha256>` with atomic writes; event logs only carry references.
 */
export class BlobStore {
  private readonly rootDir: string;

  constructor(options: BlobStoreOptions = {}) {
    this.rootDir = options.rootDir ?? join(homedir(), '.local', 'state', 'ruyi', 'blobs');
  }

  get directory(): string {
    return this.rootDir;
  }

  pathFor(hash: string): string {
    return join(this.rootDir, hash);
  }

  has(hash: string): boolean {
    return existsSync(this.pathFor(hash));
  }

  put(data: Buffer | string, kind = 'blob'): BlobRecord {
    const buffer = Buffer.isBuffer(data) ? data : Buffer.from(data, 'utf8');
    const hash = createHash('sha256').update(buffer).digest('hex');
    mkdirSync(this.rootDir, { recursive: true });
    const target = this.pathFor(hash);
    if (!existsSync(target)) {
      const temp = `${target}.tmp-${randomUUID()}`;
      writeFileSync(temp, buffer);
      renameSync(temp, target);
    }
    return { hash, size: buffer.length, kind, path: target };
  }

  get(hash: string): Buffer {
    return readFileSync(this.pathFor(hash));
  }
}
