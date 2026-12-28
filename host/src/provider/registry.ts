import { existsSync, readFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';
import type { StreamChunk } from '../../../protocol/src/core.ts';
import { DeepSeekAdapter, LlmRequestError } from '../adapter/deepseek/adapter.ts';
import type { ChatAdapter, DeepSeekCallRequest, ThinkingFormat } from '../adapter/deepseek/adapter.ts';

export type ProviderAuthSource = 'env' | 'auth-file' | 'config' | 'optional' | 'none';

export interface ModelPricing {
  inputPerMillion: number;
  outputPerMillion: number;
  cacheReadPerMillion?: number;
}

export interface ModelDefinition {
  id: string;
  name: string;
  contextLimit: number;
  outputLimit: number;
  reasoning?: boolean;
  toolCall?: boolean;
  pricing?: ModelPricing;
}

export interface ProviderDefinition {
  id: string;
  name: string;
  baseUrl: string;
  /** Environment variables checked in order for API key authentication. */
  env: string[];
  /** Optional static or `{env:VAR}` key from user/project config. */
  apiKey?: string;
  /** Extra HTTP headers (supports `{env:VAR}` interpolation). */
  headers?: Record<string, string>;
  /** Local servers (e.g. Ollama/vLLM) do not require an API key. */
  authOptional?: boolean;
  /** Protocol format for thinking/reasoning controls. */
  thinkingFormat: ThinkingFormat;
  enabled?: boolean;
  models: Record<string, ModelDefinition>;
  source?: 'builtin' | 'custom';
}

export interface ProviderConfigFile {
  /** Default model in `provider/model` format (e.g. `deepseek/deepseek-flash`). */
  model?: string;
  providers?: Record<
    string,
    Partial<Omit<ProviderDefinition, 'id' | 'models' | 'source'>> & {
      models?: Record<string, Partial<ModelDefinition> & { name?: string }>;
    }
  >;
}

export interface ProviderSummary {
  id: string;
  name: string;
  baseUrl: string;
  env: string[];
  configured: boolean;
  authSource: ProviderAuthSource;
  authOptional: boolean;
  thinkingFormat: ThinkingFormat;
  modelCount: number;
  source: 'builtin' | 'custom';
}

export interface ModelSummary {
  /** Canonical OpenCode-style ID: `<providerId>/<modelId>`. */
  id: string;
  providerId: string;
  modelId: string;
  name: string;
  configured: boolean;
  contextLimit: number;
  outputLimit: number;
  reasoning: boolean;
  toolCall: boolean;
  pricing?: ModelPricing;
}

export interface ParsedModelRef {
  providerId: string;
  modelId: string;
}

export const DEFAULT_MODEL_REF = 'deepseek/deepseek-flash';

export const BUILTIN_PROVIDERS: Readonly<Record<string, ProviderDefinition>> = {
  deepseek: {
    id: 'deepseek',
    name: 'DeepSeek',
    baseUrl: 'https://api.deepseek.com',
    env: ['DEEPSEEK_API_KEY'],
    thinkingFormat: 'deepseek-object',
    source: 'builtin',
    models: {
      'deepseek-flash': {
        id: 'deepseek-flash',
        name: 'DeepSeek Flash',
        contextLimit: 128_000,
        outputLimit: 16_384,
        reasoning: true,
        toolCall: true,
        pricing: { inputPerMillion: 0.27, outputPerMillion: 1.1, cacheReadPerMillion: 0.07 },
      },
      'deepseek-chat': {
        id: 'deepseek-chat',
        name: 'DeepSeek Chat',
        contextLimit: 128_000,
        outputLimit: 8_192,
        reasoning: false,
        toolCall: true,
        pricing: { inputPerMillion: 0.27, outputPerMillion: 1.1, cacheReadPerMillion: 0.07 },
      },
      'deepseek-v4-pro': {
        id: 'deepseek-v4-pro',
        name: 'DeepSeek V4 Pro',
        contextLimit: 128_000,
        outputLimit: 16_384,
        reasoning: true,
        toolCall: true,
        pricing: { inputPerMillion: 0.55, outputPerMillion: 2.19, cacheReadPerMillion: 0.14 },
      },
    },
  },
  openai: {
    id: 'openai',
    name: 'OpenAI',
    baseUrl: 'https://api.openai.com/v1',
    env: ['OPENAI_API_KEY'],
    thinkingFormat: 'none',
    source: 'builtin',
    models: {
      'gpt-4.1': {
        id: 'gpt-4.1',
        name: 'GPT-4.1',
        contextLimit: 1_047_576,
        outputLimit: 32_768,
        reasoning: false,
        toolCall: true,
      },
      'gpt-4.1-mini': {
        id: 'gpt-4.1-mini',
        name: 'GPT-4.1 Mini',
        contextLimit: 1_047_576,
        outputLimit: 32_768,
        reasoning: false,
        toolCall: true,
      },
      'o3-mini': {
        id: 'o3-mini',
        name: 'o3-mini',
        contextLimit: 200_000,
        outputLimit: 100_000,
        reasoning: true,
        toolCall: true,
      },
    },
  },
  openrouter: {
    id: 'openrouter',
    name: 'OpenRouter',
    baseUrl: 'https://openrouter.ai/api/v1',
    env: ['OPENROUTER_API_KEY'],
    thinkingFormat: 'none',
    source: 'builtin',
    models: {
      'anthropic/claude-sonnet-4': {
        id: 'anthropic/claude-sonnet-4',
        name: 'Claude Sonnet 4 (OpenRouter)',
        contextLimit: 200_000,
        outputLimit: 16_384,
        reasoning: true,
        toolCall: true,
      },
      'deepseek/deepseek-chat': {
        id: 'deepseek/deepseek-chat',
        name: 'DeepSeek Chat (OpenRouter)',
        contextLimit: 128_000,
        outputLimit: 8_192,
        reasoning: false,
        toolCall: true,
      },
    },
  },
  moonshot: {
    id: 'moonshot',
    name: 'Moonshot (Kimi)',
    baseUrl: 'https://api.moonshot.cn/v1',
    env: ['MOONSHOT_API_KEY'],
    thinkingFormat: 'none',
    source: 'builtin',
    models: {
      'kimi-k2-0905-preview': {
        id: 'kimi-k2-0905-preview',
        name: 'Kimi K2',
        contextLimit: 256_000,
        outputLimit: 16_384,
        reasoning: false,
        toolCall: true,
      },
    },
  },
  dashscope: {
    id: 'dashscope',
    name: 'Alibaba DashScope (Qwen)',
    baseUrl: 'https://dashscope.aliyuncs.com/compatible-mode/v1',
    env: ['DASHSCOPE_API_KEY'],
    thinkingFormat: 'none',
    source: 'builtin',
    models: {
      'qwen3-coder-plus': {
        id: 'qwen3-coder-plus',
        name: 'Qwen3 Coder Plus',
        contextLimit: 262_144,
        outputLimit: 65_536,
        reasoning: false,
        toolCall: true,
      },
    },
  },
  zhipu: {
    id: 'zhipu',
    name: 'Zhipu AI (GLM)',
    baseUrl: 'https://open.bigmodel.cn/api/paas/v4',
    env: ['ZHIPU_API_KEY'],
    thinkingFormat: 'none',
    source: 'builtin',
    models: {
      'glm-4.5': {
        id: 'glm-4.5',
        name: 'GLM-4.5',
        contextLimit: 128_000,
        outputLimit: 16_384,
        reasoning: true,
        toolCall: true,
      },
    },
  },
  siliconflow: {
    id: 'siliconflow',
    name: 'SiliconFlow',
    baseUrl: 'https://api.siliconflow.cn/v1',
    env: ['SILICONFLOW_API_KEY'],
    thinkingFormat: 'none',
    source: 'builtin',
    models: {},
  },
  ollama: {
    id: 'ollama',
    name: 'Ollama (Local)',
    baseUrl: 'http://127.0.0.1:11434/v1',
    env: ['OLLAMA_API_KEY'],
    authOptional: true,
    thinkingFormat: 'none',
    source: 'builtin',
    models: {
      'qwen3-coder': {
        id: 'qwen3-coder',
        name: 'Qwen3 Coder (Local)',
        contextLimit: 128_000,
        outputLimit: 16_384,
        reasoning: false,
        toolCall: true,
      },
    },
  },
};

const ENV_PLACEHOLDER = /\{env:([A-Za-z_][A-Za-z0-9_]*)\}/g;

/** Resolve `{env:VAR}` placeholders inside config strings (OpenCode convention). */
export function resolveEnvPlaceholder(value: string, env: NodeJS.ProcessEnv = process.env): string {
  return value.replace(ENV_PLACEHOLDER, (_match, varName: string) => env[varName] ?? '');
}

/** Parse an OpenCode-style `provider/model` reference (supports slashes inside modelId, e.g. OpenRouter). */
export function parseModelRef(raw: string, defaultProviderId = 'deepseek'): ParsedModelRef {
  const trimmed = raw.trim();
  const slash = trimmed.indexOf('/');
  if (slash <= 0 || slash === trimmed.length - 1) {
    return { providerId: defaultProviderId, modelId: trimmed };
  }
  return {
    providerId: trimmed.slice(0, slash),
    modelId: trimmed.slice(slash + 1),
  };
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

/** Load and parse a JSON provider config file (`ruyi.json` / `~/.config/ruyi/providers.json`). */
export function loadProviderConfigFile(filePath: string): ProviderConfigFile | undefined {
  if (!existsSync(filePath)) return undefined;
  const parsed: unknown = JSON.parse(readFileSync(filePath, 'utf8'));
  if (!isRecord(parsed)) {
    throw new Error(`provider config must be a JSON object: ${filePath}`);
  }
  return parsed as ProviderConfigFile;
}

function loadAuthFile(filePath: string): Record<string, string> {
  if (!existsSync(filePath)) return {};
  try {
    const parsed: unknown = JSON.parse(readFileSync(filePath, 'utf8'));
    if (!isRecord(parsed)) return {};
    const out: Record<string, string> = {};
    for (const [providerId, entry] of Object.entries(parsed)) {
      if (typeof entry === 'string' && entry.trim().length > 0) {
        out[providerId] = entry.trim();
      } else if (isRecord(entry) && typeof entry['key'] === 'string' && entry['key'].trim().length > 0) {
        out[providerId] = entry['key'].trim();
      }
    }
    return out;
  } catch {
    return {};
  }
}

export interface ProviderRegistryOptions {
  env?: NodeJS.ProcessEnv;
  authFilePath?: string;
  configPaths?: string[];
  defaultModel?: string;
  includeBuiltins?: boolean;
  fetchImpl?: typeof fetch;
}

/**
 * OpenCode-style multi-provider registry backed by our unified OpenAI-compatible
 * streaming adapter (`DeepSeekAdapter`). Supports built-in providers, custom
 * config files (`ruyi.json`), `{env:VAR}` interpolation, `auth.json` credentials,
 * secret-free discovery, and dynamic `provider/model` routing.
 */
export class ProviderRegistry {
  private readonly env: NodeJS.ProcessEnv;
  private readonly authKeys: Record<string, string>;
  private readonly providers = new Map<string, ProviderDefinition>();
  private readonly fetchImpl: typeof fetch;
  private defaultModelRef: string;

  constructor(options: ProviderRegistryOptions = {}) {
    this.env = options.env ?? process.env;
    this.fetchImpl = options.fetchImpl ?? fetch;
    const authPath = options.authFilePath ?? join(homedir(), '.local', 'share', 'ruyi', 'auth.json');
    this.authKeys = loadAuthFile(authPath);
    this.defaultModelRef = options.defaultModel ?? this.env['RUYI_MODEL'] ?? DEFAULT_MODEL_REF;

    if (options.includeBuiltins !== false) {
      for (const def of Object.values(BUILTIN_PROVIDERS)) {
        this.providers.set(def.id, {
          ...def,
          env: [...def.env],
          models: { ...def.models },
        });
      }
    }

    const configPaths = options.configPaths ?? [
      join(homedir(), '.config', 'ruyi', 'providers.json'),
      join(process.cwd(), 'ruyi.json'),
    ];
    for (const filePath of configPaths) {
      const cfg = loadProviderConfigFile(filePath);
      if (cfg !== undefined) this.applyConfig(cfg);
    }
  }

  applyConfig(cfg: ProviderConfigFile): void {
    if (typeof cfg.model === 'string' && cfg.model.trim().length > 0) {
      this.defaultModelRef = cfg.model.trim();
    }
    if (!cfg.providers) return;
    for (const [id, patch] of Object.entries(cfg.providers)) {
      if (!isRecord(patch)) continue;
      const existing = this.providers.get(id);
      const mergedModels: Record<string, ModelDefinition> = { ...(existing?.models ?? {}) };
      if (patch.models) {
        for (const [modelId, modelPatch] of Object.entries(patch.models)) {
          const prev = mergedModels[modelId];
          mergedModels[modelId] = {
            id: modelId,
            name: modelPatch.name ?? prev?.name ?? modelId,
            contextLimit: modelPatch.contextLimit ?? prev?.contextLimit ?? 128_000,
            outputLimit: modelPatch.outputLimit ?? prev?.outputLimit ?? 8_192,
            ...(modelPatch.reasoning !== undefined ? { reasoning: modelPatch.reasoning } : prev?.reasoning !== undefined ? { reasoning: prev.reasoning } : {}),
            ...(modelPatch.toolCall !== undefined ? { toolCall: modelPatch.toolCall } : prev?.toolCall !== undefined ? { toolCall: prev.toolCall } : {}),
            ...(modelPatch.pricing !== undefined ? { pricing: modelPatch.pricing } : prev?.pricing !== undefined ? { pricing: prev.pricing } : {}),
          };
        }
      }
      const next: ProviderDefinition = {
        id,
        name: patch.name ?? existing?.name ?? id,
        baseUrl: (patch.baseUrl ?? existing?.baseUrl ?? '').replace(/\/+$/, ''),
        env: patch.env ? [...patch.env] : existing?.env ? [...existing.env] : [],
        thinkingFormat: patch.thinkingFormat ?? existing?.thinkingFormat ?? 'none',
        enabled: patch.enabled ?? existing?.enabled ?? true,
        authOptional: patch.authOptional ?? existing?.authOptional ?? false,
        source: existing?.source ?? 'custom',
        models: mergedModels,
        ...(patch.apiKey !== undefined ? { apiKey: patch.apiKey } : existing?.apiKey !== undefined ? { apiKey: existing.apiKey } : {}),
        ...(patch.headers !== undefined || existing?.headers !== undefined
          ? { headers: { ...(existing?.headers ?? {}), ...(patch.headers ?? {}) } }
          : {}),
      };
      this.providers.set(id, next);
    }
  }

  getDefaultModel(): string {
    return this.defaultModelRef;
  }

  getProvider(providerId: string): ProviderDefinition | undefined {
    return this.providers.get(providerId);
  }

  /** Resolve credential metadata without ever exposing the raw secret value. */
  resolveAuth(providerId: string): { key: string; source: ProviderAuthSource; configured: boolean } {
    const def = this.providers.get(providerId);
    if (def === undefined) return { key: '', source: 'none', configured: false };
    for (const varName of def.env) {
      const value = this.env[varName];
      if (typeof value === 'string' && value.trim().length > 0) {
        return { key: value.trim(), source: 'env', configured: true };
      }
    }
    const authFileKey = this.authKeys[providerId];
    if (typeof authFileKey === 'string' && authFileKey.length > 0) {
      return { key: authFileKey, source: 'auth-file', configured: true };
    }
    if (def.apiKey !== undefined && def.apiKey.length > 0) {
      const resolved = resolveEnvPlaceholder(def.apiKey, this.env).trim();
      if (resolved.length > 0) {
        return { key: resolved, source: 'config', configured: true };
      }
    }
    if (def.authOptional === true) {
      return { key: '', source: 'optional', configured: true };
    }
    return { key: '', source: 'none', configured: false };
  }

  listProviders(): ProviderSummary[] {
    return [...this.providers.values()]
      .filter((def) => def.enabled !== false && def.baseUrl.length > 0)
      .sort((a, b) => (a.id < b.id ? -1 : a.id > b.id ? 1 : 0))
      .map((def) => {
        const auth = this.resolveAuth(def.id);
        return {
          id: def.id,
          name: def.name,
          baseUrl: def.baseUrl,
          env: [...def.env],
          configured: auth.configured,
          authSource: auth.source,
          authOptional: def.authOptional === true,
          thinkingFormat: def.thinkingFormat,
          modelCount: Object.keys(def.models).length,
          source: def.source ?? 'custom',
        };
      });
  }

  listModels(providerId?: string): ModelSummary[] {
    const out: ModelSummary[] = [];
    for (const def of this.providers.values()) {
      if (def.enabled === false || def.baseUrl.length === 0) continue;
      if (providerId !== undefined && def.id !== providerId) continue;
      const auth = this.resolveAuth(def.id);
      for (const model of Object.values(def.models)) {
        out.push({
          id: `${def.id}/${model.id}`,
          providerId: def.id,
          modelId: model.id,
          name: model.name,
          configured: auth.configured,
          contextLimit: model.contextLimit,
          outputLimit: model.outputLimit,
          reasoning: model.reasoning === true,
          toolCall: model.toolCall !== false,
          ...(model.pricing !== undefined ? { pricing: model.pricing } : {}),
        });
      }
    }
    return out.sort((a, b) => (a.id < b.id ? -1 : a.id > b.id ? 1 : 0));
  }

  /** Optionally discover live models via `GET <baseUrl>/models` (e.g. Ollama / gateways). */
  async fetchModels(providerId: string, timeoutMs = 8_000): Promise<ModelSummary[]> {
    const def = this.providers.get(providerId);
    if (def === undefined || def.baseUrl.length === 0) {
      throw new Error(`unknown provider: ${providerId}`);
    }
    const auth = this.resolveAuth(providerId);
    const headers: Record<string, string> = {};
    if (auth.key.length > 0) headers['authorization'] = `Bearer ${auth.key}`;
    if (def.headers) {
      for (const [k, v] of Object.entries(def.headers)) {
        const resolved = resolveEnvPlaceholder(v, this.env);
        if (resolved.length > 0) headers[k] = resolved;
      }
    }
    const res = await this.fetchImpl(`${def.baseUrl}/models`, {
      headers,
      signal: AbortSignal.timeout(timeoutMs),
    });
    if (!res.ok) {
      throw new Error(`failed to list models for ${providerId}: HTTP ${res.status}`);
    }
    const payload = (await res.json()) as { data?: Array<{ id?: unknown }> };
    const entries = Array.isArray(payload.data) ? payload.data : [];
    const results: ModelSummary[] = [];
    for (const item of entries) {
      if (typeof item.id !== 'string' || item.id.length === 0) continue;
      const existing = def.models[item.id];
      results.push({
        id: `${def.id}/${item.id}`,
        providerId: def.id,
        modelId: item.id,
        name: existing?.name ?? item.id,
        configured: auth.configured,
        contextLimit: existing?.contextLimit ?? 128_000,
        outputLimit: existing?.outputLimit ?? 8_192,
        reasoning: existing?.reasoning === true,
        toolCall: existing?.toolCall !== false,
        ...(existing?.pricing !== undefined ? { pricing: existing.pricing } : {}),
      });
    }
    return results;
  }

  /** Create a streaming ChatAdapter bound to the resolved provider (and stripped modelId). */
  createAdapter(modelRef?: string): DeepSeekAdapter {
    const defaultParsed = parseModelRef(this.defaultModelRef, 'deepseek');
    const parsed = parseModelRef(modelRef ?? this.defaultModelRef, defaultParsed.providerId);
    const def = this.providers.get(parsed.providerId);
    if (def === undefined || def.enabled === false || def.baseUrl.length === 0) {
      throw new LlmRequestError({
        code: 'INVALID_REQUEST',
        message: `unknown or disabled provider: ${parsed.providerId}`,
      });
    }
    const headers: Record<string, string> = {};
    if (def.headers) {
      for (const [k, v] of Object.entries(def.headers)) {
        const resolved = resolveEnvPlaceholder(v, this.env);
        if (resolved.length > 0) headers[k] = resolved;
      }
    }
    return new DeepSeekAdapter({
      providerName: def.name,
      baseUrl: def.baseUrl,
      apiKey: () => this.resolveAuth(def.id).key,
      authOptional: def.authOptional === true,
      thinkingFormat: def.thinkingFormat,
      modelOverride: parsed.modelId,
      headers,
      fetchImpl: this.fetchImpl,
    });
  }

  /** Dynamic ChatAdapter that routes each call by `call.config.model` (`provider/model`). */
  createRoutingAdapter(): ChatAdapter {
    const registry = this;
    return {
      async *stream(call: DeepSeekCallRequest): AsyncIterable<StreamChunk> {
        const adapter = registry.createAdapter(call.config.model);
        yield* adapter.stream(call);
      },
    };
  }
}
