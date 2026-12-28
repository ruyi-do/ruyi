import assert from 'node:assert/strict';
import test from 'node:test';
import type { SessionId } from '../../protocol/src/core.ts';
import { EventStore } from '../src/session/event-store.ts';
import { HostHttpServer } from '../src/server/http-api.ts';
import { ExtensionRegistry } from '../src/extensions/registry.ts';
import { McpClientManager } from '../src/mcp/client.ts';
import { RuyiWebIdeClient } from '../../clients/web-ide/client.ts';
import { parseCliArgs, runHeadless } from '../../clients/cli/ruyi.ts';

test('HTTP M6 endpoints, OpenAPI, fork, mode, metrics, OTel, and dual-client SSE consistency', async () => {
  const store = new EventStore(':memory:');
  const extensions = new ExtensionRegistry();
  extensions.register({
    id: 'ext.test',
    version: '0.1.0',
    skills: [{ name: 'audit', description: 'audit', markdown: '# Audit' }],
  });
  const mcp = new McpClientManager();
  const http = new HostHttpServer({ store, defaultWorkspaceRoots: ['/tmp'], extensions, mcp });
  const { url } = await http.start(0);
  try {
    const specRes = await fetch(`${url}/openapi.json`);
    assert.equal(specRes.status, 200);
    const spec = (await specRes.json()) as { openapi: string; paths: Record<string, unknown> };
    assert.equal(spec.openapi, '3.1.0');
    assert.ok('/sessions/{id}/metrics' in spec.paths);
    assert.ok('/sessions/{id}/jobs/{jobId}' in spec.paths);
    assert.ok('/sessions/{id}/jobs/{jobId}/output' in spec.paths);
    assert.ok('/sessions/{id}/jobs/{jobId}/input' in spec.paths);

    const client = new RuyiWebIdeClient(url);
    const created = await client.createSession({ sessionId: 'ses_m6' });
    const sid = created.sessionId as SessionId;

    await client.setMode(sid, { preset: 'plan', approval: 'never' });
    const pol = await client.getPolicy(sid);
    assert.equal(pol.preset, 'plan');
    assert.equal(pol.approval, 'never');

    // Dual-client live SSE consistency (§11 M6 acceptance criterion)
    const ac1 = new AbortController();
    const ac2 = new AbortController();
    const seen1: number[] = [];
    const seen2: number[] = [];
    const s1 = client.subscribe(sid, (ev) => {
      seen1.push(ev.seq);
      if (ev.type === 'turn/end') ac1.abort();
    }, { signal: ac1.signal }).catch(() => ({ lastSeq: -1 }));
    const s2 = client.subscribe(sid, (ev) => {
      seen2.push(ev.seq);
      if (ev.type === 'turn/end') ac2.abort();
    }, { signal: ac2.signal }).catch(() => ({ lastSeq: -1 }));

    await new Promise((resolve) => setTimeout(resolve, 40));
    store.append(sid, [
      { type: 'turn/start', data: { turn: 1 } },
      {
        type: 'assistant/message',
        surfaceOp: 'append',
        data: {
          message: { id: 'm1', role: 'assistant', provider: 'deepseek', model: 'deepseek-chat', content: [{ type: 'text', text: 'done' }] },
          stream: [],
        },
      },
      { type: 'turn/end', data: { turn: 1, reason: 'completed' } },
    ]);
    await Promise.all([s1, s2]);
    assert.deepEqual(seen1, seen2);
    assert.ok(seen1.length >= 3);

    const fork = await client.forkSession(sid, { childSessionId: 'ses_m6_child' });
    assert.equal(fork.childId, 'ses_m6_child');

    const metricsRes = await fetch(`${url}/sessions/${sid}/metrics`);
    assert.equal(metricsRes.status, 200);
    const jsonlRes = await fetch(`${url}/sessions/${sid}/export/jsonl`);
    assert.equal(jsonlRes.status, 200);
    const otelRes = await fetch(`${url}/sessions/${sid}/export/otel`);
    assert.equal(otelRes.status, 200);
    const extRes = await fetch(`${url}/sessions/${sid}/extensions`);
    assert.deepEqual(((await extRes.json()) as { skills: string[] }).skills, ['audit']);
    const mcpRes = await fetch(`${url}/sessions/${sid}/mcp`);
    assert.equal(mcpRes.status, 200);

    // Web/IDE SDK job & question helpers
    const questionsRes = await client.listQuestions(sid);
    assert.deepEqual(questionsRes.questions, []);
    store.insertJob({
      jobId: 'job_sdk',
      sessionId: sid,
      callId: 'c_sdk',
      kind: 'shell',
      pid: 111111,
      pgid: 111111,
      status: 'running',
      startedAt: Date.now(),
    });
    const jobsList = await client.listJobs(sid);
    assert.equal(jobsList.jobs.length, 1);
    const jobDetail = await client.getJob(sid, 'job_sdk');
    assert.equal(jobDetail.job['jobId'], 'job_sdk');
    const jobOutput = await client.getJobOutput(sid, 'job_sdk', { offset: 0, limit: 64 });
    assert.equal(jobOutput.available, false);
    const jobKill = await client.killJob(sid, 'job_sdk');
    assert.equal(jobKill.ok, true);

    // Headless CLI runHeadless over HTTP + SSE
    const out: string[] = [];
    const err: string[] = [];
    const cliArgs = parseCliArgs(['headless', 'hello', '--url', url, '--session-id', 'ses_cli', '--json']);
    const finishSoon = setTimeout(() => {
      store.append('ses_cli' as SessionId, [
        { type: 'turn/start', data: { turn: 1 } },
        {
          type: 'assistant/message',
          surfaceOp: 'append',
          data: {
            message: { id: 'm2', role: 'assistant', provider: 'deepseek', model: 'deepseek-chat', content: [{ type: 'text', text: 'cli reply' }] },
            stream: [],
          },
        },
        { type: 'turn/end', data: { turn: 1, reason: 'completed' } },
      ]);
    }, 50);
    const exitCode = await runHeadless(cliArgs, { stdout: (s) => out.push(s), stderr: (s) => err.push(s) });
    clearTimeout(finishSoon);
    assert.equal(exitCode, 0);
    assert.ok(out.some((line) => line.includes('cli reply')));
    assert.ok(err.some((line) => line.includes('turn/end=completed')));
  } finally {
    await http.close();
    store.close();
  }
});

test('parseCliArgs rejects invalid --timeout-ms and accepts --token', () => {
  assert.throws(() => parseCliArgs(['headless', 'hi', '--timeout-ms', 'abc']), /timeout-ms/);
  assert.throws(() => parseCliArgs(['headless', 'hi', '--timeout-ms', '0']), /timeout-ms/);
  const parsed = parseCliArgs(['headless', 'hi', '--token', 'tok_123', '--timeout-ms', '5000']) as { token?: string; timeoutMs: number };
  assert.equal(parsed.token, 'tok_123');
  assert.equal(parsed.timeoutMs, 5000);

  assert.throws(() => parseCliArgs(['job-output', '--offset', '-1']), /--offset/);
  assert.throws(() => parseCliArgs(['job-output', '--limit', '0']), /--limit/);
  const jobArgs = parseCliArgs(['job-output', '--session-id', 'ses_1', '--job-id', 'job_1', '--offset', '8', '--limit', '32', '--token', 't']);
  assert.equal(jobArgs.sessionId, 'ses_1');
  assert.equal(jobArgs.jobId, 'job_1');
  assert.equal(jobArgs.offset, 8);
  assert.equal(jobArgs.limit, 32);
  assert.equal(jobArgs.token, 't');

  const inputArgs = parseCliArgs(['job-input', '--session-id', 'ses_1', '--job-id', 'job_1', '--data', 'yes\n']);
  assert.equal(inputArgs.command, 'job-input');
  assert.equal(inputArgs.data, 'yes\n');
});

test('RuyiWebIdeClient.subscribe parses CRLF SSE frames and flushes trailing frame on EOF', async () => {
  const payload =
    'id: 0\r\nevent: session.event\r\ndata: {"seq":0,"time":1,"type":"turn/start","data":{"turn":1}}\r\n\r\n' +
    'id: 1\r\nevent: session.event\r\ndata: {"seq":1,"time":2,"type":"turn/end","data":{"turn":1,"reason":"completed"}}';
  const mockFetch = (async () =>
    new Response(payload, { status: 200, headers: { 'content-type': 'text/event-stream' } })) as typeof fetch;
  const client = new RuyiWebIdeClient('http://127.0.0.1:0', { fetchImpl: mockFetch });
  const seqs: number[] = [];
  const res = await client.subscribe('ses_crlf', (ev) => { seqs.push(ev.seq); });
  assert.deepEqual(seqs, [0, 1]);
  assert.equal(res.lastSeq, 1);
});
