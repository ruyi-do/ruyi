import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { createHash } from 'node:crypto';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { NdjsonDecoder, encodeFrame } from '../../host/src/ehabi/framing.ts';
import { EhabiServer, genesisPolicyDigest } from '../../host/src/ehabi/server.ts';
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
const snapRoot = mkdtempSync(join(tmpdir(), 'ruyi-tools-snap-'));
const notesPath = join(root, 'notes.txt');
const escapePath = join(root, '..', 'ruyi-escape.txt');
const outsidePwn = join(outsideReal, 'pwn.txt');

const toolCalls = [
  { id: 'call_write', name: 'write', args: { path: 'notes.txt', content: 'hello tools\n' } },
  { id: 'call_edit_stale', name: 'edit', args: { path: 'notes.txt', oldString: 'hello', newString: 'HELLO' } },
  { id: 'call_read_before_edit', name: 'read', args: { path: 'notes.txt' } },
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
  snapshotRoot: snapRoot,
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
  ['ClockNow', 'Snapshot', 'LLMCall', 'FsWrite', 'FsWrite', 'FsRead', 'FsWrite', 'ShellExec', 'ShellExec', 'FsRead', 'FsWrite', 'Snapshot', 'Snapshot', 'LLMCall', 'Snapshot'],
);
assert.deepEqual(
  outcomes.map((event) => event.data.status),
  ['ok', 'ok', 'ok', 'ok', 'error', 'ok', 'ok', 'ok', 'ok', 'ok', 'error', 'ok', 'ok', 'ok', 'ok'],
);
assert.deepEqual(
  outcomes.map((event) => event.data.effectId),
  intents.map((event) => event.data.effectId),
);
assert.equal(outcomes[4].data.error.code, 'STALE_READ');
assert.equal(outcomes[10].data.error.code, 'PATH_DENIED');
const snapshotEvents = events.filter((event) => event.type === 'snapshot/created');
assert.equal(snapshotEvents.length, 4);
assert.deepEqual(snapshotEvents.map((event) => event.data.phase), ['pre', 'post', 'pre', 'post']);
assert.equal(autoApproved.length, 2, 'both shell commands required approval');
assert.equal(events.filter((event) => event.type === 'approval/asked').length, 2);
assert.equal(events.filter((event) => event.type === 'approval/decided').length, 2);
assert.ok(events.filter((event) => event.type === 'approval/decided').every((event) => event.data.outcome === 'allowed-once'));

// Capability tokens are attached to write/edit/shell intents and unique per effect.
const tokenIntents = intents.filter((event) => event.data.capability?.capId);
const capIds = tokenIntents.map((event) => event.data.capability.capId);
assert.equal(new Set(capIds).size, capIds.length);
assert.ok(capIds.every((capId) => typeof capId === 'string' && capId.startsWith('cap_')));
const writeToken = intents[3].data.capability;
assert.equal(writeToken.effectKind, 'FsWrite');
assert.deepEqual(writeToken.ops, ['write']);
assert.deepEqual(writeToken.resources, [notesPath]);
assert.equal(writeToken.write, true);
const staleEditToken = intents[4].data.capability;
assert.equal(staleEditToken.effectKind, 'FsWrite');
assert.deepEqual(staleEditToken.ops, ['edit']);
const readTokens = intents.filter((event) => event.data.kind === 'FsRead');
assert.equal(readTokens.length, 2);
assert.ok(readTokens.every((event) => event.data.capability.effectKind === 'FsRead'));
assert.ok(readTokens.every((event) => event.data.capability.ops[0] === 'read'));
assert.ok(readTokens.every((event) => event.data.capability.write === false));
assert.ok(readTokens.every((event) => event.data.capability.resources[0] === notesPath));
const shellToken = intents[7].data.capability;
assert.equal(shellToken.effectKind, 'ShellExec');
assert.deepEqual(shellToken.resources, ['printf shell-appended >> notes.txt']);
assert.equal(shellToken.write, true);
const snapshotTokens = intents.filter((event) => event.data.kind === 'Snapshot');
assert.equal(snapshotTokens.length, 4);
assert.ok(snapshotTokens.every((event) => event.data.capability.effectKind === 'Snapshot'));
assert.ok(snapshotTokens.every((event) => event.data.capability.ops[0] === 'create'));
assert.ok(snapshotTokens.every((event) => event.data.capability.write === false));
assert.ok(snapshotTokens.every((event) => event.data.capability.resources[0] === root));

// FsWrite intents carry recovery.files hashes so crash reconciliation can decide ok/not_applied/unknown.
const writeRecovery = intents[3].data.recovery?.files?.[0];
assert.equal(writeRecovery?.path, notesPath);
assert.equal(writeRecovery?.beforeHash, '', 'new file has empty beforeHash');
assert.equal(writeRecovery?.afterHash, sha('hello tools\n'));
const staleEditRecovery = intents[4].data.recovery?.files?.[0];
assert.equal(staleEditRecovery?.beforeHash, sha('hello tools\n'));
assert.equal(staleEditRecovery?.afterHash, sha('HELLO tools\n'));
const editRecovery = intents[6].data.recovery?.files?.[0];
assert.equal(editRecovery?.path, notesPath);
assert.equal(editRecovery?.beforeHash, sha('hello tools\n'));
assert.equal(editRecovery?.afterHash, sha('HELLO tools\n'));
const shellRecovery = intents[7].data.recovery;
assert.equal(shellRecovery, undefined, 'shell intents have no file recovery metadata');

const observedEvents = events.filter((event) => event.type === 'fs/observed');
assert.equal(observedEvents.length, 2, 'only model read tools emit fs/observed; internal pre-reads do not');
assert.equal(observedEvents[0].data.path, notesPath);
assert.equal(observedEvents[0].data.callId, 'call_read_before_edit');
assert.equal(observedEvents[0].data.contentHash, sha('hello tools\n'));
assert.equal(observedEvents[1].data.callId, 'call_read');
assert.equal(observedEvents[1].data.contentHash, sha('HELLO tools\nshell-appended'));

assert.equal(toolResults.length, 8);
assert.match(toolResults[0].data.message.content[0].text, /^wrote \d+ bytes to /);
assert.equal(toolResults[1].data.message.isError, true);
assert.equal(toolResults[1].data.error.code, 'STALE_READ');
assert.match(toolResults[1].data.message.content[0].text, /^STALE_READ:/);
assert.equal(toolResults[2].data.message.content[0].text, 'hello tools\n');
assert.match(toolResults[3].data.message.content[0].text, /1 replacement\(s\)/);
assert.match(toolResults[4].data.message.content[0].text, /^exit=0 timedOut=false/);
assert.match(toolResults[5].data.message.content[0].text, /^exit=[1-9]/);
assert.equal(toolResults[6].data.message.content[0].text, 'HELLO tools\nshell-appended');
assert.equal(toolResults[7].data.message.isError, true);
assert.equal(toolResults[7].data.error.code, 'PATH_DENIED');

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
  'tool-result',
  'tool-result',
]);
assert.match(adapterCalls[1].messages[4].content[0].text, /^STALE_READ:/);
assert.equal(adapterCalls[1].messages[5].content[0].text, 'hello tools\n');
assert.equal(adapterCalls[1].messages[9].content[0].text, 'HELLO tools\nshell-appended');
assert.equal(events.filter((event) => event.type === 'turn/end')[0].data.reason, 'completed');
assert.equal(events.filter((event) => event.type === 'step/start').length, 2);

// Automatic pre/post step snapshots can restore the real trajectory through EHABI snapshot.restore.
const preStep1 = snapshotEvents[0];
const postStep1 = snapshotEvents[1];
const makeRestoreToken = (snapshotId, index) => {
  const now = Date.now();
  return {
    capId: `cap_restore_${index}`,
    sessionId: 'ses_tools_rt',
    turn: 1,
    step: 1,
    callId: `restore_${index}`,
    effectKind: 'Snapshot',
    ops: ['restore'],
    resources: [snapshotId],
    write: false,
    preset: 'build',
    policyDigest: genesisPolicyDigest([root]),
    issuedAt: now,
    expiresAt: now + 60_000,
  };
};
const restorePre = await server.handle({
  jsonrpc: '2.0',
  id: 900,
  method: 'snapshot.restore',
  params: {
    snapshotId: preStep1.data.snapshotId,
    paths: ['notes.txt'],
    token: makeRestoreToken(preStep1.data.snapshotId, 1),
  },
});
assert.equal(restorePre.result.ok, true);
assert.deepEqual(restorePre.result.deleted, ['notes.txt']);
assert.equal(existsSync(notesPath), false, 'restoring the pre-step snapshot deletes the file created in the step');
const restorePost = await server.handle({
  jsonrpc: '2.0',
  id: 901,
  method: 'snapshot.restore',
  params: {
    snapshotId: postStep1.data.snapshotId,
    paths: ['notes.txt'],
    token: makeRestoreToken(postStep1.data.snapshotId, 2),
  },
});
assert.equal(restorePost.result.ok, true);
assert.deepEqual(restorePost.result.restored, ['notes.txt']);
assert.equal(readFileSync(notesPath, 'utf8'), 'HELLO tools\nshell-appended');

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
      snapshots: snapshotEvents.map((event) => event.data.phase),
      observed: observedEvents.map((event) => ({ callId: event.data.callId, contentHash: event.data.contentHash.slice(0, 12) })),
      restorePreDeleted: restorePre.result.deleted,
      restorePostRestored: restorePost.result.restored,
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
rmSync(snapRoot, { recursive: true, force: true });
