import assert from 'node:assert/strict';
import { existsSync, mkdtempSync, readFileSync, realpathSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { HostHttpServer } from '../../host/src/server/http-api.ts';
import { SessionManager } from '../../host/src/session/session-manager.ts';
import { EventStore } from '../../host/src/session/event-store.ts';

const binary = process.argv[2];
if (!binary) {
  console.error('usage: node kernel-background-job-integration.mjs <ruyi-kernel-binary>');
  process.exit(2);
}

const root = realpathSync(mkdtempSync(join(tmpdir(), 'ruyi-jobs-live-')));
const snapRoot = mkdtempSync(join(tmpdir(), 'ruyi-jobs-live-snap-'));
const blobRoot = mkdtempSync(join(tmpdir(), 'ruyi-jobs-live-blob-'));
const store = new EventStore();
const sessionId = 'ses_jobs_live';
const command = 'printf bg-out; printf bg-err >&2';

const adapterCalls = [];
const chatAdapter = {
  async *stream(call) {
    adapterCalls.push(call);
    const index = adapterCalls.length;
    if (index === 1) {
      const raw = JSON.stringify({ command, background: true });
      yield { type: 'block-start', index: 0, blockType: 'tool-call' };
      yield { type: 'tool-call-delta', index: 0, id: 'call_bg', name: 'shell', argumentsDelta: raw };
      yield { type: 'block-end', index: 0, block: { type: 'tool-call', id: 'call_bg', name: 'shell', argumentsRaw: raw } };
      yield { type: 'finish', reason: 'tool_calls' };
    } else {
      const text = index === 2 ? 'Background job started.' : 'Job notice received.';
      yield { type: 'block-start', index: 0, blockType: 'text' };
      yield { type: 'text-delta', index: 0, text };
      yield { type: 'block-end', index: 0, block: { type: 'text', text } };
      yield { type: 'finish', reason: 'stop' };
    }
  },
};

const manager = new SessionManager({
  store,
  kernelBinaryPath: binary,
  chatAdapter,
  model: 'deepseek-chat',
  snapshotRoot: snapRoot,
  blobRoot,
});
const http = new HostHttpServer({
  store,
  sessionManager: manager,
  defaultWorkspaceRoots: [root],
  heartbeatMs: 100,
});

async function requestJson(method, path, body) {
  const response = await fetch(`${url}${path}`, {
    method,
    headers: body === undefined ? undefined : { 'content-type': 'application/json' },
    ...(body === undefined ? {} : { body: JSON.stringify(body) }),
  });
  return { status: response.status, body: await response.json() };
}

async function waitFor(predicate, timeoutMs, label) {
  const deadline = Date.now() + timeoutMs;
  for (;;) {
    const value = await predicate();
    if (value) return value;
    if (Date.now() > deadline) throw new Error(`waitFor timeout: ${label}`);
    await new Promise((resolve) => setTimeout(resolve, 10));
  }
}

let url = '';
let approved = 0;
let busy = false;
let approvalTimer;
try {
  const started = await http.start(0, '127.0.0.1');
  url = started.url;
  const created = await requestJson('POST', '/sessions', {
    sessionId,
    workspaceRoots: [root],
    mode: 'real',
  });
  assert.equal(created.status, 201);
  const live = manager.get(sessionId);
  assert.ok(live);
  await waitFor(() => live.server.state.initialized || live.errors.length > 0, 4000, 'kernel init');
  assert.deepEqual(live.errors, []);

  approvalTimer = setInterval(async () => {
    if (busy) return;
    busy = true;
    try {
      const listed = await requestJson('GET', `/sessions/${sessionId}/approvals`);
      for (const approval of listed.body.approvals ?? []) {
        const responded = await requestJson('POST', `/sessions/${sessionId}/approvals/${approval.approvalId}/respond`, {
          decision: 'allow',
        });
        if (responded.status === 200) approved += 1;
      }
    } catch {
      // transient during shutdown
    } finally {
      busy = false;
    }
  }, 5);

  const prompt = await requestJson('POST', `/sessions/${sessionId}/prompt`, {
    text: 'Start a background job',
    delivery: 'steer',
    idempotencyKey: 'bg-live-1',
  });
  assert.equal(prompt.status, 202);

  const events = await waitFor(async () => {
    const listed = await requestJson('GET', `/sessions/${sessionId}/events?after=-1`);
    const all = listed.body.events ?? [];
    const completed = all.filter((event) => event.type === 'turn/end' && event.data.reason === 'completed');
    const exited = all.some((event) => event.type === 'job/exited');
    const notice = all.some(
      (event) => event.type === 'user/message' && event.data.source?.kind === 'job-notice',
    );
    return completed.length >= 2 && exited && notice ? all : undefined;
  }, 10000, 'background job notice turn');

  assert.equal(approved, 1, 'background shell approval was answered');
  const startedEvent = events.find((event) => event.type === 'job/started');
  assert.ok(startedEvent);
  const jobId = startedEvent.data.jobId;
  assert.match(jobId, /^job_/);
  assert.equal(startedEvent.data.kind, 'shell');
  assert.equal(startedEvent.data.callId, 'call_bg');
  assert.equal(startedEvent.data.command, command);
  assert.equal(startedEvent.data.workdir, root);

  const exitedEvent = events.find((event) => event.type === 'job/exited');
  assert.equal(exitedEvent.data.jobId, jobId);
  assert.equal(exitedEvent.data.exitCode, 0);
  assert.match(exitedEvent.data.outputBlob, /^[0-9a-f]{64}$/);
  const blobPath = join(blobRoot, exitedEvent.data.outputBlob);
  assert.equal(existsSync(blobPath), true);
  const output = readFileSync(blobPath, 'utf8');
  assert.match(output, /bg-out/);
  assert.match(output, /bg-err/);
  const jobRow = store.getJob(jobId);
  assert.equal(jobRow.status, 'exited');
  assert.equal(jobRow.exitCode, 0);
  assert.equal(jobRow.outputBlob, exitedEvent.data.outputBlob);

  const shellResult = events.find((event) => event.type === 'tool/result');
  assert.match(shellResult.data.message.content[0].text, new RegExp(`^started background job ${jobId}`));
  const admitted = events.find((event) => event.type === 'input/admitted' && event.data.source?.kind === 'job-notice');
  assert.equal(admitted.data.kind, 'system');
  assert.equal(admitted.data.source.jobId, jobId);
  assert.match(admitted.data.content.text, new RegExp(`\\[job ${jobId}\\]`));
  const input = store.getInput(sessionId, admitted.data.inputId);
  assert.equal(input.status, 'promoted');
  const jobMessage = events.find((event) => event.type === 'user/message' && event.data.source?.kind === 'job-notice');
  assert.match(jobMessage.data.content[0].text, new RegExp(`\\[job ${jobId}\\]`));
  const turnStarts = events.filter((event) => event.type === 'turn/start').map((event) => event.data.turn);
  assert.deepEqual(turnStarts, [1, 2]);
  const turnEnds = events.filter((event) => event.type === 'turn/end').map((event) => event.data.reason);
  assert.deepEqual(turnEnds, ['completed', 'completed']);

  assert.equal(adapterCalls.length, 3);
  assert.match(adapterCalls[2].messages.at(-1).content[0].text, new RegExp(`^\\[job ${jobId}\\]`));
  assert.deepEqual(live.errors, []);

  clearInterval(approvalTimer);
  await http.close();
  assert.equal(manager.list().length, 0);

  console.log(
    JSON.stringify(
      {
        ok: true,
        jobId,
        jobKind: startedEvent.data.kind,
        jobExitCode: exitedEvent.data.exitCode,
        outputBlob: exitedEvent.data.outputBlob,
        blobSize: output.length,
        blobHasStdout: output.includes('bg-out'),
        blobHasStderr: output.includes('bg-err'),
        approved,
        turnStarts,
        turnEnds,
        inputStatus: input.status,
        adapterCalls: adapterCalls.length,
        kernelStderr: live.stderrText().trim(),
        sessionErrors: live.errors,
      },
      null,
      2,
    ),
  );
} catch (error) {
  console.error('background job integration failed:', error);
  if (approvalTimer !== undefined) clearInterval(approvalTimer);
  const live = manager.get(sessionId);
  console.error('kernel stderr:', live?.stderrText());
  console.error('session errors:', live?.errors);
  await http.close().catch(() => undefined);
  process.exitCode = 1;
} finally {
  if (approvalTimer !== undefined) clearInterval(approvalTimer);
  try {
    store.close();
  } catch {
    // already closed
  }
  rmSync(root, { recursive: true, force: true });
  rmSync(snapRoot, { recursive: true, force: true });
  rmSync(blobRoot, { recursive: true, force: true });
}
