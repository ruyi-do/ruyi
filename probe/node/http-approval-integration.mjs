import assert from 'node:assert/strict';
import { mkdtempSync, realpathSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { HostHttpServer } from '../../host/src/server/http-api.ts';
import { SessionManager } from '../../host/src/session/session-manager.ts';
import { EventStore } from '../../host/src/session/event-store.ts';

const binary = process.argv[2];
if (!binary) {
  console.error('usage: node http-approval-integration.mjs <ruyi_kernel-binary>');
  process.exit(2);
}

const dir = mkdtempSync(join(tmpdir(), 'ruyi-approval-'));
const root = realpathSync(dir);
const snapRoot = mkdtempSync(join(tmpdir(), 'ruyi-approval-snap-'));
const store = new EventStore();

const toolCall = (id, command) => {
  const raw = JSON.stringify({ command });
  return { id, raw };
};
const firstA = toolCall('call_a', 'printf first-approved');
const firstB = toolCall('call_b', 'printf second-allowed');
const denied = toolCall('call_c', 'echo rejected-test');
const resumed = toolCall('call_d', 'printf after-restart');
const adapterCalls = [];

const chatAdapter = {
  async *stream(call) {
    adapterCalls.push(call);
    const index = adapterCalls.length;
    if (index === 1) {
      for (const [blockIndex, item] of [firstA, firstB].entries()) {
        yield { type: 'block-start', index: blockIndex, blockType: 'tool-call' };
        yield { type: 'tool-call-delta', index: blockIndex, id: item.id, name: 'shell', argumentsDelta: item.raw };
        yield { type: 'block-end', index: blockIndex, block: { type: 'tool-call', id: item.id, name: 'shell', argumentsRaw: item.raw } };
      }
      yield { type: 'finish', reason: 'tool_calls' };
    } else if (index === 2) {
      yield { type: 'block-start', index: 0, blockType: 'text' };
      yield { type: 'text-delta', index: 0, text: 'Approved tools done.' };
      yield { type: 'block-end', index: 0, block: { type: 'text', text: 'Approved tools done.' } };
      yield { type: 'finish', reason: 'stop' };
    } else if (index === 3) {
      yield { type: 'block-start', index: 0, blockType: 'tool-call' };
      yield { type: 'tool-call-delta', index: 0, id: denied.id, name: 'shell', argumentsDelta: denied.raw };
      yield { type: 'block-end', index: 0, block: { type: 'tool-call', id: denied.id, name: 'shell', argumentsRaw: denied.raw } };
      yield { type: 'finish', reason: 'tool_calls' };
    } else if (index === 4) {
      yield { type: 'block-start', index: 0, blockType: 'text' };
      yield { type: 'text-delta', index: 0, text: 'Rejected tool handled.' };
      yield { type: 'block-end', index: 0, block: { type: 'text', text: 'Rejected tool handled.' } };
      yield { type: 'finish', reason: 'stop' };
    } else if (index === 5) {
      yield { type: 'block-start', index: 0, blockType: 'tool-call' };
      yield { type: 'tool-call-delta', index: 0, id: resumed.id, name: 'shell', argumentsDelta: resumed.raw };
      yield { type: 'block-end', index: 0, block: { type: 'tool-call', id: resumed.id, name: 'shell', argumentsRaw: resumed.raw } };
      yield { type: 'finish', reason: 'tool_calls' };
    } else {
      yield { type: 'block-start', index: 0, blockType: 'text' };
      yield { type: 'text-delta', index: 0, text: 'Resumed rule reused.' };
      yield { type: 'block-end', index: 0, block: { type: 'text', text: 'Resumed rule reused.' } };
      yield { type: 'finish', reason: 'stop' };
    }
  },
};

const manager = new SessionManager({ store, kernelBinaryPath: binary, chatAdapter, model: 'deepseek-chat', snapshotRoot: snapRoot });
const http = new HostHttpServer({ store, sessionManager: manager, defaultWorkspaceRoots: [root], heartbeatMs: 100 });
const { url } = await http.start(0, '127.0.0.1');

async function requestJson(method, path, body) {
  const response = await fetch(`${url}${path}`, {
    method,
    headers: body === undefined ? undefined : { 'content-type': 'application/json' },
    ...(body === undefined ? {} : { body: JSON.stringify(body) }),
  });
  return { status: response.status, body: await response.json() };
}
const post = (path, body) => requestJson('POST', path, body);
const get = (path) => requestJson('GET', path);

async function waitFor(predicate, timeoutMs = 4000, label = 'condition') {
  const deadline = Date.now() + timeoutMs;
  while (!(await predicate())) {
    if (Date.now() > deadline) throw new Error(`waitFor timeout: ${label}`);
    await new Promise((resolve) => setTimeout(resolve, 10));
  }
}

async function nextSseChunk(reader, state, predicate, timeoutMs = 8000) {
  const deadline = Date.now() + timeoutMs;
  while (!predicate(state.buffer)) {
    const remaining = deadline - Date.now();
    if (remaining <= 0) throw new Error(`SSE timeout; buffer=${state.buffer.slice(0, 600)}`);
    const read = await Promise.race([
      reader.read(),
      new Promise((_, reject) => setTimeout(() => reject(new Error('SSE read timeout')), remaining)),
    ]);
    if (read.done) throw new Error('SSE stream ended unexpectedly');
    state.buffer += new TextDecoder().decode(read.value, { stream: true });
  }
}

function parseSseEvents(buffer) {
  return buffer
    .split('\n\n')
    .filter((block) => block.includes('event: session.event'))
    .map((block) => {
      const dataLine = block.split('\n').find((line) => line.startsWith('data: '))?.slice(6) ?? 'null';
      return JSON.parse(dataLine);
    });
}

let sessionRef = null;
let abort = null;
let reader = null;
let state = null;
let kernelExit = null;
let stderrText = '';
try {
  const created = await post('/sessions', { sessionId: 'ses_appr_live', workspaceRoots: [root] });
  assert.equal(created.status, 201);
  const live = manager.get('ses_appr_live');
  assert.ok(live);
  sessionRef = live;
  await waitFor(() => live.server.state.initialized || live.errors.length > 0, 3000, 'kernel init');
  assert.deepEqual(live.errors, []);

  abort = new AbortController();
  const sse = await fetch(`${url}/sessions/ses_appr_live/stream?after=-1`, { signal: abort.signal });
  assert.equal(sse.status, 200);
  reader = sse.body.getReader();
  state = { buffer: '' };

  const completedCount = (buffer) =>
    parseSseEvents(buffer).filter((event) => event.type === 'turn/end' && event.data.reason === 'completed').length;

  // Turn 1: first shell asks approval and is granted with a saved rule; second shell reuses it.
  const prompt1 = await post('/sessions/ses_appr_live/prompt', {
    text: 'Run approved commands',
    delivery: 'steer',
    idempotencyKey: 'appr1',
  });
  assert.equal(prompt1.status, 202);

  let pendingApprovals = [];
  await waitFor(async () => {
    const listed = await get('/sessions/ses_appr_live/approvals');
    pendingApprovals = listed.body.approvals;
    return pendingApprovals.length === 1;
  }, 5000, 'pending approval for first shell');
  const approval = pendingApprovals[0];
  assert.equal(approval.callId, 'call_a');
  assert.equal(approval.toolName, 'shell');
  assert.equal(approval.action, 'shell');
  assert.equal(approval.resource, 'printf first-approved');
  assert.deepEqual(approval.suggestedRule, { action: 'shell', resource: 'printf *' });

  // Saved rule rejected if it differs from the suggested pattern.
  const badRule = await post(`/sessions/ses_appr_live/approvals/${approval.approvalId}/respond`, {
    decision: 'allow',
    savedRule: { action: 'shell', resource: '*' },
  });
  assert.equal(badRule.status, 400);
  assert.equal(badRule.body.error.code, 'SAVED_RULE_NOT_SUGGESTED');
  assert.equal((await get('/sessions/ses_appr_live/approvals')).body.approvals.length, 1);

  const allowed = await post(`/sessions/ses_appr_live/approvals/${approval.approvalId}/respond`, {
    decision: 'allow',
    savedRule: { action: 'shell', resource: 'printf *' },
  });
  assert.equal(allowed.status, 200);
  assert.equal(allowed.body.outcome, 'allowed-once');
  assert.deepEqual(allowed.body.savedRule, { action: 'shell', resource: 'printf *' });

  await nextSseChunk(reader, state, (buffer) => completedCount(buffer) >= 1);
  const events = parseSseEvents(state.buffer);
  const firstTurnEnd = events.findIndex((event) => event.type === 'turn/end');
  const turn1 = events.slice(0, firstTurnEnd + 1);
  const turn1Types = turn1.map((event) => event.type);
  assert.equal(turn1.filter((event) => event.type === 'approval/asked').length, 1);
  assert.equal(turn1.filter((event) => event.type === 'approval/decided').length, 1);
  assert.equal(turn1.filter((event) => event.type === 'permission/rule-added').length, 1);
  const decided1 = turn1.find((event) => event.type === 'approval/decided');
  assert.equal(decided1.data.outcome, 'allowed-once');
  assert.deepEqual(decided1.data.savedRule, { action: 'shell', resource: 'printf *' });
  const ruleAdded = turn1.find((event) => event.type === 'permission/rule-added');
  assert.equal(ruleAdded.data.action, 'shell');
  assert.equal(ruleAdded.data.resource, 'printf *');
  assert.equal(ruleAdded.data.sourceApprovalId, approval.approvalId);
  assert.equal(ruleAdded.data.scope, 'project');
  assert.equal(turn1.filter((event) => event.type === 'effect/intent' && event.data.kind === 'ShellExec').length, 2);
  const toolResults1 = turn1.filter((event) => event.type === 'tool/result');
  assert.equal(toolResults1.length, 2);
  assert.match(toolResults1[0].data.message.content[0].text, /first-approved/);
  assert.match(toolResults1[1].data.message.content[0].text, /second-allowed/);
  assert.ok(toolResults1.every((event) => event.data.message.isError !== true));
  const assistants1 = turn1.filter((event) => event.type === 'assistant/message');
  assert.deepEqual(assistants1.at(-1).data.message.content, [{ type: 'text', text: 'Approved tools done.' }]);
  assert.equal(turn1.at(-1).data.reason, 'completed');
  assert.equal(turn1.filter((event) => event.type === 'effect/intent' && event.data.kind === 'ShellExec').length, 2);

  const policyAfterRule = await get('/sessions/ses_appr_live/policy');
  assert.equal(policyAfterRule.status, 200);
  assert.deepEqual(policyAfterRule.body.savedRules, [{ action: 'shell', resource: 'printf *' }]);
  assert.equal(policyAfterRule.body.policyDigest, live.server.currentPolicyDigest());
  assert.equal(policyAfterRule.body.rules.length, 1);

  // Turn 2: approval denied; the shell effect must not execute.
  const prompt2 = await post('/sessions/ses_appr_live/prompt', {
    text: 'Run denied command',
    delivery: 'queue',
    idempotencyKey: 'appr2',
  });
  assert.equal(prompt2.status, 202);
  await waitFor(async () => {
    const listed = await get('/sessions/ses_appr_live/approvals');
    pendingApprovals = listed.body.approvals;
    return pendingApprovals.length === 1;
  }, 5000, 'pending approval for second turn');
  const approval2 = pendingApprovals[0];
  assert.equal(approval2.resource, 'echo rejected-test');
  assert.deepEqual(approval2.suggestedRule, { action: 'shell', resource: 'echo *' });
  const denied = await post(`/sessions/ses_appr_live/approvals/${approval2.approvalId}/respond`, { decision: 'deny' });
  assert.equal(denied.status, 200);
  assert.equal(denied.body.outcome, 'rejected');
  const conflicted = await post(`/sessions/ses_appr_live/approvals/${approval2.approvalId}/respond`, { decision: 'allow' });
  assert.equal(conflicted.status, 409);

  await nextSseChunk(reader, state, (buffer) => completedCount(buffer) >= 2);
  const allEvents = parseSseEvents(state.buffer);
  const firstEndIndex = allEvents.findIndex((event) => event.type === 'turn/end');
  const turn2 = allEvents.slice(firstEndIndex + 1);
  assert.equal(turn2.filter((event) => event.type === 'approval/asked').length, 1);
  const decided2 = turn2.find((event) => event.type === 'approval/decided');
  assert.equal(decided2.data.outcome, 'rejected');
  assert.equal(turn2.filter((event) => event.type === 'permission/rule-added').length, 0);
  assert.equal(turn2.filter((event) => event.type === 'effect/intent' && event.data.kind === 'ShellExec').length, 0);
  const toolResults2 = turn2.filter((event) => event.type === 'tool/result');
  assert.equal(toolResults2.length, 1);
  assert.equal(toolResults2[0].data.message.isError, true);
  assert.equal(toolResults2[0].data.error.code, 'PERMISSION_DENIED');
  const assistants2 = turn2.filter((event) => event.type === 'assistant/message');
  assert.deepEqual(assistants2.at(-1).data.message.content, [{ type: 'text', text: 'Rejected tool handled.' }]);
  assert.equal(turn2.at(-1).data.reason, 'completed');

  // AskUser chain through the same HTTP endpoints (EHABI question.ask).
  const questionPromise = live.server.handle({
    jsonrpc: '2.0',
    id: 900,
    method: 'question.ask',
    params: {
      questions: [
        { header: 'Confirm', question: 'Proceed?', options: [{ label: 'Yes' }, { label: 'No' }] },
      ],
    },
  });
  let pendingQuestions = [];
  await waitFor(async () => {
    const listed = await get('/sessions/ses_appr_live/questions');
    pendingQuestions = listed.body.questions;
    return pendingQuestions.length === 1;
  }, 2000, 'pending question');
  const questionId = pendingQuestions[0].questionId;
  assert.equal(pendingQuestions[0].questions[0].question, 'Proceed?');
  const missingAnswer = await post(`/sessions/ses_appr_live/questions/${questionId}/answer`, {});
  assert.equal(missingAnswer.status, 400);
  const answered = await post(`/sessions/ses_appr_live/questions/${questionId}/answer`, { answer: 'Yes' });
  assert.equal(answered.status, 200);
  assert.equal(answered.body.answered, true);
  assert.equal(answered.body.answer, 'Yes');
  const questionResponse = await questionPromise;
  assert.equal(questionResponse.result.answered, true);
  assert.equal(questionResponse.result.answer, 'Yes');
  const allStoreEvents = store.readAll('ses_appr_live');
  assert.equal(allStoreEvents.filter((event) => event.type === 'question/asked').length, 1);
  assert.equal(allStoreEvents.filter((event) => event.type === 'question/answered').length, 1);

  assert.equal(adapterCalls.length, 4);
  assert.equal(live.server.listPendingApprovals().length, 0);
  assert.equal(live.server.listPendingQuestions().length, 0);
  assert.deepEqual(live.errors, []);

  // Restart: stop the kernel and resume the same session from the persisted log.
  // The folded policy digest + saved rule must come back; turn 3 reuses `printf *`
  // with no approval prompt and a token sealed against the restored digest.
  const digestBeforeRestart = live.server.currentPolicyDigest();
  await live.stop();
  assert.equal(manager.get('ses_appr_live'), undefined);
  const resumeResponse = await post('/sessions/ses_appr_live/resume');
  assert.equal(resumeResponse.status, 200);
  assert.equal(resumeResponse.body.resumed, true);
  const live2 = manager.get('ses_appr_live');
  assert.ok(live2);
  sessionRef = live2;
  await waitFor(() => live2.server.state.initialized || live2.errors.length > 0, 3000, 'resumed kernel init');
  assert.deepEqual(live2.errors, []);
  assert.equal(live2.server.currentPolicyDigest(), digestBeforeRestart);
  const policyAfterResume = await get('/sessions/ses_appr_live/policy');
  assert.equal(policyAfterResume.status, 200);
  assert.equal(policyAfterResume.body.policyDigest, digestBeforeRestart);
  assert.deepEqual(policyAfterResume.body.savedRules, [{ action: 'shell', resource: 'printf *' }]);

  const prompt3 = await post('/sessions/ses_appr_live/prompt', {
    text: 'Run after restart',
    delivery: 'steer',
    idempotencyKey: 'appr3',
  });
  assert.equal(prompt3.status, 202);
  await nextSseChunk(reader, state, (buffer) => completedCount(buffer) >= 3);
  const eventsAfterResume = parseSseEvents(state.buffer);
  const endIndexes = eventsAfterResume
    .map((event, index) => (event.type === 'turn/end' ? index : -1))
    .filter((index) => index >= 0);
  assert.equal(endIndexes.length, 3);
  const turn3Start = eventsAfterResume.findIndex((event, index) => index > endIndexes[1] && event.type === 'input/admitted');
  assert.ok(turn3Start > endIndexes[1]);
  const turn3 = eventsAfterResume.slice(turn3Start, endIndexes[2] + 1);
  assert.equal(turn3.filter((event) => event.type === 'approval/asked').length, 0, 'saved rule must not re-prompt after restart');
  assert.equal(turn3.filter((event) => event.type === 'effect/intent' && event.data.kind === 'ShellExec').length, 1);
  const toolResults3 = turn3.filter((event) => event.type === 'tool/result');
  assert.equal(toolResults3.length, 1);
  assert.match(toolResults3[0].data.message.content[0].text, /after-restart/);
  const assistants3 = turn3.filter((event) => event.type === 'assistant/message');
  assert.deepEqual(assistants3.at(-1).data.message.content, [{ type: 'text', text: 'Resumed rule reused.' }]);
  assert.equal(turn3.at(-1).type, 'turn/end');
  assert.equal(turn3.at(-1).data.reason, 'completed');
  assert.equal(adapterCalls.length, 6);
  assert.deepEqual(live2.errors, []);

  abort.abort();
  await reader.cancel().catch(() => undefined);
  await http.close();
  kernelExit = live2.exitInfo();
  stderrText = live2.stderrText();
  assert.ok(kernelExit !== null);
  assert.equal(manager.list().length, 0);
  store.close();

  console.log(
    JSON.stringify(
      {
        ok: true,
        turn1: {
          eventTypes: turn1Types,
          approvalAsked: 1,
          approvalOutcome: decided1.data.outcome,
          savedRule: ruleAdded.data.resource,
          shellEffects: 2,
          toolResults: toolResults1.map((event) => event.data.message.content[0].text.split('\n')[0]),
        },
        turn2: {
          eventTypes: turn2.map((event) => event.type),
          approvalOutcome: decided2.data.outcome,
          shellEffects: 0,
          toolResult: toolResults2[0].data.message.content[0].text,
        },
        askUser: { questionId, answered: questionResponse.result.answer },
        restart: {
          policyDigest: digestBeforeRestart,
          savedRules: policyAfterResume.body.savedRules,
          turn3Types: turn3.map((event) => event.type),
          approvalAsked: 0,
          shellEffects: 1,
          toolResult: toolResults3[0].data.message.content[0].text.split('\n').slice(0, 3).join(' | '),
        },
        kernelExit,
        kernelStderr: stderrText.trim(),
        sessionErrors: live2.errors,
      },
      null,
      2,
    ),
  );
} catch (error) {
  console.error('approval integration failed:', error);
  console.error('kernel stderr:', stderrText || sessionRef?.stderrText());
  console.error('session errors:', sessionRef?.errors);
  abort?.abort();
  await reader?.cancel().catch(() => undefined);
  await http.close().catch(() => undefined);
  store.close();
  process.exitCode = 1;
} finally {
  rmSync(dir, { recursive: true, force: true });
  rmSync(snapRoot, { recursive: true, force: true });
}
