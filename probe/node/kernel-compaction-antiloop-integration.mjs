import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { existsSync, mkdtempSync, readdirSync, realpathSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { NdjsonDecoder, encodeFrame } from '../../host/src/ehabi/framing.ts';
import { EhabiServer } from '../../host/src/ehabi/server.ts';
import { EventStore } from '../../host/src/session/event-store.ts';
import { ShadowGitSnapshots } from '../../host/src/snapshot/shadow-git.ts';

const binary = process.argv[2];
if (!binary) {
  console.error('usage: node kernel-compaction-antiloop-integration.mjs <ruyi_kernel-binary>');
  process.exit(2);
}

const snapRoot = mkdtempSync(join(tmpdir(), 'ruyi-ca-snap-'));

async function spawnRuntime({ sessionId, prompt, workspaceRoots, chatAdapter, contextWindowTokens, answerQuestion, breakSnapshots = false }) {
  const store = new EventStore();
  const snapshots = breakSnapshots
    ? new ShadowGitSnapshots(store, { rootDir: snapRoot, gitBinary: join(snapRoot, 'missing-git') })
    : new ShadowGitSnapshots(store, { rootDir: snapRoot });
  let child;
  const server = new EhabiServer({
    hostVersion: '0.1.0',
    workspaceRoots,
    newGrantId: () => `grant_${sessionId}`,
    eventStore: store,
    snapshotRoot: snapRoot,
    snapshots,
    chatAdapter,
    ...(contextWindowTokens !== undefined ? { contextWindowTokens } : {}),
    sendNotification: (note) => {
      if (!child.stdin.destroyed) child.stdin.write(encodeFrame(note));
    },
  });
  child = spawn(binary, ['runtime', sessionId, prompt, 'deepseek-chat'], { stdio: ['pipe', 'pipe', 'pipe'] });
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
          if (response !== null && !child.stdin.destroyed && child.stdin.writable) {
            child.stdin.write(encodeFrame(response));
          }
        })
        .catch((error) => errors.push(String(error)));
    }
  });
  const exited = new Promise((resolve) => {
    child.once('exit', (code, signal) => resolve({ code, signal }));
  });

  let answerer;
  if (answerQuestion !== undefined) {
    answerer = setInterval(() => {
      for (const pending of server.listPendingQuestions()) {
        server.answerQuestion(pending.questionId, { answer: answerQuestion });
      }
    }, 5);
  }
  return {
    store,
    server,
    child,
    exited,
    async finish() {
      const exit = await exited;
      await chain;
      if (answerer !== undefined) clearInterval(answerer);
      decoder.end();
      return {
        exit,
        errors,
        stderr,
        events: store.readAll(sessionId),
        sessionId,
      };
    },
    cleanup() {
      if (answerer !== undefined) clearInterval(answerer);
      server.close();
      store.close();
    },
  };
}

function agentText(text) {
  return [
    { type: 'block-start', index: 0, blockType: 'text' },
    { type: 'text-delta', index: 0, text },
    { type: 'block-end', index: 0, block: { type: 'text', text } },
    { type: 'finish', reason: 'stop' },
  ];
}

function agentToolCalls(calls) {
  const chunks = [];
  calls.forEach((item, index) => {
    const raw = JSON.stringify(item.args);
    chunks.push({ type: 'block-start', index, blockType: 'tool-call' });
    chunks.push({ type: 'tool-call-delta', index, id: item.id, name: item.name, argumentsDelta: raw });
    chunks.push({ type: 'block-end', index, block: { type: 'tool-call', id: item.id, name: item.name, argumentsRaw: raw } });
  });
  chunks.push({ type: 'finish', reason: 'tool_calls' });
  return chunks;
}

function scriptedFrom(fn) {
  return {
    async *stream(call) {
      const chunks = fn(call);
      for (const chunk of chunks) yield chunk;
    },
  };
}

const report = { ok: true };
try {
  // ---- Scenario 1: context pressure triggers model-summarized compaction with replace semantics.
  {
    const dir = mkdtempSync(join(tmpdir(), 'ruyi-compact-'));
    const root = realpathSync(dir);
    const big = 'A'.repeat(7000);
    writeFileSync(join(root, 'big.txt'), big);
    let agentCalls = 0;
    let summaryCalls = 0;
    const seenAgentRequests = [];
    const adapter = scriptedFrom((call) => {
      const text = call.messages[0]?.content?.[0]?.text ?? '';
      if (call.config.thinkingMode === 'off' && call.messages.length === 1 && text.startsWith('Summarize the following compacted conversation context')) {
        summaryCalls += 1;
        assert.equal(call.tools, undefined, 'summary request must not carry tools');
        return agentText('Model summary: read big.txt twice.');
      }
      agentCalls += 1;
      seenAgentRequests.push(call.messages);
      if (agentCalls <= 2) {
        return agentToolCalls([{ id: `call_read_${agentCalls}`, name: 'read', args: { path: 'big.txt' } }]);
      }
      return agentText('Compaction done.');
    });
    const run = await spawnRuntime({
      sessionId: 'ses_compact',
      prompt: 'Read big file twice then finish',
      workspaceRoots: [root],
      chatAdapter: adapter,
      contextWindowTokens: 900,
    });
    const result = await run.finish();
    run.cleanup();
    assert.equal(result.exit.code, 0, result.stderr);
    assert.deepEqual(result.errors, []);
    const events = result.events;
    const compactions = events.filter((event) => event.type === 'compaction/summary');
    assert.equal(compactions.length, 1, 'one compaction summary event');
    const compaction = compactions[0];
    assert.equal(compaction.data.strategy, 'model');
    assert.match(compaction.data.summary, /Model summary: read big.txt twice\./);
    const firstAssistant = events.find((event) => event.type === 'assistant/message');
    const firstToolResult = events.find((event) => event.type === 'tool/result');
    assert.deepEqual(compaction.data.replacedSeqs, [firstAssistant.seq, firstToolResult.seq]);
    assert.deepEqual(compaction.sourceEventSeqs, [firstAssistant.seq, firstToolResult.seq]);
    assert.deepEqual(compaction.data.sourceEventSeqs, [firstAssistant.seq, firstToolResult.seq]);
    assert.deepEqual(compaction.surfaceOp, {
      op: 'replace',
      startSeq: firstAssistant.seq,
      endSeq: firstToolResult.seq,
    });
    const headers = events.filter((event) => event.type === 'request/header');
    assert.equal(headers.length, 2);
    assert.equal(headers[0].data.reason, 'initial');
    assert.equal(headers[1].data.reason, 'series');
    assert.equal(headers[1].data.startsSeries, true);
    const dispatches = events.filter((event) => event.type === 'request/dispatch');
    assert.equal(dispatches.length, 3);
    assert.deepEqual(dispatches.map((event) => event.data.seriesId), ['s1', 's1', 's2']);
    assert.notEqual(dispatches[0].data.requestHash, dispatches[1].data.requestHash);
    assert.notEqual(dispatches[1].data.requestHash, dispatches[2].data.requestHash);
    assert.equal(summaryCalls, 1);
    assert.equal(agentCalls, 3);
    assert.equal(seenAgentRequests.length, 3);
    const postMessages = seenAgentRequests[2];
    assert.deepEqual(postMessages.map((message) => message.role), ['system', 'user', 'system', 'assistant', 'tool-result']);
    assert.match(postMessages[2].content[0].text, /Compaction summary:/);
    assert.match(postMessages[2].content[0].text, /Model summary: read big.txt twice\./);
    assert.equal(events.filter((event) => event.type === 'tool/result').length, 2);
    assert.equal(events.filter((event) => event.type === 'loop/tripped').length, 0);
    assert.equal(events.find((event) => event.type === 'turn/end').data.reason, 'completed');
    report.compaction = {
      strategy: compaction.data.strategy,
      summary: compaction.data.summary,
      replacedSeqs: compaction.data.replacedSeqs,
      surfaceOp: compaction.surfaceOp,
      headerReasons: headers.map((event) => event.data.reason),
      seriesIds: dispatches.map((event) => event.data.seriesId),
      summaryCalls,
      agentCalls,
      postCompactionRoles: postMessages.map((message) => message.role),
    };
    rmSync(dir, { recursive: true, force: true });
  }

  // ---- Scenario 2: three identical consecutive tool calls -> L1 blocks the third and injects a notice.
  {
    const dir = mkdtempSync(join(tmpdir(), 'ruyi-l1-'));
    const root = realpathSync(dir);
    writeFileSync(join(root, 'a.txt'), 'hello');
    let agentCalls = 0;
    const adapter = scriptedFrom(() => {
      agentCalls += 1;
      if (agentCalls <= 3) {
        return agentToolCalls([{ id: `call_${agentCalls}`, name: 'read', args: { path: 'a.txt' } }]);
      }
      return agentText('Switching strategy.');
    });
    const run = await spawnRuntime({
      sessionId: 'ses_l1',
      prompt: 'Repeat the same read',
      workspaceRoots: [root],
      chatAdapter: adapter,
    });
    const result = await run.finish();
    run.cleanup();
    assert.equal(result.exit.code, 0, result.stderr);
    const events = result.events;
    const tripped = events.filter((event) => event.type === 'loop/tripped');
    assert.equal(tripped.length, 1);
    assert.equal(tripped[0].data.rule, 'repeat_call');
    assert.equal(tripped[0].data.action, 'L1');
    const toolResults = events.filter((event) => event.type === 'tool/result');
    assert.equal(toolResults.length, 3);
    assert.equal(toolResults[0].data.message.isError, undefined);
    assert.equal(toolResults[1].data.message.isError, undefined);
    assert.equal(toolResults[2].data.message.isError, true);
    assert.equal(toolResults[2].data.error.code, 'LOOP_TRIPPED');
    const notice = events.find((event) => event.type === 'user/message' && event.data.source.kind === 'policy-notice');
    assert.match(notice.data.content[0].text, /\[loop-guard L1\] repeated identical tool call blocked/);
    assert.equal(events.filter((event) => event.type === 'effect/intent' && event.data.kind === 'FsRead').length, 2);
    assert.equal(events.find((event) => event.type === 'turn/end').data.reason, 'completed');
    assert.equal(agentCalls, 4);
    report.repeatCallL1 = {
      rule: tripped[0].data.rule,
      action: tripped[0].data.action,
      toolResults: toolResults.map((event) => (event.data.message.isError ? event.data.error.code : 'ok')),
      fsReadEffects: 2,
      agentCalls,
    };
    rmSync(dir, { recursive: true, force: true });
  }

  // ---- Scenario 3: three accumulated identical failures -> L2 AskUser notice.
  {
    const dir = mkdtempSync(join(tmpdir(), 'ruyi-l2-fail-'));
    const root = realpathSync(dir);
    writeFileSync(join(root, 'a.txt'), 'hello');
    let agentCalls = 0;
    const adapter = scriptedFrom(() => {
      agentCalls += 1;
      if (agentCalls === 1) {
        return agentToolCalls([
          { id: 'f1', name: 'read', args: { path: 'missing.txt' } },
          { id: 'o1', name: 'read', args: { path: 'a.txt' } },
        ]);
      }
      if (agentCalls === 2) {
        return agentToolCalls([
          { id: 'f2', name: 'read', args: { path: 'missing.txt' } },
          { id: 'o2', name: 'read', args: { path: 'a.txt' } },
        ]);
      }
      if (agentCalls === 3) {
        return agentToolCalls([{ id: 'f3', name: 'read', args: { path: 'missing.txt' } }]);
      }
      return agentText('Trying a different approach.');
    });
    const run = await spawnRuntime({
      sessionId: 'ses_l2_fail',
      prompt: 'Fail the same read three times',
      workspaceRoots: [root],
      chatAdapter: adapter,
      answerQuestion: 'Change approach',
    });
    const result = await run.finish();
    run.cleanup();
    assert.equal(result.exit.code, 0, result.stderr);
    const events = result.events;
    const tripped = events.filter((event) => event.type === 'loop/tripped');
    assert.equal(tripped.length, 1);
    assert.equal(tripped[0].data.rule, 'repeated_failure');
    assert.equal(tripped[0].data.action, 'L2');
    assert.match(tripped[0].data.detail, /read:NOT_FOUND/);
    const asked = events.filter((event) => event.type === 'question/asked');
    const answered = events.filter((event) => event.type === 'question/answered');
    assert.equal(asked.length, 1);
    assert.equal(answered.length, 1);
    assert.equal(answered[0].data.answer, 'Change approach');
    const notice = events.find((event) => event.type === 'user/message' && event.data.source.kind === 'policy-notice');
    assert.match(notice.data.content[0].text, /\[loop-guard L2\] repeated_failure NOT_FOUND: user answered Change approach/);
    const toolResults = events.filter((event) => event.type === 'tool/result');
    assert.equal(toolResults.length, 5);
    assert.deepEqual(
      toolResults.map((event) => (event.data.message.isError ? event.data.error.code : 'ok')),
      ['NOT_FOUND', 'ok', 'NOT_FOUND', 'ok', 'NOT_FOUND'],
    );
    assert.equal(events.filter((event) => event.type === 'effect/intent' && event.data.kind === 'FsRead').length, 5);
    assert.equal(events.find((event) => event.type === 'turn/end').data.reason, 'completed');
    assert.equal(agentCalls, 4);
    report.repeatedFailureL2 = {
      rule: tripped[0].data.rule,
      action: tripped[0].data.action,
      answer: answered[0].data.answer,
      toolResults: toolResults.map((event) => (event.data.message.isError ? event.data.error.code : 'ok')),
      agentCalls,
    };
    rmSync(dir, { recursive: true, force: true });
  }

  // ---- Scenario 4: six consecutive steps without progress -> L2 AskUser notice.
  {
    const dir = mkdtempSync(join(tmpdir(), 'ruyi-l2-progress-'));
    const root = realpathSync(dir);
    let agentCalls = 0;
    const adapter = scriptedFrom(() => {
      agentCalls += 1;
      if (agentCalls <= 6) {
        return agentToolCalls([
          { id: `miss_${agentCalls}`, name: 'read', args: { path: `missing-${agentCalls}.txt` } },
        ]);
      }
      return agentText('Resuming after loop guard.');
    });
    const run = await spawnRuntime({
      sessionId: 'ses_l2_progress',
      prompt: 'Make no progress for six steps',
      workspaceRoots: [root],
      chatAdapter: adapter,
      answerQuestion: 'Continue',
    });
    const result = await run.finish();
    run.cleanup();
    assert.equal(result.exit.code, 0, result.stderr);
    const events = result.events;
    const tripped = events.filter((event) => event.type === 'loop/tripped');
    assert.equal(tripped.length, 1);
    assert.equal(tripped[0].data.rule, 'no_progress');
    assert.equal(tripped[0].data.action, 'L2');
    assert.equal(events.filter((event) => event.type === 'question/asked').length, 1);
    assert.equal(
      events.find((event) => event.type === 'question/answered').data.answer,
      'Continue',
    );
    const notice = events.find((event) => event.type === 'user/message' && event.data.source.kind === 'policy-notice');
    assert.match(notice.data.content[0].text, /\[loop-guard L2\] no_progress: user answered Continue/);
    assert.equal(events.filter((event) => event.type === 'tool/result').length, 6);
    assert.equal(events.filter((event) => event.type === 'step/start').length, 7);
    assert.equal(events.find((event) => event.type === 'turn/end').data.reason, 'completed');
    assert.equal(agentCalls, 7);
    report.noProgressL2 = {
      rule: tripped[0].data.rule,
      action: tripped[0].data.action,
      answer: 'Continue',
      failedToolResults: 6,
      steps: 7,
      agentCalls,
    };
    rmSync(dir, { recursive: true, force: true });
  }

  // ---- Scenario 5: soft step budget 24 -> L3 loop/tripped and turn/end budget.
  {
    const dir = mkdtempSync(join(tmpdir(), 'ruyi-l3-'));
    const root = realpathSync(dir);
    let agentCalls = 0;
    const adapter = scriptedFrom(() => {
      agentCalls += 1;
      return agentToolCalls([
        { id: `write_${agentCalls}`, name: 'write', args: { path: `file-${agentCalls}.txt`, content: `value-${agentCalls}` } },
      ]);
    });
    const run = await spawnRuntime({
      sessionId: 'ses_l3_budget',
      prompt: 'Keep writing unique files until budget stops the turn',
      workspaceRoots: [root],
      chatAdapter: adapter,
      breakSnapshots: true,
    });
    const result = await run.finish();
    run.cleanup();
    assert.equal(result.exit.code, 0, result.stderr);
    const events = result.events;
    const tripped = events.filter((event) => event.type === 'loop/tripped');
    assert.equal(tripped.length, 1);
    assert.equal(tripped[0].data.rule, 'step_budget');
    assert.equal(tripped[0].data.action, 'L3');
    assert.equal(events.find((event) => event.type === 'turn/end').data.reason, 'budget');
    assert.equal(events.filter((event) => event.type === 'step/start').length, 24);
    assert.equal(events.filter((event) => event.type === 'tool/result').length, 24);
    assert.equal(agentCalls, 24);
    assert.equal(readdirSync(root).length, 24);
    report.stepBudgetL3 = {
      rule: tripped[0].data.rule,
      action: tripped[0].data.action,
      steps: 24,
      turnEndReason: 'budget',
      files: readdirSync(root).length,
      agentCalls,
    };
    rmSync(dir, { recursive: true, force: true });
  }

  console.log(JSON.stringify(report, null, 2));
} catch (error) {
  console.error('compaction/anti-loop integration failed:', error);
  process.exitCode = 1;
} finally {
  rmSync(snapRoot, { recursive: true, force: true });
  for (const name of ['ruyi-compact-', 'ruyi-l1-', 'ruyi-l2-fail-', 'ruyi-l2-progress-', 'ruyi-l3-']) {
    // Individual dirs are cleaned above on success.
    void name;
  }
}
