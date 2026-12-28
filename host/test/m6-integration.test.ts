import assert from 'node:assert/strict';
import test from 'node:test';
import type { SessionId } from '../../protocol/src/core.ts';
import { EventStore } from '../src/session/event-store.ts';
import { HostHttpServer } from '../src/server/http-api.ts';
import { ExtensionRegistry } from '../src/extensions/registry.ts';
import { McpClientManager } from '../src/mcp/client.ts';
import { RuyiWebIdeClient } from '../../clients/web-ide/client.ts';
import {
  buildUpdateCommand,
  compareSemver,
  formatHelp,
  getPackageVersion,
  parseCliArgs,
  resolveTuiCommand,
  runHeadless,
  runUpdate,
} from '../../clients/cli/ruyi.ts';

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

test('CLI supports --help, --version, aliases, --flag=value, per-command help, and TUI binary resolution', () => {
  assert.equal(parseCliArgs([]).help, true);
  assert.equal(parseCliArgs(['-h']).help, true);
  assert.equal(parseCliArgs(['--help']).help, true);
  assert.equal(parseCliArgs(['tui', '--help']).help, true);
  assert.equal(parseCliArgs(['tui', '--help']).command, 'tui');
  assert.equal(parseCliArgs(['help', 'tui']).subcommand, 'tui');
  assert.equal(parseCliArgs(['-v']).version, true);
  assert.equal(parseCliArgs(['--version']).version, true);
  assert.equal(parseCliArgs(['version']).version, true);
  assert.match(getPackageVersion(), /^\d+\.\d+\.\d+/);

  const runArgs = parseCliArgs(['run', 'fix', 'bug', '--url=http://127.0.0.1:9999', '--mode=plan', '--session=ses_x']);
  assert.equal(runArgs.command, 'run');
  assert.equal(runArgs.task, 'fix bug');
  assert.equal(runArgs.url, 'http://127.0.0.1:9999');
  assert.equal(runArgs.permissionMode, 'plan');
  assert.equal(runArgs.sessionId, 'ses_x');

  assert.equal(parseCliArgs(['export', '--session-id=ses_1']).format, 'jsonl');
  assert.equal(parseCliArgs(['metrics', '--session-id=ses_1']).format, 'json');

  const fullHelp = formatHelp(undefined, '0.1.0');
  assert.match(fullHelp, /\btui\b/);
  assert.match(fullHelp, /\brun, headless\b/);
  assert.match(fullHelp, /\bhealth, status\b/);
  assert.match(fullHelp, /\bexport\b/);
  assert.match(fullHelp, /--version/);
  assert.match(fullHelp, /RUYI_TUI_BIN/);
  assert.match(formatHelp('tui', '0.1.0'), /\/answer/);
  assert.match(formatHelp('run', '0.1.0'), /ruyi run/);

  const tuiArgs = parseCliArgs(['tui', '--url', 'http://127.0.0.1:9000', '--token', 'tok', '--session-id', 'ses_9', '--mode', 'plan']);
  const spec = resolveTuiCommand(tuiArgs, { RUYI_TUI_BIN: process.execPath });
  assert.ok(spec);
  assert.equal(spec.source, 'env');
  assert.equal(spec.command, process.execPath);
  assert.deepEqual(spec.args, ['-url', 'http://127.0.0.1:9000', '-token', 'tok', '-session', 'ses_9', '-mode', 'plan']);
});

test('CLI update/upgrade compares semver, detects managers, checks only, and runs installer', async () => {
  assert.equal(compareSemver('0.1.0', '0.1.0'), 0);
  assert.equal(compareSemver('0.1.0', '0.1.1'), -1);
  assert.equal(compareSemver('0.10.0', '0.2.0'), 1);
  assert.equal(compareSemver('0.1.0-alpha.1', '0.1.0'), -1);
  assert.equal(compareSemver('0.1.0-alpha.2', '0.1.0-alpha.10'), -1);

  assert.deepEqual(buildUpdateCommand('npm', '@ruyido/ruyi', '0.2.0'), {
    command: 'npm',
    args: ['install', '-g', '@ruyido/ruyi@0.2.0'],
  });
  assert.deepEqual(buildUpdateCommand('pnpm', '@ruyido/ruyi', '0.2.0'), {
    command: 'pnpm',
    args: ['add', '-g', '@ruyido/ruyi@0.2.0'],
  });
  assert.deepEqual(buildUpdateCommand('bun', '@ruyido/ruyi', '0.2.0'), {
    command: 'bun',
    args: ['add', '-g', '@ruyido/ruyi@0.2.0'],
  });

  const updArgs = parseCliArgs(['upgrade', '--check', '--tag=next', '--json']);
  assert.equal(updArgs.command, 'upgrade');
  assert.equal(updArgs.check, true);
  assert.equal(updArgs.tag, 'next');
  assert.equal(updArgs.json, true);
  assert.match(formatHelp('update', '0.1.0'), /ruyi update/);
  assert.match(formatHelp(undefined, '0.1.0'), /update, upgrade/);

  // Up to date -> exits 0 without calling installer.
  const out1: string[] = [];
  let installed = false;
  const code1 = await runUpdate(parseCliArgs(['update', '--json']), {
    packageInfo: { name: '@ruyido/ruyi', version: '0.1.0' },
    installMethod: 'npm',
    fetchImpl: (async () => new Response(JSON.stringify({ version: '0.1.0' }), { status: 200 })) as typeof fetch,
    stdout: (s) => out1.push(s),
    stderr: () => undefined,
    runInstall: async () => { installed = true; return 0; },
  });
  assert.equal(code1, 0);
  assert.equal(installed, false);
  assert.equal(JSON.parse(out1.join('')).updateAvailable, false);

  // --check with newer version -> reports update, does not install.
  const out2: string[] = [];
  const code2 = await runUpdate(parseCliArgs(['update', '--check', '--json']), {
    packageInfo: { name: '@ruyido/ruyi', version: '0.1.0' },
    installMethod: 'pnpm',
    fetchImpl: (async () => new Response(JSON.stringify({ version: '0.2.0' }), { status: 200 })) as typeof fetch,
    stdout: (s) => out2.push(s),
    stderr: () => undefined,
    runInstall: async () => { installed = true; return 0; },
  });
  assert.equal(code2, 0);
  assert.equal(installed, false);
  const checkPayload = JSON.parse(out2.join('')) as { updateAvailable: boolean; command: string };
  assert.equal(checkPayload.updateAvailable, true);
  assert.equal(checkPayload.command, 'pnpm add -g @ruyido/ruyi@0.2.0');

  // Install flow invokes detected manager with exact package@version.
  let gotCmd = '';
  let gotArgs: string[] = [];
  const out3: string[] = [];
  const code3 = await runUpdate(parseCliArgs(['update']), {
    packageInfo: { name: '@ruyido/ruyi', version: '0.1.0' },
    installMethod: 'npm',
    fetchImpl: (async () => new Response(JSON.stringify({ version: '0.2.0' }), { status: 200 })) as typeof fetch,
    stdout: (s) => out3.push(s),
    stderr: () => undefined,
    runInstall: async (cmd, args) => { gotCmd = cmd; gotArgs = args; return 0; },
  });
  assert.equal(code3, 0);
  assert.equal(gotCmd, 'npm');
  assert.deepEqual(gotArgs, ['install', '-g', '@ruyido/ruyi@0.2.0']);
  assert.match(out3.join(''), /updated @ruyido\/ruyi to 0\.2\.0/);

  // Source checkout refuses global install.
  const err4: string[] = [];
  const code4 = await runUpdate(parseCliArgs(['update']), {
    packageInfo: { name: '@ruyido/ruyi', version: '0.1.0' },
    installMethod: 'source',
    fetchImpl: (async () => new Response(JSON.stringify({ version: '0.2.0' }), { status: 200 })) as typeof fetch,
    stdout: () => undefined,
    stderr: (s) => err4.push(s),
    runInstall: async () => { installed = true; return 0; },
  });
  assert.equal(code4, 1);
  assert.equal(installed, false);
  assert.match(err4.join(''), /git pull/);
});
