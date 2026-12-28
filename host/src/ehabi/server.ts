import { randomUUID } from 'node:crypto';
import { realpathSync } from 'node:fs';
import { dirname, isAbsolute, resolve, sep } from 'node:path';
import { canonicalJson } from '../../../protocol/src/canonical.ts';
import type { JsonValue } from '../../../protocol/src/canonical.ts';
import type { LlmFailure, RuleId, SessionId } from '../../../protocol/src/core.ts';
import type { EventInput } from '../../../protocol/src/events.ts';
import { validateEventInput } from '../../../protocol/src/events.ts';
import {
  basePolicySnapshot,
  foldPolicySnapshot,
  policyDigestOf,
  savedRulesOf,
} from '../../../protocol/src/policy.ts';
import type { PolicySnapshot } from '../../../protocol/src/policy.ts';
import type { EventStore } from '../session/event-store.ts';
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
  resolve: (result: EhabiApprovalResult) => void;
}

interface PendingQuestionEntry extends PendingQuestionInfo {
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
    this.tools = options.toolExecutor ?? new ToolExecutor(this.workspaceRoots);
    this.approvalPolicy = options.approvalPolicy ?? 'ask';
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
      return reply({ jsonrpc: '2.0', id, result: { nowMs: Date.now() } });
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

    if (request.method === 'fs.read') {
      return reply(await this.handleFsRead(request.params, id));
    }

    if (request.method === 'fs.write') {
      const result = await this.tools.write(request.params, this.state.sessionId ?? '', this.currentPolicyDigest());
      return reply({ jsonrpc: '2.0', id, result: result as unknown as JsonValue });
    }

    if (request.method === 'fs.edit') {
      const result = await this.tools.edit(request.params, this.state.sessionId ?? '', this.currentPolicyDigest());
      return reply({ jsonrpc: '2.0', id, result: result as unknown as JsonValue });
    }

    if (request.method === 'shell.exec') {
      const result = await this.tools.shell(request.params, this.state.sessionId ?? '', this.currentPolicyDigest());
      return reply({ jsonrpc: '2.0', id, result: result as unknown as JsonValue });
    }

    if (request.method === 'llm.call') {
      const response = await this.handleLlmCall(request.params, id);
      return reply(response);
    }

    return reply(failure(id, JSON_RPC_ERRORS.methodNotFound, `unknown method: ${request.method}`));
  }

  close(): void {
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
    const approvalId = `apr_${randomUUID()}`;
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
      return { jsonrpc: '2.0', id, result: result as unknown as JsonValue };
    }
    const result = await new Promise<EhabiApprovalResult>((resolvePromise) => {
      this.pendingApprovals.set(approvalId, {
        approvalId,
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
      return {
        input: {
          inputId: row.inputId,
          delivery: row.delivery,
          kind: row.kind,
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
      const events = params.events as EventInput[];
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

  private async handleFsRead(params: unknown, id: string | number | null): Promise<JsonRpcResponse> {
    if (!isRecord(params) || typeof params.path !== 'string' || params.path.length === 0) {
      return failure(id, JSON_RPC_ERRORS.invalidParams, 'fs.read requires params.path');
    }
    const result: EhabiReadResult = await this.tools.read(params.path);
    return { jsonrpc: '2.0', id, result: result as unknown as JsonValue };
  }

  private async handleLlmCall(params: unknown, id: string | number | null): Promise<JsonRpcResponse> {
    if (this.chatAdapter === undefined) {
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
    const controller = new AbortController();
    if (id !== null) this.activeCalls.set(`request:${String(id)}`, controller);
    this.activeCalls.set(`effect:${effectId}`, controller);
    const assembler = new BlockAssembler();
    try {
      const replayPolicy = request.replayPolicy;
      const call: DeepSeekCallRequest = {
        config: config as unknown as DeepSeekCallRequest['config'],
        messages: request.messages as unknown as DeepSeekCallRequest['messages'],
        ...(Array.isArray(request.tools) ? { tools: request.tools as DeepSeekCallRequest['tools'] } : {}),
        ...(replayPolicy === 'normal' || replayPolicy === 'strip-reasoning' ? { replayPolicy } : {}),
        signal: controller.signal,
      };
      for await (const chunk of this.chatAdapter.stream(call)) {
        assembler.push(chunk);
        this.sendNotification?.({
          jsonrpc: '2.0',
          method: '$/stream',
          params: { requestId: id, effectId, chunk } as unknown as JsonValue,
        });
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
      return { jsonrpc: '2.0', id, result: result as unknown as JsonValue };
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
        this.eventStore.openSession(sessionId, this.workspaceRoots);
      } catch (error) {
        return failure(id, JSON_RPC_ERRORS.internalError, `cannot open session: ${(error as Error).message}`);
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
    };
    return {
      jsonrpc: '2.0',
      id,
      result: result as unknown as JsonRpcSuccess['result'],
    };
  }
}
