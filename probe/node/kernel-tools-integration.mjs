import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { createHash } from 'node:crypto';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { NdjsonDecoder, encodeFrame } from '../../host/src/ehabi/framing.ts';
import { EhabiServer } from '../../host/src/ehabi/server.ts';
import { EventStore } from '../../host/src/session/event-store.ts';

const binary = process.argv[2];
if (!binary) {
  console.error('usage: node kernel-tools-integration.mjs <ruyi_kernel-binary>');
  process.exit(2);
}

const dir = mkdtempSync(join(tmpdir(), 'ruyi-kernel-tools-'));
const outside = mkdtempSync(join(tmpdir(), 'ruyi-kernel-tools-outside-'));
const root = realpathSync(dir);
const sha = (text) => createHash('sha256').update(text).digest('hex');
const outsideReal = realpathSync(outside);
const notesPath = join(root, 'notes.txt');
const escapePath = join(root, '..', 'ruyi-escape.txt');
const outsidePwn = join(outsideReal, 'pwn.txt');

const toolCalls = [
  { id: 'call_write', name: 'write', args: { path: 'notes.txt', content: 'hello tools\n' } },
  { id: 'call_edit', name: 'edit', args: { path: 'notes.txt', oldString: 'hello', newString: 'HELLO' } },
  { id: 'call_shell_append', name: 'shell', args: { command: 'printf shell-appended >> notes.txt' } },
  { id: 'call_shell_escape', name: 'shell', args: { command: `printf pwn > '${outsidePwn}'` } },
  { id: 'call_read', name: 'read', args: { path: 'notes.txt' } },
  { id: 'call_write_escape', name: 'write', args: { path: escapePath, content: 'nope' } },
];

const notifications = [];
const adapterCalls = [];
let chunkCount = 0;
const scriptedAdapter = {
  async *stream(call) {
    adapterCalls.push(call);
    if (adapterCalls.length === 1) {
      let index = 0;
      for (const item of toolCalls) {
        const raw = JSON.stringify(item.args);
        yield { type: 'block-start', index, blockType: 'tool-call' };
        chunkCount += 1;
        yield { type: 'tool-call-delta', index, id: item.id, name: item.name, argumentsDelta: raw };
        chunkCount += 1;
        yield { type: 'block-end', index, block: { type: 'tool-call', id: item.id, name: item.name, argumentsRaw: raw } };
        chunkCount += 1;
        index += 1;
      }
      yield { type: 'finish', reason: 'tool_calls' };
      chunkCount += 1;
    } else {
      yield { type: 'block-start', index: 0, blockType: 'text' };
      yield { type: 'text-delta', index: 0, text: 'All tools done.' };
      yield { type: 'block-end', index: 0, block: { type: 'text', text: 'All tools done.' } };
      yield { type: 'finish', reason: 'stop' };
      chunkCount += 4;
    }
  },
};

const store = new EventStore();
let child;
const server = new EhabiServer({
  hostVersion: '0.1.0',
  workspaceRoots: [root],
  newGrantId: () => 'grant_tools',
  eventStore: store,
  chatAdapter: scriptedAdapter,
  sendNotification: (note) => {
    notifications.push(note);
    child.stdin.write(encodeFrame(note));
  },
});
child = spawn(binary, ['runtime', 'ses_tools_rt', 'Exercise write, edit and shell tools', 'deepseek-chat'], {
  stdio: ['pipe', 'pipe', 'pipe'],
});
const autoApproved = [];
const answerer = setInterval(() => {
  for (const pending of server.listPendingApprovals()) {
    const response = server.respondApproval(pending.approvalId, { decision: 'allow' });
    if (response.ok) autoApproved.push({ approvalId: pending.approvalId, resource: pending.resource });
  }
}, 5);
const decoder = new NdjsonDecoder();
const errors = [];
let stderr = '';
let chain = Promise.resolve();
child.stderr.setEncoding('utf8');
child.stderr.on('data', (chunk) => {
  stderr += chunk;
});
child.stdout.on('data', (chunk) => {
  let messages;
  try {
    messages = decoder.push(chunk);
  } catch (error) {
    errors.push(String(error));
    child.kill('SIGKILL');
    return;
  }
  for (const message of messages) {
    chain = chain
      .then(async () => {
        const response = await server.handle(message);
        if (response !== null) child.stdin.write(encodeFrame(response));
      })
      .catch((error) => errors.push(String(error)));
  }
});
const exit = await new Promise((resolve, reject) => {
  child.once('error', reject);
  child.once('exit', (code, signal) => resolve({ code, signal }));
});
await chain;
decoder.end();

clearInterval(answerer);
const events = store.readAll('ses_tools_rt');
const types = events.map((event) => event.type);
const intents = events.filter((event) => event.type === 'effect/intent');
const outcomes = events.filter((event) => event.type === 'effect/outcome');
const toolResults = events.filter((event) => event.type === 'tool/result');

assert.equal(exit.code, 0, `kernel exit ${exit.code}: ${stderr}`);
assert.deepEqual(errors, []);
assert.match(stderr, /runtime ok session=ses_tools_rt/);
assert.deepEqual(events.map((event) => event.seq), events.map((_event, index) => index));

assert.deepEqual(
  intents.map((event) => event.data.kind),
  ['LLMCall', 'FsWrite', 'FsWrite', 'ShellExec', 'ShellExec', 'FsRead', 'FsWrite', 'LLMCall'],
);
assert.deepEqual(
  outcomes.map((event) => event.data.status),
  ['ok', 'ok', 'ok', 'ok', 'ok', 'ok', 'error', 'ok'],
);
assert.deepEqual(
  outcomes.map((event) => event.data.effectId),
  intents.map((event) => event.data.effectId),
);
assert.equal(outcomes[6].data.error.code, 'PATH_DENIED');
assert.equal(autoApproved.length, 2, 'both shell commands required approval');
assert.equal(events.filter((event) => event.type === 'approval/asked').length, 2);
assert.equal(events.filter((event) => event.type === 'approval/decided').length, 2);
assert.ok(events.filter((event) => event.type === 'approval/decided').every((event) => event.data.outcome === 'allowed-once'));

// Capability tokens are attached to write/edit/shell intents and unique per effect.
const tokenIntents = intents.filter(
  (event) => event.data.kind === 'FsWrite' || (event.data.kind === 'ShellExec' && event.data.capability?.capId),
);
const capIds = tokenIntents.map((event) => event.data.capability.capId);
assert.equal(new Set(capIds).size, capIds.length);
assert.ok(capIds.every((capId) => typeof capId === 'string' && capId.startsWith('cap_')));
const writeToken = intents[1].data.capability;
assert.equal(writeToken.effectKind, 'FsWrite');
assert.deepEqual(writeToken.ops, ['write']);
assert.deepEqual(writeToken.resources, [notesPath]);
assert.equal(writeToken.write, true);
const shellToken = intents[3].data.capability;
assert.equal(shellToken.effectKind, 'ShellExec');
assert.deepEqual(shellToken.resources, ['printf shell-appended >> notes.txt']);
assert.equal(shellToken.write, true);

// FsWrite intents carry recovery.files hashes so crash reconciliation can decide ok/not_applied/unknown.
const writeRecovery = intents[1].data.recovery?.files?.[0];
assert.equal(writeRecovery?.path, notesPath);
assert.equal(writeRecovery?.beforeHash, '', 'new file has empty beforeHash');
assert.equal(writeRecovery?.afterHash, sha('hello tools\n'));
const editRecovery = intents[2].data.recovery?.files?.[0];
assert.equal(editRecovery?.path, notesPath);
assert.equal(editRecovery?.beforeHash, sha('hello tools\n'));
assert.equal(editRecovery?.afterHash, sha('HELLO tools\n'));
const shellRecovery = intents[3].data.recovery;
assert.equal(shellRecovery, undefined, 'shell intents have no file recovery metadata');

assert.equal(toolResults.length, 6);
assert.match(toolResults[0].data.message.content[0].text, /^wrote \d+ bytes to /);
assert.match(toolResults[1].data.message.content[0].text, /1 replacement\(s\)/);
assert.match(toolResults[2].data.message.content[0].text, /^exit=0 timedOut=false/);
assert.match(toolResults[3].data.message.content[0].text, /^exit=[1-9]/);
assert.equal(toolResults[4].data.message.content[0].text, 'HELLO tools\nshell-appended');
assert.equal(toolResults[5].data.message.isError, true);
assert.equal(toolResults[5].data.error.code, 'PATH_DENIED');

assert.equal(readFileSync(notesPath, 'utf8'), 'HELLO tools\nshell-appended');
assert.equal(existsSync(outsidePwn), false, 'sandbox must block writes outside workspace roots');
assert.equal(existsSync(escapePath), false, 'path escape write must be rejected');

assert.equal(notifications.length, chunkCount);
assert.ok(notifications.every((note) => note.method === '$/stream'));
assert.equal(adapterCalls.length, 2);
assert.deepEqual(adapterCalls[0].messages.map((message) => message.role), ['system', 'user']);
assert.deepEqual(adapterCalls[1].messages.map((message) => message.role), [
  'system',
  'user',
  'assistant',
  'tool-result',
  'tool-result',
  'tool-result',
  'tool-result',
  'tool-result',
  'tool-result',
]);
assert.equal(adapterCalls[1].messages[7].content[0].text, 'HELLO tools\nshell-appended');
assert.equal(events.filter((event) => event.type === 'turn/end')[0].data.reason, 'completed');
assert.equal(events.filter((event) => event.type === 'step/start').length, 2);

console.log(
  JSON.stringify(
    {
      ok: true,
      exitCode: exit.code,
      events: events.length,
      effectKinds: intents.map((event) => event.data.kind),
      outcomeStatuses: outcomes.map((event) => event.data.status),
      toolResults: toolResults.map((event) => ({
        callId: event.data.callId,
        isError: event.data.message.isError === true,
        text: event.data.message.content[0].text.split('\n')[0],
      })),
      notesFile: readFileSync(notesPath, 'utf8'),
      notifications: notifications.length,
      adapterCalls: adapterCalls.length,
      approvals: autoApproved.length,
      requestTools: intents.length,
      stderr: stderr.trim(),
    },
    null,
    2,
  ),
);

store.close();
server.close();
rmSync(dir, { recursive: true, force: true });
rmSync(outside, { recursive: true, force: true });
