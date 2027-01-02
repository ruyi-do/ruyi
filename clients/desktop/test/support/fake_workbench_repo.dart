import 'dart:convert';
import 'dart:io';

import 'package:ruyi_desktop/features/workbench/domain/entities/workbench_entities.dart';
import 'package:ruyi_desktop/features/workbench/domain/repositories/workbench_repository.dart';

/// Reusable in-memory WorkbenchRepository for desktop widget/bloc tests.
class FakeWorkbenchRepo
    implements WorkbenchRepository, SessionEventPagingRepository {
  FakeWorkbenchRepo({
    List<SessionEntity>? sessions,
    this.worktrees = const <WorktreeStatusEntity>[],
    this.workspaceFiles = const <WorkspaceFileEntity>[],
    this.sessionSearchHits = const <SessionSearchHitEntity>[],
    this.sessionSearchDelays = const <String, Duration>{},
    this.sessionEvents = const <EventEntity>[],
    this.savedRules = const <RuleEntity>[],
    this.approvals = const <ApprovalEntity>[],
    this.promptError,
    this.policyPreset = 'build',
  }) : sessions = List<SessionEntity>.from(sessions ?? const <SessionEntity>[]);

  final List<SessionEntity> sessions;
  final List<WorktreeStatusEntity> worktrees;
  final List<WorkspaceFileEntity> workspaceFiles;
  final List<SessionSearchHitEntity> sessionSearchHits;
  final Map<String, Duration> sessionSearchDelays;
  final List<EventEntity> sessionEvents;
  final List<({String sessionId, int? beforeSeq, int limit})>
  sessionEventPageCalls = [];
  Object? sessionSearchError;
  final List<({String query, int limit})> sessionSearchCalls = [];
  final List<RuleEntity> savedRules;
  final List<ApprovalEntity> approvals;
  Object? promptError;
  Object? createError;
  String policyPreset;
  Duration modeDelay = Duration.zero;
  Object? modeError;
  Duration goalClearDelay = Duration.zero;
  Object? goalClearError;
  final List<String> clearGoalCalls = [];
  final List<String> approvePlanCalls = [];
  Duration planApproveDelay = Duration.zero;
  Object? planApproveError;
  final List<String> pauseGoalCalls = [];
  final List<String> resumeGoalCalls = [];
  Duration promptDelay = Duration.zero;
  final List<
    ({
      String sessionId,
      String? preset,
      String? approval,
      String? route,
      String? thinking,
    })
  >
  modeCalls = [];
  final List<({String mode, List<String> roots, bool worktree, String? base})>
  createCalls = [];
  final List<
    ({
      String sessionId,
      String text,
      String delivery,
      List<WorkbenchAttachment> attachments,
    })
  >
  promptCalls = [];
  final List<
    ({
      String sessionId,
      String approvalId,
      String decision,
      RuleEntity? savedRule,
    })
  >
  approvalCalls = [];
  final List<({String sessionId, String ruleId})> removedRules = [];
  final List<({String sessionId, String message, List<String>? paths})>
  commitCalls = [];
  int _nextSession = 0;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<List<SubagentRunEntity>> listSessionSubagents(
    String sessionId,
  ) async => const <SubagentRunEntity>[];

  @override
  Future<({String content, bool truncated, int size})> readWorkspaceFile({
    String? root,
    required String path,
    int maxBytes = 256 * 1024,
  }) async {
    if (root != null && root.isNotEmpty) {
      final f = File('$root/$path');
      if (f.existsSync()) {
        final raw = await f.readAsBytes();
        final truncated = raw.length > maxBytes;
        final slice = truncated ? raw.sublist(0, maxBytes) : raw;
        return (
          content: utf8.decode(slice, allowMalformed: true),
          truncated: truncated,
          size: raw.length,
        );
      }
    }
    return (content: '', truncated: false, size: 0);
  }

  @override
  Future<({String defaultModel, List<ProviderEntity> providers})>
  listProviders() async => (
    defaultModel: 'deepseek/deepseek-chat',
    providers: const <ProviderEntity>[],
  );

  @override
  Future<({String defaultModel, List<ModelEntity> models})> listModels({
    String? provider,
  }) async =>
      (defaultModel: 'deepseek/deepseek-chat', models: const <ModelEntity>[]);

  @override
  Future<List<SessionEntity>> listSessions() async =>
      List<SessionEntity>.from(sessions);

  @override
  Future<List<WorktreeStatusEntity>> listWorktrees() async =>
      List<WorktreeStatusEntity>.from(worktrees);

  @override
  Future<WorktreeStatusEntity> getWorktreeStatus(String sessionId) async {
    for (final w in worktrees) {
      if (w.sessionId == sessionId) return w;
    }
    return const WorktreeStatusEntity();
  }

  @override
  Future<({String sessionId, String mode})> createSession({
    String? sessionId,
    List<String>? workspaceRoots,
    String mode = 'real',
    bool worktree = false,
    String? worktreeBase,
  }) async {
    createCalls.add((
      mode: mode,
      roots: workspaceRoots ?? const <String>[],
      worktree: worktree,
      base: worktreeBase,
    ));
    if (createError != null) throw createError!;
    final id = sessionId ?? 'ses_new_${++_nextSession}';
    sessions.add(
      SessionEntity(
        sessionId: id,
        workspaceRoots: workspaceRoots ?? const <String>[],
        createdAt: 3000,
        updatedAt: 3000,
        mode: mode,
        title: '',
      ),
    );
    return (sessionId: id, mode: mode);
  }

  @override
  Future<PolicyEntity> getPolicy(String sessionId) async => PolicyEntity(
    policyDigest: 'd',
    preset: policyPreset,
    approval: 'ask',
    route: '',
    savedRules: savedRules,
  );

  @override
  Future<void> setMode(
    String sessionId, {
    String? preset,
    String? approval,
    String? route,
    String? thinking,
  }) async {
    modeCalls.add((
      sessionId: sessionId,
      preset: preset,
      approval: approval,
      route: route,
      thinking: thinking,
    ));
    if (modeDelay > Duration.zero) {
      await Future<void>.delayed(modeDelay);
    }
    if (modeError != null) throw modeError!;
    if (preset != null) policyPreset = preset;
  }

  @override
  Future<void> approvePlan(String sessionId) async {
    approvePlanCalls.add(sessionId);
    if (planApproveDelay > Duration.zero) {
      await Future<void>.delayed(planApproveDelay);
    }
    if (planApproveError != null) throw planApproveError!;
  }

  @override
  Future<void> clearGoal(String sessionId) async {
    clearGoalCalls.add(sessionId);
    if (goalClearDelay > Duration.zero) {
      await Future<void>.delayed(goalClearDelay);
    }
    if (goalClearError != null) throw goalClearError!;
  }

  @override
  Future<void> pauseGoal(String sessionId) async {
    pauseGoalCalls.add(sessionId);
    if (goalClearDelay > Duration.zero) {
      await Future<void>.delayed(goalClearDelay);
    }
    if (goalClearError != null) throw goalClearError!;
  }

  @override
  Future<void> resumeGoal(String sessionId) async {
    resumeGoalCalls.add(sessionId);
    if (goalClearDelay > Duration.zero) {
      await Future<void>.delayed(goalClearDelay);
    }
    if (goalClearError != null) throw goalClearError!;
  }

  @override
  Future<void> removeRule(String sessionId, String ruleId) async {
    removedRules.add((sessionId: sessionId, ruleId: ruleId));
  }

  @override
  Future<List<ApprovalEntity>> listApprovals(String sessionId) async =>
      List<ApprovalEntity>.from(approvals);

  @override
  Future<void> respondApproval(
    String sessionId,
    String approvalId, {
    required String decision,
    RuleEntity? savedRule,
  }) async {
    approvalCalls.add((
      sessionId: sessionId,
      approvalId: approvalId,
      decision: decision,
      savedRule: savedRule,
    ));
  }

  @override
  Future<List<QuestionEntity>> listQuestions(String sessionId) async =>
      const <QuestionEntity>[];

  @override
  Future<List<SnapshotEntity>> listSnapshots(String sessionId) async =>
      const <SnapshotEntity>[];

  @override
  Future<List<RevertEntity>> listReverts(String sessionId) async =>
      const <RevertEntity>[];

  @override
  Future<List<JobEntity>> listJobs(String sessionId) async =>
      const <JobEntity>[];

  @override
  Future<MetricsEntity> getMetrics(String sessionId) async =>
      const MetricsEntity(
        turns: 0,
        steps: 0,
        eventCount: 0,
        toolResults: 0,
        errors: 0,
        inputTokens: 0,
        outputTokens: 0,
        cacheReadTokens: 0,
        cacheHitRate: 0,
        totalCostUsd: 0,
      );

  @override
  Future<void> prompt(
    String sessionId, {
    required String text,
    String delivery = 'steer',
    List<WorkbenchAttachment> attachments = const <WorkbenchAttachment>[],
  }) async {
    promptCalls.add((
      sessionId: sessionId,
      text: text,
      delivery: delivery,
      attachments: attachments,
    ));
    if (promptDelay > Duration.zero) {
      await Future<void>.delayed(promptDelay);
    }
    if (promptError != null) throw promptError!;
  }

  @override
  Future<({String commit, String branch})> commitWorkspace(
    String sessionId, {
    required String message,
    List<String>? paths,
  }) async {
    commitCalls.add((sessionId: sessionId, message: message, paths: paths));
    return (commit: 'abc1234def', branch: 'main');
  }

  @override
  Stream<EventEntity> subscribe(String sessionId, {int afterSeq = -1}) =>
      const Stream<EventEntity>.empty();

  @override
  Future<SessionEventsPageEntity> getSessionEventsPage(
    String sessionId, {
    int limit = 200,
    int? beforeSeq,
  }) async {
    sessionEventPageCalls.add((
      sessionId: sessionId,
      beforeSeq: beforeSeq,
      limit: limit,
    ));
    final matching = beforeSeq == null
        ? List<EventEntity>.from(sessionEvents)
        : sessionEvents.where((e) => e.seq < beforeSeq).toList(growable: false);
    final start = (matching.length - limit).clamp(0, matching.length);
    return SessionEventsPageEntity(
      events: matching.sublist(start),
      hasMore: start > 0,
    );
  }

  @override
  Stream<List<SessionSummaryEntity>> subscribeSummaries() =>
      const Stream<List<SessionSummaryEntity>>.empty();

  @override
  Future<Map<String, dynamic>> checkHealth() async => <String, dynamic>{
    'ok': true,
  };

  @override
  Future<List<WorkspaceFileEntity>> listWorkspaceFiles({
    String? root,
    String? query,
    int limit = 40,
  }) async {
    if (query == null || query.trim().isEmpty) {
      return List<WorkspaceFileEntity>.from(workspaceFiles);
    }
    final q = query.toLowerCase();
    return workspaceFiles
        .where((f) => f.path.toLowerCase().contains(q))
        .take(limit)
        .toList(growable: false);
  }

  @override
  Future<List<SessionSearchHitEntity>> searchSessionMessages(
    String query, {
    int limit = 20,
  }) async {
    final page = await searchSessionMessagesPage(query, limit: limit);
    return page.hits;
  }

  @override
  Future<SessionSearchPageEntity> searchSessionMessagesPage(
    String query, {
    int limit = 20,
    int offset = 0,
    String? type,
  }) async {
    sessionSearchCalls.add((query: query, limit: limit));
    final delay = sessionSearchDelays[query];
    if (delay != null && delay > Duration.zero) {
      await Future<void>.delayed(delay);
    }
    if (sessionSearchError != null) throw sessionSearchError!;
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return const SessionSearchPageEntity();
    var matched = sessionSearchHits.where(
      (h) =>
          h.snippet.toLowerCase().contains(q) ||
          h.sessionTitle.toLowerCase().contains(q),
    );
    if (type == 'title') {
      matched = matched.where((h) => h.sessionTitle.toLowerCase().contains(q));
    }
    if (type != null && type != 'all' && type != 'title') {
      final allowed = switch (type) {
        'user' => const <String>{'user/message'},
        'assistant' => const <String>{'assistant/message'},
        'tool' => const <String>{'tool/result', 'tool/call'},
        _ => const <String>{},
      };
      if (allowed.isNotEmpty) {
        matched = matched.where((h) => allowed.contains(h.type));
      }
    }
    final all = matched.toList(growable: false);
    final start = offset.clamp(0, all.length);
    final end = (start + limit).clamp(start, all.length);
    return SessionSearchPageEntity(
      hits: all.sublist(start, end),
      hasMore: end < all.length,
      nextOffset: end,
    );
  }

  @override
  Future<GitStatusEntity> getWorkspaceGitStatus({String? root}) async =>
      const GitStatusEntity();

  @override
  Future<List<SkillEntity>> listSkills({String? root}) async =>
      const <SkillEntity>[];
}
