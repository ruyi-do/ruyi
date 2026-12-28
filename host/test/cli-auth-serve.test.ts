import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync, rmSync, statSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { runAuthCommand } from '../../clients/cli/auth.ts';
import { startLocalHost } from '../../clients/cli/serve.ts';
import { parseCliArgs, formatHelp } from '../../clients/cli/ruyi.ts';

test('ruyi auth login/list/logout stores credentials 0600 and never leaks secrets', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'ruyi-auth-'));
  const authPath = join(dir, 'auth.json');
  try {
    const out1: string[] = [];
    const code1 = await runAuthCommand({
      action: 'login',
      providerId: 'openai',
      key: 'sk-super-secret-value',
      json: true,
      authFilePath: authPath,
      env: {},
      stdout: (s) => out1.push(s),
      stderr: () => undefined,
    });
    assert.equal(code1, 0);
    assert.equal(out1.join('').includes('sk-super-secret-value'), false);
    const mode = statSync(authPath).mode & 0o777;
    assert.equal(mode, 0o600);
    assert.match(readFileSync(authPath, 'utf8'), /sk-super-secret-value/);

    const out2: string[] = [];
    const code2 = await runAuthCommand({
      action: 'list',
      json: true,
      authFilePath: authPath,
      env: {},
      stdout: (s) => out2.push(s),
      stderr: () => undefined,
    });
    assert.equal(code2, 0);
    assert.equal(out2.join('').includes('sk-super-secret-value'), false);
    const listed = JSON.parse(out2.join('')) as { providers: Array<{ id: string; authSource: string; configured: boolean }> };
    const openai = listed.providers.find((p) => p.id === 'openai');
    assert.equal(openai?.configured, true);
    assert.equal(openai?.authSource, 'auth-file');

    const out3: string[] = [];
    const code3 = await runAuthCommand({
      action: 'logout',
      providerId: 'openai',
      json: true,
      authFilePath: authPath,
      env: {},
      stdout: (s) => out3.push(s),
      stderr: () => undefined,
    });
    assert.equal(code3, 0);
    assert.equal(JSON.parse(out3.join('')).removed, true);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test('startLocalHost serves /health, /providers, /models, and persists session model route', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'ruyi-serve-'));
  const authPath = join(dir, 'auth.json');
  const handle = await startLocalHost({
    host: '127.0.0.1',
    port: 0,
    dbPath: ':memory:',
    workspaceRoot: dir,
    model: 'deepseek/deepseek-flash',
    kernelBin: join(dir, 'missing-kernel'),
    env: { RUYI_AUTH_FILE: authPath, DEEPSEEK_API_KEY: 'sk-serve-secret' },
  });
  try {
    const health = (await (await fetch(`${handle.url}/health`)).json()) as { ok: boolean };
    assert.equal(health.ok, true);

    const provText = await (await fetch(`${handle.url}/providers`)).text();
    assert.equal(provText.includes('sk-serve-secret'), false);
    const prov = JSON.parse(provText) as { defaultModel: string; providers: Array<{ id: string; configured: boolean }> };
    assert.equal(prov.defaultModel, 'deepseek/deepseek-flash');
    assert.equal(prov.providers.find((p) => p.id === 'deepseek')?.configured, true);

    const created = (await (await fetch(`${handle.url}/sessions`, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ sessionId: 'ses_route' }),
    })).json()) as { sessionId: string };
    assert.equal(created.sessionId, 'ses_route');

    const switched = await fetch(`${handle.url}/sessions/ses_route/mode`, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ route: 'ollama/qwen3-coder' }),
    });
    assert.equal(switched.status, 200);

    const events = (await (await fetch(`${handle.url}/sessions/ses_route/events?after=-1`)).json()) as {
      events: Array<{ type: string; data: { key?: string; value?: string } }>;
    };
    assert.ok(events.events.some((ev) => ev.type === 'policy/set' && ev.data.key === 'route' && ev.data.value === 'ollama/qwen3-coder'));

    assert.equal(parseCliArgs(['auth', 'login', 'deepseek', '--key=sk-x']).authAction, 'login');
    assert.equal(parseCliArgs(['auth', 'login', 'deepseek', '--key=sk-x']).provider, 'deepseek');
    assert.equal(parseCliArgs(['serve', '--port=9090', '--model=openai/gpt-4.1']).port, 9090);
    assert.equal(parseCliArgs(['serve', '--port=9090', '--model=openai/gpt-4.1']).model, 'openai/gpt-4.1');
    assert.match(formatHelp('auth', '0.1.1'), /0600/);
    assert.match(formatHelp('serve', '0.1.1'), /--workspace/);
  } finally {
    await handle.close();
    rmSync(dir, { recursive: true, force: true });
  }
});
