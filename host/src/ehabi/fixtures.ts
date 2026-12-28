import { canonicalJson } from '../../../protocol/src/canonical.ts';
import type { JsonValue } from '../../../protocol/src/canonical.ts';
import type { StreamChunk } from '../../../protocol/src/core.ts';
import type { EhabiLlmCallResult } from '../../../protocol/src/ehabi.ts';

export type EffectMode = 'real' | 'dry-run' | 'replay';

export const EFFECT_MODES: readonly EffectMode[] = ['real', 'dry-run', 'replay'];

export function parseEffectMode(value: unknown): EffectMode | undefined {
  return value === 'real' || value === 'dry-run' || value === 'replay' ? value : undefined;
}

export interface LlmStreamFixture {
  requestHash: string;
  chunks: StreamChunk[];
  result: EhabiLlmCallResult;
  adapterVersion?: string;
  projectionVersion?: string;
}

export interface ReplayFixtureFile {
  version: 1;
  llm: LlmStreamFixture[];
  effects: Record<string, JsonValue>;
  clock: number[];
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

/**
 * Stable fixture key for non-LLM effects. Capability tokens and check ids are
 * execution-local, so the token is stripped before canonicalizing the params.
 */
function cleanValue(value: unknown): unknown {
  if (Array.isArray(value)) return value.map((item) => cleanValue(item));
  if (isRecord(value)) {
    const out: Record<string, unknown> = {};
    for (const key of Object.keys(value).sort()) {
      const item = value[key];
      if (item !== undefined) out[key] = cleanValue(item);
    }
    return out;
  }
  return value;
}

export function effectFixtureKey(method: string, rawParams: unknown): string {
  if (!isRecord(rawParams)) return `${method}:${canonicalJson(cleanValue(rawParams ?? null))}`;
  const copy: Record<string, unknown> = { ...rawParams };
  delete copy['token'];
  return `${method}:${canonicalJson(cleanValue(copy))}`;
}

/**
 * Host-side replay fixture store (§3.7). Real/DryRun sessions record LLM raw
 * streams keyed by requestHash, other effect results keyed by canonical
 * request params, and clock values in call order; Replay sessions consume them.
 */
export class FixtureStore {
  private readonly llm = new Map<string, LlmStreamFixture>();
  private readonly effects = new Map<string, JsonValue>();
  private readonly clock: number[] = [];

  recordLlm(fixture: LlmStreamFixture): void {
    this.llm.set(fixture.requestHash, fixture);
  }

  getLlm(requestHash: string): LlmStreamFixture | undefined {
    return this.llm.get(requestHash);
  }

  recordEffect(key: string, result: unknown): void {
    this.effects.set(key, result as JsonValue);
  }

  getEffect(key: string): JsonValue | undefined {
    return this.effects.get(key);
  }

  recordClock(nowMs: number): void {
    this.clock.push(nowMs);
  }

  clockValue(index: number): number | undefined {
    return this.clock[index];
  }

  clockLength(): number {
    return this.clock.length;
  }

  exportFile(): ReplayFixtureFile {
    const effects: Record<string, JsonValue> = {};
    for (const key of [...this.effects.keys()].sort()) {
      effects[key] = this.effects.get(key) as JsonValue;
    }
    return {
      version: 1,
      llm: [...this.llm.values()].sort((a, b) => (a.requestHash < b.requestHash ? -1 : a.requestHash > b.requestHash ? 1 : 0)),
      effects,
      clock: [...this.clock],
    };
  }

  static fromFile(data: unknown): FixtureStore {
    const store = new FixtureStore();
    if (!isRecord(data) || (data['version'] !== undefined && data['version'] !== 1)) return store;
    const forbiddenKeys = new Set(['__proto__', 'constructor', 'prototype']);
    if (Array.isArray(data['llm'])) {
      for (const item of data['llm']) {
        if (isRecord(item) && typeof item['requestHash'] === 'string' && Array.isArray(item['chunks']) && isRecord(item['result'])) {
          store.recordLlm({
            requestHash: item['requestHash'],
            chunks: item['chunks'] as StreamChunk[],
            result: item['result'] as unknown as EhabiLlmCallResult,
            ...(typeof item['adapterVersion'] === 'string' ? { adapterVersion: item['adapterVersion'] } : {}),
            ...(typeof item['projectionVersion'] === 'string' ? { projectionVersion: item['projectionVersion'] } : {}),
          });
        }
      }
    }
    if (isRecord(data['effects'])) {
      for (const [key, value] of Object.entries(data['effects'])) {
        if (forbiddenKeys.has(key)) continue;
        store.recordEffect(key, value);
      }
    }
    if (Array.isArray(data['clock'])) {
      for (const value of data['clock']) {
        if (typeof value === 'number' && Number.isFinite(value)) store.recordClock(value);
      }
    }
    return store;
  }
}
