import assert from 'node:assert/strict';
import { existsSync, mkdtempSync, readFileSync, realpathSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { HostHttpServer } from '../../host/src/server/http-api.ts';
import { SessionManager } from '../../host/src/session/session-manager.ts';
import { EventStore } from '../../host/src/session/event-store.ts';
import { FixtureStore } from '../../host/src/ehabi/fixtures.ts';

const binary = process.argv[2];
if (!binary) {
  console.error('usage: node kernel-three-modes-integration.mjs <ruyi_kernel-binary>');
  process.exit(2);
}

const root = realpathSync(mkdtempSync(join(tmpdir(), 'ruyi-modes-')));
const rootDry = realpathSync(mkdtempSync(join(tmpdir(), 'ruyi-modes-dry-')));
const snapRoot = mkdtempSync(join(tmpdir(), 'ruyi-modes-snap-'));
const MANAGE_SCRIPTS = [
  {
    id: 'call_write',
    name: 'write',
    raw: JSON.stringify({ path: 'out.txt', content: 'hello modes' }),
  },
  {
    id: 'call_shell',
    name: 'shell',
    raw: JSON.stringify({ command: 'printf shell-ran > shell.txt' }),
  },
];

function scriptedAdapter(counter) {
  return {
    async *stream() {
      counter.calls += 1;
      const index = counter.calls;
      if (index === 1 || index === 2) {
        const item = MANAGE_SCRIPTS[index - 1];
        yield { type: 'block-start', index: 0, blockType: 'tool-call' };
        yield { type: 'tool-call-delta', index: 0, id: item.id, name: item.name, argumentsDelta: item.raw };
        yield { type: 'block-end', index: 0, block: { type: 'tool-call', id: item.id, name: item.name, argumentsRaw: item.raw } };
        yield { type: 'finish', reason: 'tool_calls' };
      } else {
        yield { type: 'block-start', index: 0, blockType: 'text' };
        yield { type: 'text-delta', index: 0, text: 'Modes ok.' };
        yield { type: 'block-end', index: 0, block: { type: 'text', text: 'Modes ok.' } };
        yield { type: 'finish', reason: 'stop' };
      }
    },
  };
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

async function startScenario({ sessionId, mode, workspaceRoot, store, fixtures, adapter }) {
  const manager = new SessionManager({
    store,
    kernelBinaryPath: binary,
    chatAdapter: adapter,
    model: 'deepseek-chat',
    fixtures,
    mode,
    snapshotRoot: snapRoot,
  });
  const http = new HostHttpServer({ store, sessionManager: manager, defaultWorkspaceRoots: [workspaceRoot], heartbeatMs: 100 });
  const { url } = await http.start(0, '127.0.0.1');
  const created = await requestJson(url, 'POST', '/sessions', {
    sessionId,
    workspaceRoots: [workspaceRoot],
    mode,
  });
  assert.equal(created.status, 201);
  assert.equal(created.body.mode, mode);
  const live = manager.get(sessionId);
  assert.ok(live);
  await waitFor(() => live.server.state.initialized || live.errors.length > 0, 4000, `${sessionId} init`);
  assert.deepEqual(live.errors, []);
  return { manager, http, url, live };
}

async function runTurn({ url, sessionId, text, key, autoApprove }) {
  const autoApprovals = [];
  let busy = false;
  const timer = autoApprove
    ? setInterval(async () => {
        if (busy) return;
        busy = true;
        try {
          const listed = await requestJson(url, 'GET', `/sessions/${sessionId}/approvals`);
          for (const approval of listed.body.approvals ?? []) {
            const responded = await requestJson(url, 'POST', `/sessions/${sessionId}/approvals/${approval.approvalId}/respond`, {
              decision: 'allow',
            });
            if (responded.status === 200) autoApprovals.push({ resource: approval.resource, outcome: responded.body.outcome });
          }
        } catch {
          // server may be closing; ignore transient poll errors
        } finally {
          busy = false;
        }
      }, 5)
    : undefined;
  try {
    const prompt = await requestJson(url, 'POST', `/sessions/${sessionId}/prompt`, {
      text,
      delivery: 'steer',
      idempotencyKey: key,
    });
    assert.equal(prompt.status, 202);
    const events = await waitFor(
      async () => {
        const listed = await requestJson(url, 'GET', `/sessions/${sessionId}/events?after=-1`);
        const all = listed.body.events ?? [];
        return all.some((event) => event.type === 'turn/end') ? all : undefined;
      },
      8000,
      `${sessionId} turn completion`,
    );
    return { events, autoApprovals };
  } finally {
    if (timer !== undefined) clearInterval(timer);
  }
}

function summarize(events) {
  const intents = events.filter((event) => event.type === 'effect/intent');
  const outcomes = events.filter((event) => event.type === 'effect/outcome');
  return {
    eventTypes: events.map((event) => event.type),
    intentModes: [...new Set(intents.map((event) => event.data.mode))],
    outcomeStatuses: [...new Set(outcomes.map((event) => event.data.status))],
    outcomeErrors: outcomes
      .filter((event) => event.data.status === 'error')
      .map((event) => ({ effectId: event.data.effectId, code: event.data.error?.code })),
    approvals: events.filter((event) => event.type === 'approval/decided').map((event) => event.data),
    assistantText: events
      .filter((event) => event.type === 'assistant/message')
      .map((event) => event.data.message.content.filter((block) => block.type === 'text').map((block) => block.text).join(''))
      .join(''),
  };
}

const report = { ok: true };
const cleanups = new Set();
function trackScenario(http, store) {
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
try {
  // 1) Real: write + shell execute, approval is answered, fixture store records streams/effects/clock.
  const realFixtures = new FixtureStore();
  const realStore = new EventStore();
  const realCounter = { calls: 0 };
  const real = await startScenario({
    sessionId: 'ses_modes_real',
    mode: 'real',
    workspaceRoot: root,
    store: realStore,
    fixtures: realFixtures,
    adapter: scriptedAdapter(realCounter),
  });
  const cleanupReal = trackScenario(real.http, realStore);
  const realTurn = await runTurn({
    url: real.url,
    sessionId: 'ses_modes_real',
    text: 'Run tools',
    key: 'modes-real',
    autoApprove: true,
  });
  assert.equal(realTurn.events.at(-1).data.reason, 'completed');
  assert.equal(realTurn.autoApprovals.length, 1);
  assert.equal(realCounter.calls, 3);
  assert.equal(readFileSync(join(root, 'out.txt'), 'utf8'), 'hello modes');
  assert.equal(readFileSync(join(root, 'shell.txt'), 'utf8'), 'shell-ran');
  const realToolResults = realTurn.events
    .filter((event) => event.type === 'tool/result')
    .map((event) => event.data.message.content[0].text);
  const realSummary = summarize(realTurn.events);
  assert.deepEqual(realSummary.intentModes, ['real']);
  assert.ok(realSummary.outcomeStatuses.every((status) => status === 'ok'));
  assert.ok(realSummary.approvals.length === 1 && realSummary.approvals[0].outcome === 'allowed-once');
  assert.equal(realSummary.assistantText, 'Modes ok.');
  const realFixtureFile = realFixtures.exportFile();
  assert.ok(realFixtureFile.llm.length >= 3, 'real mode records every LLM stream by requestHash');
  assert.ok(realFixtureFile.clock.length >= 1, 'turn records clock values for token freshness');
  assert.ok(Object.keys(realFixtureFile.effects).some((key) => key.startsWith('shell.exec:')), 'shell outcome recorded');
  assert.ok(Object.keys(realFixtureFile.effects).some((key) => key.startsWith('permission.ask:')), 'approval recorded');
  report.real = { ...realSummary, llmFixtures: realFixtureFile.llm.length, effectFixtures: Object.keys(realFixtureFile.effects).length };
  await cleanupReal();

  // Clean workspace before replay to prove Replay never touches the OS.
  rmSync(join(root, 'out.txt'), { force: true });
  rmSync(join(root, 'shell.txt'), { force: true });

  // 2) DryRun: LLM is real (3 calls), write/shell/approval are simulated, no files created.
  const dryFixtures = new FixtureStore();
  const dryStore = new EventStore();
  const dryCounter = { calls: 0 };
  const dry = await startScenario({
    sessionId: 'ses_modes_dry',
    mode: 'dry-run',
    workspaceRoot: rootDry,
    store: dryStore,
    fixtures: dryFixtures,
    adapter: scriptedAdapter(dryCounter),
  });
  const cleanupDry = trackScenario(dry.http, dryStore);
  const dryTurn = await runTurn({
    url: dry.url,
    sessionId: 'ses_modes_dry',
    text: 'Run tools',
    key: 'modes-dry',
    autoApprove: false,
  });
  assert.equal(dryTurn.events.at(-1).data.reason, 'completed');
  assert.equal(dryCounter.calls, 3, 'DryRun LLMCall executes for real');
  assert.equal(existsSync(join(rootDry, 'out.txt')), false, 'DryRun must not write files');
  assert.equal(existsSync(join(rootDry, 'shell.txt')), false, 'DryRun must not execute shell');
  const drySummary = summarize(dryTurn.events);
  assert.deepEqual(drySummary.intentModes, ['dry-run']);
  assert.ok(drySummary.outcomeStatuses.every((status) => status === 'simulated'));
  assert.equal(drySummary.approvals.length, 1);
  assert.equal(drySummary.approvals[0].simulatedDecision, 'would_ask');
  assert.equal(drySummary.approvals[0].outcome, 'allowed-once');
  const dryToolResults = dryTurn.events.filter((event) => event.type === 'tool/result').map((event) => event.data.message.content[0].text);
  assert.equal(dryToolResults.length, 2);
  assert.match(dryToolResults[0], /^simulated write /);
  assert.match(dryToolResults[1], /^\[dry-run\] would run: printf shell-ran > shell.txt/);
  assert.equal(drySummary.assistantText, 'Modes ok.');
  report.dryRun = { ...drySummary, adapterCalls: dryCounter.calls, toolResults: dryToolResults };
  await cleanupDry();

  // 3) Replay: same fixture store, same workspace (cleaned), adapter must never be called.
  const replayStore = new EventStore();
  const replayCounter = { calls: 0 };
  const replayAdapter = {
    async *stream() {
      replayCounter.calls += 1;
      throw new Error('Replay must not call the chat adapter');
    },
  };
  const replay = await startScenario({
    sessionId: 'ses_modes_replay',
    mode: 'replay',
    workspaceRoot: root,
    store: replayStore,
    fixtures: realFixtures,
    adapter: replayAdapter,
  });
  const cleanupReplay = trackScenario(replay.http, replayStore);
  const replayTurn = await runTurn({
    url: replay.url,
    sessionId: 'ses_modes_replay',
    text: 'Run tools',
    key: 'modes-replay',
    autoApprove: false,
  });
  assert.equal(replayTurn.events.at(-1).data.reason, 'completed');
  assert.equal(replayCounter.calls, 0, 'Replay reads LLM streams from fixtures');
  assert.equal(existsSync(join(root, 'out.txt')), false, 'Replay must not write files');
  assert.equal(existsSync(join(root, 'shell.txt')), false, 'Replay must not execute shell');
  const replaySummary = summarize(replayTurn.events);
  assert.deepEqual(replaySummary.intentModes, ['replay']);
  assert.ok(replaySummary.outcomeStatuses.every((status) => status === 'replayed'));
  assert.equal(replaySummary.approvals.length, 1);
  assert.equal(replaySummary.approvals[0].outcome, 'allowed-once');
  assert.equal(replaySummary.assistantText, 'Modes ok.');
  const replayToolResults = replayTurn.events
    .filter((event) => event.type === 'tool/result')
    .map((event) => event.data.message.content[0].text);
  assert.equal(replayToolResults.length, 2);
  assert.deepEqual(replayToolResults, realToolResults, 'Replay feeds the recorded tool results back to the model');
  report.replay = { ...replaySummary, adapterCalls: replayCounter.calls, toolResults: replayToolResults };
  await cleanupReplay();

  // 4) Replay mismatch: different prompt changes the requestHash -> REPLAY_MISMATCH hard failure.
  const mismatchStore = new EventStore();
  const mismatchCounter = { calls: 0 };
  const mismatch = await startScenario({
    sessionId: 'ses_modes_mismatch',
    mode: 'replay',
    workspaceRoot: root,
    store: mismatchStore,
    fixtures: realFixtures,
    adapter: replayAdapter,
  });
  const cleanupMismatch = trackScenario(mismatch.http, mismatchStore);
  const mismatchTurn = await runTurn({
    url: mismatch.url,
    sessionId: 'ses_modes_mismatch',
    text: 'Different prompt',
    key: 'modes-mismatch',
    autoApprove: false,
  });
  assert.equal(mismatchTurn.events.at(-1).data.reason, 'error');
  assert.equal(mismatchCounter.calls, 0);
  const mismatchSummary = summarize(mismatchTurn.events);
  assert.ok(mismatchSummary.intentModes.length >= 1);
  assert.ok(mismatchSummary.intentModes.every((mode) => mode === 'replay'));
  const llmErrorOutcome = mismatchTurn.events.find(
    (event) => event.type === 'effect/outcome' && event.data.status === 'error',
  );
  assert.equal(llmErrorOutcome?.data.error?.code, 'REPLAY_MISMATCH');
  const attempt = mismatchTurn.events.find((event) => event.type === 'assistant/attempt');
  assert.equal(attempt?.data.failure?.code, 'REPLAY_MISMATCH');
  assert.equal(existsSync(join(root, 'out.txt')), false);
  report.replayMismatch = {
    ...mismatchSummary,
    adapterCalls: mismatchCounter.calls,
    turnEndReason: mismatchTurn.events.at(-1).data.reason,
  };
  await cleanupMismatch();

  console.log(JSON.stringify(report, null, 2));
} catch (error) {
  console.error('three-mode integration failed:', error);
  process.exitCode = 1;
} finally {
  await Promise.allSettled([...cleanups].map((cleanup) => cleanup()));
  rmSync(root, { recursive: true, force: true });
  rmSync(rootDry, { recursive: true, force: true });
  rmSync(snapRoot, { recursive: true, force: true });
}
