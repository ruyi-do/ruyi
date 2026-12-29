import type { JsonValue } from './canonical.ts';
import type {
  ApprovalId,
  ApprovalOutcome,
  AssistantMessage,
  CallId,
  ContentBlock,
  EffectId,
  EffectIntentRecovery,
  EffectKind,
  EffectMode,
  EffectOutcomeStatus,
  InputDelivery,
  InputId,
  JobId,
  LlmCallConfig,
  LlmFailure,
  MessageSource,
  RuleId,
  SavedRule,
  SnapshotId,
  SystemMessage,
  TokenUsage,
  ToolResultMessage,
  ToolSchema,
  TurnEndReason,
} from './core.ts';

export type SurfaceOp = 'append' | { op: 'replace'; startSeq: number; endSeq: number };

export interface ApprovalRequestEvent {
  approvalId: ApprovalId;
  callId?: CallId;
  toolName: string;
  reason?: string;
}

export interface RequestHeaderEnvelope {
  config: LlmCallConfig;
  tools: ToolSchema[];
  adapterVersion: string;
  projectionVersion: string;
  profileVersion?: string;
}

export type RequestHeaderReason = 'initial' | 'resume' | 'change' | 'series';
export type RequestChangeReason = 'route' | 'tools' | 'policy' | 'repair' | 'resume';

export interface ApprovalDecidedPayload {
  approvalId: ApprovalId;
  outcome: ApprovalOutcome;
  savedRule?: SavedRule;
}

/**
 * Event payloads from §2.1. Log-only events never carry surface metadata.
 */
export interface EventPayloadMap {
  'turn/start': { turn: number };
  'turn/end': { turn: number; reason: TurnEndReason };
  'step/start': { turn: number; step: number };
  'step/end': { turn: number; step: number };
  'input/admitted': {
    inputId: InputId;
    delivery: InputDelivery;
    kind: 'prompt' | 'control' | 'system';
    source: JsonValue;
    idempotencyKey: string;
    content: JsonValue;
  };
  'input/cancelled': { inputId: InputId; reason: string };
  'control/applied': { inputId: InputId; control: string; outcome: string };
  'user/message': {
    content: ContentBlock[];
    source: MessageSource;
    inputId?: InputId;
    delivery?: InputDelivery;
  };
  'system/message': { message: SystemMessage; source: JsonValue; reset?: boolean };
  'assistant/message': {
    message: AssistantMessage;
    stream: JsonValue[];
    usage?: TokenUsage;
    interrupted?: true;
  };
  'assistant/attempt': { stream: JsonValue[]; failure?: LlmFailure };
  'tool/call': { turn: number; step: number; callId: CallId; name: string; argumentsRaw: string };
  'tool/result': {
    turn: number;
    step: number;
    callId: CallId;
    message: ToolResultMessage;
    error?: { name: string; code: string; reason?: string };
    meta?: JsonValue;
  };
  'tool/args-normalized': { callId: CallId; removedPaths: string[] };
  'fs/observed': { path: string; contentHash: string; size: number; mtimeNs: number; callId: CallId };
  'compaction/summary': {
    summary: string;
    replacedSeqs: number[];
    sourceEventSeqs: number[];
    strategy: 'model' | 'mechanical';
  };
  'request/header': {
    header: RequestHeaderEnvelope;
    reason: RequestHeaderReason;
    startsSeries?: true;
    changeReason?: RequestChangeReason;
  };
  'request/context': {
    provider: string;
    model: string;
    contextWindow?: number;
    systemPromptUpdate?: string;
    adapterCapabilities?: JsonValue;
  };
  'request/dispatch': {
    turn: number;
    step: number;
    attempt: number;
    seriesId: string;
    headerSeq: number;
    requestHash: string;
  };
  'policy/set': { key: 'preset' | 'approval' | 'route' | 'workspace-roots'; value: JsonValue };
  'approval/asked': ApprovalRequestEvent;
  'approval/decided': ApprovalDecidedPayload;
  'permission/rule-added': {
    ruleId: RuleId;
    action: string;
    resource: string;
    sourceApprovalId?: ApprovalId;
    scope: 'project';
    createdAt: number;
  };
  'permission/rule-removed': { ruleId: RuleId };
  'question/asked': { questionId: string; questions: JsonValue[] };
  'question/answered': { questionId: string; answer: JsonValue };
  'effect/intent': {
    effectId: EffectId;
    kind: EffectKind;
    callId?: CallId;
    argsHash: string;
    capability?: JsonValue;
    recovery?: EffectIntentRecovery;
    mode: EffectMode;
  };
  'effect/outcome': {
    effectId: EffectId;
    status: EffectOutcomeStatus;
    resultRef?: string;
    error?: JsonValue;
    durationMs?: number;
  };
  'snapshot/created': {
    snapshotId: SnapshotId;
    turn: number;
    step: number;
    phase: 'pre' | 'post';
    repoOid: string;
  };
  'revert/staged': { targetSeq: number; snapshotId: SnapshotId };
  'revert/committed': { targetSeq: number; snapshotId: SnapshotId };
  'revert/cancelled': { targetSeq: number };
  'job/started': {
    jobId: JobId;
    callId: CallId;
    kind: 'shell' | 'pty';
    command?: string;
    workdir?: string;
  };
  'job/exited': {
    jobId: JobId;
    exitCode?: number;
    signal?: string;
    outputBlob?: string;
    reason?: string;
  };
  'job/killed': { jobId: JobId; reason: string };
  'loop/tripped': { rule: string; detail: string; action: 'L1' | 'L2' | 'L3' };
  'session/end-seed': { inherited?: true };
}

export type SessionEventType = keyof EventPayloadMap;

export const EVENT_TYPES = [
  'turn/start',
  'turn/end',
  'step/start',
  'step/end',
  'input/admitted',
  'input/cancelled',
  'control/applied',
  'user/message',
  'system/message',
  'assistant/message',
  'assistant/attempt',
  'tool/call',
  'tool/result',
  'tool/args-normalized',
  'fs/observed',
  'compaction/summary',
  'request/header',
  'request/context',
  'request/dispatch',
  'policy/set',
  'approval/asked',
  'approval/decided',
  'permission/rule-added',
  'permission/rule-removed',
  'question/asked',
  'question/answered',
  'effect/intent',
  'effect/outcome',
  'snapshot/created',
  'revert/staged',
  'revert/committed',
  'revert/cancelled',
  'job/started',
  'job/exited',
  'job/killed',
  'loop/tripped',
  'session/end-seed',
] as const satisfies readonly SessionEventType[];

export const SURFACE_EVENT_TYPES = [
  'system/message',
  'user/message',
  'assistant/message',
  'tool/result',
  'compaction/summary',
] as const;

export type SurfaceEventType = (typeof SURFACE_EVENT_TYPES)[number];

export type EventTypeCoverage = Exclude<SessionEventType, (typeof EVENT_TYPES)[number]> extends never
  ? true
  : never;
const eventTypeCoverage: EventTypeCoverage = true;
void eventTypeCoverage;

const SURFACE_SET: ReadonlySet<string> = new Set(SURFACE_EVENT_TYPES);

export function isSurfaceEventType(type: string): type is SurfaceEventType {
  return SURFACE_SET.has(type);
}

export type SurfaceMeta =
  | { surfaceOp: SurfaceOp; sourceEventSeqs?: number[] }
  | { surfaceOp?: undefined; sourceEventSeqs?: undefined };

export type SessionEvent<T extends SessionEventType = SessionEventType> = {
  [K in T]: {
    seq: number;
    time: number;
    type: K;
    data: EventPayloadMap[K];
    ignorable?: true;
  } & (K extends SurfaceEventType ? { surfaceOp: SurfaceOp; sourceEventSeqs?: number[] } : SurfaceMeta);
}[T];

/** Input accepted by the event store; seq, time and event-type validation are host-owned. */
export type EventInput<T extends SessionEventType = SessionEventType> = {
  [K in T]: {
    type: K;
    data: EventPayloadMap[K];
    time?: number;
    ignorable?: true;
  } & (K extends SurfaceEventType ? { surfaceOp: SurfaceOp; sourceEventSeqs?: number[] } : SurfaceMeta);
}[T];

export function validateEventInput(input: EventInput): void {
  if (!EVENT_TYPES.includes(input.type as SessionEventType)) {
    throw new Error(`unknown event type: ${String(input.type)}`);
  }
  const isSurface = isSurfaceEventType(input.type);
  if (isSurface && input.surfaceOp === undefined) {
    throw new Error(`surface event ${input.type} requires surfaceOp`);
  }
  if (!isSurface && (input.surfaceOp !== undefined || input.sourceEventSeqs !== undefined)) {
    throw new Error(`non-surface event ${input.type} must not carry surface metadata`);
  }
  if (isSurface && input.surfaceOp !== undefined && input.surfaceOp !== 'append') {
    const { startSeq, endSeq } = input.surfaceOp;
    if (!Number.isInteger(startSeq) || !Number.isInteger(endSeq) || startSeq < 0 || endSeq < startSeq) {
      throw new Error(`invalid replace range [${startSeq}, ${endSeq}]`);
    }
  }
}
