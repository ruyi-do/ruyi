import { spawn } from 'node:child_process';
import { NdjsonDecoder, encodeFrame } from '../../host/src/ehabi/framing.ts';
import { EhabiServer } from '../../host/src/ehabi/server.ts';
import { EventStore } from '../../host/src/session/event-store.ts';

const binary = process.argv[2];
if (!binary) {
  console.error('usage: node kernel-ehabi-integration.mjs <ruyi_kernel-binary>');
  process.exit(2);
}

const store = new EventStore();
const server = new EhabiServer({
  hostVersion: '0.1.0',
  workspaceRoots: ['/work'],
  newGrantId: () => 'grant_int',
  eventStore: store,
});
const sessionId = 'ses_int';
const child = spawn(binary, ['ehabi-selftest', sessionId], { stdio: ['pipe', 'pipe', 'pipe'] });
const decoder = new NdjsonDecoder();
const errors = [];
let chain = Promise.resolve();
let stderr = '';

child.stderr.setEncoding('utf8');
child.stderr.on('data', (chunk) => {
  stderr += chunk;
});
child.stdout.on('data', (chunk) => {
  let messages;
  try {
    messages = decoder.push(chunk);
  } catch (error) {
    errors.push(`decode: ${String(error)}`);
    child.kill('SIGKILL');
    return;
  }
  for (const message of messages) {
    chain = chain
      .then(async () => {
        const response = await server.handle(message);
        if (response !== null) child.stdin.write(encodeFrame(response));
      })
      .catch((error) => {
        errors.push(`handle: ${String(error)}`);
      });
  }
});

const exited = await new Promise((resolve, reject) => {
  child.once('error', reject);
  child.once('exit', (code, signal) => resolve({ code, signal }));
});
await chain;
try {
  decoder.end();
} catch (error) {
  errors.push(`end: ${String(error)}`);
}
const events = store.readAll(sessionId);
const eventTypes = events.map((event) => event.type);
const ok =
  exited.code === 0 &&
  errors.length === 0 &&
  server.state.initialized &&
  server.state.sessionGrantId === 'grant_int' &&
  JSON.stringify(eventTypes) === JSON.stringify(['turn/start', 'turn/end']) &&
  events[0]?.data?.turn === 1 &&
  events[1]?.data?.reason === 'completed';
console.log(
  JSON.stringify(
    {
      ok,
      exitCode: exited.code,
      signal: exited.signal,
      initialized: server.state.initialized,
      sessionGrantId: server.state.sessionGrantId,
      policyDigest: server.state.initialized ? 'present' : null,
      eventTypes,
      seqs: events.map((event) => event.seq),
      stderr: stderr.trim(),
      errors,
    },
    null,
    2,
  ),
);
store.close();
process.exit(ok ? 0 : 1);
