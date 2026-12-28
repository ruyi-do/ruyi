/**
 * Core data types from §1.8 and §4.1. Type-only: erased by Node's type stripping.
 */

import type { JsonValue } from './canonical.ts';

export const SESSION_FORMAT_VERSION = 1;
export const EVENT_CATALOG_VERSION = '0';
export const PROJECTION_VERSION = '0';

export type Brand<T, B extends string> = T & { readonly __brand: B };
export type SessionId = Brand<string, 'SessionId'>;
export type InputId = Brand<string, 'InputId'>;
export type EffectId = Brand<string, 'EffectId'>;
export type CallId = Brand<string, 'CallId'>;
export type JobId = Brand<string, 'JobId'>;
export type RuleId = Brand<string, 'RuleId'>;
export type ApprovalId = Brand<string, 'ApprovalId'>;
export type SnapshotId = Brand<string, 'SnapshotId'>;

export type ContentBlock =
  | { type: 'text'; text: string }
  | { type: 'reasoning'; thinking: string }
  | { type: 'tool-call'; id: CallId; name: string; argumentsRaw: string };

export type MessageSourceKind =
  | 'user'
  | 'steer'
  | 'queue'
  | 'inject'
  | 'runtime-context'
  | 'policy-notice'
  | 'job-notice';

export interface MessageSource {
  kind: MessageSourceKind;
  inputId?: InputId;
}

export interface MessageBase {
  id: string;
  role: 'system' | 'user' | 'assistant';
  content: ContentBlock[];
}

export interface SystemSection {
  name: string;
  text: string;
}

export interface SystemMessage extends MessageBase {
  role: 'system';
  source: { kind: 'system-prompt'; sections: SystemSection[] };
}

export interface UserMessage extends MessageBase {
  role: 'user';
  source: MessageSource;
}

export interface AssistantMessage extends MessageBase {
  role: 'assistant';
  provider: string;
  model: string;
  replayState?: ReplayEnvelope;
}

export interface ToolResultMessage {
  role: 'tool-result';
  toolCallId: CallId;
  content: ContentBlock[];
  isError?: boolean;
}

export type Message = SystemMessage | UserMessage | AssistantMessage | ToolResultMessage;

export interface ToolSchema {
  name: string;
  description: string;
  parameters: JsonValue;
}

export interface LlmCallConfig {
  provider: string;
  model: string;
  thinkingMode: 'off' | 'on' | 'auto';
  effort?: string;
  temperature?: number;
  topP?: number;
  maxOutputTokens?: number;
  stop?: string[];
}

export interface ReplayEnvelope {
  response: JsonValue;
  blocks?: JsonValue[];
}

export interface PreparedCall {
  config: LlmCallConfig;
  messages: Message[];
  tools: ToolSchema[];
  continuationOf?: EffectId;
  replayPolicy: 'normal' | 'strip-reasoning';
  requestHash: string;
}

export interface SessionGrant {
  grantId: string;
  sessionId: SessionId;
  workspaceRoots: string[];
}

export interface EffectIntentRecovery {
  files?: { path: string; beforeHash: string; afterHash: string }[];
  snapshotId?: SnapshotId;
  jobId?: JobId;
}

export interface TokenUsage {
  inputTokens: number;
  cacheReadTokens: number;
  cacheWriteTokens: number;
  outputTokens: number;
  reasoningTokens?: number;
  totalTokens?: number;
}

export interface LlmFailure {
  code: string;
  message: string;
  status?: number;
  retryAfterMs?: number;
  requestId?: string;
}

export type StreamChunk =
  | { type: 'block-start'; index: number; blockType: 'text' | 'reasoning' | 'tool-call' }
  | { type: 'text-delta'; index: number; text: string }
  | { type: 'reasoning-delta'; index: number; text: string }
  | { type: 'tool-call-delta'; index: number; id?: CallId; name?: string; argumentsDelta: string }
  | { type: 'block-end'; index: number; block: ContentBlock }
  | { type: 'usage'; usage: TokenUsage }
  | {
      type: 'finish';
      reason: 'stop' | 'tool_calls' | 'length' | 'error' | 'aborted';
      failure?: LlmFailure;
      replayState?: ReplayEnvelope;
    };

export interface AdapterCapabilities {
  reasoningReplay: boolean;
  cacheAccounting: boolean;
  parallelToolCalls: boolean;
  thinkingModes: ('off' | 'on' | 'auto')[];
  systemPromptUpdate: 'in-history' | 'replace-only';
  toolUpdate: 'in-history' | 'addition-only' | 'none';
  replayState: boolean;
}

export type TurnEndReason =
  | 'completed'
  | 'cancelled'
  | 'budget'
  | 'error'
  | 'interrupted'
  | 'empty';

export type EffectOutcomeStatus =
  | 'ok'
  | 'error'
  | 'cancelled'
  | 'simulated'
  | 'replayed'
  | 'not_applied'
  | 'unknown';

export type ToolOutcomeClass =
  | 'ok'
  | 'empty'
  | 'denied'
  | 'user_error'
  | 'system_error'
  | 'transient'
  | 'schema_error'
  | 'policy_blocked';

export type ApprovalOutcome = 'allowed-once' | 'rejected' | 'cancelled' | 'unavailable';
export type InputDelivery = 'steer' | 'queue';
export type EffectMode = 'real' | 'dry-run' | 'replay';
export type PermissionEffect = 'allow' | 'ask' | 'deny';

export const CAPABILITY_EFFECTS = [
  'LLMCall',
  'FsRead',
  'FsWrite',
  'ShellExec',
  'NetFetch',
  'LspQuery',
  'Snapshot',
] as const;

export const META_EFFECTS = ['AskPermission', 'AskUser', 'Blob', 'ClockNow', 'Random'] as const;

export type CapabilityEffectKind = (typeof CAPABILITY_EFFECTS)[number];
export type MetaEffectKind = (typeof META_EFFECTS)[number];
export type EffectKind = CapabilityEffectKind | MetaEffectKind;

export function effectClass(kind: EffectKind): 'capability' | 'meta' {
  return (CAPABILITY_EFFECTS as readonly string[]).includes(kind) ? 'capability' : 'meta';
}

export interface SavedRule {
  action: string;
  resource: string;
}
