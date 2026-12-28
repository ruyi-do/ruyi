// Standalone NDJSON framing probe for P0 feasibility gate (no host/src dependency).
const MAX_FRAME_BYTES = 16 * 1024 * 1024;

function encodeFrame(msg) {
  const body = Buffer.from(`${JSON.stringify(msg)}\n`, 'utf8');
  if (body.length > MAX_FRAME_BYTES) throw new Error('FrameTooLargeError');
  return body;
}

class NdjsonDecoder {
  constructor(maxBytes = MAX_FRAME_BYTES) {
    this.maxBytes = maxBytes;
    this.buf = Buffer.alloc(0);
  }
  push(chunk) {
    this.buf = Buffer.concat([this.buf, Buffer.from(chunk)]);
    const out = [];
    for (;;) {
      const nl = this.buf.indexOf(10);
      if (nl < 0) {
        if (this.buf.length > this.maxBytes) throw new Error('FrameTooLargeError');
        break;
      }
      const line = this.buf.subarray(0, nl);
      this.buf = this.buf.subarray(nl + 1);
      if (line.length > this.maxBytes) throw new Error('FrameTooLargeError');
      if (line.length === 0) continue;
      out.push(JSON.parse(line.toString('utf8')));
    }
    return out;
  }
  end() {
    if (this.buf.length > 0) throw new Error('FrameDecodeError: trailing bytes');
  }
}

const samples = [
  { jsonrpc: '2.0', id: 1, method: 'ping', params: { ok: true } },
  { jsonrpc: '2.0', id: 2, result: { text: '你好世界 🚀\nline2' } },
];
const joined = Buffer.concat(samples.map(encodeFrame));
const dec = new NdjsonDecoder();
const out = [];
for (let i = 0; i < joined.length; i += 3) {
  out.push(...dec.push(joined.subarray(i, i + 3)));
}
dec.end();

let rejectedInvalid = false;
try {
  new NdjsonDecoder().push(Buffer.from('{bad}\n'));
} catch {
  rejectedInvalid = true;
}
let rejectedTrailing = false;
try {
  const d = new NdjsonDecoder();
  d.push(Buffer.from('{"a":1}'));
  d.end();
} catch {
  rejectedTrailing = true;
}

const overhead = Buffer.byteLength(JSON.stringify({ pad: '' }), 'utf8');
const exactFrame = Buffer.from(`${JSON.stringify({ pad: 'x'.repeat(MAX_FRAME_BYTES - overhead) })}\n`, 'utf8');
let exact16MiB = false;
try {
  const exactOut = new NdjsonDecoder().push(exactFrame);
  exact16MiB = exactOut.length === 1 && exactOut[0].pad.length === MAX_FRAME_BYTES - overhead;
} catch {
  exact16MiB = false;
}
const oversizeFrame = Buffer.from(`${JSON.stringify({ pad: 'x'.repeat(MAX_FRAME_BYTES - overhead + 1) })}\n`, 'utf8');
let oversizeRejected = false;
try {
  new NdjsonDecoder().push(oversizeFrame);
} catch {
  oversizeRejected = true;
}

const ok =
  out.length === 2 &&
  out[0].id === 1 &&
  out[1].result.text === '你好世界 🚀\nline2' &&
  exact16MiB &&
  oversizeRejected &&
  rejectedInvalid &&
  rejectedTrailing;

console.log(JSON.stringify({ ok, frames: out.length, exact16MiB, oversizeRejected, rejectedInvalid, rejectedTrailing }, null, 2));
process.exit(ok ? 0 : 1);
