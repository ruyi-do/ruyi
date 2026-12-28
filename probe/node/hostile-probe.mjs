import { spawnSync } from 'node:child_process';

const binary = process.argv[2];
if (!binary) {
  console.error('usage: node hostile-probe.mjs <ruyi_probe-binary>');
  process.exit(2);
}

const cases = [
  ['deep_array_10k', Buffer.from('['.repeat(10000) + ']'.repeat(10000))],
  ['deep_array_open_50k', Buffer.from('['.repeat(50000))],
  ['deep_object_20k', Buffer.from('{"a":'.repeat(20000) + '1' + '}'.repeat(20000))],
  ['huge_string_4m', Buffer.from(JSON.stringify({ text: 'y'.repeat(4 * 1024 * 1024) }))],
  ['duplicate_keys', Buffer.from('{"a":1,"a":2}')],
  [
    'invalid_utf8',
    Buffer.concat([Buffer.from('{"a":"'), Buffer.from([0xff, 0xfe]), Buffer.from('"}')]),
  ],
  ['bad_number', Buffer.from('{"a":01}')],
  ['trailing_garbage', Buffer.from('{"a":1} trailing')],
  ['embedded_nul', Buffer.from('{"a":"x\u0000y"}')],
];

const results = [];
let graceful = true;
for (const [name, input] of cases) {
  const started = Date.now();
  const run = spawnSync(binary, ['hostile'], {
    input,
    encoding: 'utf8',
    timeout: 15000,
    maxBuffer: 1024 * 1024,
  });
  const elapsedMs = Date.now() - started;
  let parsed = null;
  try {
    parsed = JSON.parse((run.stdout ?? '').trim());
  } catch {
    parsed = null;
  }
  const ok = run.error === undefined && run.status === 0 && parsed !== null && typeof parsed.status === 'string';
  if (!ok) graceful = false;
  results.push({
    name,
    ok,
    exit: run.status,
    signal: run.signal ?? null,
    elapsedMs,
    status: parsed?.status ?? null,
    bytes: parsed?.bytes ?? null,
    error: run.error ? String(run.error) : null,
  });
}

const summary = {
  cases: results.length,
  graceful,
  accepted: results.filter((item) => item.status === 'accepted').length,
  rejected: results.filter((item) => item.status === 'rejected').length,
  results,
};
console.log(JSON.stringify(summary, null, 2));
process.exit(graceful ? 0 : 1);
