import { MAX_EHABI_FRAME_BYTES } from '../../../protocol/src/ehabi.ts';

export class FrameTooLargeError extends Error {
  constructor(message: string) {
    super(message);
    this.name = 'FrameTooLargeError';
  }
}

export class FrameDecodeError extends Error {
  constructor(message: string) {
    super(message);
    this.name = 'FrameDecodeError';
  }
}

const EDGE_WHITESPACE = /^[\t\r\n ]+|[\t\r\n ]+$/g;

export interface NdjsonDecoderOptions {
  maxFrameBytes?: number;
}

/**
 * Incremental NDJSON framing for EHABI (§1.3): UTF-8, LF-delimited JSON,
 * 16 MiB default frame cap. Blank lines are skipped.
 */
export class NdjsonDecoder {
  private readonly chunks: Buffer[] = [];
  private buffered = 0;
  private readonly maxFrameBytes: number;
  private readonly textDecoder = new TextDecoder('utf-8', { fatal: true });

  constructor(options: NdjsonDecoderOptions = {}) {
    this.maxFrameBytes = options.maxFrameBytes ?? MAX_EHABI_FRAME_BYTES;
  }

  get bufferedBytes(): number {
    return this.buffered;
  }

  push(chunk: Buffer | Uint8Array): unknown[] {
    const buf = Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk);
    const messages: unknown[] = [];
    let start = 0;
    for (let i = 0; i < buf.length; i += 1) {
      if (buf[i] !== 0x0a) continue;
      const piece = buf.subarray(start, i);
      start = i + 1;
      const frame = this.takeFrame(piece);
      if (frame !== null) messages.push(frame);
    }
    if (start < buf.length) this.append(buf.subarray(start));
    return messages;
  }

  /** Call at stream end; a non-empty unterminated buffer is a protocol error. */
  end(): void {
    if (this.buffered > 0) {
      const bytes = this.buffered;
      this.reset();
      throw new FrameDecodeError(`unterminated NDJSON frame (${bytes} bytes)`);
    }
  }

  private append(piece: Buffer): void {
    if (piece.length === 0) return;
    const nextSize = this.buffered + piece.length;
    if (nextSize > this.maxFrameBytes) {
      this.reset();
      throw new FrameTooLargeError(`NDJSON frame exceeds ${this.maxFrameBytes} bytes`);
    }
    this.chunks.push(Buffer.from(piece));
    this.buffered = nextSize;
  }

  private takeFrame(lastPiece: Buffer): unknown | null {
    const total = this.buffered + lastPiece.length;
    if (total > this.maxFrameBytes) {
      this.reset();
      throw new FrameTooLargeError(`NDJSON frame exceeds ${this.maxFrameBytes} bytes`);
    }
    const frameBytes =
      this.chunks.length === 0 ? lastPiece : Buffer.concat([...this.chunks, lastPiece], total);
    this.reset();
    return this.decodeFrame(frameBytes);
  }

  private decodeFrame(bytes: Buffer): unknown | null {
    let text: string;
    try {
      text = this.textDecoder.decode(bytes);
    } catch {
      throw new FrameDecodeError('frame is not valid UTF-8');
    }
    const trimmed = text.replace(EDGE_WHITESPACE, '');
    if (trimmed.length === 0) return null;
    try {
      return JSON.parse(trimmed) as unknown;
    } catch (error) {
      throw new FrameDecodeError(`frame is not valid JSON: ${(error as Error).message}`);
    }
  }

  private reset(): void {
    this.chunks.length = 0;
    this.buffered = 0;
  }
}

export function encodeFrame(message: unknown): string {
  const json = JSON.stringify(message);
  if (json === undefined) throw new FrameDecodeError('message is not JSON-serializable');
  return `${json}\n`;
}
