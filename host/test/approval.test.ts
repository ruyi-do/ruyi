import assert from 'node:assert/strict';
import { mkdtempSync, realpathSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import type { SessionId } from '../../protocol/src/core.ts';
import type { EhabiApprovalResult, EhabiQuestionResult, JsonRpcFailure, JsonRpcSuccess } from '../../protocol/src/ehabi.ts';
import { JSON_RPC_ERRORS } from '../../protocol/src/ehabi.ts';
import { EhabiServer, validateSavedRule } from '../src/ehabi/server.ts';
import { EventStore } from '../src/session/event-store.ts';

const SESSION = 'ses_approval' as SessionId;

async function setup(options: { workspaceRoots?: string[]; approvalPolicy?: 'ask' | 'never' } = {}) {
  const store = new EventStore();
  const roots = options.workspaceRoots ?? ['/work'];
  const server = new EhabiServer({
    workspaceRoots: roots,
    eventStore: store,
    ...(options.approvalPolicy !== undefined ? { approvalPolicy: options.approvalPolicy } : {}),
    newGrantId: () => 'grant_appr',
  });
  await server.handle({
    jsonrpc: '2.0',
    id: 1,
    method: 'ehabi.initialize',
    params: { protocolVersion: '1', kernelVersion: '0.0.25', sessionId: SESSION, capabilities: ['ndjson'] },
  });
  let nextId = 2;
  const request = (method: string, params: unknown) => {
    const id = nextId++;
    return { id, promise: server.handle({ jsonrpc: '2.0', id, method, params }) };
  };
  return { store, server, request };
}

function askParams(overrides: Record<string, unknown> = {}) {
  return {
    callId: 'call_shell_1',
    toolName: 'shell',
    action: 'shell',
    resource: 'git status',
    reason: 'run git status',
    suggestedRule: { action: 'shell', resource: 'git *' },
    ...overrides,
  };
}

test('permission.ask logs audited pair, waits for answer, and records savedRule atomically', async () => {
  const { store, server, request } = await setup();
  try {
    const pending = request('permission.ask', askParams());
    await new Promise((resolve) => setTimeout(resolve, 10));
    const pendingList = server.listPendingApprovals();
    assert.equal(pendingList.length, 1);
    const entry = pendingList[0];
    assert.ok(entry !== undefined);
    assert.equal(entry.toolName, 'shell');
    assert.equal(entry.action, 'shell');
    assert.equal(entry.resource, 'git status');
    assert.deepEqual(entry.suggestedRule, { action: 'shell', resource: 'git *' });

    const askedEvents = store.readAll(SESSION).filter((event) => event.type === 'approval/asked');
    assert.equal(askedEvents.length, 1);
    assert.equal((askedEvents[0]?.data as any).approvalId, entry.approvalId);
    assert.equal((askedEvents[0]?.data as any).toolName, 'shell');

    assert.equal(server.respondApproval('apr_missing', { decision: 'allow' }).ok, false);
    const badDecision = server.respondApproval(entry.approvalId, { decision: 'maybe' });
    assert.equal(badDecision.ok, false);
    if (!badDecision.ok) assert.equal(badDecision.code, 'INVALID_DECISION');

    const unsuggested = server.respondApproval(entry.approvalId, {
      decision: 'allow',
      savedRule: { action: 'shell', resource: '*' },
    });
    assert.equal(unsuggested.ok, false);
    if (!unsuggested.ok) assert.equal(unsuggested.code, 'SAVED_RULE_NOT_SUGGESTED');

    const allowed = server.respondApproval(entry.approvalId, {
      decision: 'allow',
      savedRule: { action: 'shell', resource: 'git *' },
    });
    assert.equal(allowed.ok, true);
    const response = (await pending.promise) as JsonRpcSuccess;
    const result = response.result as unknown as EhabiApprovalResult;
    assert.equal(result.approvalId, entry.approvalId);
    assert.equal(result.outcome, 'allowed-once');
    assert.deepEqual(result.savedRule, { action: 'shell', resource: 'git *' });
    assert.equal(server.listPendingApprovals().length, 0);

    const events = store.readAll(SESSION);
    const decided = events.find((event) => event.type === 'approval/decided') as any;
    assert.equal(decided.data.approvalId, entry.approvalId);
    assert.equal(decided.data.outcome, 'allowed-once');
    assert.deepEqual(decided.data.savedRule, { action: 'shell', resource: 'git *' });
    const rule = events.find((event) => event.type === 'permission/rule-added') as any;
    assert.equal(rule.data.action, 'shell');
    assert.equal(rule.data.resource, 'git *');
    assert.equal(rule.data.sourceApprovalId, entry.approvalId);
    assert.equal(rule.data.scope, 'project');
    assert.equal(decided.seq + 1, rule.seq, 'decided + rule-added are appended in one batch');

    const again = server.respondApproval(entry.approvalId, { decision: 'deny' });
    assert.equal(again.ok, false);
    if (!again.ok) assert.equal(again.status, 409);
  } finally {
    server.close();
    store.close();
  }
});

test('deny, cancel, and invalid savedRule transitions fail closed', async () => {
  const { store, server, request } = await setup();
  try {
    const denyPending = request('permission.ask', askParams({ resource: 'rm -rf build', suggestedRule: undefined }));
    await new Promise((resolve) => setTimeout(resolve, 5));
    const denyEntry = server.listPendingApprovals()[0];
    assert.ok(denyEntry !== undefined);
    assert.equal(denyEntry.suggestedRule, undefined);
    const savedOnDeny = server.respondApproval(denyEntry.approvalId, {
      decision: 'deny',
      savedRule: { action: 'shell', resource: 'rm *' },
    });
    assert.equal(savedOnDeny.ok, false);
    if (!savedOnDeny.ok) assert.equal(savedOnDeny.code, 'SAVED_RULE_NOT_ALLOWED');
    const noSuggestion = server.respondApproval(denyEntry.approvalId, {
      decision: 'allow',
      savedRule: { action: 'shell', resource: 'rm *' },
    });
    assert.equal(noSuggestion.ok, false);
    if (!noSuggestion.ok) assert.equal(noSuggestion.code, 'SAVED_RULE_NOT_SUGGESTED');
    // Still pending after invalid attempts.
    assert.equal(server.listPendingApprovals().length, 1);
    const denied = server.respondApproval(denyEntry.approvalId, { decision: 'deny' });
    assert.equal(denied.ok, true);
    const deniedResult = ((await denyPending.promise) as JsonRpcSuccess).result as unknown as EhabiApprovalResult;
    assert.equal(deniedResult.outcome, 'rejected');
    assert.equal(deniedResult.savedRule, undefined);

    const cancelPending = request('permission.ask', askParams({ callId: 'call_shell_2' }));
    await new Promise((resolve) => setTimeout(resolve, 5));
    const cancelEntry = server.listPendingApprovals()[0];
    assert.ok(cancelEntry !== undefined);
    const cancelled = server.respondApproval(cancelEntry.approvalId, { decision: 'cancel' });
    assert.equal(cancelled.ok, true);
    const cancelledResult = ((await cancelPending.promise) as JsonRpcSuccess).result as unknown as EhabiApprovalResult;
    assert.equal(cancelledResult.outcome, 'cancelled');

    const decidedEvents = store.readAll(SESSION).filter((event) => event.type === 'approval/decided');
    assert.deepEqual(decidedEvents.map((event: any) => event.data.outcome), ['rejected', 'cancelled']);
    assert.equal(store.readAll(SESSION).filter((event) => event.type === 'permission/rule-added').length, 0);
  } finally {
    server.close();
    store.close();
  }
});

test('approvalPolicy never rejects deterministically without pending requests', async () => {
  const { store, server, request } = await setup({ approvalPolicy: 'never' });
  try {
    const pending = request('permission.ask', askParams());
    const response = (await pending.promise) as JsonRpcSuccess;
    const result = response.result as unknown as EhabiApprovalResult;
    assert.equal(result.outcome, 'rejected');
    assert.equal(server.listPendingApprovals().length, 0);
    const types = store.readAll(SESSION).map((event) => event.type);
    assert.deepEqual(types, ['approval/asked', 'approval/decided']);
    assert.equal((store.readAll(SESSION)[1] as any).data.outcome, 'rejected');
  } finally {
    server.close();
    store.close();
  }
});

test('question.ask waits for answerQuestion and logs asked/answered', async () => {
  const { store, server, request } = await setup();
  try {
    const pending = request('question.ask', {
      questions: [
        {
          header: 'Choose',
          question: 'Which approach?',
          options: [
            { label: 'A', description: 'first' },
            { label: 'B', description: 'second' },
          ],
        },
      ],
    });
    await new Promise((resolve) => setTimeout(resolve, 5));
    const list = server.listPendingQuestions();
    assert.equal(list.length, 1);
    const questionId = list[0]?.questionId ?? '';
    assert.ok(questionId.startsWith('q_'));

    const missing = server.answerQuestion(questionId, {});
    assert.equal(missing.ok, false);
    if (!missing.ok) assert.equal(missing.code, 'INVALID_ANSWER');
    const unknown = server.answerQuestion('q_missing', { answer: 'x' });
    assert.equal(unknown.ok, false);
    if (!unknown.ok) assert.equal(unknown.status, 404);

    const answered = server.answerQuestion(questionId, { answer: 'A' });
    assert.equal(answered.ok, true);
    const result = ((await pending.promise) as JsonRpcSuccess).result as unknown as EhabiQuestionResult;
    assert.equal(result.questionId, questionId);
    assert.equal(result.answered, true);
    assert.equal(result.answer, 'A');
    const again = server.answerQuestion(questionId, { answer: 'B' });
    assert.equal(again.ok, false);
    if (!again.ok) assert.equal(again.status, 409);

    const events = store.readAll(SESSION);
    assert.deepEqual(events.map((event) => event.type), ['question/asked', 'question/answered']);
    assert.equal((events[1] as any).data.answer, 'A');
  } finally {
    server.close();
    store.close();
  }
});

test('closing the server cancels pending approvals and questions fail-closed', async () => {
  const { store, server, request } = await setup();
  const approvalPending = request('permission.ask', askParams());
  const questionPending = request('question.ask', { questions: [{ question: 'Continue?' }] });
  await new Promise((resolve) => setTimeout(resolve, 10));
  assert.equal(server.listPendingApprovals().length, 1);
  assert.equal(server.listPendingQuestions().length, 1);
  server.close();
  const approvalResult = ((await approvalPending.promise) as JsonRpcSuccess).result as unknown as EhabiApprovalResult;
  assert.equal(approvalResult.outcome, 'cancelled');
  const questionResult = ((await questionPending.promise) as JsonRpcSuccess).result as unknown as EhabiQuestionResult;
  assert.equal(questionResult.answered, false);
  assert.equal(questionResult.reason, 'cancelled');
  const decided = store.readAll(SESSION).find((event) => event.type === 'approval/decided') as any;
  assert.equal(decided.data.outcome, 'cancelled');
  store.close();
});

test('permission.ask validates params and reports missing event store', async () => {
  const { store, server } = await setup();
  try {
    const bad = (await server.handle({
      jsonrpc: '2.0',
      id: 90,
      method: 'permission.ask',
      params: { toolName: 'shell' },
    })) as JsonRpcFailure;
    assert.equal(bad.error.code, JSON_RPC_ERRORS.invalidParams);
  } finally {
    server.close();
    store.close();
  }
  const noStore = new EhabiServer();
  await noStore.handle({
    jsonrpc: '2.0',
    id: 1,
    method: 'ehabi.initialize',
    params: { protocolVersion: '1', kernelVersion: '0.0.25', sessionId: 'ses_no_store', capabilities: [] },
  });
  const missing = (await noStore.handle({
    jsonrpc: '2.0',
    id: 2,
    method: 'permission.ask',
    params: askParams(),
  })) as JsonRpcFailure;
  assert.equal(missing.error.code, JSON_RPC_ERRORS.internalError);
});

test('validateSavedRule enforces shell, edit and wildcard constraints', () => {
  const dir = mkdtempSync(join(tmpdir(), 'ruyi-rule-'));
  const root = realpathSync(dir);
  try {
    const shellContext = (suggestion: string) => ({
      action: 'shell',
      resource: 'git status',
      suggestedRule: { action: 'shell', resource: suggestion },
      workspaceRoots: [root],
    });
    assert.equal(validateSavedRule({ action: 'shell', resource: 'git *' }, shellContext('git *'), false).ok, true);
    for (const bad of ['*', 'git status', '* *', 'git * && rm -rf /', 'git *; echo x']) {
      const checked = validateSavedRule(
        { action: 'shell', resource: bad },
        shellContext(bad),
        false,
      );
      assert.equal(checked.ok, false, bad);
    }
    // Mismatch with suggestion is rejected.
    assert.equal(
      validateSavedRule(
        { action: 'shell', resource: 'rm *' },
        { ...shellContext('git *') },
        false,
      ).ok,
      false,
    );

    const file = join(root, 'src', 'a.ts');
    const editContext = (suggestion: string) => ({
      action: 'edit',
      resource: file,
      suggestedRule: { action: 'edit', resource: suggestion },
      workspaceRoots: [root],
    });
    assert.equal(validateSavedRule({ action: 'edit', resource: file }, editContext(file), false).ok, true);
    assert.equal(
      validateSavedRule({ action: 'edit', resource: join(root, 'src', '*.ts') }, editContext(join(root, 'src', '*.ts')), false).ok,
      true,
    );
    for (const bad of ['*', '**', '/etc/passwd', join(root, '..', 'escape.txt'), 'relative/path.ts']) {
      const checked = validateSavedRule({ action: 'edit', resource: bad }, editContext(bad), false);
      assert.equal(checked.ok, false, `edit rule ${bad}`);
    }

    const readContext = { action: 'read', resource: 'a.txt', suggestedRule: { action: 'read', resource: '*' }, workspaceRoots: [root] };
    const needsConfirm = validateSavedRule({ action: 'read', resource: '*' }, readContext, false);
    assert.equal(needsConfirm.ok, false);
    if (!needsConfirm.ok) assert.equal(needsConfirm.code, 'WILDCARD_CONFIRMATION_REQUIRED');
    assert.equal(validateSavedRule({ action: 'read', resource: '*' }, readContext, true).ok, true);

    // Action mismatch.
    assert.equal(validateSavedRule({ action: 'read', resource: file }, editContext(file), false).ok, false);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
