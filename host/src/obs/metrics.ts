import { createHash } from 'node:crypto';
import type { SessionId } from '../../../protocol/src/core.ts';
import type { SessionEvent } from '../../../protocol/src/events.ts';

/** Pinned price table version (USD per 1M tokens) for cost attribution (§7.1). */
export const PRICE_TABLE_VERSION = '2026-01-deepseek-v1';

export interface ModelPriceRate {
  inputPerMillion: number;
  cacheReadPerMillion: number;
  cacheWritePerMillion: number;
  outputPerMillion: number;
  reasoningPerMillion: number;
}

export const DEFAULT_PRICE_TABLE: Readonly<Record<string, ModelPriceRate>> = {
  'deepseek-chat': {
    inputPerMillion: 0.27,
    cacheReadPerMillion: 0.07,
    cacheWritePerMillion: 0.27,
    outputPerMillion: 1.1,
    reasoningPerMillion: 1.1,
  },
  'deepseek-flash': {
    inputPerMillion: 0.27,
    cacheReadPerMillion: 0.07,
    cacheWritePerMillion: 0.27,
    outputPerMillion: 1.1,
    reasoningPerMillion: 1.1,
  },
  'deepseek-reasoner': {
    inputPerMillion: 0.55,
    cacheReadPerMillion: 0.14,
    cacheWritePerMillion: 0.55,
    outputPerMillion: 2.19,
    reasoningPerMillion: 2.19,
  },
  'deepseek-v4-pro': {
    inputPerMillion: 0.55,
    cacheReadPerMillion: 0.14,
    cacheWritePerMillion: 0.55,
    outputPerMillion: 2.19,
    reasoningPerMillion: 2.19,
  },
};

const FALLBACK_PRICE_RATE: ModelPriceRate = DEFAULT_PRICE_TABLE['deepseek-chat'] as ModelPriceRate;

export interface LatencyPercentiles {
  count: number;
  minMs: number;
  maxMs: number;
  p50Ms: number;
  p95Ms: number;
}

export interface TokenCostBreakdown {
  inputTokens: number;
  cacheReadTokens: number;
  cacheWriteTokens: number;
  outputTokens: number;
  reasoningTokens: number;
  cacheHitRate: number;
  uncachedCostUsd: number;
  cacheReadCostUsd: number;
  outputCostUsd: number;
  totalCostUsd: number;
}

export interface StepMetric {
  turn: number;
  step: number;
  startTimeMs: number;
  endTimeMs: number;
  durationMs: number;
  model: string;
  toolCalls: number;
  toolNames: string[];
  tokens: TokenCostBreakdown;
  startsSeries: boolean;
  seriesReason?: string;
}

export interface TurnMetric {
  turn: number;
  startTimeMs: number;
  endTimeMs: number;
  durationMs: number;
  endReason?: string;
  steps: number;
  toolCalls: number;
  coldStarts: number;
  tokens: TokenCostBreakdown;
}

export interface SessionMetrics {
  sessionId: SessionId;
  priceTableVersion: string;
  eventCount: number;
  latency: {
    turn: LatencyPercentiles;
    step: LatencyPercentiles;
    queueWait: LatencyPercentiles;
  };
  cache: {
    inputTokens: number;
    cacheReadTokens: number;
    cacheWriteTokens: number;
    hitRate: number;
    coldStartCount: number;
    startsSeriesByReason: Record<string, number>;
  };
  cost: {
    uncachedUsd: number;
    cacheReadUsd: number;
    outputUsd: number;
    totalUsd: number;
  };
  quality: {
    turns: number;
    steps: number;
    toolCalls: number;
    retriesOrErrors: number;
    loopTripped: number;
    approvalsAsked: number;
    approvalsRejected: number;
    approvalRejectionRate: number;
    questionsAsked: number;
    effectUnknown: number;
    effectNotApplied: number;
    effectErrors: number;
    compactions: number;
    fsObserved: number;
    snapshotsCreated: number;
    revertsCommitted: number;
    jobsStarted: number;
  };
  turns: TurnMetric[];
  steps: StepMetric[];
}

export interface ComputeMetricsOptions {
  priceTable?: Readonly<Record<string, ModelPriceRate>>;
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

function roundUsd(value: number): number {
  return Math.round(value * 1_000_000) / 1_000_000;
}

function roundRate(value: number): number {
  return Math.round(value * 10_000) / 10_000;
}

export function percentiles(samples: number[]): LatencyPercentiles {
  if (samples.length === 0) {
    return { count: 0, minMs: 0, maxMs: 0, p50Ms: 0, p95Ms: 0 };
  }
  const sorted = [...samples].sort((a, b) => a - b);
  const pick = (ratio: number): number => {
    const idx = Math.min(sorted.length - 1, Math.max(0, Math.ceil(ratio * sorted.length) - 1));
    return sorted[idx] as number;
  };
  return {
    count: sorted.length,
    minMs: sorted[0] as number,
    maxMs: sorted[sorted.length - 1] as number,
    p50Ms: pick(0.5),
    p95Ms: pick(0.95),
  };
}

function emptyTokenBreakdown(): TokenCostBreakdown {
  return {
    inputTokens: 0,
    cacheReadTokens: 0,
    cacheWriteTokens: 0,
    outputTokens: 0,
    reasoningTokens: 0,
    cacheHitRate: 0,
    uncachedCostUsd: 0,
    cacheReadCostUsd: 0,
    outputCostUsd: 0,
    totalCostUsd: 0,
  };
}

function addUsage(
  target: TokenCostBreakdown,
  usage: Record<string, unknown>,
  rate: ModelPriceRate,
): void {
  const input = typeof usage['inputTokens'] === 'number' ? usage['inputTokens'] : 0;
  const cacheRead = typeof usage['cacheReadTokens'] === 'number' ? usage['cacheReadTokens'] : 0;
  const cacheWrite = typeof usage['cacheWriteTokens'] === 'number' ? usage['cacheWriteTokens'] : 0;
  const output = typeof usage['outputTokens'] === 'number' ? usage['outputTokens'] : 0;
  const reasoning = typeof usage['reasoningTokens'] === 'number' ? usage['reasoningTokens'] : 0;
  target.inputTokens += input;
  target.cacheReadTokens += cacheRead;
  target.cacheWriteTokens += cacheWrite;
  target.outputTokens += output;
  target.reasoningTokens += reasoning;
  const uncachedUsd = (input * rate.inputPerMillion + cacheWrite * rate.cacheWritePerMillion) / 1_000_000;
  const cacheReadUsd = (cacheRead * rate.cacheReadPerMillion) / 1_000_000;
  const outputUsd = (output * rate.outputPerMillion + reasoning * rate.reasoningPerMillion) / 1_000_000;
  // Accumulate full precision; round once at output boundary to prevent underflow drift.
  target.uncachedCostUsd += uncachedUsd;
  target.cacheReadCostUsd += cacheReadUsd;
  target.outputCostUsd += outputUsd;
  target.totalCostUsd = target.uncachedCostUsd + target.cacheReadCostUsd + target.outputCostUsd;
  const denom = target.inputTokens + target.cacheReadTokens + target.cacheWriteTokens;
  target.cacheHitRate = denom > 0 ? roundRate(target.cacheReadTokens / denom) : 0;
}

function finalizeTokenBreakdown(target: TokenCostBreakdown): void {
  target.uncachedCostUsd = roundUsd(target.uncachedCostUsd);
  target.cacheReadCostUsd = roundUsd(target.cacheReadCostUsd);
  target.outputCostUsd = roundUsd(target.outputCostUsd);
  target.totalCostUsd = roundUsd(target.totalCostUsd);
}

/**
 * Aggregate step, turn, and session metrics directly from the append-only
 * EventStore log (§7.1). Pure and deterministic; owns no separate state.
 */
export function computeSessionMetrics(
  sessionId: SessionId,
  events: readonly SessionEvent[],
  options: ComputeMetricsOptions = {},
): SessionMetrics {
  const priceTable = options.priceTable ?? DEFAULT_PRICE_TABLE;
  const admittedAt = new Map<string, number>();
  const queueWaits: number[] = [];

  const turnMap = new Map<number, TurnMetric>();
  const stepMap = new Map<string, StepMetric>();
  let currentTurn = 0;
  let currentStep = 0;
  let currentModel = 'deepseek-chat';
  let pendingSeriesReason: string | undefined;

  const startsSeriesByReason: Record<string, number> = {};
  let coldStartCount = 0;

  let retriesOrErrors = 0;
  let loopTripped = 0;
  let approvalsAsked = 0;
  let approvalsRejected = 0;
  let questionsAsked = 0;
  let effectUnknown = 0;
  let effectNotApplied = 0;
  let effectErrors = 0;
  let compactions = 0;
  let fsObserved = 0;
  let snapshotsCreated = 0;
  let revertsCommitted = 0;
  let jobsStarted = 0;
  let totalToolCalls = 0;

  const totals = emptyTokenBreakdown();

  const ensureTurn = (turn: number, time: number): TurnMetric => {
    let metric = turnMap.get(turn);
    if (metric === undefined) {
      metric = {
        turn,
        startTimeMs: time,
        endTimeMs: time,
        durationMs: 0,
        steps: 0,
        toolCalls: 0,
        coldStarts: 0,
        tokens: emptyTokenBreakdown(),
      };
      turnMap.set(turn, metric);
    }
    return metric;
  };

  const ensureStep = (turn: number, step: number, time: number): StepMetric => {
    const key = `${turn}:${step}`;
    let metric = stepMap.get(key);
    if (metric === undefined) {
      metric = {
        turn,
        step,
        startTimeMs: time,
        endTimeMs: time,
        durationMs: 0,
        model: currentModel,
        toolCalls: 0,
        toolNames: [],
        tokens: emptyTokenBreakdown(),
        startsSeries: false,
      };
      stepMap.set(key, metric);
    }
    return metric;
  };

  for (const event of events) {
    const data: Record<string, unknown> = isRecord(event.data) ? (event.data as unknown as Record<string, unknown>) : {};
    switch (event.type) {
      case 'input/admitted': {
        const inputId = data['inputId'];
        if (typeof inputId === 'string') admittedAt.set(inputId, event.time);
        break;
      }
      case 'user/message': {
        const source = isRecord(data['source']) ? data['source'] : undefined;
        const inputId =
          typeof data['inputId'] === 'string'
            ? data['inputId']
            : typeof source?.['inputId'] === 'string'
              ? source['inputId']
              : undefined;
        if (inputId !== undefined) {
          const started = admittedAt.get(inputId);
          if (started !== undefined && event.time >= started) {
            queueWaits.push(event.time - started);
          }
        }
        break;
      }
      case 'turn/start': {
        const turn = typeof data['turn'] === 'number' ? data['turn'] : currentTurn + 1;
        currentTurn = turn;
        const metric = ensureTurn(turn, event.time);
        metric.startTimeMs = event.time;
        break;
      }
      case 'turn/end': {
        const turn = typeof data['turn'] === 'number' ? data['turn'] : currentTurn;
        const metric = ensureTurn(turn, event.time);
        metric.endTimeMs = event.time;
        metric.durationMs = Math.max(0, metric.endTimeMs - metric.startTimeMs);
        if (typeof data['reason'] === 'string') metric.endReason = data['reason'];
        break;
      }
      case 'step/start': {
        const turn = typeof data['turn'] === 'number' ? data['turn'] : currentTurn;
        const step = typeof data['step'] === 'number' ? data['step'] : currentStep + 1;
        currentTurn = turn;
        currentStep = step;
        const turnMetric = ensureTurn(turn, event.time);
        turnMetric.steps += 1;
        const stepMetric = ensureStep(turn, step, event.time);
        stepMetric.startTimeMs = event.time;
        break;
      }
      case 'step/end': {
        const turn = typeof data['turn'] === 'number' ? data['turn'] : currentTurn;
        const step = typeof data['step'] === 'number' ? data['step'] : currentStep;
        const stepMetric = ensureStep(turn, step, event.time);
        stepMetric.endTimeMs = event.time;
        stepMetric.durationMs = Math.max(0, stepMetric.endTimeMs - stepMetric.startTimeMs);
        break;
      }
      case 'request/header': {
        const header = isRecord(data['header']) ? data['header'] : undefined;
        const config = isRecord(header?.['config']) ? header['config'] : undefined;
        if (typeof config?.['model'] === 'string' && config['model'].length > 0) {
          currentModel = config['model'];
        }
        if (data['startsSeries'] === true) {
          const reason =
            typeof data['changeReason'] === 'string'
              ? data['changeReason']
              : typeof data['reason'] === 'string'
                ? data['reason']
                : 'series';
          pendingSeriesReason = reason;
          coldStartCount += 1;
          startsSeriesByReason[reason] = (startsSeriesByReason[reason] ?? 0) + 1;
          if (currentTurn > 0) ensureTurn(currentTurn, event.time).coldStarts += 1;
        }
        break;
      }
      case 'request/dispatch': {
        const turn = typeof data['turn'] === 'number' ? data['turn'] : currentTurn;
        const step = typeof data['step'] === 'number' ? data['step'] : currentStep;
        const attempt = typeof data['attempt'] === 'number' ? data['attempt'] : 1;
        if (attempt > 1) retriesOrErrors += 1;
        if (turn > 0 && step > 0 && pendingSeriesReason !== undefined) {
          const stepMetric = ensureStep(turn, step, event.time);
          stepMetric.startsSeries = true;
          stepMetric.seriesReason = pendingSeriesReason;
          pendingSeriesReason = undefined;
        }
        break;
      }
      case 'assistant/message': {
        const message = isRecord(data['message']) ? data['message'] : undefined;
        const model =
          typeof message?.['model'] === 'string' && message['model'].length > 0
            ? message['model']
            : currentModel;
        const rate = priceTable[model] ?? FALLBACK_PRICE_RATE;
        const usage = isRecord(data['usage']) ? data['usage'] : undefined;
        if (usage !== undefined) {
          addUsage(totals, usage, rate);
          if (currentTurn > 0) addUsage(ensureTurn(currentTurn, event.time).tokens, usage, rate);
          if (currentTurn > 0 && currentStep > 0) {
            const stepMetric = ensureStep(currentTurn, currentStep, event.time);
            stepMetric.model = model;
            addUsage(stepMetric.tokens, usage, rate);
          }
        }
        break;
      }
      case 'assistant/attempt': {
        retriesOrErrors += 1;
        break;
      }
      case 'tool/call': {
        const turn = typeof data['turn'] === 'number' ? data['turn'] : currentTurn;
        const step = typeof data['step'] === 'number' ? data['step'] : currentStep;
        const name = typeof data['name'] === 'string' ? data['name'] : 'unknown';
        totalToolCalls += 1;
        if (turn > 0) ensureTurn(turn, event.time).toolCalls += 1;
        if (turn > 0 && step > 0) {
          const stepMetric = ensureStep(turn, step, event.time);
          stepMetric.toolCalls += 1;
          stepMetric.toolNames.push(name);
        }
        break;
      }
      case 'effect/outcome': {
        const status = data['status'];
        if (status === 'unknown') effectUnknown += 1;
        else if (status === 'not_applied') effectNotApplied += 1;
        else if (status === 'error') {
          effectErrors += 1;
          retriesOrErrors += 1;
        }
        break;
      }
      case 'loop/tripped': {
        loopTripped += 1;
        break;
      }
      case 'approval/asked': {
        approvalsAsked += 1;
        break;
      }
      case 'approval/decided': {
        if (data['outcome'] === 'rejected') approvalsRejected += 1;
        break;
      }
      case 'question/asked': {
        questionsAsked += 1;
        break;
      }
      case 'compaction/summary': {
        compactions += 1;
        break;
      }
      case 'fs/observed': {
        fsObserved += 1;
        break;
      }
      case 'snapshot/created': {
        snapshotsCreated += 1;
        break;
      }
      case 'revert/committed': {
        revertsCommitted += 1;
        break;
      }
      case 'job/started': {
        jobsStarted += 1;
        break;
      }
      default:
        break;
    }
  }

  const turns = [...turnMap.values()].sort((a, b) => a.turn - b.turn);
  const steps = [...stepMap.values()].sort((a, b) => (a.turn !== b.turn ? a.turn - b.turn : a.step - b.step));
  finalizeTokenBreakdown(totals);
  for (const turn of turns) finalizeTokenBreakdown(turn.tokens);
  for (const step of steps) finalizeTokenBreakdown(step.tokens);
  const turnDurations = turns.filter((t) => t.endTimeMs >= t.startTimeMs && t.endReason !== undefined).map((t) => t.durationMs);
  const stepDurations = steps.filter((s) => s.endTimeMs >= s.startTimeMs && s.durationMs >= 0).map((s) => s.durationMs);

  return {
    sessionId,
    priceTableVersion: PRICE_TABLE_VERSION,
    eventCount: events.length,
    latency: {
      turn: percentiles(turnDurations),
      step: percentiles(stepDurations),
      queueWait: percentiles(queueWaits),
    },
    cache: {
      inputTokens: totals.inputTokens,
      cacheReadTokens: totals.cacheReadTokens,
      cacheWriteTokens: totals.cacheWriteTokens,
      hitRate: totals.cacheHitRate,
      coldStartCount,
      startsSeriesByReason,
    },
    cost: {
      uncachedUsd: totals.uncachedCostUsd,
      cacheReadUsd: totals.cacheReadCostUsd,
      outputUsd: totals.outputCostUsd,
      totalUsd: totals.totalCostUsd,
    },
    quality: {
      turns: turns.length,
      steps: steps.length,
      toolCalls: totalToolCalls,
      retriesOrErrors,
      loopTripped,
      approvalsAsked,
      approvalsRejected,
      approvalRejectionRate: approvalsAsked > 0 ? roundRate(approvalsRejected / approvalsAsked) : 0,
      questionsAsked,
      effectUnknown,
      effectNotApplied,
      effectErrors,
      compactions,
      fsObserved,
      snapshotsCreated,
      revertsCommitted,
      jobsStarted,
    },
    turns,
    steps,
  };
}

/** Export session metrics and per-turn/per-step aggregates as structured JSONL (§7.1). */
export function exportMetricsJsonl(
  sessionId: SessionId,
  events: readonly SessionEvent[],
  options: ComputeMetricsOptions = {},
): string {
  const metrics = computeSessionMetrics(sessionId, events, options);
  const lines: string[] = [
    JSON.stringify({
      record: 'session',
      sessionId: metrics.sessionId,
      priceTableVersion: metrics.priceTableVersion,
      latency: metrics.latency,
      cache: metrics.cache,
      cost: metrics.cost,
      quality: metrics.quality,
    }),
  ];
  for (const turn of metrics.turns) {
    lines.push(JSON.stringify({ record: 'turn', sessionId, ...turn }));
  }
  for (const step of metrics.steps) {
    lines.push(JSON.stringify({ record: 'step', sessionId, ...step }));
  }
  return `${lines.join('\n')}\n`;
}

function hexId(input: string, bytes: number): string {
  return createHash('sha256').update(input).digest('hex').slice(0, bytes * 2);
}

function msToNanoString(ms: number): string {
  return `${Math.max(0, Math.round(ms))}000000`;
}

function otelAttr(key: string, value: string | number | boolean): { key: string; value: Record<string, unknown> } {
  if (typeof value === 'boolean') return { key, value: { boolValue: value } };
  if (typeof value === 'number' && Number.isInteger(value)) return { key, value: { intValue: String(value) } };
  if (typeof value === 'number') return { key, value: { doubleValue: value } };
  return { key, value: { stringValue: value } };
}

export interface OtelExportPayload {
  resourceSpans: Array<{
    resource: { attributes: Array<{ key: string; value: Record<string, unknown> }> };
    scopeSpans: Array<{
      scope: { name: string; version: string };
      spans: Array<{
        traceId: string;
        spanId: string;
        parentSpanId?: string;
        name: string;
        kind: number;
        startTimeUnixNano: string;
        endTimeUnixNano: string;
        attributes: Array<{ key: string; value: Record<string, unknown> }>;
        status: { code: number };
      }>;
    }>;
  }>;
}

/**
 * Build an OTLP/HTTP JSON trace payload with spans named `turn.{id}` and
 * `turn.{id}.step.{n}` (§7.1). Deterministic trace/span IDs allow repeatable export.
 */
export function exportOtelTraces(
  sessionId: SessionId,
  events: readonly SessionEvent[],
  options: ComputeMetricsOptions & { serviceName?: string; version?: string } = {},
): OtelExportPayload {
  const metrics = computeSessionMetrics(sessionId, events, options);
  const traceId = hexId(`ruyi:${sessionId}`, 16);
  const spans: OtelExportPayload['resourceSpans'][number]['scopeSpans'][number]['spans'] = [];

  for (const turn of metrics.turns) {
    const turnSpanId = hexId(`ruyi:${sessionId}:turn:${turn.turn}`, 8);
    spans.push({
      traceId,
      spanId: turnSpanId,
      name: `turn.${turn.turn}`,
      kind: 1,
      startTimeUnixNano: msToNanoString(turn.startTimeMs),
      endTimeUnixNano: msToNanoString(Math.max(turn.startTimeMs, turn.endTimeMs)),
      attributes: [
        otelAttr('ruyi.session_id', sessionId),
        otelAttr('ruyi.turn', turn.turn),
        otelAttr('ruyi.end_reason', turn.endReason ?? 'open'),
        otelAttr('ruyi.steps', turn.steps),
        otelAttr('ruyi.tool_calls', turn.toolCalls),
        otelAttr('ruyi.cold_starts', turn.coldStarts),
        otelAttr('ruyi.cost_usd', turn.tokens.totalCostUsd),
        otelAttr('ruyi.cache_hit_rate', turn.tokens.cacheHitRate),
      ],
      status: { code: turn.endReason === 'error' || turn.endReason === 'interrupted' ? 2 : 1 },
    });
  }

  for (const step of metrics.steps) {
    const parentSpanId = hexId(`ruyi:${sessionId}:turn:${step.turn}`, 8);
    const stepSpanId = hexId(`ruyi:${sessionId}:turn:${step.turn}:step:${step.step}`, 8);
    spans.push({
      traceId,
      spanId: stepSpanId,
      parentSpanId,
      name: `turn.${step.turn}.step.${step.step}`,
      kind: 1,
      startTimeUnixNano: msToNanoString(step.startTimeMs),
      endTimeUnixNano: msToNanoString(Math.max(step.startTimeMs, step.endTimeMs)),
      attributes: [
        otelAttr('ruyi.session_id', sessionId),
        otelAttr('ruyi.turn', step.turn),
        otelAttr('ruyi.step', step.step),
        otelAttr('gen_ai.request.model', step.model),
        otelAttr('gen_ai.usage.input_tokens', step.tokens.inputTokens),
        otelAttr('gen_ai.usage.output_tokens', step.tokens.outputTokens),
        otelAttr('ruyi.cache_read_tokens', step.tokens.cacheReadTokens),
        otelAttr('ruyi.tool_calls', step.toolCalls),
        otelAttr('ruyi.starts_series', step.startsSeries),
        ...(step.seriesReason !== undefined ? [otelAttr('ruyi.series_reason', step.seriesReason)] : []),
      ],
      status: { code: 1 },
    });
  }

  return {
    resourceSpans: [
      {
        resource: {
          attributes: [
            otelAttr('service.name', options.serviceName ?? 'ruyi-host'),
            otelAttr('service.version', options.version ?? '0.1.0'),
            otelAttr('ruyi.price_table_version', metrics.priceTableVersion),
          ],
        },
        scopeSpans: [
          {
            scope: { name: 'ruyi.obs', version: '0.1.0' },
            spans,
          },
        ],
      },
    ],
  };
}

/** Optional HTTP push to an OTLP/JSON collector endpoint. */
export async function pushOtlpTraces(
  endpointUrl: string,
  payload: OtelExportPayload,
  fetchImpl: typeof fetch = fetch,
): Promise<{ ok: boolean; status: number }> {
  const response = await fetchImpl(endpointUrl, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify(payload),
  });
  return { ok: response.ok, status: response.status };
}
