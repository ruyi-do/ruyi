import assert from 'node:assert/strict';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import type { LlmCallConfig } from '../../protocol/src/core.ts';
import {
  ProviderRegistry,
  parseModelRef,
  resolveEnvPlaceholder,
} from '../src/provider/registry.ts';
import { EventStore } from '../src/session/event-store.ts';
import { HostHttpServer } from '../src/server/http-api.ts';

function sseResponse(text: string): Response {
  const payload =
    `data: ${JSON.stringify({ id: 'c1', model: 'm1', choices: [{ index: 0, delta: { role: 'assistant', content: text } }] })}\n\n` +
    `data: ${JSON.stringify({ id: 'c1', model: 'm1', choices: [{ index: 0, delta: {}, finish_reason: 'stop' }], usage: { prompt_tokens: 10, completion_tokens: 2, total_tokens: 12 } })}\n\n` +
    'data: [DONE]\n\n';
  return new Response(payload, { status: 200, headers: { 'content-type': 'text/event-stream' } });
}

function callConfig(model: string, thinkingMode: 'on' | 'off' | 'auto' = 'on'): LlmCallConfig {
  return {
    provider: 'deepseek',
    model,
    thinkingMode,
  };
}

test('parseModelRef and resolveEnvPlaceholder handle scoped and OpenRouter IDs', () => {
  assert.deepEqual(parseModelRef('deepseek/deepseek-flash'), {
    providerId: 'deepseek',
    modelId: 'deepseek-flash',
  });
  assert.deepEqual(parseModelRef('openrouter/anthropic/claude-sonnet-4'), {
    providerId: 'openrouter',
    modelId: 'anthropic/claude-sonnet-4',
  });
  assert.deepEqual(parseModelRef('deepseek-chat', 'deepseek'), {
    providerId: 'deepseek',
    modelId: 'deepseek-chat',
  });
  assert.equal(resolveEnvPlaceholder('Bearer {env:MY_TOK}', { MY_TOK: 'abc' }), 'Bearer abc');
  assert.equal(resolveEnvPlaceholder('x-{env:MISSING}', {}), 'x-');
});

test('ProviderRegistry merges builtins, auth.json, env, and custom config without leaking secrets', () => {
  const dir = mkdtempSync(join(tmpdir(), 'ruyi-prov-'));
  const authPath = join(dir, 'auth.json');
  const cfgPath = join(dir, 'ruyi.json');
  try {
    writeFileSync(
      authPath,
      JSON.stringify({
        moonshot: { key: 'sk-auth-moonshot' },
        openai: 'sk-auth-openai',
      }),
      'utf8',
    );
    writeFileSync(
      cfgPath,
      JSON.stringify({
        model: 'custom-gw/coder-v1',
        providers: {
          siliconflow: { enabled: false },
          'custom-gw': {
            name: 'Custom Gateway',
            baseUrl: 'https://gw.example.com/v1/',
            env: ['GW_KEY'],
            headers: { 'x-team': '{env:TEAM_ID}' },
            models: {
              'coder-v1': {
                name: 'Coder V1',
                contextLimit: 64_000,
                outputLimit: 8_192,
                reasoning: true,
              },
            },
          },
        },
      }),
      'utf8',
    );

    const registry = new ProviderRegistry({
      env: { DEEPSEEK_API_KEY: 'sk-env-secret', GW_KEY: 'sk-gw-secret', TEAM_ID: 'core' },
      authFilePath: authPath,
      configPaths: [cfgPath],
    });

    assert.equal(registry.getDefaultModel(), 'custom-gw/coder-v1');
    const providers = registry.listProviders();
    const serialized = JSON.stringify(providers);
    assert.equal(serialized.includes('sk-env-secret'), false, 'must never leak env secret');
    assert.equal(serialized.includes('sk-auth-moonshot'), false, 'must never leak auth.json secret');
    assert.equal(serialized.includes('sk-gw-secret'), false, 'must never leak custom key');

    const byId = new Map(providers.map((p) => [p.id, p]));
    assert.equal(byId.get('siliconflow'), undefined, 'disabled provider must be omitted');
    assert.equal(byId.get('deepseek')?.authSource, 'env');
    assert.equal(byId.get('moonshot')?.authSource, 'auth-file');
    assert.equal(byId.get('openai')?.authSource, 'auth-file');
    assert.equal(byId.get('ollama')?.authSource, 'optional');
    assert.equal(byId.get('ollama')?.configured, true);
    assert.equal(byId.get('custom-gw')?.baseUrl, 'https://gw.example.com/v1');

    const customModels = registry.listModels('custom-gw');
    assert.equal(customModels.length, 1);
    assert.equal(customModels[0]?.id, 'custom-gw/coder-v1');
    assert.equal(customModels[0]?.reasoning, true);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test('ProviderRegistry.createRoutingAdapter adapts DeepSeek, OpenAI-compatible, and local Ollama requests', async () => {
  const captured: Array<{ url: string; headers: Record<string, string>; body: Record<string, unknown> }> = [];
  const mockFetch = (async (input: string | URL | Request, init?: RequestInit) => {
    captured.push({
      url: String(input),
      headers: (init?.headers ?? {}) as Record<string, string>,
      body: JSON.parse(String(init?.body ?? '{}')) as Record<string, unknown>,
    });
    return sseResponse('ok');
  }) as typeof fetch;

  const registry = new ProviderRegistry({
    env: { DEEPSEEK_API_KEY: 'sk-ds', OPENROUTER_API_KEY: 'sk-or' },
    authFilePath: '/nonexistent/auth.json',
    configPaths: [],
    fetchImpl: mockFetch,
  });
  registry.applyConfig({
    providers: {
      openrouter: {
        headers: { 'x-title': 'ruyi-test' },
      },
    },
  });
  const router = registry.createRoutingAdapter();

  for await (const _ of router.stream({ config: callConfig('deepseek/deepseek-flash', 'on'), messages: [] })) {
    // consume stream
  }
  for await (const _ of router.stream({ config: callConfig('openrouter/anthropic/claude-sonnet-4', 'on'), messages: [] })) {
    // consume stream
  }
  for await (const _ of router.stream({ config: callConfig('ollama/qwen3-coder', 'on'), messages: [] })) {
    // consume stream
  }

  assert.equal(captured.length, 3);
  assert.equal(captured[0]!.url, 'https://api.deepseek.com/chat/completions');
  assert.equal(captured[0]!.body['model'], 'deepseek-flash');
  assert.deepEqual(captured[0]!.body['thinking'], { type: 'enabled' });
  assert.equal(captured[0]!.headers['authorization'], 'Bearer sk-ds');

  assert.equal(captured[1]!.url, 'https://openrouter.ai/api/v1/chat/completions');
  assert.equal(captured[1]!.body['model'], 'anthropic/claude-sonnet-4');
  assert.equal(captured[1]!.body['thinking'], undefined, 'non-deepseek provider must omit deepseek thinking object');
  assert.equal(captured[1]!.headers['x-title'], 'ruyi-test');
  assert.equal(captured[1]!.headers['authorization'], 'Bearer sk-or');

  assert.equal(captured[2]!.url, 'http://127.0.0.1:11434/v1/chat/completions');
  assert.equal(captured[2]!.body['model'], 'qwen3-coder');
  assert.equal(captured[2]!.headers['authorization'], undefined, 'authOptional local provider omits empty Bearer');
});

test('ProviderRegistry.fetchModels and HTTP /providers + /models work cleanly', async () => {
  const mockFetch = (async () =>
    new Response(JSON.stringify({ data: [{ id: 'qwen3-coder' }, { id: 'llama3.3' }] }), {
      status: 200,
      headers: { 'content-type': 'application/json' },
    })) as typeof fetch;

  const registry = new ProviderRegistry({
    env: { DEEPSEEK_API_KEY: 'sk-http-secret' },
    authFilePath: '/nonexistent/auth.json',
    configPaths: [],
    fetchImpl: mockFetch,
  });

  const liveModels = await registry.fetchModels('ollama');
  assert.deepEqual(liveModels.map((m) => m.id), ['ollama/qwen3-coder', 'ollama/llama3.3']);

  const store = new EventStore(':memory:');
  const http = new HostHttpServer({ store, defaultWorkspaceRoots: ['/tmp'], providerRegistry: registry });
  const { url } = await http.start(0);
  try {
    const provRes = await fetch(`${url}/providers`);
    assert.equal(provRes.status, 200);
    const provText = await provRes.text();
    assert.equal(provText.includes('sk-http-secret'), false);
    const provData = JSON.parse(provText) as { defaultModel: string; providers: Array<{ id: string; configured: boolean }> };
    assert.equal(provData.defaultModel, 'deepseek/deepseek-flash');
    assert.equal(provData.providers.find((p) => p.id === 'deepseek')?.configured, true);

    const modRes = await fetch(`${url}/models?provider=deepseek`);
    assert.equal(modRes.status, 200);
    const modData = (await modRes.json()) as { models: Array<{ id: string }> };
    assert.ok(modData.models.some((m) => m.id === 'deepseek/deepseek-flash'));
    assert.ok(modData.models.every((m) => m.id.startsWith('deepseek/')));

    const spec = (await (await fetch(`${url}/openapi.json`)).json()) as { paths: Record<string, unknown> };
    assert.ok('/providers' in spec.paths);
    assert.ok('/models' in spec.paths);
  } finally {
    await http.close();
    store.close();
  }
});
