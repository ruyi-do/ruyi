import { spawn } from 'node:child_process';

const [binary, countArg = '2000', padArg = '1024'] = process.argv.slice(2);
if (!binary) {
  console.error('usage: node ehabi-bench.mjs <ruyi_probe-binary> [roundTrips] [padBytes]');
  process.exit(2);
}
const roundTrips = Number.parseInt(countArg, 10);
const padBytes = Number.parseInt(padArg, 10);
const budgetP95Ms = 2;

const child = spawn(binary, ['echo'], { stdio: ['pipe', 'pipe', 'pipe'] });
let stdoutBuffer = '';
let stderrText = '';
const queuedLines = [];
let waiter = null;

child.stdout.setEncoding('utf8');
child.stdout.on('data', (chunk) => {
  stdoutBuffer += chunk;
  for (;;) {
    const index = stdoutBuffer.indexOf('\n');
    if (index < 0) break;
    const line = stdoutBuffer.slice(0, index);
    stdoutBuffer = stdoutBuffer.slice(index + 1);
    if (waiter !== null) {
      const resolve = waiter;
      waiter = null;
      resolve(line);
    } else {
      queuedLines.push(line);
    }
  }
});
child.stderr.setEncoding('utf8');
child.stderr.on('data', (chunk) => {
  stderrText += chunk;
});

function nextLine(timeoutMs) {
  if (queuedLines.length > 0) return Promise.resolve(queuedLines.shift());
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => {
      waiter = null;
      reject(new Error(`timed out after ${timeoutMs} ms waiting for echo reply`));
    }, timeoutMs);
    waiter = (line) => {
      clearTimeout(timer);
      resolve(line);
    };
  });
}

function exitPromise() {
  return new Promise((resolve, reject) => {
    child.once('error', reject);
    child.once('exit', (code, signal) => resolve({ code, signal }));
  });
}

const pad = 'x'.repeat(padBytes);
const samplesMs = [];
let badReplies = 0;

try {
  for (let i = 0; i < roundTrips; i += 1) {
    const request = `{"jsonrpc":"2.0","id":${i},"method":"ping","params":{"pad":"${pad}"}}\n`;
    const started = process.hrtime.bigint();
    child.stdin.write(request);
    const line = await nextLine(10000);
    const elapsedMs = Number(process.hrtime.bigint() - started) / 1e6;
    samplesMs.push(elapsedMs);
    try {
      const reply = JSON.parse(line);
      if (reply.id !== i || reply.jsonrpc !== '2.0' || typeof reply.result !== 'object') badReplies += 1;
    } catch {
      badReplies += 1;
    }
  }
  child.stdin.end();
  const exited = await Promise.race([
    exitPromise(),
    new Promise((_, reject) => setTimeout(() => reject(new Error('echo process did not exit')), 5000)),
  ]);
  if (exited.code !== 0) badReplies += 1;
} catch (error) {
  try {
    child.kill('SIGKILL');
  } catch {
    // ignore cleanup failure
  }
  console.log(JSON.stringify({ error: String(error), stderr: stderrText.slice(0, 500) }));
  process.exit(1);
}

const sorted = [...samplesMs].sort((a, b) => a - b);
const pick = (fraction) => sorted[Math.max(0, Math.ceil(sorted.length * fraction) - 1)];
const p50Ms = pick(0.5);
const p95Ms = pick(0.95);
const meanMs = samplesMs.reduce((sum, value) => sum + value, 0) / samplesMs.length;
const maxMs = sorted[sorted.length - 1];
const pass = badReplies === 0 && p95Ms <= budgetP95Ms;
console.log(
  JSON.stringify(
    {
      roundTrips,
      padBytes,
      badReplies,
      p50Ms: Number(p50Ms.toFixed(4)),
      p95Ms: Number(p95Ms.toFixed(4)),
      meanMs: Number(meanMs.toFixed(4)),
      maxMs: Number(maxMs.toFixed(4)),
      budgetP95Ms,
      pass,
    },
    null,
    2,
  ),
);
process.exit(pass ? 0 : 1);
