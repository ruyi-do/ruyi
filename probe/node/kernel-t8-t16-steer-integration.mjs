// Integration check for ClockNow journaling, T8/T16 bounded retry/repair/continuation,
// and mid-turn steer boundary delivery over the real Blood kernel binary.
import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { spawn } from 'node:child_process';
import { createServer } from 'node:http';
import {
  EhabiServer,
  EventStore,
  HOST_VERSION,
  HostHttpServer,
  LlmRequestError,
  LspClientManager,
  McpClientManager,
  NdjsonDecoder,
  SessionManager,
  encodeFrame,
} from '../../host/src/index.ts';

const kernelPath = process.argv[2] ?? '.probe-out/ruyi_kernel';

async function runSingleTurn(sessionId, workspaceRoot, chatAdapter, extraOptions = {}) {
  const store = new EventStore(':memory:');
  const snapRoot = mkdtempSync(join(tmpdir(), 'ruyi-t8-snap-'));
  let child;
  const server = new EhabiServer({
    hostVersion: HOST_VERSION,
    workspaceRoots: [workspaceRoot],
    eventStore: store,
    chatAdapter,
    snapshotRoot: snapRoot,
    newGrantId: () => `grant_${sessionId}`,
    sendNotification: (note) => {
      if (child && !child.stdin.destroyed && child.stdin.writable) child.stdin.write(encodeFrame(note));
    },
    ...extraOptions,
  });
  child = spawn(kernelPath, ['runtime', sessionId, 'Test prompt', 'deepseek-chat'], {
    stdio: ['pipe', 'pipe', 'pipe'],
  });
  const decoder = new NdjsonDecoder();
  let chain = Promise.resolve();
  let stderr = '';
  child.stdout.on('data', (chunk) => {
    for (const msg of decoder.push(chunk)) {
      chain = chain.then(async () => {
        const res = await server.handle(msg);
        if (res !== null && !child.stdin.destroyed && child.stdin.writable) {
          child.stdin.write(encodeFrame(res));
        }
      });
    }
  });
  child.stderr.setEncoding('utf8');
  child.stderr.on('data', (c) => { stderr += c; });
  const exitCode = await new Promise((resolve) => child.once('exit', (code) => resolve(code)));
  await chain;
  const events = store.readAll(sessionId);
  server.close();
  store.close();
  rmSync(snapRoot, { recursive: true, force: true });
  return { exitCode, events, stderr };
}

const root = mkdtempSync(join(tmpdir(), 'ruyi-t8-ws-'));
const steerSnapRoot = mkdtempSync(join(tmpdir(), 'ruyi-steer-snap-'));
try {
  // 1. Bounded Retry (RATE_LIMITED -> ok on attempt 2) + ClockNow journaling
  let retryCalls = 0;
  const retryRun = await runSingleTurn('ses_retry', root, {
    async *stream() {
      retryCalls += 1;
      if (retryCalls === 1) {
        throw new LlmRequestError({ code: 'RATE_LIMITED', message: 'slow down' });
      }
      yield { type: 'block-start', index: 0, blockType: 'text' };
      yield { type: 'block-end', index: 0, block: { type: 'text', text: 'Recovered after retry.' } };
      yield { type: 'finish', reason: 'stop' };
    },
  });
  assert.equal(retryRun.exitCode, 0, retryRun.stderr);
  assert.equal(retryCalls, 2);
  assert.ok(retryRun.events.some((e) => e.type === 'effect/intent' && e.data.kind === 'ClockNow'));
  assert.equal(retryRun.events.filter((e) => e.type === 'assistant/attempt').length, 1);
  assert.equal(retryRun.events.at(-1)?.data.reason, 'completed');

  // 2. Reasoning repair (REASONING_REPLAY_REJECTED -> new series s2 -> ok)
  let repairCalls = 0;
  const repairRun = await runSingleTurn('ses_repair', root, {
    async *stream() {
      repairCalls += 1;
      if (repairCalls === 1) {
        throw new LlmRequestError({ code: 'REASONING_REPLAY_REJECTED', message: 'bad replay' });
      }
      yield { type: 'block-start', index: 0, blockType: 'text' };
      yield { type: 'block-end', index: 0, block: { type: 'text', text: 'Repaired series.' } };
      yield { type: 'finish', reason: 'stop' };
    },
  });
  assert.equal(repairRun.exitCode, 0, repairRun.stderr);
  assert.equal(repairCalls, 2);
  const repairHeaders = repairRun.events.filter((e) => e.type === 'request/header');
  assert.deepEqual(repairHeaders.map((e) => e.data.reason), ['initial', 'series']);
  const repairDispatches = repairRun.events.filter((e) => e.type === 'request/dispatch');
  assert.deepEqual(repairDispatches.map((e) => e.data.seriesId), ['s1', 's2']);
  assert.equal(repairRun.events.at(-1)?.data.reason, 'completed');

  // 3. Truncation continuation (finishReason: length -> continuation notice -> step 2 stop)
  let truncCalls = 0;
  const truncRun = await runSingleTurn('ses_trunc', root, {
    async *stream() {
      truncCalls += 1;
      if (truncCalls === 1) {
        yield { type: 'block-start', index: 0, blockType: 'text' };
        yield { type: 'block-end', index: 0, block: { type: 'text', text: 'Part 1...' } };
        yield { type: 'finish', reason: 'length' };
      } else {
        yield { type: 'block-start', index: 0, blockType: 'text' };
        yield { type: 'block-end', index: 0, block: { type: 'text', text: 'Part 2 done.' } };
        yield { type: 'finish', reason: 'stop' };
      }
    },
  });
  assert.equal(truncRun.exitCode, 0, truncRun.stderr);
  assert.equal(truncCalls, 2);
  assert.equal(truncRun.events.filter((e) => e.type === 'step/start').length, 2);
  assert.equal(truncRun.events.at(-1)?.data.reason, 'completed');

  // 4. Mid-turn steer boundary delivery (serve mode)
  writeFileSync(join(root, 'a.txt'), 'hello steer\n', 'utf8');
  const store = new EventStore(':memory:');
  const steerAdapterCalls = [];
  const manager = new SessionManager({
    store,
    kernelBinaryPath: kernelPath,
    snapshotRoot: steerSnapRoot,
    chatAdapter: {
      async *stream(req) {
        steerAdapterCalls.push(req);
        if (steerAdapterCalls.length === 1) {
          // Admit a mid-turn steer prompt while step 1 is running its read tool!
          store.admitInput('ses_steer', {
            delivery: 'steer',
            kind: 'prompt',
            content: { text: 'MID_TURN_STEER_NOTE' },
            source: { kind: 'user' },
          });
          const args = JSON.stringify({ path: 'a.txt' });
          yield { type: 'block-start', index: 0, blockType: 'tool-call' };
          yield { type: 'block-end', index: 0, block: { type: 'tool-call', id: 'call_r1', name: 'read', argumentsRaw: args } };
          yield { type: 'finish', reason: 'tool_calls' };
        } else {
          yield { type: 'block-start', index: 0, blockType: 'text' };
          yield { type: 'block-end', index: 0, block: { type: 'text', text: 'Saw mid-turn steer.' } };
          yield { type: 'finish', reason: 'stop' };
        }
      },
    },
  });
  const http = new HostHttpServer({ store, defaultWorkspaceRoots: [root], sessionManager: manager });
  const { url } = await http.start(0);
  try {
    await fetch(`${url}/sessions`, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ sessionId: 'ses_steer', workspaceRoots: [root] }),
    });
    await fetch(`${url}/sessions/ses_steer/prompt`, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ text: 'Initial prompt', delivery: 'steer' }),
    });
    const deadline = Date.now() + 8000;
    while (Date.now() < deadline) {
      if (store.readAll('ses_steer').some((e) => e.type === 'turn/end')) break;
      await new Promise((r) => setTimeout(r, 30));
    }
    const steerEvents = store.readAll('ses_steer');
    assert.equal(steerEvents.filter((e) => e.type === 'turn/start').length, 1, 'should remain inside one turn');
    assert.equal(steerEvents.filter((e) => e.type === 'turn/end').at(-1)?.data.reason, 'completed');
    assert.ok(
      steerAdapterCalls[1].messages.some((m) => m.role === 'user' && JSON.stringify(m.content).includes('MID_TURN_STEER_NOTE')),
      'step 2 should include the mid-turn steered prompt',
    );
  } finally {
    await http.close();
    store.close();
  }

  // 5. Model-callable `question` tool wired through EHABI question.ask + HTTP /questions
  const qStore = new EventStore(':memory:');
  const qCalls = [];
  const qManager = new SessionManager({
    store: qStore,
    kernelBinaryPath: kernelPath,
    snapshotRoot: steerSnapRoot,
    chatAdapter: {
      async *stream(req) {
        qCalls.push(req);
        if (qCalls.length === 1) {
          const args = JSON.stringify({
            header: 'Language',
            question: 'Which language should we use?',
            options: ['TypeScript', 'Blood'],
          });
          yield { type: 'block-start', index: 0, blockType: 'tool-call' };
          yield { type: 'block-end', index: 0, block: { type: 'tool-call', id: 'call_q1', name: 'question', argumentsRaw: args } };
          yield { type: 'finish', reason: 'tool_calls' };
        } else {
          yield { type: 'block-start', index: 0, blockType: 'text' };
          yield { type: 'block-end', index: 0, block: { type: 'text', text: 'Proceeding with user choice.' } };
          yield { type: 'finish', reason: 'stop' };
        }
      },
    },
  });
  const qHttp = new HostHttpServer({ store: qStore, defaultWorkspaceRoots: [root], sessionManager: qManager });
  const { url: qUrl } = await qHttp.start(0);
  try {
    await fetch(`${qUrl}/sessions`, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ sessionId: 'ses_q', workspaceRoots: [root] }),
    });
    await fetch(`${qUrl}/sessions/ses_q/prompt`, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ text: 'Ask me which language', delivery: 'queue' }),
    });
    let answered = false;
    const deadline = Date.now() + 8000;
    while (Date.now() < deadline) {
      if (!answered) {
        const res = await fetch(`${qUrl}/sessions/ses_q/questions`);
        const body = await res.json();
        if (body.questions?.length > 0) {
          const q = body.questions[0];
          const ansRes = await fetch(`${qUrl}/sessions/ses_q/questions/${q.questionId}/answer`, {
            method: 'POST',
            headers: { 'content-type': 'application/json' },
            body: JSON.stringify({ answer: 'TypeScript' }),
          });
          assert.equal(ansRes.status, 200);
          answered = true;
        }
      }
      if (qStore.readAll('ses_q').some((e) => e.type === 'turn/end')) break;
      await new Promise((r) => setTimeout(r, 30));
    }
    assert.equal(answered, true, 'question tool should expose a pending question over HTTP');
    const qEvents = qStore.readAll('ses_q');
    const asked = qEvents.find((e) => e.type === 'question/asked');
    assert.equal(asked?.data.questions[0].header, 'Language');
    assert.equal(asked?.data.questions[0].question, 'Which language should we use?');
    assert.equal(asked?.data.questions[0].options.length, 2);
    const toolResult = qEvents.find((e) => e.type === 'tool/result' && e.data.callId === 'call_q1');
    assert.notEqual(toolResult, undefined, 'question tool should emit tool/result');
    assert.equal(toolResult?.data.isError ?? false, false);
    assert.equal(toolResult?.data.message?.content?.[0]?.text, 'TypeScript');
    assert.equal(qEvents.filter((e) => e.type === 'turn/end').at(-1)?.data.reason, 'completed');
    assert.ok(
      qCalls[1].messages.some((m) => m.role === 'tool-result' && JSON.stringify(m.content).includes('TypeScript')),
      'step 2 should receive the user answer as tool-result',
    );
  } finally {
    await qHttp.close();
    qStore.close();
  }

  // 6. Model-callable `patch` tool gated by `patchEnabled`
  const retryHeader = retryRun.events.find((e) => e.type === 'request/header');
  assert.equal(
    retryHeader?.data.header?.tools?.some((t) => t.name === 'patch'),
    false,
    'patch tool must not be advertised when patchEnabled is false',
  );
  const patchTarget = join(root, 'patchme.txt');
  writeFileSync(patchTarget, 'alpha\nbeta\ngamma\n', 'utf8');
  let patchStep = 0;
  const patchRun = await runSingleTurn(
    'ses_patch',
    root,
    {
      async *stream() {
        patchStep += 1;
        if (patchStep === 1) {
          yield { type: 'block-start', index: 0, blockType: 'tool-call' };
          yield { type: 'block-end', index: 0, block: { type: 'tool-call', id: 'call_pr', name: 'read', argumentsRaw: JSON.stringify({ path: 'patchme.txt' }) } };
          yield { type: 'finish', reason: 'tool_calls' };
        } else if (patchStep === 2) {
          const patch = '--- a/patchme.txt\n+++ b/patchme.txt\n@@ -1,3 +1,3 @@\n alpha\n-beta\n+BETA\n gamma';
          yield { type: 'block-start', index: 0, blockType: 'tool-call' };
          yield { type: 'block-end', index: 0, block: { type: 'tool-call', id: 'call_pp', name: 'patch', argumentsRaw: JSON.stringify({ patch }) } };
          yield { type: 'finish', reason: 'tool_calls' };
        } else {
          yield { type: 'block-start', index: 0, blockType: 'text' };
          yield { type: 'block-end', index: 0, block: { type: 'text', text: 'Patched successfully.' } };
          yield { type: 'finish', reason: 'stop' };
        }
      },
    },
    { patchEnabled: true },
  );
  assert.equal(patchRun.exitCode, 0, patchRun.stderr);
  assert.equal(
    patchRun.events.find((e) => e.type === 'request/header')?.data.header?.tools?.some((t) => t.name === 'patch'),
    true,
  );
  const patchResult = patchRun.events.find((e) => e.type === 'tool/result' && e.data.callId === 'call_pp');
  assert.equal(patchResult?.data.isError ?? false, false);
  assert.match(patchResult?.data.message?.content?.[0]?.text ?? '', /patched 1 file/);
  assert.equal(readFileSync(patchTarget, 'utf8'), 'alpha\nBETA\ngamma\n');

  // 7. Dynamic MCP tool advertised in request/header, gated by permission.ask, invoked via mcp.call
  const mcpHttpSrv = createServer((req, res) => {
    let body = '';
    req.on('data', (c) => { body += String(c); });
    req.on('end', () => {
      const msg = JSON.parse(body);
      res.writeHead(200, { 'content-type': 'application/json' });
      if (msg.method === 'initialize') {
        res.end(JSON.stringify({ jsonrpc: '2.0', id: msg.id, result: { ok: true } }));
      } else if (msg.method === 'tools/list') {
        res.end(JSON.stringify({
          jsonrpc: '2.0',
          id: msg.id,
          result: {
            tools: [{
              name: 'echo',
              description: 'Echo a message',
              inputSchema: { type: 'object', properties: { text: { type: 'string' } }, required: ['text'] },
            }],
          },
        }));
      } else if (msg.method === 'tools/call') {
        res.end(JSON.stringify({ jsonrpc: '2.0', id: msg.id, result: { echoed: msg.params?.arguments?.text ?? '' } }));
      }
    });
  });
  await new Promise((resolve) => mcpHttpSrv.listen(0, '127.0.0.1', resolve));
  const mcpPort = mcpHttpSrv.address().port;
  const mcpMgr = new McpClientManager();
  try {
    await mcpMgr.connectServer({
      name: 'demo',
      trusted: true,
      transport: { type: 'http', url: `http://127.0.0.1:${mcpPort}/mcp` },
    });
    let mcpStep = 0;
    const mcpStore = new EventStore(':memory:');
    const mcpSnap = mkdtempSync(join(tmpdir(), 'ruyi-mcp-snap-'));
    let mcpChild;
    const mcpServer = new EhabiServer({
      hostVersion: HOST_VERSION,
      workspaceRoots: [root],
      eventStore: mcpStore,
      mcp: mcpMgr,
      snapshotRoot: mcpSnap,
      newGrantId: () => 'grant_ses_mcp',
      chatAdapter: {
        async *stream() {
          mcpStep += 1;
          if (mcpStep === 1) {
            yield { type: 'block-start', index: 0, blockType: 'tool-call' };
            yield { type: 'block-end', index: 0, block: { type: 'tool-call', id: 'call_m1', name: 'demo_echo', argumentsRaw: JSON.stringify({ text: 'hi-mcp' }) } };
            yield { type: 'finish', reason: 'tool_calls' };
          } else {
            yield { type: 'block-start', index: 0, blockType: 'text' };
            yield { type: 'block-end', index: 0, block: { type: 'text', text: 'MCP call completed.' } };
            yield { type: 'finish', reason: 'stop' };
          }
        },
      },
      sendNotification: (note) => {
        if (mcpChild && !mcpChild.stdin.destroyed && mcpChild.stdin.writable) mcpChild.stdin.write(encodeFrame(note));
      },
    });
    mcpChild = spawn(kernelPath, ['runtime', 'ses_mcp', 'Call demo_echo', 'deepseek-chat'], {
      stdio: ['pipe', 'pipe', 'pipe'],
    });
    const mcpDec = new NdjsonDecoder();
    let mcpChain = Promise.resolve();
    let mcpStderr = '';
    mcpChild.stdout.on('data', (chunk) => {
      for (const msg of mcpDec.push(chunk)) {
        mcpChain = mcpChain.then(async () => {
          const res = await mcpServer.handle(msg);
          if (res !== null && !mcpChild.stdin.destroyed && mcpChild.stdin.writable) {
            mcpChild.stdin.write(encodeFrame(res));
          }
        });
      }
    });
    mcpChild.stderr.setEncoding('utf8');
    mcpChild.stderr.on('data', (c) => { mcpStderr += c; });
    let approvedMcp = false;
    const mcpDeadline = Date.now() + 8000;
    while (Date.now() < mcpDeadline) {
      if (!approvedMcp) {
        const pending = mcpServer.listPendingApprovals();
        if (pending.length > 0) {
          const res = mcpServer.respondApproval(pending[0].approvalId, { decision: 'allow' });
          assert.equal(res.ok, true);
          approvedMcp = true;
        }
      }
      if (mcpChild.exitCode !== null) break;
      await new Promise((r) => setTimeout(r, 20));
    }
    const mcpExit = mcpChild.exitCode ?? await new Promise((resolve) => mcpChild.once('exit', (code) => resolve(code)));
    await mcpChain;
    assert.equal(mcpExit, 0, mcpStderr);
    assert.equal(approvedMcp, true, 'MCP tool call must require permission.ask by default');
    const mcpEvents = mcpStore.readAll('ses_mcp');
    assert.equal(
      mcpEvents.find((e) => e.type === 'request/header')?.data.header?.tools?.some((t) => t.name === 'demo_echo'),
      true,
    );
    const mcpResult = mcpEvents.find((e) => e.type === 'tool/result' && e.data.callId === 'call_m1');
    assert.equal(mcpResult?.data.isError ?? false, false);
    assert.equal(mcpResult?.data.message?.content?.[0]?.text, JSON.stringify({ echoed: 'hi-mcp' }));
    assert.equal(mcpEvents.some((e) => e.type === 'effect/intent' && e.data.kind === 'NetFetch'), true);
    mcpServer.close();
    mcpStore.close();
    rmSync(mcpSnap, { recursive: true, force: true });
  } finally {
    await mcpMgr.closeAll();
    mcpHttpSrv.close();
  }

  // 8. Gated `lsp` tool over EHABI lsp.query with LspQuery capability token
  const lspTarget = join(root, 'sym.ts');
  writeFileSync(lspTarget, 'export function greet() { return "hi"; }\n', 'utf8');
  const lspScript = `
    let buf = Buffer.alloc(0);
    function send(msg) {
      const body = Buffer.from(JSON.stringify(msg), 'utf8');
      process.stdout.write('Content-Length: ' + body.length + '\\r\\n\\r\\n');
      process.stdout.write(body);
    }
    process.stdin.on('data', (chunk) => {
      buf = Buffer.concat([buf, chunk]);
      for (;;) {
        const end = buf.indexOf('\\r\\n\\r\\n');
        if (end < 0) break;
        const m = /content-length:\\s*(\\d+)/i.exec(buf.subarray(0, end).toString('ascii'));
        if (!m) break;
        const len = Number(m[1]);
        if (buf.length < end + 4 + len) break;
        const msg = JSON.parse(buf.subarray(end + 4, end + 4 + len).toString('utf8'));
        buf = buf.subarray(end + 4 + len);
        if (msg.method === 'initialize') send({ jsonrpc: '2.0', id: msg.id, result: { capabilities: {} } });
        else if (msg.method === 'textDocument/documentSymbol') send({ jsonrpc: '2.0', id: msg.id, result: [{ name: 'greet', kind: 12 }] });
      }
    });
  `;
  const lspMgr = new LspClientManager();
  lspMgr.registerServer({ name: 'mock-ts', extensions: ['.ts'], command: process.execPath, args: ['-e', lspScript], timeoutMs: 5000 });
  try {
    let lspStep = 0;
    const lspRun = await runSingleTurn(
      'ses_lsp_int',
      root,
      {
        async *stream() {
          lspStep += 1;
          if (lspStep === 1) {
            yield { type: 'block-start', index: 0, blockType: 'tool-call' };
            yield { type: 'block-end', index: 0, block: { type: 'tool-call', id: 'call_lsp1', name: 'lsp', argumentsRaw: JSON.stringify({ op: 'documentSymbol', path: 'sym.ts' }) } };
            yield { type: 'finish', reason: 'tool_calls' };
          } else {
            yield { type: 'block-start', index: 0, blockType: 'text' };
            yield { type: 'block-end', index: 0, block: { type: 'text', text: 'Found greet symbol.' } };
            yield { type: 'finish', reason: 'stop' };
          }
        },
      },
      { lsp: lspMgr },
    );
    assert.equal(lspRun.exitCode, 0, lspRun.stderr);
    assert.equal(
      lspRun.events.find((e) => e.type === 'request/header')?.data.header?.tools?.some((t) => t.name === 'lsp'),
      true,
    );
    assert.equal(lspRun.events.some((e) => e.type === 'effect/intent' && e.data.kind === 'LspQuery'), true);
    const lspResult = lspRun.events.find((e) => e.type === 'tool/result' && e.data.callId === 'call_lsp1');
    assert.equal(lspResult?.data.isError ?? false, false);
    assert.equal(lspResult?.data.message?.content?.[0]?.text, JSON.stringify([{ name: 'greet', kind: 12 }]));
  } finally {
    await lspMgr.closeAll();
  }

  console.log(JSON.stringify({
    ok: true,
    retryCalls,
    repairSeries: repairDispatches.map((e) => e.data.seriesId),
    truncSteps: truncRun.events.filter((e) => e.type === 'step/start').length,
    midTurnSteerDeliveredInSingleTurn: true,
    questionToolRoundTrip: true,
    patchToolRoundTrip: true,
    mcpToolRoundTrip: true,
    lspToolRoundTrip: true,
  }, null, 2));
} finally {
  rmSync(root, { recursive: true, force: true });
  rmSync(steerSnapRoot, { recursive: true, force: true });
}
