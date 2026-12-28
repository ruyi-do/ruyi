import { randomUUID } from 'node:crypto';
import { readFileSync, realpathSync, statSync } from 'node:fs';
import { dirname, isAbsolute, resolve, sep } from 'node:path';
import { canonicalJson, requestHash as computeRequestDigest } from '../../../protocol/src/canonical.ts';
import type { JsonValue } from '../../../protocol/src/canonical.ts';
import type { LlmFailure, RuleId, SessionId } from '../../../protocol/src/core.ts';
import type { EventInput } from '../../../protocol/src/events.ts';
import { validateEventInput } from '../../../protocol/src/events.ts';
import {
  basePolicySnapshot,
  foldPolicySnapshot,
  permissionRuleMatches,
  policyDigestOf,
  savedRulesOf,
} from '../../../protocol/src/policy.ts';
import type { PolicySnapshot } from '../../../protocol/src/policy.ts';
import type { EventStore } from '../session/event-store.ts';
import { recoverSession } from '../session/recovery.ts';
import type { RecoveryReport } from '../session/recovery.ts';
import { EHABI_PROTOCOL_VERSION, JSON_RPC_ERRORS } from '../../../protocol/src/ehabi.ts';
import type {
  EhabiApprovalResult,
  EhabiInitializeParams,
  EhabiInitializeResult,
  EhabiLlmCallResult,
  EhabiPolicyState,
  EhabiQuestionResult,
  EhabiReadResult,
  EhabiSavedRule,
  JsonRpcFailure,
  JsonRpcNotification,
  JsonRpcRequest,
  JsonRpcResponse,
  JsonRpcSuccess,
  PendingApprovalInfo,
  PendingQuestionInfo,
} from '../../../protocol/src/ehabi.ts';
import type { ChatAdapter, DeepSeekCallRequest } from '../adapter/deepseek/adapter.ts';
import { LlmRequestError } from '../adapter/deepseek/adapter.ts';
import { BlockAssembler, StreamProtocolError } from '../adapter/deepseek/block-assembler.ts';
import { ToolExecutor } from '../exec/tool-executor.ts';
import { resolveWorkspacePath, sha256Text } from '../exec/workspace.ts';
import { buildMechanicalSummary } from '../context/compaction.ts';
import { DEFAULT_COMPACTION_THRESHOLD_RATIO, DEFAULT_CONTEXT_WINDOW } from '../context/token-meter.ts';
import { FixtureStore, effectFixtureKey } from './fixtures.ts';
import { ShadowGitSnapshots } from '../snapshot/shadow-git.ts';
import { JobManager } from '../jobs/job-manager.ts';
import { BlobStore } from '../blob/blob-store.ts';
import { maybeSpillOutput } from '../context/spill.ts';
import { applyWorkspacePatch, parseUnifiedPatch } from '../extensions/patch.ts';
import type { McpClientManager } from '../mcp/client.ts';
import type { LspClientManager, LspQueryOp } from '../lsp/client.ts';
import type { EffectMode, LlmStreamFixture } from './fixtures.ts';

export const HOST_VERSION = '0.1.0';

export interface EhabiHandshakeState {
  initialized: boolean;
  sessionId?: SessionId;
  sessionGrantId?: string;
  kernelVersion?: string;
  protocolVersion?: string;
}

export interface EhabiServerOptions {
  hostVersion?: string;
  workspaceRoots?: string[];
  newGrantId?: () => string;
  policyDigestFor?: (workspaceRoots: string[]) => string;
  eventStore?: EventStore;
  chatAdapter?: ChatAdapter;
  /** Receives server-to-kernel notifications such as `$/stream`. */
  sendNotification?: (message: JsonRpcNotification) => void;
  /** Optional preconfigured tool executor (tests may inject platform or clock options). */
  toolExecutor?: ToolExecutor;
  /** Approval policy (§3.2/§5.4): `ask` waits for an answerer; `never` rejects without asking. */
  approvalPolicy?: 'ask' | 'never';
  /** Handler binding mode (§3.7): Real / DryRun / Replay. Kernel is mode-agnostic. */
  mode?: EffectMode;
  /** Shared recording/replay fixtures (LLM streams by requestHash, effect outcomes, clock). */
  fixtures?: FixtureStore;
  /** Shadow-git snapshot service; defaults to a service backed by `eventStore` when present. */
  snapshots?: ShadowGitSnapshots;
  /** Optional override for the default shadow snapshot root directory. */
  snapshotRoot?: string;
  /** Context window used by the host token meter / kernel compaction threshold. */
  contextWindowTokens?: number;
  /** Compaction pressure threshold ratio (default 0.75). */
  compactionThresholdRatio?: number;
  /** Optional background job manager (defaults to one backed by eventStore). */
  jobs?: JobManager;
  blobRoot?: string;
  blobStore?: BlobStore;
  /** Optional overrides for spill-at-insertion thresholds on model reads and shell output (§6.2). */
  spillMaxLines?: number;
  spillMaxBytes?: number;
  maxJobsPerSession?: number;
  jobMaxOutputBytes?: number;
  /** Enables the EHABI `fs.patch` tool when adapter capability allows patch (default false). */
  patchEnabled?: boolean;
  /** Optional MCP client manager exposing `<server>_<tool>` tools over `mcp.list` / `mcp.call`. */
  mcp?: McpClientManager;
  /** Optional LSP client manager exposing read-only `lsp.query` (`LspQuery` capability). */
  lsp?: LspClientManager;
}

export type ApprovalRespondResult =
  | { ok: true; result: EhabiApprovalResult }
  | { ok: false; status: number; code: string; message: string };

export type QuestionAnswerResult =
  | { ok: true; result: EhabiQuestionResult }
  | { ok: false; status: number; code: string; message: string };

export interface SavedRuleContext {
  action: string;
  resource: string;
  suggestedRule?: EhabiSavedRule;
  workspaceRoots: string[];
}

const SHELL_FORBIDDEN = /[;&|<>`$()\n\r\0\\]/;

function isWithinRoot(root: string, candidate: string): boolean {
  const prefix = root.endsWith(sep) ? root : root + sep;
  return candidate === root || candidate.startsWith(prefix);
}

/**
 * Validate an `Allow always` savedRule (§5.4): it must be exactly the tool's
 * suggested pattern; shell patterns must be a safe command prefix (never bare
 * `*`), edit/write patterns must stay under a workspace root and never be `*`
 * or `**` (wildcards allowed only after a concrete in-root prefix), and
 * wildcard `*` for read-like actions requires explicit second confirmation.
 */
export function validateSavedRule(
  raw: unknown,
  context: SavedRuleContext,
  confirmWildcard: boolean,
): { ok: true; rule: EhabiSavedRule } | { ok: false; code: string; message: string } {
  const invalid = (code: string, message: string) => ({ ok: false as const, code, message });
  if (!isRecord(raw) || typeof raw.action !== 'string' || typeof raw.resource !== 'string') {
    return invalid('INVALID_SAVED_RULE', 'savedRule must be {action, resource} strings');
  }
  const action = raw.action;
  const resource = raw.resource;
  if (action.length === 0 || resource.length === 0) {
    return invalid('INVALID_SAVED_RULE', 'savedRule action and resource must be non-empty');
  }
  if (action !== context.action) {
    return invalid('INVALID_SAVED_RULE', 'savedRule action must match the requested action');
  }
  if (context.suggestedRule === undefined) {
    return invalid('SAVED_RULE_NOT_SUGGESTED', 'this request has no suggested saved pattern');
  }
  if (action !== context.suggestedRule.action || resource !== context.suggestedRule.resource) {
    return invalid('SAVED_RULE_NOT_SUGGESTED', 'savedRule must equal the tool-suggested pattern');
  }
  if (action === 'shell') {
    if (resource === '*' || !resource.endsWith(' *')) {
      return invalid('INVALID_SAVED_RULE', 'shell savedRule must be a command prefix ending with " *"');
    }
    const prefix = resource.slice(0, -2);
    if (prefix.trim().length === 0 || prefix.includes('*') || SHELL_FORBIDDEN.test(prefix)) {
      return invalid('INVALID_SAVED_RULE', 'shell savedRule prefix contains forbidden characters or is empty');
    }
    return { ok: true, rule: { action, resource } };
  }
  if (action === 'edit' || action === 'write' || action === 'patch') {
    if (resource === '*' || resource === '**') {
      return invalid('INVALID_SAVED_RULE', 'edit savedRule cannot be a bare wildcard');
    }
    if (resource.split(/[\\/]/).includes('..')) {
      return invalid('INVALID_SAVED_RULE', 'savedRule cannot contain .. segments');
    }
    if (!isAbsolute(resource)) {
      return invalid('INVALID_SAVED_RULE', 'edit savedRule must be an absolute workspace path');
    }
    const wildcardAt = resource.search(/[\*\?]/);
    const concrete = wildcardAt >= 0 ? resource.slice(0, wildcardAt) : resource;
    const base = concrete.endsWith('/') ? concrete : dirname(concrete);
    const baseResolved = resolve(base);
    if (!context.workspaceRoots.some((root) => isWithinRoot(root, baseResolved))) {
      return invalid('SAVED_RULE_OUTSIDE_WORKSPACE', 'edit savedRule must stay inside a workspace root');
    }
    if (baseResolved === '/' || concrete.replace(/[\*\/]/g, '').length === 0) {
      return invalid('INVALID_SAVED_RULE', 'edit savedRule needs a concrete in-workspace path');
    }
    return { ok: true, rule: { action, resource } };
  }
  if (action === 'read' || action === 'glob' || action === 'grep') {
    if (resource === '*' && !confirmWildcard) {
      return invalid('WILDCARD_CONFIRMATION_REQUIRED', 'saving "*" for read-like actions requires confirmWildcard');
    }
  } else if (resource === '*' && !confirmWildcard) {
    return invalid('WILDCARD_CONFIRMATION_REQUIRED', 'saving a bare wildcard requires confirmWildcard');
  }
  return { ok: true, rule: { action, resource } };
}

interface PendingApprovalEntry extends PendingApprovalInfo {
  fixtureKey: string;
  resolve: (result: EhabiApprovalResult) => void;
}

interface PendingQuestionEntry extends PendingQuestionInfo {
  fixtureKey: string;
  resolve: (result: EhabiQuestionResult) => void;
}

export function genesisPolicyDigest(workspaceRoots: string[]): string {
  return policyDigestOf(basePolicySnapshot(workspaceRoots));
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

function failure(
  id: string | number | null,
  code: number,
  message: string,
  data?: Record<string, unknown>,
): JsonRpcFailure {
  return data === undefined
    ? { jsonrpc: '2.0', id, error: { code, message } }
    : { jsonrpc: '2.0', id, error: { code, message, data: data as JsonRpcFailure['error']['data'] } };
}

/**
 * Minimum EHABI JSON-RPC server for §1.3: NDJSON framing lives in framing.ts.
 * Owns request validation, the mandatory `ehabi.initialize` handshake,
 * `log.append` to the EventStore, `llm.call` over a streaming ChatAdapter
 * (`$/stream` notifications + final assembled result), `fs.read` confined to
 * workspace roots, and `$/cancelRequest` aborting active chat streams.
 */
export class EhabiServer {
  readonly state: EhabiHandshakeState = { initialized: false };
  readonly cancelRequests: { effectId: string; reason?: string }[] = [];
  readonly mode: EffectMode;
  private readonly snapshots?: ShadowGitSnapshots;
  private readonly blobStore: BlobStore;
  private readonly spillMaxLines?: number;
  private readonly spillMaxBytes?: number;
  private readonly patchEnabled: boolean;
  private readonly mcp?: McpClientManager;
  private readonly lsp?: LspClientManager;
  private readonly jobs?: JobManager;
  private readonly contextWindowTokens: number;
  private readonly compactionThresholdRatio: number;
  lastRecovery: RecoveryReport | null = null;
  private readonly fixtures: FixtureStore;
  private readonly hostVersion: string;
  private readonly workspaceRoots: string[];
  private readonly newGrantId: () => string;
  private readonly customPolicyDigestFor?: (workspaceRoots: string[]) => string;
  private readonly eventStore?: EventStore;
  private readonly chatAdapter?: ChatAdapter;
  private readonly sendNotification?: (message: JsonRpcNotification) => void;
  private readonly activeCalls = new Map<string, AbortController>();
  private readonly tools: ToolExecutor;
  private readonly approvalPolicy: 'ask' | 'never';
  private readonly pendingApprovals = new Map<string, PendingApprovalEntry>();
  private readonly pendingQuestions = new Map<string, PendingQuestionEntry>();
  private readonly resolvedApprovals = new Set<string>();
  private readonly resolvedQuestions = new Set<string>();
  private replayClockIndex = 0;
  private replayNowMs = Date.now();

  constructor(options: EhabiServerOptions = {}) {
    this.hostVersion = options.hostVersion ?? HOST_VERSION;
    this.workspaceRoots = (options.workspaceRoots ?? []).map((root) => {
      try {
        return realpathSync(root);
      } catch {
        return root;
      }
    });
    this.newGrantId = options.newGrantId ?? (() => `grant_${randomUUID()}`);
    this.customPolicyDigestFor = options.policyDigestFor;
    this.eventStore = options.eventStore;
    this.chatAdapter = options.chatAdapter;
    this.sendNotification = options.sendNotification;
    this.mode = options.mode ?? 'real';
    this.fixtures = options.fixtures ?? new FixtureStore();
    this.snapshots =
      options.snapshots ??
      (options.eventStore !== undefined
        ? new ShadowGitSnapshots(options.eventStore, options.snapshotRoot !== undefined ? { rootDir: options.snapshotRoot } : {})
        : undefined);
    this.tools =
      options.toolExecutor ??
      new ToolExecutor(this.workspaceRoots, {
        verifierOptions: { now: () => this.effectiveNowMs() },
      });
    this.approvalPolicy = options.approvalPolicy ?? 'ask';
    this.contextWindowTokens = options.contextWindowTokens ?? DEFAULT_CONTEXT_WINDOW;
    this.compactionThresholdRatio = options.compactionThresholdRatio ?? DEFAULT_COMPACTION_THRESHOLD_RATIO;
    this.spillMaxLines = options.spillMaxLines;
    this.spillMaxBytes = options.spillMaxBytes;
    this.patchEnabled = options.patchEnabled === true;
    this.mcp = options.mcp;
    this.lsp = options.lsp;
    this.blobStore =
      options.jobs?.blobs ??
      options.blobStore ??
      new BlobStore(options.blobRoot !== undefined ? { rootDir: options.blobRoot } : {});
    this.jobs =
      options.jobs ??
      (options.eventStore !== undefined
        ? new JobManager({
            store: options.eventStore,
            blobStore: this.blobStore,
            ...(options.maxJobsPerSession !== undefined ? { maxJobsPerSession: options.maxJobsPerSession } : {}),
            ...(options.jobMaxOutputBytes !== undefined ? { maxOutputBytes: options.jobMaxOutputBytes } : {}),
          })
        : undefined);
  }

  getJobManager(): JobManager | undefined {
    return this.jobs;
  }

  private effectiveNowMs(): number {
    return this.mode === 'replay' ? this.replayNowMs : Date.now();
  }

  getFixtureStore(): FixtureStore {
    return this.fixtures;
  }

  getContextConfig(): { contextWindow: number; thresholdRatio: number } {
    return { contextWindow: this.contextWindowTokens, thresholdRatio: this.compactionThresholdRatio };
  }

  exportFixtures() {
    return this.fixtures.exportFile();
  }

  private simulatedPolicyDecision(action: string, resource: string): 'would_allow' | 'would_ask' | 'would_deny' {
    const snapshot = this.currentPolicySnapshot();
    const writeLike = action === 'write' || action === 'edit' || action === 'patch' || action === 'shell';
    if (snapshot.preset === 'plan' && writeLike) return 'would_deny';
    let decision: 'allow' | 'ask' | 'deny' = 'ask';
    for (const saved of snapshot.savedRules) {
      if (permissionRuleMatches(action, resource, saved.action, saved.resource)) {
        decision = 'allow';
      }
    }
    if (decision === 'ask' && this.approvalPolicy === 'never') decision = 'deny';
    return decision === 'allow' ? 'would_allow' : decision === 'deny' ? 'would_deny' : 'would_ask';
  }

  private stampEventForMode(event: EventInput): EventInput {
    if (event.type === 'effect/intent') {
      const data = event.data as unknown as Record<string, JsonValue>;
      return { ...event, data: { ...data, mode: this.mode } as never } as EventInput;
    }
    if (event.type === 'effect/outcome') {
      const data = event.data as unknown as Record<string, JsonValue>;
      const status = data['status'];
      const mapped =
        this.mode === 'dry-run' && status === 'ok'
          ? 'simulated'
          : this.mode === 'replay' && status === 'ok'
            ? 'replayed'
            : status;
      if (mapped !== status) {
        return { ...event, data: { ...data, status: mapped } as never } as EventInput;
      }
    }
    return event;
  }

  private foldedPolicy(eventsSessionId?: SessionId): PolicySnapshot {
    const sessionId = eventsSessionId ?? this.state.sessionId;
    const events = this.eventStore !== undefined && sessionId !== undefined ? this.eventStore.readAll(sessionId) : [];
    return foldPolicySnapshot(this.workspaceRoots, events, { approval: this.approvalPolicy });
  }

  /** Host-folded policy snapshot for tests/HTTP inspection (§3.2). */
  currentPolicySnapshot(): PolicySnapshot {
    return this.foldedPolicy();
  }

  /** Host-folded digest: `sha256(canonicalJson(snapshot))` unless overridden by a test hook. */
  currentPolicyDigest(): string {
    if (this.customPolicyDigestFor !== undefined) return this.customPolicyDigestFor(this.workspaceRoots);
    return policyDigestOf(this.currentPolicySnapshot());
  }

  getPolicyState(): EhabiPolicyState {
    const snapshot = this.currentPolicySnapshot();
    return {
      policyDigest: this.customPolicyDigestFor?.(this.workspaceRoots) ?? policyDigestOf(snapshot),
      preset: snapshot.preset,
      approval: snapshot.approval,
      savedRules: savedRulesOf(snapshot),
    };
  }

  getPolicyView(): EhabiPolicyState & { workspaceRoots: string[]; rules: PolicySnapshot['savedRules'] } {
    const snapshot = this.currentPolicySnapshot();
    return {
      ...this.getPolicyState(),
      workspaceRoots: snapshot.workspaceRoots,
      rules: snapshot.savedRules,
    };
  }

  /** Append `permission/rule-removed` for a saved project rule (CLI/TUI/HTTP removal). */
  removeSavedRule(ruleId: string): { ok: true; policyDigest: string } | { ok: false; status: number; code: string; message: string } {
    if (this.eventStore === undefined) {
      return { ok: false, status: 500, code: 'EVENT_STORE_UNAVAILABLE', message: 'event store is not configured' };
    }
    const sessionId = this.state.sessionId;
    if (sessionId === undefined) {
      return { ok: false, status: 409, code: 'SESSION_NOT_INITIALIZED', message: 'session is not initialized' };
    }
    const exists = this.foldedPolicy(sessionId).savedRules.some((rule) => rule.ruleId === ruleId);
    if (!exists) {
      return { ok: false, status: 404, code: 'RULE_NOT_FOUND', message: `unknown saved rule: ${ruleId}` };
    }
    try {
      this.eventStore.append(sessionId, [
        { type: 'permission/rule-removed', data: { ruleId: ruleId as RuleId } },
      ]);
    } catch (error) {
      return { ok: false, status: 500, code: 'LOG_APPEND_FAILED', message: (error as Error).message };
    }
    return { ok: true, policyDigest: this.currentPolicyDigest() };
  }

  handle(message: unknown): Promise<JsonRpcResponse | null> {
    if (!isRecord(message)) {
      return Promise.resolve(failure(null, JSON_RPC_ERRORS.invalidRequest, 'request must be an object'));
    }
    const id = message.id;
    if (id !== undefined && id !== null && typeof id !== 'string' && typeof id !== 'number') {
      return Promise.resolve(failure(null, JSON_RPC_ERRORS.invalidRequest, 'id must be a string or number'));
    }
    const requestId = (id ?? null) as string | number | null;
    const isNotification = id === undefined;
    if (message.jsonrpc !== '2.0' || typeof message.method !== 'string') {
      return Promise.resolve(
        isNotification ? null : failure(requestId, JSON_RPC_ERRORS.invalidRequest, 'invalid JSON-RPC 2.0 request'),
      );
    }
    const request = message as unknown as JsonRpcRequest;
    return this.dispatch(request, isNotification);
  }

  private async dispatch(request: JsonRpcRequest, isNotification: boolean): Promise<JsonRpcResponse | null> {
    const id = (request.id ?? null) as string | number | null;
    const reply = (response: JsonRpcResponse): JsonRpcResponse | null => (isNotification ? null : response);

    if (request.method === '$/cancelRequest') {
      const params = isRecord(request.params) ? request.params : {};
      const effectId = typeof params.effectId === 'string' ? params.effectId : undefined;
      const requestId =
        typeof params.requestId === 'string' || typeof params.requestId === 'number'
          ? params.requestId
          : undefined;
      if (effectId !== undefined) {
        this.cancelRequests.push({
          effectId,
          ...(typeof params.reason === 'string' ? { reason: params.reason } : {}),
        });
      }
      this.cancelActive(effectId, requestId);
      return null;
    }

    if (request.method === 'ehabi.initialize') {
      if (this.state.initialized) {
        return reply(failure(id, JSON_RPC_ERRORS.invalidRequest, 'ehabi.initialize was already called'));
      }
      return reply(this.initialize(request.params, id));
    }

    if (!this.state.initialized) {
      return reply(
        failure(id, JSON_RPC_ERRORS.invalidRequest, 'ehabi.initialize must be the first request', {
          code: 'NOT_INITIALIZED',
        }),
      );
    }

    if (request.method === 'log.append') {
      return reply(this.appendLog(request.params, id));
    }

    if (request.method === 'clock.now') {
      if (this.mode === 'replay') {
        const recorded = this.fixtures.clockValue(this.replayClockIndex);
        this.replayClockIndex += 1;
        const nowMs = recorded ?? this.replayNowMs;
        this.replayNowMs = nowMs;
        return reply({ jsonrpc: '2.0', id, result: { nowMs } });
      }
      const nowMs = Date.now();
      this.fixtures.recordClock(nowMs);
      return reply({ jsonrpc: '2.0', id, result: { nowMs } });
    }

    if (request.method === 'inbox.claim') {
      return reply(await this.handleInboxClaim(request.params, id));
    }

    if (request.method === 'permission.ask') {
      return reply(await this.handlePermissionAsk(request.params, id));
    }

    if (request.method === 'question.ask') {
      return reply(await this.handleQuestionAsk(request.params, id));
    }

    if (request.method === 'policy.get') {
      return reply({ jsonrpc: '2.0', id, result: this.getPolicyState() as unknown as JsonValue });
    }

    if (request.method === 'snapshot.create') {
      return reply(await this.handleSnapshotCreate(request.params, id));
    }

    if (request.method === 'snapshot.restore') {
      return reply(await this.handleSnapshotRestore(request.params, id));
    }

    if (request.method === 'compact.summarize') {
      return reply(await this.handleCompactSummarize(request.params, id));
    }

    if (request.method === 'fs.read') {
      return reply(await this.handleFsRead(request.params, id));
    }

    if (request.method === 'fs.write') {
      const result = await this.handleFsWrite(request.params);
      return reply({ jsonrpc: '2.0', id, result: result as unknown as JsonValue });
    }

    if (request.method === 'fs.edit') {
      const result = await this.handleFsEdit(request.params);
      return reply({ jsonrpc: '2.0', id, result: result as unknown as JsonValue });
    }

    if (request.method === 'fs.patch') {
      const result = await this.handleFsPatch(request.params);
      return reply({ jsonrpc: '2.0', id, result: result as unknown as JsonValue });
    }

    if (request.method === 'mcp.list') {
      return reply({ jsonrpc: '2.0', id, result: { tools: this.listMcpTools() } as unknown as JsonValue });
    }

    if (request.method === 'mcp.call') {
      const result = await this.handleMcpCall(request.params);
      return reply({ jsonrpc: '2.0', id, result: result as unknown as JsonValue });
    }

    if (request.method === 'lsp.query') {
      const result = await this.handleLspQuery(request.params);
      return reply({ jsonrpc: '2.0', id, result: result as unknown as JsonValue });
    }

    if (request.method === 'shell.exec') {
      const result = await this.handleShellExec(request.params);
      return reply({ jsonrpc: '2.0', id, result: result as unknown as JsonValue });
    }

    if (request.method === 'llm.call') {
      const response = await this.handleLlmCall(request.params, id);
      return reply(response);
    }

    return reply(failure(id, JSON_RPC_ERRORS.methodNotFound, `unknown method: ${request.method}`));
  }

  close(options: { cancelPending?: boolean; abortActive?: boolean; killJobs?: boolean } = {}): void {
    if (options.killJobs !== false && this.jobs !== undefined && this.state.sessionId !== undefined) {
      this.jobs.killSession(this.state.sessionId, 'shutdown');
    }
    if (options.abortActive === true) {
      for (const controller of this.activeCalls.values()) {
        controller.abort(new Error('server detached'));
      }
      this.activeCalls.clear();
    }
    if (options.cancelPending !== false) {
      for (const entry of [...this.pendingApprovals.values()]) {
        this.pendingApprovals.delete(entry.approvalId);
        this.resolvedApprovals.add(entry.approvalId);
        try {
          this.eventStore?.append(this.state.sessionId as SessionId, [
            { type: 'approval/decided', data: { approvalId: entry.approvalId as never, outcome: 'cancelled' } },
          ]);
        } catch {
          // fail closed even if the audit append fails during shutdown
        }
        entry.resolve({ approvalId: entry.approvalId, outcome: 'cancelled' });
      }
      for (const entry of [...this.pendingQuestions.values()]) {
        this.pendingQuestions.delete(entry.questionId);
        this.resolvedQuestions.add(entry.questionId);
        entry.resolve({ questionId: entry.questionId, answered: false, reason: 'cancelled' });
      }
    }
    this.tools.cleanup();
  }

  listPendingApprovals(): PendingApprovalInfo[] {
    return [...this.pendingApprovals.values()].map((entry) => ({
      approvalId: entry.approvalId,
      ...(entry.callId !== undefined ? { callId: entry.callId } : {}),
      toolName: entry.toolName,
      action: entry.action,
      resource: entry.resource,
      ...(entry.reason !== undefined ? { reason: entry.reason } : {}),
      ...(entry.suggestedRule !== undefined ? { suggestedRule: entry.suggestedRule } : {}),
      createdAt: entry.createdAt,
    }));
  }

  listPendingQuestions(): PendingQuestionInfo[] {
    return [...this.pendingQuestions.values()].map((entry) => ({
      questionId: entry.questionId,
      questions: entry.questions,
      createdAt: entry.createdAt,
    }));
  }

  respondApproval(approvalId: string, input: unknown): ApprovalRespondResult {
    const entry = this.pendingApprovals.get(approvalId);
    if (entry === undefined) {
      if (this.resolvedApprovals.has(approvalId)) {
        return { ok: false, status: 409, code: 'APPROVAL_ALREADY_RESOLVED', message: 'approval was already resolved' };
      }
      return { ok: false, status: 404, code: 'APPROVAL_NOT_FOUND', message: `unknown approval: ${approvalId}` };
    }
    if (!isRecord(input)) {
      return { ok: false, status: 400, code: 'INVALID_BODY', message: 'response body must be an object' };
    }
    const decision = input['decision'];
    let outcome: EhabiApprovalResult['outcome'];
    if (decision === 'allow') outcome = 'allowed-once';
    else if (decision === 'deny') outcome = 'rejected';
    else if (decision === 'cancel') outcome = 'cancelled';
    else {
      return { ok: false, status: 400, code: 'INVALID_DECISION', message: 'decision must be allow, deny or cancel' };
    }

    let savedRule: EhabiSavedRule | undefined;
    if (input['savedRule'] !== undefined) {
      if (outcome !== 'allowed-once') {
        return { ok: false, status: 400, code: 'SAVED_RULE_NOT_ALLOWED', message: 'savedRule requires decision allow' };
      }
      const checked = validateSavedRule(
        input['savedRule'],
        {
          action: entry.action,
          resource: entry.resource,
          ...(entry.suggestedRule !== undefined ? { suggestedRule: entry.suggestedRule } : {}),
          workspaceRoots: this.workspaceRoots,
        },
        input['confirmWildcard'] === true,
      );
      if (!checked.ok) return { ok: false, status: 400, code: checked.code, message: checked.message };
      savedRule = checked.rule;
    }

    const decided = {
      type: 'approval/decided' as const,
      data: {
        approvalId: approvalId as never,
        outcome,
        ...(savedRule !== undefined ? { savedRule } : {}),
      },
    };
    const events: EventInput[] = [decided];
    if (savedRule !== undefined) {
      events.push({
        type: 'permission/rule-added',
        data: {
          ruleId: `rule_${randomUUID()}` as never,
          action: savedRule.action,
          resource: savedRule.resource,
          sourceApprovalId: approvalId as never,
          scope: 'project',
          createdAt: Date.now(),
        },
      });
    }
    try {
      this.eventStore?.append(this.state.sessionId as SessionId, events);
    } catch (error) {
      return { ok: false, status: 500, code: 'LOG_APPEND_FAILED', message: (error as Error).message };
    }
    this.pendingApprovals.delete(approvalId);
    this.resolvedApprovals.add(approvalId);
    const result: EhabiApprovalResult = {
      approvalId,
      outcome,
      ...(savedRule !== undefined ? { savedRule } : {}),
      policyDigest: this.currentPolicyDigest(),
    };
    this.fixtures.recordEffect(entry.fixtureKey, result);
    entry.resolve(result);
    return { ok: true, result };
  }

  answerQuestion(questionId: string, input: unknown): QuestionAnswerResult {
    const entry = this.pendingQuestions.get(questionId);
    if (entry === undefined) {
      if (this.resolvedQuestions.has(questionId)) {
        return { ok: false, status: 409, code: 'QUESTION_ALREADY_ANSWERED', message: 'question was already answered' };
      }
      return { ok: false, status: 404, code: 'QUESTION_NOT_FOUND', message: `unknown question: ${questionId}` };
    }
    if (!isRecord(input) || !('answer' in input)) {
      return { ok: false, status: 400, code: 'INVALID_ANSWER', message: 'body requires an answer field' };
    }
    const answer = input['answer'];
    try {
      JSON.stringify(answer);
    } catch {
      return { ok: false, status: 400, code: 'INVALID_ANSWER', message: 'answer must be JSON-serializable' };
    }
    try {
      this.eventStore?.append(this.state.sessionId as SessionId, [
        { type: 'question/answered', data: { questionId, answer: answer as JsonValue } },
      ]);
    } catch (error) {
      return { ok: false, status: 500, code: 'LOG_APPEND_FAILED', message: (error as Error).message };
    }
    this.pendingQuestions.delete(questionId);
    this.resolvedQuestions.add(questionId);
    const result: EhabiQuestionResult = { questionId, answered: true, answer };
    this.fixtures.recordEffect(entry.fixtureKey, result);
    entry.resolve(result);
    return { ok: true, result };
  }

  private async handlePermissionAsk(params: unknown, id: string | number | null): Promise<JsonRpcResponse> {
    if (this.eventStore === undefined) {
      return failure(id, JSON_RPC_ERRORS.internalError, 'event store is not configured', {
        code: 'EVENT_STORE_UNAVAILABLE',
      });
    }
    const sessionId = this.state.sessionId;
    if (sessionId === undefined) {
      return failure(id, JSON_RPC_ERRORS.invalidRequest, 'session is not initialized');
    }
    if (!isRecord(params) || typeof params['toolName'] !== 'string' || typeof params['action'] !== 'string' || typeof params['resource'] !== 'string') {
      return failure(id, JSON_RPC_ERRORS.invalidParams, 'permission.ask requires toolName, action and resource strings');
    }
    const toolName = params['toolName'];
    const action = params['action'];
    const resource = params['resource'];
    const callId = typeof params['callId'] === 'string' ? params['callId'] : undefined;
    const reason = typeof params['reason'] === 'string' ? params['reason'] : undefined;
    let suggestedRule: EhabiSavedRule | undefined;
    if (params['suggestedRule'] !== undefined) {
      const rawRule = params['suggestedRule'];
      if (!isRecord(rawRule) || typeof rawRule['action'] !== 'string' || typeof rawRule['resource'] !== 'string') {
        return failure(id, JSON_RPC_ERRORS.invalidParams, 'suggestedRule must be {action, resource} strings');
      }
      suggestedRule = { action: rawRule['action'], resource: rawRule['resource'] };
    }
    const fixtureKey = effectFixtureKey('permission.ask', params);
    const approvalId = `apr_${randomUUID()}`;

    if (this.mode === 'replay') {
      const recordedRaw = this.fixtures.getEffect(fixtureKey);
      const recorded = isRecord(recordedRaw) ? recordedRaw : undefined;
      const replayApprovalId =
        typeof recorded?.['approvalId'] === 'string' ? recorded['approvalId'] : approvalId;
      const rawOutcome = recorded?.['outcome'];
      const replayOutcome: EhabiApprovalResult['outcome'] =
        rawOutcome === 'allowed-once' || rawOutcome === 'rejected' || rawOutcome === 'cancelled' || rawOutcome === 'unavailable'
          ? rawOutcome
          : 'unavailable';
      const rawSavedRule = recorded?.['savedRule'];
      const replaySavedRule: EhabiSavedRule | undefined =
        isRecord(rawSavedRule) && typeof rawSavedRule['action'] === 'string' && typeof rawSavedRule['resource'] === 'string'
          ? { action: rawSavedRule['action'], resource: rawSavedRule['resource'] }
          : undefined;
      const events: EventInput[] = [
        {
          type: 'approval/asked',
          data: {
            approvalId: replayApprovalId as never,
            ...(callId !== undefined ? { callId: callId as never } : {}),
            toolName,
            ...(reason !== undefined ? { reason } : {}),
          },
        },
        {
          type: 'approval/decided',
          data: {
            approvalId: replayApprovalId as never,
            outcome: replayOutcome,
            ...(replaySavedRule !== undefined ? { savedRule: replaySavedRule } : {}),
          },
        },
      ];
      if (replaySavedRule !== undefined) {
        const exists = this.currentPolicySnapshot().savedRules.some(
          (rule) => rule.action === replaySavedRule.action && rule.resource === replaySavedRule.resource,
        );
        if (!exists) {
          events.push({
            type: 'permission/rule-added',
            data: {
              ruleId: `rule_${replayApprovalId}` as never,
              action: replaySavedRule.action,
              resource: replaySavedRule.resource,
              sourceApprovalId: replayApprovalId as never,
              scope: 'project',
              createdAt: Date.now(),
            },
          });
        }
      }
      try {
        this.eventStore.append(sessionId, events);
      } catch (error) {
        return failure(id, JSON_RPC_ERRORS.internalError, `cannot log replay approval: ${(error as Error).message}`);
      }
      const result: EhabiApprovalResult = {
        approvalId: replayApprovalId,
        outcome: replayOutcome,
        ...(replaySavedRule !== undefined ? { savedRule: replaySavedRule } : {}),
        policyDigest: this.currentPolicyDigest(),
      };
      return { jsonrpc: '2.0', id, result: result as unknown as JsonValue };
    }

    if (this.mode === 'dry-run') {
      const simulatedDecision = this.simulatedPolicyDecision(action, resource);
      const outcome: EhabiApprovalResult['outcome'] = simulatedDecision === 'would_deny' ? 'rejected' : 'allowed-once';
      const askedEvent: EventInput = {
        type: 'approval/asked',
        data: {
          approvalId: approvalId as never,
          ...(callId !== undefined ? { callId: callId as never } : {}),
          toolName,
          ...(reason !== undefined ? { reason } : {}),
        },
      };
      const decidedEvent: EventInput = {
        type: 'approval/decided',
        data: {
          approvalId: approvalId as never,
          outcome,
          simulatedDecision,
        } as never,
      };
      try {
        this.eventStore.append(sessionId, [askedEvent, decidedEvent]);
      } catch (error) {
        return failure(id, JSON_RPC_ERRORS.internalError, `cannot log simulated approval: ${(error as Error).message}`);
      }
      const result: EhabiApprovalResult = {
        approvalId,
        outcome,
        policyDigest: this.currentPolicyDigest(),
        simulated: true,
        simulatedDecision,
      };
      this.fixtures.recordEffect(fixtureKey, result);
      return { jsonrpc: '2.0', id, result: result as unknown as JsonValue };
    }

    const askedEvent: EventInput = {
      type: 'approval/asked',
      data: {
        approvalId: approvalId as never,
        ...(callId !== undefined ? { callId: callId as never } : {}),
        toolName,
        ...(reason !== undefined ? { reason } : {}),
      },
    };
    try {
      this.eventStore.append(sessionId, [askedEvent]);
    } catch (error) {
      return failure(id, JSON_RPC_ERRORS.internalError, `cannot log approval/asked: ${(error as Error).message}`);
    }
    if (this.approvalPolicy === 'never') {
      try {
        this.eventStore.append(sessionId, [
          { type: 'approval/decided', data: { approvalId: approvalId as never, outcome: 'rejected' } },
        ]);
      } catch (error) {
        return failure(id, JSON_RPC_ERRORS.internalError, `cannot log approval/decided: ${(error as Error).message}`);
      }
      const result: EhabiApprovalResult = {
        approvalId,
        outcome: 'rejected',
        policyDigest: this.currentPolicyDigest(),
      };
      this.fixtures.recordEffect(fixtureKey, result);
      return { jsonrpc: '2.0', id, result: result as unknown as JsonValue };
    }
    const result = await new Promise<EhabiApprovalResult>((resolvePromise) => {
      this.pendingApprovals.set(approvalId, {
        approvalId,
        fixtureKey,
        ...(callId !== undefined ? { callId } : {}),
        toolName,
        action,
        resource,
        ...(reason !== undefined ? { reason } : {}),
        ...(suggestedRule !== undefined ? { suggestedRule } : {}),
        createdAt: Date.now(),
        resolve: resolvePromise,
      });
    });
    return { jsonrpc: '2.0', id, result: result as unknown as JsonValue };
  }

  private async handleQuestionAsk(params: unknown, id: string | number | null): Promise<JsonRpcResponse> {
    if (this.eventStore === undefined) {
      return failure(id, JSON_RPC_ERRORS.internalError, 'event store is not configured', {
        code: 'EVENT_STORE_UNAVAILABLE',
      });
    }
    const sessionId = this.state.sessionId;
    if (sessionId === undefined) {
      return failure(id, JSON_RPC_ERRORS.invalidRequest, 'session is not initialized');
    }
    if (!isRecord(params) || !Array.isArray(params['questions']) || params['questions'].length === 0) {
      return failure(id, JSON_RPC_ERRORS.invalidParams, 'question.ask requires a non-empty questions array');
    }
    const questions = params['questions'];
    const fixtureKey = effectFixtureKey('question.ask', params);

    if (this.mode === 'replay') {
      const recordedRaw = this.fixtures.getEffect(fixtureKey);
      const recorded = isRecord(recordedRaw) ? recordedRaw : undefined;
      const questionId =
        typeof recorded?.['questionId'] === 'string' ? recorded['questionId'] : `q_${randomUUID()}`;
      const answered = recorded?.['answered'] === true;
      const replay: EhabiQuestionResult = {
        questionId,
        answered,
        ...(recorded !== undefined && 'answer' in recorded ? { answer: recorded['answer'] } : {}),
        ...(typeof recorded?.['reason'] === 'string' ? { reason: recorded['reason'] } : {}),
      };
      const events: EventInput[] = [
        { type: 'question/asked', data: { questionId, questions: questions as JsonValue[] } },
      ];
      if (answered) {
        events.push({ type: 'question/answered', data: { questionId, answer: recorded?.['answer'] as JsonValue } });
      }
      try {
        this.eventStore.append(sessionId, events);
      } catch (error) {
        return failure(id, JSON_RPC_ERRORS.internalError, `cannot log replay question: ${(error as Error).message}`);
      }
      return { jsonrpc: '2.0', id, result: replay as unknown as JsonValue };
    }

    if (this.mode === 'dry-run') {
      const questionId = `q_${randomUUID()}`;
      try {
        this.eventStore.append(sessionId, [
          { type: 'question/asked', data: { questionId, questions: questions as JsonValue[] } },
        ]);
      } catch (error) {
        return failure(id, JSON_RPC_ERRORS.internalError, `cannot log question/asked: ${(error as Error).message}`);
      }
      const result: EhabiQuestionResult = { questionId, answered: false, reason: 'dry-run' };
      this.fixtures.recordEffect(fixtureKey, result);
      return { jsonrpc: '2.0', id, result: result as unknown as JsonValue };
    }

    const questionId = `q_${randomUUID()}`;
    try {
      this.eventStore.append(sessionId, [
        { type: 'question/asked', data: { questionId, questions: questions as JsonValue[] } },
      ]);
    } catch (error) {
      return failure(id, JSON_RPC_ERRORS.internalError, `cannot log question/asked: ${(error as Error).message}`);
    }
    const result = await new Promise<EhabiQuestionResult>((resolvePromise) => {
      this.pendingQuestions.set(questionId, {
        questionId,
        questions,
        fixtureKey,
        createdAt: Date.now(),
        resolve: resolvePromise,
      });
    });
    return { jsonrpc: '2.0', id, result: result as unknown as JsonValue };
  }

  private cancelActive(effectId?: string, requestId?: string | number): void {
    const controllers = new Set<AbortController>();
    if (effectId !== undefined) {
      const controller = this.activeCalls.get(`effect:${effectId}`);
      if (controller !== undefined) controllers.add(controller);
    }
    if (requestId !== undefined) {
      const controller = this.activeCalls.get(`request:${String(requestId)}`);
      if (controller !== undefined) controllers.add(controller);
    }
    for (const controller of controllers) {
      controller.abort(new Error('cancelled by client'));
    }
  }

  /**
   * EHABI inbox.claim (§2.5): read-only selection of the next eligible admitted
   * input with optional long-poll (waitMs up to 30s). The kernel logs
   * user/message with inputId; EventStore.append promotes the row atomically.
   */
  private async handleCompactSummarize(params: unknown, id: string | number | null): Promise<JsonRpcResponse> {
    if (
      !isRecord(params) ||
      !Array.isArray(params['texts']) ||
      params['texts'].length === 0 ||
      !params['texts'].every((item) => typeof item === 'string')
    ) {
      return failure(id, JSON_RPC_ERRORS.invalidParams, 'compact.summarize requires a non-empty texts[] array of strings');
    }
    const texts = params['texts'] as string[];
    const fixtureKey = effectFixtureKey('compact.summarize', params);
    if (this.mode === 'replay') {
      const recorded = this.fixtures.getEffect(fixtureKey);
      const result =
        recorded ??
        ({ summary: buildMechanicalSummary(texts), strategy: 'mechanical' } as const);
      return { jsonrpc: '2.0', id, result: result as unknown as JsonValue };
    }
    let result: { summary: string; strategy: 'model' | 'mechanical' } = {
      summary: buildMechanicalSummary(texts),
      strategy: 'mechanical',
    };
    if (this.chatAdapter !== undefined) {
      try {
        const assembler = new BlockAssembler();
        let sawFinish = false;
        const prompt =
          'Summarize the following compacted conversation context for a coding agent. Keep file paths, commands, decisions, and open tasks. Be concise.\n\n' +
          texts.join('\n---\n');
        for await (const chunk of this.chatAdapter.stream({
          config: { provider: 'deepseek', model: 'deepseek-chat', thinkingMode: 'off' },
          messages: [
            {
              id: 'msg_compact',
              role: 'user',
              content: [{ type: 'text', text: prompt }],
              source: { kind: 'runtime-context' },
            },
          ] as unknown as DeepSeekCallRequest['messages'],
          replayPolicy: 'normal',
        })) {
          assembler.push(chunk);
          if (chunk.type === 'finish') sawFinish = true;
        }
        if (sawFinish) {
          const assembled = assembler.result();
          if (assembled.finishReason === 'stop') {
            const text = assembled.blocks
              .filter((block): block is Extract<typeof block, { type: 'text' }> => block.type === 'text')
              .map((block) => block.text)
              .join('')
              .trim();
            if (text.length > 0) result = { summary: text, strategy: 'model' };
          }
        }
      } catch {
        // Mechanical fallback is used when the auxiliary summarization call fails.
      }
    }
    this.fixtures.recordEffect(fixtureKey, result);
    return { jsonrpc: '2.0', id, result: result as unknown as JsonValue };
  }

  private async handleSnapshotCreate(params: unknown, id: string | number | null): Promise<JsonRpcResponse> {
    if (this.eventStore === undefined || this.snapshots === undefined) {
      return failure(id, JSON_RPC_ERRORS.internalError, 'event store is not configured', {
        code: 'EVENT_STORE_UNAVAILABLE',
      });
    }
    const sessionId = this.state.sessionId;
    if (sessionId === undefined) {
      return failure(id, JSON_RPC_ERRORS.invalidRequest, 'session is not initialized');
    }
    if (
      !isRecord(params) ||
      typeof params['turn'] !== 'number' ||
      !Number.isInteger(params['turn']) ||
      params['turn'] < 0 ||
      typeof params['step'] !== 'number' ||
      !Number.isInteger(params['step']) ||
      params['step'] < 1 ||
      (params['phase'] !== 'pre' && params['phase'] !== 'post')
    ) {
      return failure(id, JSON_RPC_ERRORS.invalidParams, 'snapshot.create requires integer turn, step and phase "pre"|"post"');
    }
    const turn = params['turn'];
    const step = params['step'];
    const phase = params['phase'];
    const fixtureKey = effectFixtureKey('snapshot.create', params);
    if (this.mode === 'replay') {
      const recorded = this.fixtures.getEffect(fixtureKey);
      const result =
        recorded ??
        {
          ok: false,
          error: { code: 'REPLAY_MISMATCH', message: 'no recorded snapshot.create outcome for this request' },
        };
      if (result !== null && typeof result === 'object' && !Array.isArray(result)) {
        const record = result as { ok?: unknown; snapshotId?: unknown; repoOid?: unknown };
        if (record.ok === true && typeof record.snapshotId === 'string' && typeof record.repoOid === 'string') {
          try {
            this.eventStore.append(sessionId, [
              {
                type: 'snapshot/created',
                data: {
                  snapshotId: record.snapshotId as never,
                  turn,
                  step,
                  phase,
                  repoOid: record.repoOid,
                },
              },
            ]);
          } catch (error) {
            return failure(id, JSON_RPC_ERRORS.internalError, `cannot log replay snapshot: ${(error as Error).message}`);
          }
        }
      }
      return { jsonrpc: '2.0', id, result: result as unknown as JsonValue };
    }
    if (this.mode === 'dry-run') {
      const result = {
        ok: true,
        simulated: true,
        snapshotId: `snap_sim_${randomUUID()}`,
        preview: {
          summary: `would create ${phase} snapshot for turn ${turn} step ${step}`,
          policyDecision: 'would_allow',
        },
      };
      this.fixtures.recordEffect(fixtureKey, result);
      return { jsonrpc: '2.0', id, result: result as unknown as JsonValue };
    }
    const tokenCheck = this.tools.capabilityVerifier.verifyAndConsume(
      {
        sessionId,
        effectKind: 'Snapshot',
        op: 'create',
        resource: this.workspaceRoots[0] ?? '',
        write: false,
        policyDigest: this.currentPolicyDigest(),
      },
      params['token'],
    );
    const result = tokenCheck.ok
      ? this.snapshots.createSnapshot(sessionId, { turn, step, phase })
      : { ok: false, error: { code: tokenCheck.code, message: tokenCheck.message } };
    this.fixtures.recordEffect(fixtureKey, result);
    return { jsonrpc: '2.0', id, result: result as unknown as JsonValue };
  }

  private async handleSnapshotRestore(params: unknown, id: string | number | null): Promise<JsonRpcResponse> {
    if (this.eventStore === undefined || this.snapshots === undefined) {
      return failure(id, JSON_RPC_ERRORS.internalError, 'event store is not configured', {
        code: 'EVENT_STORE_UNAVAILABLE',
      });
    }
    const sessionId = this.state.sessionId;
    if (sessionId === undefined) {
      return failure(id, JSON_RPC_ERRORS.invalidRequest, 'session is not initialized');
    }
    if (
      !isRecord(params) ||
      typeof params['snapshotId'] !== 'string' ||
      params['snapshotId'].length === 0 ||
      !Array.isArray(params['paths']) ||
      !params['paths'].every((item) => typeof item === 'string')
    ) {
      return failure(id, JSON_RPC_ERRORS.invalidParams, 'snapshot.restore requires snapshotId and paths[] of strings');
    }
    const snapshotId = params['snapshotId'];
    const paths = params['paths'] as string[];
    const fixtureKey = effectFixtureKey('snapshot.restore', params);
    if (this.mode === 'replay') {
      const recorded = this.fixtures.getEffect(fixtureKey);
      const result =
        recorded ??
        {
          ok: false,
          error: { code: 'REPLAY_MISMATCH', message: 'no recorded snapshot.restore outcome for this request' },
        };
      return { jsonrpc: '2.0', id, result: result as unknown as JsonValue };
    }
    if (this.mode === 'dry-run') {
      const record = this.snapshots.getSnapshot(sessionId, snapshotId);
      const result = {
        ok: record !== undefined,
        simulated: true,
        snapshotId,
        restored: record !== undefined ? paths : [],
        deleted: [],
        ...(record !== undefined
          ? { preview: { summary: `would restore ${paths.length} path(s) from snapshot ${snapshotId}`, target: snapshotId } }
          : { error: { code: 'SNAPSHOT_NOT_FOUND', message: `unknown snapshot: ${snapshotId}` } }),
      };
      this.fixtures.recordEffect(fixtureKey, result);
      return { jsonrpc: '2.0', id, result: result as unknown as JsonValue };
    }
    const tokenCheck = this.tools.capabilityVerifier.verifyAndConsume(
      {
        sessionId,
        effectKind: 'Snapshot',
        op: 'restore',
        resource: snapshotId,
        write: false,
        policyDigest: this.currentPolicyDigest(),
      },
      params['token'],
    );
    const snapshot = this.snapshots.getSnapshot(sessionId, snapshotId);
    const result = !tokenCheck.ok
      ? { ok: false, error: { code: tokenCheck.code, message: tokenCheck.message } }
      : snapshot === undefined
        ? { ok: false, error: { code: 'SNAPSHOT_NOT_FOUND', message: `unknown snapshot: ${snapshotId}` } }
        : (() => {
            const outcome = this.snapshots!.restorePaths(sessionId, snapshot.repoOid, paths);
            return outcome.ok
              ? { ok: true, snapshotId, restored: outcome.restored, deleted: outcome.deleted }
              : {
                  ok: false,
                  snapshotId,
                  restored: outcome.restored,
                  deleted: outcome.deleted,
                  error: outcome.error,
                };
          })();
    this.fixtures.recordEffect(fixtureKey, result);
    return { jsonrpc: '2.0', id, result: result as unknown as JsonValue };
  }

  private async handleInboxClaim(params: unknown, id: string | number | null): Promise<JsonRpcResponse> {
    if (this.eventStore === undefined) {
      return failure(id, JSON_RPC_ERRORS.internalError, 'event store is not configured', {
        code: 'EVENT_STORE_UNAVAILABLE',
      });
    }
    const sessionId = this.state.sessionId;
    if (sessionId === undefined) {
      return failure(id, JSON_RPC_ERRORS.invalidRequest, 'session is not initialized');
    }
    let boundary: 'step' | 'idle' = 'idle';
    let waitMs = 0;
    if (params !== undefined && !isRecord(params)) {
      return failure(id, JSON_RPC_ERRORS.invalidParams, 'inbox.claim params must be an object');
    }
    const raw = isRecord(params) ? params : {};
    if (raw.boundary !== undefined) {
      if (raw.boundary !== 'step' && raw.boundary !== 'idle') {
        return failure(id, JSON_RPC_ERRORS.invalidParams, 'boundary must be "step" or "idle"');
      }
      boundary = raw.boundary;
    }
    if (raw.waitMs !== undefined) {
      if (typeof raw.waitMs !== 'number' || !Number.isInteger(raw.waitMs) || raw.waitMs < 0 || raw.waitMs > 30000) {
        return failure(id, JSON_RPC_ERRORS.invalidParams, 'waitMs must be an integer in 0..30000');
      }
      waitMs = raw.waitMs;
    }
    const toResult = (row: ReturnType<EventStore['peekInput']>): JsonValue => {
      if (row === null) return {};
      const text =
        typeof row.content === 'object' && row.content !== null
          ? ((row.content as Record<string, unknown>)['text'] as string | undefined) ?? ''
          : '';
      const sourceKind =
        typeof row.source === 'object' && row.source !== null && !Array.isArray(row.source)
          ? (row.source as { kind?: unknown }).kind
          : undefined;
      return {
        input: {
          inputId: row.inputId,
          delivery: row.delivery,
          kind: row.kind,
          ...(typeof sourceKind === 'string' ? { sourceKind } : {}),
          text,
          admittedSeq: row.admittedSeq,
        },
      };
    };
    let row = this.eventStore.peekInput(sessionId, boundary);
    if (row === null && waitMs > 0) {
      const deadline = Date.now() + waitMs;
      for (;;) {
        const remaining = deadline - Date.now();
        if (remaining <= 0) break;
        await new Promise<void>((resolve) => {
          let settled = false;
          let timer: NodeJS.Timeout | undefined;
          let unsubscribe: (() => void) | undefined;
          const finish = (): void => {
            if (settled) return;
            settled = true;
            if (timer !== undefined) clearTimeout(timer);
            unsubscribe?.();
            resolve();
          };
          unsubscribe = this.eventStore?.onEvent((eventSessionId, event) => {
            if (eventSessionId === sessionId && event.type === 'input/admitted') finish();
          });
          timer = setTimeout(finish, remaining);
        });
        row = this.eventStore.peekInput(sessionId, boundary);
        if (row !== null) break;
      }
    }
    return { jsonrpc: '2.0', id, result: toResult(row) };
  }

  private appendLog(params: unknown, id: string | number | null): JsonRpcSuccess | JsonRpcFailure {
    if (this.eventStore === undefined) {
      return failure(id, JSON_RPC_ERRORS.internalError, 'event store is not configured', {
        code: 'EVENT_STORE_UNAVAILABLE',
      });
    }
    const sessionId = this.state.sessionId;
    if (sessionId === undefined) {
      return failure(id, JSON_RPC_ERRORS.invalidRequest, 'session is not initialized');
    }
    if (!isRecord(params) || !Array.isArray(params.events)) {
      return failure(id, JSON_RPC_ERRORS.invalidParams, 'log.append requires params.events array');
    }
    if (params.barrier !== undefined && typeof params.barrier !== 'boolean') {
      return failure(id, JSON_RPC_ERRORS.invalidParams, 'params.barrier must be boolean');
    }
    try {
      const events = (params.events as EventInput[]).map((event) => this.stampEventForMode(event));
      for (const event of events) {
        if (!isRecord(event) || typeof event.type !== 'string' || !('data' in event)) {
          throw new Error('each event requires type and data');
        }
        validateEventInput(event as EventInput);
      }
      // EventStore runs with synchronous=FULL and commits one transaction per
      // call, so every append is already a durability barrier (barrier flag is
      // accepted for forward compatibility).
      const seqs = this.eventStore.append(sessionId, events);
      return { jsonrpc: '2.0', id, result: { seqs } };
    } catch (error) {
      return failure(id, JSON_RPC_ERRORS.invalidParams, (error as Error).message, {
        code: 'INVALID_EVENT',
      });
    }
  }

  private async verifyFreshReadForEdit(
    rawPath: unknown,
  ): Promise<{ ok: true } | { ok: false; error: { code: string; message: string } }> {
    if (typeof rawPath !== 'string') return { ok: true };
    const sessionId = this.state.sessionId;
    if (sessionId === undefined || this.eventStore === undefined) {
      return {
        ok: false,
        error: { code: 'STALE_READ', message: 'read-before-edit requires an initialized event store' },
      };
    }
    const resolved = await resolveWorkspacePath(this.workspaceRoots, rawPath, { allowMissing: false });
    if (!resolved.ok) return { ok: false, error: resolved.error };
    let current: string;
    try {
      current = readFileSync(resolved.path, 'utf8');
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code === 'ENOENT') {
        return { ok: false, error: { code: 'NOT_FOUND', message: 'file not found in workspace' } };
      }
      return { ok: true };
    }
    const currentHash = sha256Text(current);
    const events = this.eventStore.readAll(sessionId);
    for (let i = events.length - 1; i >= 0; i -= 1) {
      const event = events[i];
      if (event === undefined || event.type !== 'fs/observed') continue;
      const data = event.data as { path?: unknown; contentHash?: unknown };
      if (data.path !== resolved.path) continue;
      if (data.contentHash === currentHash) return { ok: true };
      return {
        ok: false,
        error: { code: 'STALE_READ', message: 'file changed since last read; read it again before editing' },
      };
    }
    return { ok: false, error: { code: 'STALE_READ', message: 'file must be read before editing' } };
  }

  private async handleFsRead(params: unknown, id: string | number | null): Promise<JsonRpcResponse> {
    if (!isRecord(params) || typeof params.path !== 'string' || params.path.length === 0) {
      return failure(id, JSON_RPC_ERRORS.invalidParams, 'fs.read requires params.path');
    }
    const key = effectFixtureKey('fs.read', params);
    if (this.mode === 'replay') {
      const recorded = this.fixtures.getEffect(key);
      const result: EhabiReadResult =
        recorded !== undefined
          ? (recorded as unknown as EhabiReadResult)
          : { ok: false, error: { code: 'REPLAY_MISMATCH', message: `no recorded fs.read outcome for ${params.path}` } };
      return { jsonrpc: '2.0', id, result: result as unknown as JsonValue };
    }
    const sessionId = this.state.sessionId ?? '';
    const resolved = await resolveWorkspacePath(this.workspaceRoots, params.path, { allowMissing: true });
    let result: EhabiReadResult;
    if (!resolved.ok) {
      result = { ok: false, error: resolved.error };
    } else {
      const tokenCheck = this.tools.capabilityVerifier.verifyAndConsume(
        {
          sessionId,
          effectKind: 'FsRead',
          op: 'read',
          resource: resolved.path,
          write: false,
          policyDigest: this.currentPolicyDigest(),
        },
        params['token'],
      );
      result = tokenCheck.ok
        ? await this.tools.read(params.path)
        : { ok: false, error: { code: tokenCheck.code, message: tokenCheck.message } };
    }
    if (
      result.ok &&
      this.eventStore !== undefined &&
      this.state.sessionId !== undefined &&
      typeof params['callId'] === 'string' &&
      typeof result.path === 'string' &&
      typeof result.content === 'string'
    ) {
      let mtimeNs = 0;
      try {
        mtimeNs = Number(statSync(result.path, { bigint: true }).mtimeNs);
      } catch {
        // mtime is advisory metadata for fs/observed
      }
      this.eventStore.append(this.state.sessionId, [
        {
          type: 'fs/observed',
          data: {
            path: result.path,
            contentHash: sha256Text(result.content),
            size: Buffer.byteLength(result.content, 'utf8'),
            mtimeNs,
            callId: params['callId'] as never,
          },
        },
      ]);
      // Spill oversized model reads at insertion (§6.2); internal pre-reads omit callId and stay intact.
      const spilled = maybeSpillOutput(this.blobStore, this.eventStore, result.content, {
        kind: 'read-output',
        ...(this.spillMaxLines !== undefined ? { maxLines: this.spillMaxLines } : {}),
        ...(this.spillMaxBytes !== undefined ? { maxBytes: this.spillMaxBytes } : {}),
      });
      if (spilled.spilled) {
        result = { ...result, content: spilled.text };
      }
    }
    this.fixtures.recordEffect(key, result);
    return { jsonrpc: '2.0', id, result: result as unknown as JsonValue };
  }

  private async handleFsWrite(params: unknown): Promise<unknown> {
    const key = effectFixtureKey('fs.write', params);
    if (this.mode === 'replay') {
      const recorded = this.fixtures.getEffect(key);
      return (
        recorded ?? {
          ok: false,
          error: { code: 'REPLAY_MISMATCH', message: 'no recorded fs.write outcome for this request' },
        }
      );
    }
    const sessionId = this.state.sessionId ?? '';
    if (this.mode === 'dry-run') {
      const resource = isRecord(params) && typeof params.path === 'string' ? params.path : '';
      const decision = this.simulatedPolicyDecision('write', resource);
      const result = await this.tools.simulateWrite(params, sessionId, decision, this.currentPolicyDigest());
      this.fixtures.recordEffect(key, result);
      return result;
    }
    const result = await this.tools.write(params, sessionId, this.currentPolicyDigest());
    this.fixtures.recordEffect(key, result);
    return result;
  }

  private async handleFsEdit(params: unknown): Promise<unknown> {
    const key = effectFixtureKey('fs.edit', params);
    if (this.mode === 'replay') {
      const recorded = this.fixtures.getEffect(key);
      return (
        recorded ?? {
          ok: false,
          error: { code: 'REPLAY_MISMATCH', message: 'no recorded fs.edit outcome for this request' },
        }
      );
    }
    const sessionId = this.state.sessionId ?? '';
    const fresh = await this.verifyFreshReadForEdit(isRecord(params) ? params['path'] : undefined);
    if (!fresh.ok) {
      const result = { ok: false, error: fresh.error };
      this.fixtures.recordEffect(key, result);
      return result;
    }
    if (this.mode === 'dry-run') {
      const resource = isRecord(params) && typeof params.path === 'string' ? params.path : '';
      const decision = this.simulatedPolicyDecision('edit', resource);
      const result = await this.tools.simulateEdit(params, sessionId, decision, this.currentPolicyDigest());
      this.fixtures.recordEffect(key, result);
      return result;
    }
    const result = await this.tools.edit(params, sessionId, this.currentPolicyDigest());
    this.fixtures.recordEffect(key, result);
    return result;
  }

  private listMcpTools(): Array<{ name: string; description: string; parametersJson: string }> {
    if (this.mcp === undefined) return [];
    return this.mcp.toToolSchemas().map((tool) => ({
      name: tool.name,
      description: tool.description,
      parametersJson: JSON.stringify(tool.parameters ?? { type: 'object', properties: {} }),
    }));
  }

  private async handleMcpCall(params: unknown): Promise<unknown> {
    const key = effectFixtureKey('mcp.call', params);
    if (this.mode === 'replay') {
      const recorded = this.fixtures.getEffect(key);
      return (
        recorded ?? {
          ok: false,
          error: { code: 'REPLAY_MISMATCH', message: 'no recorded mcp.call outcome for this request' },
        }
      );
    }
    if (!isRecord(params) || typeof params['name'] !== 'string' || params['name'].length === 0) {
      const result = { ok: false, error: { code: 'INVALID_ARGS', message: 'mcp.call requires a non-empty tool name' } };
      this.fixtures.recordEffect(key, result);
      return result;
    }
    const name = params['name'];
    const args = ('arguments' in params ? params['arguments'] : {}) as JsonValue;
    const sessionId = this.state.sessionId ?? '';
    const tokenCheck = this.tools.capabilityVerifier.verifyAndConsume(
      {
        sessionId,
        effectKind: 'NetFetch',
        op: 'mcp',
        resource: name,
        write: true,
        policyDigest: this.currentPolicyDigest(),
      },
      params['token'],
    );
    if (!tokenCheck.ok) {
      const result = { ok: false, error: { code: tokenCheck.code, message: tokenCheck.message } };
      this.fixtures.recordEffect(key, result);
      return result;
    }
    if (this.mode === 'dry-run') {
      const result = { ok: true, simulated: true, content: `simulated mcp call ${name}` };
      this.fixtures.recordEffect(key, result);
      return result;
    }
    if (this.mcp === undefined) {
      const result = { ok: false, error: { code: 'MCP_UNAVAILABLE', message: 'MCP client is not configured' } };
      this.fixtures.recordEffect(key, result);
      return result;
    }
    const outcome = await this.mcp.callTool(name, args);
    const result = outcome.ok
      ? {
          ok: true,
          content: typeof outcome.content === 'string' ? outcome.content : JSON.stringify(outcome.content ?? ''),
          isError: outcome.isError === true,
        }
      : {
          ok: false,
          error: {
            code: outcome.error?.code ?? 'MCP_ERROR',
            message: outcome.error?.message ?? 'MCP tool call failed',
          },
          ...(outcome.content !== undefined
            ? { content: typeof outcome.content === 'string' ? outcome.content : JSON.stringify(outcome.content) }
            : {}),
        };
    this.fixtures.recordEffect(key, result);
    return result;
  }

  private async handleLspQuery(params: unknown): Promise<unknown> {
    const key = effectFixtureKey('lsp.query', params);
    if (this.mode === 'replay') {
      const recorded = this.fixtures.getEffect(key);
      return (
        recorded ?? {
          ok: false,
          error: { code: 'REPLAY_MISMATCH', message: 'no recorded lsp.query outcome for this request' },
        }
      );
    }
    if (!isRecord(params) || typeof params['op'] !== 'string' || typeof params['path'] !== 'string' || params['path'].length === 0) {
      const result = { ok: false, error: { code: 'INVALID_ARGS', message: 'lsp.query requires op and path strings' } };
      this.fixtures.recordEffect(key, result);
      return result;
    }
    const op = params['op'] as LspQueryOp;
    const rawPath = params['path'];
    const resolved = await resolveWorkspacePath(this.workspaceRoots, rawPath, { allowMissing: false });
    if (!resolved.ok) {
      const result = { ok: false, error: { code: 'PATH_DENIED', message: resolved.error.message } };
      this.fixtures.recordEffect(key, result);
      return result;
    }
    const sessionId = this.state.sessionId ?? '';
    const tokenCheck = this.tools.capabilityVerifier.verifyAndConsume(
      {
        sessionId,
        effectKind: 'LspQuery',
        op: 'query',
        resource: resolved.path,
        write: false,
        policyDigest: this.currentPolicyDigest(),
      },
      params['token'],
    );
    if (!tokenCheck.ok) {
      const result = { ok: false, error: { code: tokenCheck.code, message: tokenCheck.message } };
      this.fixtures.recordEffect(key, result);
      return result;
    }
    if (this.mode === 'dry-run') {
      const result = {
        ok: true,
        simulated: true,
        path: resolved.path,
        content: `simulated lsp ${op} on ${resolved.path}`,
      };
      this.fixtures.recordEffect(key, result);
      return result;
    }
    if (this.lsp === undefined || !this.lsp.hasServers()) {
      const result = { ok: false, error: { code: 'LSP_UNAVAILABLE', message: 'no LSP server is configured' } };
      this.fixtures.recordEffect(key, result);
      return result;
    }
    const outcome = await this.lsp.query(this.workspaceRoots, {
      op,
      path: resolved.path,
      ...(typeof params['line'] === 'number' ? { line: params['line'] } : {}),
      ...(typeof params['character'] === 'number' ? { character: params['character'] } : {}),
      ...(typeof params['includeDeclaration'] === 'boolean' ? { includeDeclaration: params['includeDeclaration'] } : {}),
    });
    const result = outcome.ok
      ? {
          ok: true,
          path: outcome.path,
          content: JSON.stringify(outcome.result ?? null),
        }
      : outcome;
    this.fixtures.recordEffect(key, result);
    return result;
  }

  private async handleFsPatch(params: unknown): Promise<unknown> {
    const key = effectFixtureKey('fs.patch', params);
    if (this.mode === 'replay') {
      const recorded = this.fixtures.getEffect(key);
      return (
        recorded ?? {
          ok: false,
          error: { code: 'REPLAY_MISMATCH', message: 'no recorded fs.patch outcome for this request' },
        }
      );
    }
    if (!this.patchEnabled) {
      const result = {
        ok: false,
        error: {
          code: 'CAPABILITY_DENIED',
          message: 'patch tool is disabled unless adapter capability enables patch',
        },
      };
      this.fixtures.recordEffect(key, result);
      return result;
    }
    if (!isRecord(params) || typeof params['patch'] !== 'string' || params['patch'].length === 0) {
      const result = { ok: false, error: { code: 'INVALID_PATCH', message: 'fs.patch requires a non-empty patch string' } };
      this.fixtures.recordEffect(key, result);
      return result;
    }
    const patchText = params['patch'];
    const sessionId = this.state.sessionId ?? '';
    const tokenCheck = this.tools.capabilityVerifier.verifyAndConsume(
      {
        sessionId,
        effectKind: 'FsWrite',
        op: 'patch',
        resource: sha256Text(patchText),
        write: true,
        policyDigest: this.currentPolicyDigest(),
      },
      params['token'],
    );
    if (!tokenCheck.ok) {
      const result = { ok: false, error: { code: tokenCheck.code, message: tokenCheck.message } };
      this.fixtures.recordEffect(key, result);
      return result;
    }
    let parsed: ReturnType<typeof parseUnifiedPatch>;
    try {
      parsed = parseUnifiedPatch(patchText);
    } catch (error) {
      const result = { ok: false, error: { code: 'INVALID_PATCH', message: (error as Error).message } };
      this.fixtures.recordEffect(key, result);
      return result;
    }
    if (parsed.length === 0) {
      const result = { ok: false, error: { code: 'INVALID_PATCH', message: 'patch contains no file entries' } };
      this.fixtures.recordEffect(key, result);
      return result;
    }
    for (const file of parsed) {
      const fresh = await this.verifyFreshReadForEdit(file.path);
      if (!fresh.ok) {
        const result = { ok: false, error: fresh.error };
        this.fixtures.recordEffect(key, result);
        return result;
      }
    }
    if (this.mode === 'dry-run') {
      const result = {
        ok: true,
        simulated: true,
        files: parsed.map((file) => ({ path: file.path, beforeHash: '', afterHash: '', hunks: file.hunks.length })),
      };
      this.fixtures.recordEffect(key, result);
      return result;
    }
    try {
      const result = await applyWorkspacePatch(this.workspaceRoots, patchText, { patchEnabled: true });
      this.fixtures.recordEffect(key, result);
      return result;
    } catch (error) {
      const result = { ok: false, error: { code: 'IO_ERROR', message: (error as Error).message } };
      this.fixtures.recordEffect(key, result);
      return result;
    }
  }

  private async handleShellExec(params: unknown): Promise<unknown> {
    const key = effectFixtureKey('shell.exec', params);
    if (this.mode === 'replay') {
      const recorded = this.fixtures.getEffect(key);
      return (
        recorded ?? {
          ok: false,
          exitCode: -1,
          timedOut: false,
          stdout: '',
          stderr: '',
          truncated: false,
          error: { code: 'REPLAY_MISMATCH', message: 'no recorded shell.exec outcome for this request' },
        }
      );
    }
    const sessionId = this.state.sessionId ?? '';
    if (this.mode === 'dry-run') {
      const resource = isRecord(params) && typeof params.command === 'string' ? params.command : '';
      const decision = this.simulatedPolicyDecision('shell', resource);
      const result = await this.tools.simulateShell(params, sessionId, decision, this.currentPolicyDigest());
      this.fixtures.recordEffect(key, result);
      return result;
    }
    const shellError = (code: string, message: string) => ({
      ok: false,
      exitCode: -1,
      timedOut: false,
      stdout: '',
      stderr: '',
      truncated: false,
      error: { code, message },
    });
    const wantsBackground = isRecord(params) && (params['background'] === true || params['pty'] === true);
    if (wantsBackground) {
      if (this.jobs === undefined || this.state.sessionId === undefined) {
        const result = shellError('BACKGROUND_UNAVAILABLE', 'background jobs require a persistent session and event store');
        this.fixtures.recordEffect(key, result);
        return result;
      }
      if (this.tools.capabilityVerifier === undefined) {
        const result = shellError('BACKGROUND_UNAVAILABLE', 'capability verifier is unavailable');
        this.fixtures.recordEffect(key, result);
        return result;
      }
      if (this.jobs.activeCount(this.state.sessionId) >= this.jobs.maxJobsPerSession) {
        const result = shellError('JOB_LIMIT', `session already has ${this.jobs.maxJobsPerSession} active background jobs`);
        this.fixtures.recordEffect(key, result);
        return result;
      }
      const spawn = await this.tools.startBackgroundShell(params, sessionId, this.currentPolicyDigest());
      if (!spawn.ok) {
        const result = shellError(spawn.error.code, spawn.error.message);
        this.fixtures.recordEffect(key, result);
        return result;
      }
      const callId =
        isRecord(params) && typeof params['callId'] === 'string' && params['callId'].length > 0
          ? params['callId']
          : undefined;
      const started = this.jobs.startShellJob({
        sessionId: this.state.sessionId,
        ...(callId !== undefined ? { callId } : {}),
        kind: spawn.pty ? 'pty' : 'shell',
        command: spawn.command,
        workdir: spawn.workdir,
        child: spawn.child,
        pgid: spawn.pgid,
        timeoutMs: spawn.timeoutMs,
      });
      if (!started.ok) {
        try {
          spawn.child.kill('SIGKILL');
        } catch {
          // process already gone
        }
        const result = shellError(started.error.code, started.error.message);
        this.fixtures.recordEffect(key, result);
        return result;
      }
      const result = {
        ok: true,
        exitCode: 0,
        timedOut: false,
        stdout: `started background job ${started.jobId}`,
        stderr: '',
        truncated: false,
        jobId: started.jobId,
      };
      this.fixtures.recordEffect(key, result);
      return result;
    }
    const rawResult = await this.tools.shell(params, sessionId, this.currentPolicyDigest());
    let result = rawResult;
    if (this.eventStore !== undefined) {
      const spilledOut = maybeSpillOutput(this.blobStore, this.eventStore, rawResult.stdout, {
        kind: 'shell-stdout',
        ...(this.spillMaxLines !== undefined ? { maxLines: this.spillMaxLines } : {}),
        ...(this.spillMaxBytes !== undefined ? { maxBytes: this.spillMaxBytes } : {}),
      });
      const spilledErr = maybeSpillOutput(this.blobStore, this.eventStore, rawResult.stderr, {
        kind: 'shell-stderr',
        ...(this.spillMaxLines !== undefined ? { maxLines: this.spillMaxLines } : {}),
        ...(this.spillMaxBytes !== undefined ? { maxBytes: this.spillMaxBytes } : {}),
      });
      if (spilledOut.spilled || spilledErr.spilled) {
        result = {
          ...rawResult,
          stdout: spilledOut.text,
          stderr: spilledErr.text,
          truncated: rawResult.truncated || spilledOut.spilled || spilledErr.spilled,
        };
      }
    }
    this.fixtures.recordEffect(key, result);
    return result;
  }

  private resolveLlmRequestHash(request: Record<string, unknown>): {
    requestHash: string;
    loggedHash?: string;
    header?: Record<string, unknown>;
  } {
    const sessionId = this.state.sessionId;
    const events = this.eventStore !== undefined && sessionId !== undefined ? this.eventStore.readAll(sessionId) : [];
    let header: Record<string, unknown> | undefined;
    let loggedHash: string | undefined;
    for (let i = events.length - 1; i >= 0; i -= 1) {
      const event = events[i];
      if (event === undefined) continue;
      if (event.type === 'request/header' && header === undefined) {
        const candidate = (event.data as { header?: unknown }).header;
        if (isRecord(candidate)) header = candidate;
      }
      if (event.type === 'request/dispatch' && loggedHash === undefined) {
        const candidate = (event.data as { requestHash?: unknown }).requestHash;
        if (typeof candidate === 'string') loggedHash = candidate;
      }
      if (header !== undefined && loggedHash !== undefined) break;
    }
    if (header !== undefined) {
      const computed = computeRequestDigest({
        header,
        messages: request['messages'],
        adapterVersion: header['adapterVersion'],
        projectionVersion: header['projectionVersion'],
      });
      return {
        requestHash: computed,
        ...(loggedHash !== undefined ? { loggedHash } : {}),
        header,
      };
    }
    return { requestHash: computeRequestDigest({ request }) };
  }

  private llmMismatchResult(message: string): EhabiLlmCallResult {
    return {
      finishReason: 'error',
      failure: { code: 'REPLAY_MISMATCH', message },
      blocks: [],
      blocksJson: '[]',
      toolCalls: [],
    };
  }

  private async handleLlmCall(params: unknown, id: string | number | null): Promise<JsonRpcResponse> {
    if (this.mode !== 'replay' && this.chatAdapter === undefined) {
      return failure(id, JSON_RPC_ERRORS.internalError, 'chat adapter is not configured', {
        code: 'ADAPTER_UNAVAILABLE',
      });
    }
    if (!isRecord(params) || !isRecord(params.request)) {
      return failure(id, JSON_RPC_ERRORS.invalidParams, 'llm.call requires params.request object');
    }
    const request = params.request;
    const config = request.config;
    if (
      !isRecord(config) ||
      typeof config.provider !== 'string' ||
      typeof config.model !== 'string' ||
      typeof config.thinkingMode !== 'string' ||
      !Array.isArray(request.messages)
    ) {
      return failure(
        id,
        JSON_RPC_ERRORS.invalidParams,
        'llm.call request requires config{provider,model,thinkingMode} and messages[]',
      );
    }
    const effectId =
      typeof params.effectId === 'string' && params.effectId.length > 0
        ? params.effectId
        : `llm_${String(id ?? 'notify')}`;
    const resolved = this.resolveLlmRequestHash(request);
    const controller = new AbortController();
    if (id !== null) this.activeCalls.set(`request:${String(id)}`, controller);
    this.activeCalls.set(`effect:${effectId}`, controller);
    const notifyChunk = (chunk: unknown): void => {
      this.sendNotification?.({
        jsonrpc: '2.0',
        method: '$/stream',
        params: { requestId: id, effectId, chunk } as unknown as JsonValue,
      });
    };
    try {
      if (this.mode === 'replay') {
        if (resolved.loggedHash !== undefined && resolved.loggedHash !== resolved.requestHash) {
          const result = this.llmMismatchResult(
            `requestHash mismatch: logged ${resolved.loggedHash}, recomputed ${resolved.requestHash}`,
          );
          return { jsonrpc: '2.0', id, result: result as unknown as JsonValue };
        }
        const fixture = this.fixtures.getLlm(resolved.requestHash);
        if (fixture === undefined) {
          const result = this.llmMismatchResult(
            `no recorded LLMCall fixture for requestHash ${resolved.requestHash}`,
          );
          return { jsonrpc: '2.0', id, result: result as unknown as JsonValue };
        }
        if (resolved.header !== undefined) {
          const adapterVersion = resolved.header['adapterVersion'];
          const projectionVersion = resolved.header['projectionVersion'];
          if (
            (fixture.adapterVersion !== undefined && adapterVersion !== fixture.adapterVersion) ||
            (fixture.projectionVersion !== undefined && projectionVersion !== fixture.projectionVersion)
          ) {
            const result = this.llmMismatchResult(
              `adapter/projection version mismatch: fixture ${fixture.adapterVersion ?? '?'}/${fixture.projectionVersion ?? '?'}, current ${String(adapterVersion)}/${String(projectionVersion)}`,
            );
            return { jsonrpc: '2.0', id, result: result as unknown as JsonValue };
          }
        }
        for (const chunk of fixture.chunks) {
          if (controller.signal.aborted) break;
          notifyChunk(chunk);
        }
        if (controller.signal.aborted && fixture.result.finishReason !== 'aborted') {
          const aborted: EhabiLlmCallResult = {
            finishReason: 'aborted',
            failure: { code: 'ABORTED', message: 'replay cancelled' },
            blocks: [],
            blocksJson: '[]',
            toolCalls: [],
          };
          return { jsonrpc: '2.0', id, result: aborted as unknown as JsonValue };
        }
        return { jsonrpc: '2.0', id, result: fixture.result as unknown as JsonValue };
      }

      const assembler = new BlockAssembler();
      const chunks: unknown[] = [];
      try {
        const replayPolicy = request.replayPolicy;
        const call: DeepSeekCallRequest = {
          config: config as unknown as DeepSeekCallRequest['config'],
          messages: request.messages as unknown as DeepSeekCallRequest['messages'],
          ...(Array.isArray(request.tools) ? { tools: request.tools as DeepSeekCallRequest['tools'] } : {}),
          ...(replayPolicy === 'normal' || replayPolicy === 'strip-reasoning' ? { replayPolicy } : {}),
          signal: controller.signal,
        };
        for await (const chunk of this.chatAdapter!.stream(call)) {
          assembler.push(chunk);
          chunks.push(chunk);
          notifyChunk(chunk);
        }
        const assembled = assembler.result();
        const result: EhabiLlmCallResult = {
          finishReason: assembled.finishReason,
          blocks: assembled.blocks,
          blocksJson: canonicalJson(assembled.blocks as unknown as JsonValue),
          toolCalls: assembled.blocks
            .filter((block): block is Extract<typeof block, { type: 'tool-call' }> => block.type === 'tool-call')
            .map((block) => ({ id: block.id, name: block.name, argumentsRaw: block.argumentsRaw })),
          ...(assembled.failure !== undefined ? { failure: assembled.failure } : {}),
          ...(assembled.usage !== undefined ? { usage: assembled.usage } : {}),
          ...(assembled.replayState !== undefined ? { replayState: assembled.replayState } : {}),
        };
        const fixture: LlmStreamFixture = {
          requestHash: resolved.requestHash,
          chunks: chunks as unknown as LlmStreamFixture['chunks'],
          result,
          ...(typeof resolved.header?.['adapterVersion'] === 'string'
            ? { adapterVersion: resolved.header['adapterVersion'] }
            : {}),
          ...(typeof resolved.header?.['projectionVersion'] === 'string'
            ? { projectionVersion: resolved.header['projectionVersion'] }
            : {}),
        };
        this.fixtures.recordLlm(fixture);
        return { jsonrpc: '2.0', id, result: result as unknown as JsonValue };
      } catch (error) {
        let finishReason: EhabiLlmCallResult['finishReason'] = 'error';
        let failurePayload: LlmFailure;
        if (error instanceof LlmRequestError) {
          failurePayload = error.failure;
          if (controller.signal.aborted || error.failure.code === 'ABORTED') finishReason = 'aborted';
        } else if (error instanceof StreamProtocolError) {
          failurePayload = { code: 'PROTOCOL_VIOLATION', message: error.message };
        } else {
          failurePayload = { code: 'TRANSPORT', message: (error as Error).message };
        }
        const result: EhabiLlmCallResult = {
          finishReason,
          failure: failurePayload,
          blocks: [],
          blocksJson: '[]',
          toolCalls: [],
        };
        this.fixtures.recordLlm({
          requestHash: resolved.requestHash,
          chunks: chunks as unknown as LlmStreamFixture['chunks'],
          result,
        });
        return { jsonrpc: '2.0', id, result: result as unknown as JsonValue };
      }
    } finally {
      if (id !== null) this.activeCalls.delete(`request:${String(id)}`);
      this.activeCalls.delete(`effect:${effectId}`);
    }
  }

  private initialize(params: unknown, id: string | number | null): JsonRpcSuccess | JsonRpcFailure {
    if (!isRecord(params)) {
      return failure(id, JSON_RPC_ERRORS.invalidParams, 'initialize params must be an object');
    }
    const raw = params as Partial<EhabiInitializeParams>;
    if (
      typeof raw.protocolVersion !== 'string' ||
      typeof raw.kernelVersion !== 'string' ||
      typeof raw.sessionId !== 'string' ||
      raw.sessionId.length === 0 ||
      !Array.isArray(raw.capabilities) ||
      !raw.capabilities.every((item) => typeof item === 'string')
    ) {
      return failure(id, JSON_RPC_ERRORS.invalidParams, 'invalid initialize params');
    }
    if (raw.protocolVersion !== EHABI_PROTOCOL_VERSION) {
      return failure(id, JSON_RPC_ERRORS.invalidParams, `unsupported protocolVersion: ${raw.protocolVersion}`, {
        code: 'PROTOCOL_VIOLATION',
        supported: [EHABI_PROTOCOL_VERSION],
      });
    }
    const grantId = this.newGrantId();
    const sessionId = raw.sessionId as SessionId;
    if (this.eventStore !== undefined) {
      try {
        this.eventStore.openSession(sessionId, this.workspaceRoots, { header: { mode: this.mode } });
        this.lastRecovery = recoverSession(this.eventStore, sessionId);
      } catch (error) {
        return failure(id, JSON_RPC_ERRORS.internalError, `cannot recover session: ${(error as Error).message}`);
      }
    }
    this.state.initialized = true;
    this.state.protocolVersion = raw.protocolVersion;
    this.state.kernelVersion = raw.kernelVersion;
    this.state.sessionId = sessionId;
    this.state.sessionGrantId = grantId;
    const folded = this.foldedPolicy(sessionId);
    const policyDigest =
      this.customPolicyDigestFor !== undefined ? this.customPolicyDigestFor(this.workspaceRoots) : policyDigestOf(folded);
    const result: EhabiInitializeResult = {
      ok: true,
      protocolVersion: EHABI_PROTOCOL_VERSION,
      hostVersion: this.hostVersion,
      sessionGrantId: grantId,
      workspaceRoots: this.workspaceRoots,
      policyDigest,
      savedRules: savedRulesOf(folded),
      preset: folded.preset,
      contextWindow: this.contextWindowTokens,
      ...(this.patchEnabled ? { patchEnabled: true } : {}),
      ...(this.mcp !== undefined && this.mcp.toToolSchemas().length > 0 ? { mcpTools: this.listMcpTools() } : {}),
      ...(this.lsp !== undefined && this.lsp.hasServers() ? { lspEnabled: true } : {}),
    };
    return {
      jsonrpc: '2.0',
      id,
      result: result as unknown as JsonRpcSuccess['result'],
    };
  }
}
