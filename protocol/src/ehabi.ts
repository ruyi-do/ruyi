import type { JsonValue } from './canonical.ts';
import type { ContentBlock, LlmFailure, ReplayEnvelope, SessionId, StreamChunk, TokenUsage } from './core.ts';

export const EHABI_PROTOCOL_VERSION = '1';
export const MAX_EHABI_FRAME_BYTES = 16 * 1024 * 1024;

export interface JsonRpcRequest {
  jsonrpc: '2.0';
  id?: string | number;
  method: string;
  params?: JsonValue;
}

export interface JsonRpcSuccess {
  jsonrpc: '2.0';
  id: string | number | null;
  result: JsonValue;
}

export interface JsonRpcFailure {
  jsonrpc: '2.0';
  id: string | number | null;
  error: { code: number; message: string; data?: JsonValue };
}

export type JsonRpcResponse = JsonRpcSuccess | JsonRpcFailure;

export const JSON_RPC_ERRORS = {
  parseError: -32700,
  invalidRequest: -32600,
  methodNotFound: -32601,
  invalidParams: -32602,
  internalError: -32603,
} as const;

/** Domain error codes carried in JSON-RPC error.data.code or Effect results (§1.8). */
export const EHABI_DOMAIN_ERRORS = [
  'CAPABILITY_DENIED',
  'CAPABILITY_UNKNOWN',
  'PROTOCOL_VIOLATION',
  'REPLAY_MISMATCH',
  'TIMEOUT',
  'STALE_READ',
  'JOB_LIMIT',
  'MCP_UNAVAILABLE',
] as const;

export type EhabiDomainError = (typeof EHABI_DOMAIN_ERRORS)[number];

/** First request from a kernel process after spawn (§1.3). */
export interface EhabiInitializeParams {
  protocolVersion: string;
  kernelVersion: string;
  sessionId: SessionId;
  capabilities: string[];
}

export interface EhabiInitializeResult {
  ok: true;
  protocolVersion: typeof EHABI_PROTOCOL_VERSION;
  hostVersion: string;
  sessionGrantId: string;
  workspaceRoots: string[];
  policyDigest: string;
  /** Project-level saved rules folded from `permission/rule-added|removed` (restart recovery). */
  savedRules: EhabiSavedRule[];
  /** Current folded policy preset (`build` or `plan`). */
  preset?: string;
  /** Context window size used by the host token meter (kernel triggers compaction at 75%). */
  contextWindow?: number;
  /** True when the host/adapter capability enables the workspace `patch` tool. */
  patchEnabled?: boolean;
  /** Mapped MCP tools (`<server>_<tool>`) available for this session. */
  mcpTools?: EhabiMcpToolSchema[];
  /** True when at least one LSP server is configured for `lsp.query`. */
  lspEnabled?: boolean;
}

export interface EhabiMcpToolSchema {
  name: string;
  description: string;
  parametersJson: string;
}

export interface EhabiCompactSummaryResult {
  summary: string;
  strategy: 'model' | 'mechanical';
}

/** Result of `policy.get`: the host-folded policy snapshot summary. */
export interface EhabiPolicyState {
  policyDigest: string;
  preset: string;
  approval: 'ask' | 'never';
  savedRules: EhabiSavedRule[];
}

/** `log.read` result: persisted events with surface metadata for kernel-side projection reload. */
export interface EhabiLogEvent {
  seq: number;
  time: number;
  type: string;
  data: unknown;
  ignorable?: true;
  surfaceOp?: JsonValue;
  sourceEventSeqs?: number[];
}

export interface EhabiLogReadResult {
  events: EhabiLogEvent[];
}

/** Host-to-kernel notifications and stream frames (methods start with "$/"). */
export const EHABI_NOTIFICATIONS = {
  stream: '$/stream',
  cancelRequest: '$/cancelRequest',
  shutdown: '$/shutdown',
} as const;

export type CancelRequestParams = { effectId: string; reason?: string };

export interface JsonRpcNotification {
  jsonrpc: '2.0';
  method: string;
  params?: JsonValue;
}

/** `llm.call` request: kernel sends the prepared call; host streams `$/stream` then responds. */
export interface EhabiLlmCallRequest {
  effectId: string;
  request: {
    config: unknown;
    messages: unknown[];
    tools?: unknown[];
    replayPolicy?: 'normal' | 'strip-reasoning';
  };
}

export interface EhabiLlmToolCall {
  id: string;
  name: string;
  argumentsRaw: string;
}

/** `llm.call` result: host-assembled blocks plus terminal facts (§4.1). */
export interface EhabiLlmCallResult {
  finishReason: 'stop' | 'tool_calls' | 'length' | 'error' | 'aborted';
  failure?: LlmFailure;
  usage?: TokenUsage;
  replayState?: ReplayEnvelope;
  blocks: ContentBlock[];
  blocksJson: string;
  toolCalls: EhabiLlmToolCall[];
}

/** `$/stream` notification params emitted for every StreamChunk during llm.call. */
export interface EhabiStreamNotification {
  requestId: string | number | null;
  effectId: string;
  chunk: StreamChunk;
}

/** Preview attached to a DryRun simulated result (§3.7). */
export interface EhabiSimulationPreview {
  summary: string;
  target?: string;
  diff?: string;
  argv?: string[];
  pathConclusion?: string;
  policyDecision?: 'would_allow' | 'would_ask' | 'would_deny';
}

/** `fs.read` result: domain failures are returned as `{ok:false,error}` rather than RPC errors. */
export interface EhabiReadResult {
  ok: boolean;
  path?: string;
  content?: string;
  size?: number;
  error?: { code: string; message: string };
  simulated?: true;
  preview?: EhabiSimulationPreview;
}

export interface EhabiOpError {
  code: string;
  message: string;
}

export interface EhabiWriteResult {
  ok: boolean;
  path?: string;
  size?: number;
  contentHash?: string;
  error?: EhabiOpError;
  simulated?: true;
  preview?: EhabiSimulationPreview;
}

export interface EhabiEditResult extends EhabiWriteResult {
  replacements?: number;
}

export interface EhabiShellResult {
  ok: boolean;
  exitCode: number;
  timedOut: boolean;
  stdout: string;
  stderr: string;
  truncated: boolean;
  durationMs?: number;
  error?: EhabiOpError;
  simulated?: true;
  preview?: EhabiSimulationPreview;
  /** Present for background/PTY jobs: immediate `{jobId}` result (§5.9). */
  jobId?: string;
}

export interface EhabiClockResult {
  nowMs: number;
}

export interface EhabiSnapshotCreateResult {
  ok: boolean;
  snapshotId?: string;
  repoOid?: string;
  error?: EhabiOpError;
  simulated?: true;
  preview?: EhabiSimulationPreview;
}

export interface EhabiSnapshotRestoreResult {
  ok: boolean;
  snapshotId?: string;
  restored?: string[];
  deleted?: string[];
  error?: EhabiOpError;
  simulated?: true;
  preview?: EhabiSimulationPreview;
}

export interface EhabiSavedRule {
  action: string;
  resource: string;
}

export interface EhabiApprovalResult {
  approvalId: string;
  outcome: 'allowed-once' | 'rejected' | 'cancelled' | 'unavailable';
  savedRule?: EhabiSavedRule;
  /** Host-folded policy digest after the decision (updated when a savedRule was added). */
  policyDigest?: string;
  simulated?: true;
  simulatedDecision?: 'would_allow' | 'would_ask' | 'would_deny';
}

export interface EhabiQuestionResult {
  questionId: string;
  answered: boolean;
  answer?: unknown;
  reason?: string;
}

export interface PendingApprovalInfo {
  approvalId: string;
  callId?: string;
  toolName: string;
  action: string;
  resource: string;
  reason?: string;
  suggestedRule?: EhabiSavedRule;
  createdAt: number;
}

export interface PendingQuestionInfo {
  questionId: string;
  questions: unknown[];
  createdAt: number;
}
