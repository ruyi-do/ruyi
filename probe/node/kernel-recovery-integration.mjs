import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { existsSync, mkdtempSync, readFileSync, realpathSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { HostHttpServer } from '../../host/src/server/http-api.ts';
import { SessionManager } from '../../host/src/session/session-manager.ts';
import { EventStore } from '../../host/src/session/event-store.ts';
import { ToolExecutor } from '../../host/src/exec/tool-executor.ts';

const binary = process.argv[2];
if (!binary) {
  console.error('usage: node kernel-recovery-integration.mjs <ruyi_kernel-binary>');
  process.exit(2);
}

const root = realpathSync(mkdtempSync(join(tmpdir(), 'ruyi-recovery-live-')));
const snapRoot = mkdtempSync(join(tmpdir(), 'ruyi-recovery-snap-'));
const sha = (text) => createHash('sha256').update(text).digest('hex');

const cleanups = new Set();
function track(http, store) {
  let done = false;
  const cleanup = async () => {
    if (done) return;
    done = true;
    await http.close().catch(() => undefined);
    try {
      store.close();
    } catch {
      // already closed
    }
    cleanups.delete(cleanup);
  };
  cleanups.add(cleanup);
  return cleanup;
}

async function requestJson(url, method, path, body) {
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

function delay(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

async function startScenario({ sessionId, adapter, toolExecutorFactory }) {
  const store = new EventStore();
  const manager = new SessionManager({
    store,
    kernelBinaryPath: binary,
    chatAdapter: adapter,
    model: 'deepseek-chat',
    snapshotRoot: snapRoot,
    ...(toolExecutorFactory !== undefined ? { toolExecutorFactory } : {}),
  });
  const http = new HostHttpServer({ store, sessionManager: manager, defaultWorkspaceRoots: [root], heartbeatMs: 100 });
  const { url } = await http.start(0, '127.0.0.1');
  const cleanup = track(http, store);
  const created = await requestJson(url, 'POST', '/sessions', {
    sessionId,
    workspaceRoots: [root],
    mode: 'real',
  });
  assert.equal(created.status, 201);
  const live = manager.get(sessionId);
  assert.ok(live);
  await waitFor(() => live.server.state.initialized || live.errors.length > 0, 4000, `${sessionId} init`);
  assert.deepEqual(live.errors, []);
  return { store, manager, http, url, live, cleanup };
}

async function readEvents(url, sessionId) {
  const listed = await requestJson(url, 'GET', `/sessions/${sessionId}/events?after=-1`);
  return listed.body.events ?? [];
}

async function waitForEvents(url, sessionId, predicate, timeoutMs, label) {
  return waitFor(async () => {
    const events = await readEvents(url, sessionId);
    return predicate(events) ? events : undefined;
  }, timeoutMs, label);
}

function toolCallAdapter(counter, firstCall, followUpText) {
  return {
    async *stream() {
      counter.calls += 1;
      const index = counter.calls;
      if (index === 1) {
        const raw = JSON.stringify(firstCall.args);
        yield { type: 'block-start', index: 0, blockType: 'tool-call' };
        yield { type: 'tool-call-delta', index: 0, id: firstCall.id, name: firstCall.name, argumentsDelta: raw };
        yield { type: 'block-end', index: 0, block: { type: 'tool-call', id: firstCall.id, name: firstCall.name, argumentsRaw: raw } };
        yield { type: 'finish', reason: 'tool_calls' };
      } else {
        yield { type: 'block-start', index: 0, blockType: 'text' };
        yield { type: 'text-delta', index: 0, text: followUpText };
        yield { type: 'block-end', index: 0, block: { type: 'text', text: followUpText } };
        yield { type: 'finish', reason: 'stop' };
      }
    },
  };
}

const report = { ok: true };
try {
  // Window 1: kernel killed after FsWrite intent, before host executes the write -> updated content matches nothing,
  // file still matches beforeHash -> not_applied. Resume reconciles, then queues a notice turn.
  {
    let release;
    const gate = new Promise((resolve) => {
      release = resolve;
    });
    let enteredResolve;
    const entered = new Promise((resolve) => {
      enteredResolve = resolve;
    });
    let intercepted = false;
    const toolExecutorFactory = (roots) => {
      const tools = new ToolExecutor(roots);
      const originalWrite = tools.write.bind(tools);
      tools.write = async (params, sessionId, digest) => {
        if (!intercepted) {
          intercepted = true;
          enteredResolve();
          await gate;
          return { ok: false, error: { code: 'CRASH_SIMULATED', message: 'kernel killed before write executed' } };
        }
        return originalWrite(params, sessionId, digest);
      };
      return tools;
    };
    const counter = { calls: 0 };
    const adapter = toolCallAdapter(
      counter,
      { id: 'call_write_before', name: 'write', args: { path: 'not-applied.txt', content: 'nope' } },
      'Recovery acknowledged.',
    );
    const scenario = await startScenario({
      sessionId: 'ses_rec_before',
      adapter,
      toolExecutorFactory,
    });
    try {
      const prompt = await requestJson(scenario.url, 'POST', '/sessions/ses_rec_before/prompt', {
        text: 'Write a file',
        delivery: 'steer',
        idempotencyKey: 'rec-before',
      });
      assert.equal(prompt.status, 202);
      await entered;
      const events = await waitForEvents(
        scenario.url,
        'ses_rec_before',
        (all) => all.some((event) => event.type === 'effect/intent' && event.data.kind === 'FsWrite'),
        4000,
        'FsWrite intent logged',
      );
      const writeIntent = events.find((event) => event.type === 'effect/intent' && event.data.kind === 'FsWrite');
      const recoveryFile = writeIntent.data.recovery.files[0];
      const target = join(root, 'not-applied.txt');
      assert.equal(recoveryFile.path, target);
      assert.equal(recoveryFile.beforeHash, '');
      assert.equal(recoveryFile.afterHash, sha('nope'));
      assert.equal(events.some((event) => event.type === 'effect/outcome' && event.data.effectId === writeIntent.data.effectId), false);

      const child = scenario.live.child;
      await scenario.manager.detachSession('ses_rec_before');
      release();
      await delay(40);
      assert.equal(scenario.manager.get('ses_rec_before'), undefined);
      assert.ok(child.exitCode === null && child.signalCode === 'SIGKILL', 'detach must SIGKILL the kernel child');
      assert.equal(existsSync(target), false, 'write must not have executed');

      const resumed = await requestJson(scenario.url, 'POST', '/sessions/ses_rec_before/resume');
      assert.equal(resumed.status, 200);
      assert.equal(resumed.body.resumed, true);
      const recovery = resumed.body.recovery;
      assert.equal(recovery.recovered, true);
      assert.equal(recovery.closedTurn, 1);
      assert.deepEqual(recovery.outcomes.map((item) => [item.effectId, item.kind, item.status]), [
        [writeIntent.data.effectId, 'FsWrite', 'not_applied'],
      ]);
      assert.equal(recovery.notices.length, 1);
      assert.match(recovery.notices[0].text, /FsWrite .* reconciled as not_applied/);

      const live2 = scenario.manager.get('ses_rec_before');
      assert.ok(live2);
      await waitFor(() => live2.server.state.initialized || live2.errors.length > 0, 4000, 'resumed init');
      const after = await waitForEvents(
        scenario.url,
        'ses_rec_before',
        (all) => {
          const ends = all.filter((event) => event.type === 'turn/end');
          return ends.length >= 2 && ends.at(-1).data.reason === 'completed';
        },
        8000,
        'notice turn completion',
      );
      const turnEnds = after.filter((event) => event.type === 'turn/end').map((event) => event.data.reason);
      assert.deepEqual(turnEnds, ['interrupted', 'completed']);
      const writeOutcomes = after.filter(
        (event) => event.type === 'effect/outcome' && event.data.effectId === writeIntent.data.effectId,
      );
      assert.equal(writeOutcomes.length, 1);
      assert.equal(writeOutcomes[0].data.status, 'not_applied');
      assert.equal(
        after.filter((event) => event.type === 'effect/intent' && event.data.kind === 'FsWrite').length,
        1,
        'recovery must not re-dispatch the write',
      );
      assert.equal(existsSync(target), false);
      const noticeInput = scenario.store.getInput('ses_rec_before', recovery.notices[0].inputId);
      assert.equal(noticeInput?.kind, 'system');
      assert.equal(noticeInput?.status, 'promoted');
      const userMessages = after.filter((event) => event.type === 'user/message');
      assert.match(userMessages.at(-1).data.content[0].text, /^\[recovery\] FsWrite/);
      assert.equal(counter.calls, 2);
      report.beforeExecute = {
        closedTurn: recovery.closedTurn,
        outcome: recovery.outcomes[0],
        turnEnds,
        noticeInputStatus: noticeInput?.status,
        adapterCalls: counter.calls,
        fileCreated: existsSync(target),
      };
    } finally {
      await scenario.cleanup();
    }
  }

  // Window 2: kernel killed after host wrote the file but before the outcome was logged.
  // File matches afterHash -> reconciliation records `ok`.
  {
    let release;
    const gate = new Promise((resolve) => {
      release = resolve;
    });
    let appliedResolve;
    const applied = new Promise((resolve) => {
      appliedResolve = resolve;
    });
    let intercepted = false;
    const toolExecutorFactory = (roots) => {
      const tools = new ToolExecutor(roots);
      const originalWrite = tools.write.bind(tools);
      tools.write = async (params, sessionId, digest) => {
        if (!intercepted) {
          intercepted = true;
          const result = await originalWrite(params, sessionId, digest);
          appliedResolve();
          await gate;
          return result;
        }
        return originalWrite(params, sessionId, digest);
      };
      return tools;
    };
    const counter = { calls: 0 };
    const adapter = toolCallAdapter(
      counter,
      { id: 'call_write_after', name: 'write', args: { path: 'applied.txt', content: 'applied' } },
      'Applied recovery acknowledged.',
    );
    const scenario = await startScenario({
      sessionId: 'ses_rec_after',
      adapter,
      toolExecutorFactory,
    });
    try {
      const prompt = await requestJson(scenario.url, 'POST', '/sessions/ses_rec_after/prompt', {
        text: 'Write a file then crash',
        delivery: 'steer',
        idempotencyKey: 'rec-after',
      });
      assert.equal(prompt.status, 202);
      await applied;
      const target = join(root, 'applied.txt');
      assert.equal(readFileSync(target, 'utf8'), 'applied');
      const events = await waitForEvents(
        scenario.url,
        'ses_rec_after',
        (all) => all.some((event) => event.type === 'effect/intent' && event.data.kind === 'FsWrite'),
        4000,
        'FsWrite intent logged (after)',
      );
      const writeIntent = events.find((event) => event.type === 'effect/intent' && event.data.kind === 'FsWrite');
      assert.equal(writeIntent.data.recovery.files[0].afterHash, sha('applied'));
      assert.equal(events.some((event) => event.type === 'effect/outcome' && event.data.effectId === writeIntent.data.effectId), false);

      await scenario.manager.detachSession('ses_rec_after');
      release();
      await delay(40);
      assert.equal(readFileSync(target, 'utf8'), 'applied');
      const resumed = await requestJson(scenario.url, 'POST', '/sessions/ses_rec_after/resume');
      assert.equal(resumed.status, 200);
      const recovery = resumed.body.recovery;
      assert.equal(recovery.recovered, true);
      assert.deepEqual(recovery.outcomes.map((item) => [item.effectId, item.kind, item.status]), [
        [writeIntent.data.effectId, 'FsWrite', 'ok'],
      ]);
      const live2 = scenario.manager.get('ses_rec_after');
      assert.ok(live2);
      await waitFor(() => live2.server.state.initialized || live2.errors.length > 0, 4000, 'resumed init (after)');
      const after = await waitForEvents(
        scenario.url,
        'ses_rec_after',
        (all) => {
          const ends = all.filter((event) => event.type === 'turn/end');
          return ends.length >= 2 && ends.at(-1).data.reason === 'completed';
        },
        8000,
        'notice turn completion (after)',
      );
      const outcome = after.find(
        (event) => event.type === 'effect/outcome' && event.data.effectId === writeIntent.data.effectId,
      );
      assert.equal(outcome?.data.status, 'ok');
      assert.equal(
        after.filter((event) => event.type === 'effect/intent' && event.data.kind === 'FsWrite').length,
        1,
        'recovery must not re-dispatch the applied write',
      );
      assert.equal(readFileSync(target, 'utf8'), 'applied');
      assert.equal(counter.calls, 2);
      report.afterExecute = {
        closedTurn: recovery.closedTurn,
        outcome: recovery.outcomes[0],
        turnEnds: after.filter((event) => event.type === 'turn/end').map((event) => event.data.reason),
        fileContent: readFileSync(target, 'utf8'),
        adapterCalls: counter.calls,
      };
    } finally {
      await scenario.cleanup();
    }
  }

  // Window 3: kernel killed while an approval is pending. No approval/decided was written by the dying
  // host; resume reconciliation closes it fail-closed as cancelled and never runs the shell.
  {
    const counter = { calls: 0 };
    const adapter = toolCallAdapter(
      counter,
      { id: 'call_shell_approval', name: 'shell', args: { command: 'printf approval > approval.txt' } },
      'Should not run.',
    );
    const scenario = await startScenario({ sessionId: 'ses_rec_approval', adapter });
    try {
      const prompt = await requestJson(scenario.url, 'POST', '/sessions/ses_rec_approval/prompt', {
        text: 'Run a shell command',
        delivery: 'steer',
        idempotencyKey: 'rec-approval',
      });
      assert.equal(prompt.status, 202);
      let pending = [];
      await waitFor(async () => {
        const listed = await requestJson(scenario.url, 'GET', '/sessions/ses_rec_approval/approvals');
        pending = listed.body.approvals ?? [];
        return pending.length === 1;
      }, 5000, 'pending approval');
      const approvalId = pending[0].approvalId;
      const before = await readEvents(scenario.url, 'ses_rec_approval');
      assert.equal(before.filter((event) => event.type === 'approval/asked').length, 1);
      assert.equal(before.filter((event) => event.type === 'approval/decided').length, 0);
      assert.equal(before.filter((event) => event.type === 'effect/intent' && event.data.kind === 'ShellExec').length, 0);

      await scenario.manager.detachSession('ses_rec_approval');
      await delay(30);
      const interrupted = await readEvents(scenario.url, 'ses_rec_approval');
      assert.equal(interrupted.filter((event) => event.type === 'approval/decided').length, 0, 'crash leaves approval unresolved until recovery');
      assert.equal(interrupted.filter((event) => event.type === 'turn/end').length, 0);

      const resumed = await requestJson(scenario.url, 'POST', '/sessions/ses_rec_approval/resume');
      assert.equal(resumed.status, 200);
      const recovery = resumed.body.recovery;
      assert.equal(recovery.recovered, true);
      assert.equal(recovery.closedTurn, 1);
      assert.deepEqual(recovery.approvalsClosed, [approvalId]);
      assert.deepEqual(recovery.outcomes, []);
      assert.deepEqual(recovery.notices, []);
      const live2 = scenario.manager.get('ses_rec_approval');
      assert.ok(live2);
      await waitFor(() => live2.server.state.initialized || live2.errors.length > 0, 4000, 'resumed init (approval)');
      await delay(120);
      const after = await readEvents(scenario.url, 'ses_rec_approval');
      const decided = after.find((event) => event.type === 'approval/decided');
      assert.equal(decided?.data.approvalId, approvalId);
      assert.equal(decided?.data.outcome, 'cancelled');
      assert.deepEqual(after.filter((event) => event.type === 'turn/end').map((event) => event.data.reason), ['interrupted']);
      assert.equal(after.filter((event) => event.type === 'effect/intent' && event.data.kind === 'ShellExec').length, 0);
      const approvals = await requestJson(scenario.url, 'GET', '/sessions/ses_rec_approval/approvals');
      assert.deepEqual(approvals.body.approvals, []);
      assert.equal(counter.calls, 1, 'no new turn should be dispatched after closing an approval-only crash');
      assert.equal(existsSync(join(root, 'approval.txt')), false);
      report.approval = {
        closedTurn: recovery.closedTurn,
        approvalsClosed: recovery.approvalsClosed,
        outcome: decided?.data,
        turnEnds: after.filter((event) => event.type === 'turn/end').map((event) => event.data.reason),
        shellEffects: 0,
        adapterCalls: counter.calls,
      };
    } finally {
      await scenario.cleanup();
    }
  }

  console.log(JSON.stringify(report, null, 2));
} catch (error) {
  console.error('recovery integration failed:', error);
  process.exitCode = 1;
} finally {
  await Promise.allSettled([...cleanups].map((cleanup) => cleanup()));
  rmSync(root, { recursive: true, force: true });
  rmSync(snapRoot, { recursive: true, force: true });
}
