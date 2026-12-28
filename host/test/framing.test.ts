import assert from 'node:assert/strict';
import { test } from 'node:test';
import { MAX_EHABI_FRAME_BYTES } from '../../protocol/src/ehabi.ts';
import {
  FrameDecodeError,
  FrameTooLargeError,
  NdjsonDecoder,
  encodeFrame,
} from '../src/ehabi/framing.ts';

test('decodes multiple frames split at arbitrary byte boundaries', () => {
  const wire = Buffer.from(
    encodeFrame({ id: 1, method: 'ping' }) +
      '\n' +
      encodeFrame({ id: 2, result: { text: 'héllo 😀' } }),
    'utf8',
  );
  const expected = [
    { id: 1, method: 'ping' },
    { id: 2, result: { text: 'héllo 😀' } },
  ];
  for (const size of [1, 2, 3, 5, 8, 13, wire.length]) {
    const decoder = new NdjsonDecoder();
    const got: unknown[] = [];
    for (let start = 0; start < wire.length; start += size) {
      got.push(...decoder.push(wire.subarray(start, start + size)));
    }
    decoder.end();
    assert.deepEqual(got, expected, `chunk size ${size}`);
  }
});

test('handles CRLF line endings and skips blank lines', () => {
  const decoder = new NdjsonDecoder();
  const messages = decoder.push(Buffer.from('\r\n  \n{"a":1}\r\n\n{"b":2}\n', 'utf8'));
  assert.deepEqual(messages, [{ a: 1 }, { b: 2 }]);
});

test('accepts a frame of exactly 16 MiB and rejects a larger one', () => {
  const decoder = new NdjsonDecoder();
  const overhead = Buffer.byteLength('{"pad":""}', 'utf8');
  const exact = { pad: 'x'.repeat(MAX_EHABI_FRAME_BYTES - overhead) };
  const frame = Buffer.from(encodeFrame(exact), 'utf8');
  assert.equal(frame.length - 1, MAX_EHABI_FRAME_BYTES);
  const got = decoder.push(frame);
  assert.equal(got.length, 1);
  assert.equal((got[0] as { pad: string }).pad.length, exact.pad.length);

  const bigger = { pad: 'x'.repeat(MAX_EHABI_FRAME_BYTES - overhead + 1) };
  assert.throws(() => decoder.push(Buffer.from(encodeFrame(bigger), 'utf8')), FrameTooLargeError);
});

test('rejects an oversized partial frame before a newline arrives', () => {
  const decoder = new NdjsonDecoder({ maxFrameBytes: 32 });
  assert.throws(() => decoder.push(Buffer.alloc(33, 0x61)), FrameTooLargeError);
  assert.equal(decoder.bufferedBytes, 0);
});

test('rejects invalid UTF-8, invalid JSON, and unterminated frames', () => {
  const decoder = new NdjsonDecoder();
  assert.throws(() => decoder.push(Buffer.from([0xff, 0xfe, 0x0a])), FrameDecodeError);
  assert.throws(() => decoder.push(Buffer.from('{"a":\n', 'utf8')), FrameDecodeError);
  const pending = new NdjsonDecoder();
  assert.deepEqual(pending.push(Buffer.from('{"a":1}', 'utf8')), []);
  assert.equal(pending.bufferedBytes, 7);
  assert.throws(() => pending.end(), /unterminated NDJSON frame/);
});

test('encodeFrame produces one LF-terminated JSON line', () => {
  assert.equal(encodeFrame({ id: 1 }), '{"id":1}\n');
  assert.throws(() => encodeFrame(() => 1), FrameDecodeError);
});
