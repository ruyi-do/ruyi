import { NdjsonDecoder, encodeFrame, FrameDecodeError, FrameTooLargeError } from '../../host/src/ehabi/framing.ts';
import { MAX_EHABI_FRAME_BYTES } from '../../protocol/src/ehabi.ts';

function fail(message) {
  console.error(`framing-probe: ${message}`);
  process.exit(1);
}

const overhead = Buffer.byteLength('{"pad":""}', 'utf8');
if (overhead >= MAX_EHABI_FRAME_BYTES) fail('test setup error');
const exact = { pad: 'x'.repeat(MAX_EHABI_FRAME_BYTES - overhead) };
const exactFrame = Buffer.from(encodeFrame(exact), 'utf8');
if (exactFrame.length - 1 !== MAX_EHABI_FRAME_BYTES) fail('exact frame length mismatch');
const decoder = new NdjsonDecoder();
const got = decoder.push(exactFrame);
if (got.length !== 1 || got[0].pad.length !== exact.pad.length) fail('exact 16 MiB frame was not accepted');

const bigger = { pad: 'x'.repeat(MAX_EHABI_FRAME_BYTES - overhead + 1) };
let oversizeRejected = false;
try {
  decoder.push(Buffer.from(encodeFrame(bigger), 'utf8'));
} catch (error) {
  oversizeRejected = error instanceof FrameTooLargeError;
}
if (!oversizeRejected) fail('oversize frame was not rejected');

let invalidUtf8Rejected = false;
try {
  decoder.push(Buffer.from([0xff, 0xfe, 0x0a]));
} catch (error) {
  invalidUtf8Rejected = error instanceof FrameDecodeError;
}
if (!invalidUtf8Rejected) fail('invalid UTF-8 frame was not rejected');

let invalidJsonRejected = false;
try {
  decoder.push(Buffer.from('{"a":\n', 'utf8'));
} catch (error) {
  invalidJsonRejected = error instanceof FrameDecodeError;
}
if (!invalidJsonRejected) fail('invalid JSON frame was not rejected');

console.log(
  JSON.stringify({
    exact16MiB: true,
    oversizeRejected,
    invalidUtf8Rejected,
    invalidJsonRejected,
  }),
);
