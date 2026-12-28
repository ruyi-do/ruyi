import type { BlobStore } from '../blob/blob-store.ts';
import type { EventStore } from '../session/event-store.ts';

export const SPILL_MAX_LINES = 2000;
export const SPILL_MAX_BYTES = 50 * 1024;
const PREVIEW_HEAD_LINES = 20;
const PREVIEW_TAIL_LINES = 10;

export interface SpillOptions {
  maxLines?: number;
  maxBytes?: number;
  kind?: string;
}

export interface SpillResult {
  spilled: boolean;
  text: string;
  blobHash?: string;
  lineCount: number;
  byteLength: number;
}

/**
 * Deterministic spill-at-insertion (§6.2). When a tool or read output exceeds
 * `maxLines` (default 2,000) or `maxBytes` (default 50 KiB), the full text is
 * persisted in BlobStore and replaced with a stable handle summary containing
 * the first 20 and last 10 lines. Same blob always produces identical text.
 */
export function maybeSpillOutput(
  blobStore: BlobStore,
  eventStore: EventStore | undefined,
  text: string,
  options: SpillOptions = {},
): SpillResult {
  const maxLines = options.maxLines ?? SPILL_MAX_LINES;
  const maxBytes = options.maxBytes ?? SPILL_MAX_BYTES;
  const byteLength = Buffer.byteLength(text, 'utf8');
  const lines = text.split('\n');
  const lineCount = lines.length;

  if (lineCount <= maxLines && byteLength <= maxBytes) {
    return { spilled: false, text, lineCount, byteLength };
  }

  const record =
    eventStore !== undefined
      ? blobStore.putWithStore(eventStore, text, options.kind ?? 'spill')
      : blobStore.put(text, options.kind ?? 'spill');
  const shortHash = record.hash.slice(0, 12);
  const kib = Math.max(1, Math.round(byteLength / 1024));
  const head = lines.slice(0, PREVIEW_HEAD_LINES).join('\n');
  const tail = lines.slice(-PREVIEW_TAIL_LINES).join('\n');
  const summary =
    `[blob sha256:${shortHash} | ${lineCount.toLocaleString('en-US')} lines | ${kib} KiB]\n` +
    `preview:\n${head}\n... (${Math.max(0, lineCount - PREVIEW_HEAD_LINES - PREVIEW_TAIL_LINES)} lines omitted) ...\n${tail}\n` +
    `read handle: blob:${record.hash}  (use \`read\` with blob id + offset/limit)`;

  return {
    spilled: true,
    text: summary,
    blobHash: record.hash,
    lineCount,
    byteLength,
  };
}

const SHA256_HEX = /^[a-f0-9]{64}$/;

/**
 * Read a bounded line range from a spilled blob by exact sha256 hash (§6.2).
 */
export function readBlobRange(
  blobStore: BlobStore,
  hash: string,
  offset = 1,
  limit = 200,
): { ok: true; content: string; totalLines: number; startLine: number; endLine: number } | { ok: false; error: string } {
  const cleanHash = hash.startsWith('blob:') ? hash.slice(5) : hash;
  if (!SHA256_HEX.test(cleanHash)) {
    return { ok: false, error: `invalid blob hash: ${cleanHash}` };
  }
  if (!blobStore.has(cleanHash)) {
    return { ok: false, error: `blob not found: ${cleanHash}` };
  }
  const text = blobStore.get(cleanHash).toString('utf8');
  const lines = text.split('\n');
  const startLine = Math.max(1, Math.floor(offset));
  const count = Math.max(1, Math.min(Math.floor(limit), 2000));
  const slice = lines.slice(startLine - 1, startLine - 1 + count);
  return {
    ok: true,
    content: slice.join('\n'),
    totalLines: lines.length,
    startLine,
    endLine: startLine + Math.max(0, slice.length - 1),
  };
}
