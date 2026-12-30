import 'package:equatable/equatable.dart';

import '../../domain/entities/workbench_entities.dart';

class WorkbenchState extends Equatable {
  const WorkbenchState({
    this.connected = false,
    this.turnRunning = false,
    this.inspectorOpen = false,
    this.inspectorTab = 0,
    this.showArchived = false,
    this.errorMessage,
    this.errorCode,
    this.providers = const [],
    this.models = const [],
    this.defaultModel = '',
    this.activeModel = '',
    this.preset = 'build',
    this.approvalPolicy = 'ask',
    this.thinkingLevel = 'auto',
    this.policyDigest = '',
    this.sessions = const [],
    this.activeSessionId,
    this.lastSeq = -1,
    this.turn = 0,
    this.step = 0,
    this.cards = const [],
    this.pendingApprovals = const [],
    this.pendingQuestions = const [],
    this.savedRules = const [],
    this.snapshots = const [],
    this.activeDiff,
    this.diffScope = 'turn',
    this.diffFromSnapshotId,
    this.diffToSnapshotId,
    this.reverts = const [],
    this.stagedRevertSeq,
    this.lastPreSnapId,
    this.lastPreSnapSeq,
    this.jobs = const [],
    this.activeJobId,
    this.activeJobOutput,
    this.metrics,
    this.streamingText = '',
    this.streamingReasoning = '',
    this.optimisticPrompt,
    this.sessionSummaries = const {},
    this.gitStatus,
    this.worktrees = const {},
    this.lastFailedPrompt,
    this.lastFailedAttachments = const <WorkbenchAttachment>[],
    this.failedPromptNonce = 0,
    this.kernelAvailable = true,
    this.kernelError,
    this.inputHistory = const {},
    this.drafts = const {},
    this.draftAppendNonce = 0,
    this.pinnedSessionIds = const {},
    this.unreadSessionIds = const {},
    this.summaryStreamConnected = true,
    this.gitRefreshNonce = 0,
    this.skills = const [],
    this.skillsLoaded = false,
    this.trustByTurn = const {},
    this.planSteps = const [],
    this.showAuditCards = false,
    this.actionFeedback,
    this.actionFeedbackIsError = false,
    this.actionFeedbackNonce = 0,
  });

  final bool connected;
  final bool turnRunning;
  final bool inspectorOpen;
  final int inspectorTab;
  final bool showArchived;
  final String? errorMessage;
  final String? errorCode;

  final List<ProviderEntity> providers;
  final List<ModelEntity> models;
  final String defaultModel;
  final String activeModel;
  final String preset;
  final String approvalPolicy;
  final String thinkingLevel;
  final String policyDigest;

  final List<SessionEntity> sessions;
  final String? activeSessionId;
  final int lastSeq;
  final int turn;
  final int step;

  final List<TimelineCard> cards;
  final List<ApprovalEntity> pendingApprovals;
  final List<QuestionEntity> pendingQuestions;
  final List<RuleEntity> savedRules;
  final List<SnapshotEntity> snapshots;
  final SnapshotDiffEntity? activeDiff;
  final String diffScope;
  final String? diffFromSnapshotId;
  final String? diffToSnapshotId;
  final List<RevertEntity> reverts;
  final int? stagedRevertSeq;
  final String? lastPreSnapId;
  final int? lastPreSnapSeq;
  final List<JobEntity> jobs;
  final String? activeJobId;
  final JobOutputEntity? activeJobOutput;
  final MetricsEntity? metrics;
  final String streamingText;
  final String streamingReasoning;
  final String? optimisticPrompt;
  final Map<String, SessionSummaryEntity> sessionSummaries;
  final GitStatusEntity? gitStatus;
  final Map<String, WorktreeStatusEntity> worktrees;

  /// Prompt text preserved when submission fails so the composer can restore it.
  final String? lastFailedPrompt;
  final List<WorkbenchAttachment> lastFailedAttachments;
  final int failedPromptNonce;
  final bool kernelAvailable;
  final String? kernelError;
  final Map<String, List<String>> inputHistory;
  final Map<String, String> drafts;
  final int draftAppendNonce;
  final Set<String> pinnedSessionIds;
  final Set<String> unreadSessionIds;
  final bool summaryStreamConnected;
  final int gitRefreshNonce;
  final List<SkillEntity> skills;
  final bool skillsLoaded;
  final Map<int, TurnTrustStats> trustByTurn;
  final List<PlanStep> planSteps;
  final bool showAuditCards;
  final String? actionFeedback;
  final bool actionFeedbackIsError;
  final int actionFeedbackNonce;

  List<TimelineCard> get visibleCards {
    if (showAuditCards) return cards;
    return cards
        .where((c) => c.kind != TimelineCardKind.audit)
        .toList(growable: false);
  }

  /// Resolves the effective workspace root for the active session, preferring
  /// its active worktree path, then its first workspace root, and finally
  /// [fallback] (typically `HostBloc.state.workspaceRoot`).
  String activeWorkspaceRoot([String fallback = '']) {
    final sid = activeSessionId;
    if (sid != null && sid.isNotEmpty) {
      final wt = worktrees[sid];
      if (wt != null && wt.exists && wt.path.isNotEmpty) {
        return wt.path;
      }
      for (final s in sessions) {
        if (s.sessionId == sid) {
          if (s.workspaceRoots.isNotEmpty && s.workspaceRoots.first.isNotEmpty) {
            return s.workspaceRoots.first;
          }
          break;
        }
      }
    }
    return fallback;
  }

  /// Returns an unconfigured provider only when the active provider is missing
  /// credentials AND no other usable provider (such as a connected Magpie
  /// endpoint with models) is available.
  ProviderEntity? get blockingUnconfiguredProvider {
    if (providers.isEmpty) return null;
    final activeProvider = activeModel.contains('/')
        ? activeModel.split('/').first
        : 'deepseek';
    final match = providers.where((p) => p.id == activeProvider).toList();
    if (match.isEmpty || match.first.configured) return null;
    final hasUsableAlternative = providers.any(
      (p) => p.id != activeProvider && p.configured && (!p.authOptional || p.modelCount > 0),
    );
    if (hasUsableAlternative) return null;
    return match.first;
  }

  WorkbenchState copyWith({
    bool? connected,
    bool? turnRunning,
    bool? inspectorOpen,
    int? inspectorTab,
    bool? showArchived,
    String? errorMessage,
    bool clearError = false,
    String? errorCode,
    bool clearErrorCode = false,
    List<ProviderEntity>? providers,
    List<ModelEntity>? models,
    String? defaultModel,
    String? activeModel,
    String? preset,
    String? approvalPolicy,
    String? thinkingLevel,
    String? policyDigest,
    List<SessionEntity>? sessions,
    String? activeSessionId,
    bool clearActiveSession = false,
    int? lastSeq,
    int? turn,
    int? step,
    List<TimelineCard>? cards,
    List<ApprovalEntity>? pendingApprovals,
    List<QuestionEntity>? pendingQuestions,
    List<RuleEntity>? savedRules,
    List<SnapshotEntity>? snapshots,
    SnapshotDiffEntity? activeDiff,
    bool clearActiveDiff = false,
    String? diffScope,
    String? diffFromSnapshotId,
    bool clearDiffFromSnapshotId = false,
    String? diffToSnapshotId,
    bool clearDiffToSnapshotId = false,
    List<RevertEntity>? reverts,
    int? stagedRevertSeq,
    bool clearStagedRevertSeq = false,
    String? lastPreSnapId,
    bool clearLastPreSnapId = false,
    int? lastPreSnapSeq,
    bool clearLastPreSnapSeq = false,
    List<JobEntity>? jobs,
    String? activeJobId,
    bool clearActiveJobId = false,
    JobOutputEntity? activeJobOutput,
    bool clearActiveJobOutput = false,
    MetricsEntity? metrics,
    bool clearMetrics = false,
    String? streamingText,
    String? streamingReasoning,
    bool clearStreaming = false,
    String? optimisticPrompt,
    bool clearOptimisticPrompt = false,
    Map<String, SessionSummaryEntity>? sessionSummaries,
    GitStatusEntity? gitStatus,
    bool clearGitStatus = false,
    Map<String, WorktreeStatusEntity>? worktrees,
    String? lastFailedPrompt,
    bool clearLastFailedPrompt = false,
    List<WorkbenchAttachment>? lastFailedAttachments,
    int? failedPromptNonce,
    bool? kernelAvailable,
    String? kernelError,
    bool clearKernelError = false,
    Map<String, List<String>>? inputHistory,
    Map<String, String>? drafts,
    int? draftAppendNonce,
    Set<String>? pinnedSessionIds,
    Set<String>? unreadSessionIds,
    bool? summaryStreamConnected,
    int? gitRefreshNonce,
    List<SkillEntity>? skills,
    bool? skillsLoaded,
    Map<int, TurnTrustStats>? trustByTurn,
    List<PlanStep>? planSteps,
    bool? showAuditCards,
    String? actionFeedback,
    bool? actionFeedbackIsError,
    int? actionFeedbackNonce,
  }) {
    return WorkbenchState(
      connected: connected ?? this.connected,
      turnRunning: turnRunning ?? this.turnRunning,
      inspectorOpen: inspectorOpen ?? this.inspectorOpen,
      inspectorTab: inspectorTab ?? this.inspectorTab,
      showArchived: showArchived ?? this.showArchived,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      errorCode: clearError || clearErrorCode ? null : (errorCode ?? this.errorCode),
      providers: providers ?? this.providers,
      models: models ?? this.models,
      defaultModel: defaultModel ?? this.defaultModel,
      activeModel: activeModel ?? this.activeModel,
      preset: preset ?? this.preset,
      approvalPolicy: approvalPolicy ?? this.approvalPolicy,
      thinkingLevel: thinkingLevel ?? this.thinkingLevel,
      policyDigest: policyDigest ?? this.policyDigest,
      sessions: sessions ?? this.sessions,
      activeSessionId: clearActiveSession ? null : (activeSessionId ?? this.activeSessionId),
      lastSeq: lastSeq ?? this.lastSeq,
      turn: turn ?? this.turn,
      step: step ?? this.step,
      cards: cards ?? this.cards,
      pendingApprovals: pendingApprovals ?? this.pendingApprovals,
      pendingQuestions: pendingQuestions ?? this.pendingQuestions,
      savedRules: savedRules ?? this.savedRules,
      snapshots: snapshots ?? this.snapshots,
      activeDiff: clearActiveDiff ? null : (activeDiff ?? this.activeDiff),
      diffScope: diffScope ?? this.diffScope,
      diffFromSnapshotId: clearDiffFromSnapshotId
          ? null
          : (diffFromSnapshotId ?? this.diffFromSnapshotId),
      diffToSnapshotId: clearDiffToSnapshotId
          ? null
          : (diffToSnapshotId ?? this.diffToSnapshotId),
      reverts: reverts ?? this.reverts,
      stagedRevertSeq: clearStagedRevertSeq ? null : (stagedRevertSeq ?? this.stagedRevertSeq),
      lastPreSnapId: clearLastPreSnapId ? null : (lastPreSnapId ?? this.lastPreSnapId),
      lastPreSnapSeq: clearLastPreSnapSeq ? null : (lastPreSnapSeq ?? this.lastPreSnapSeq),
      jobs: jobs ?? this.jobs,
      activeJobId: clearActiveJobId ? null : (activeJobId ?? this.activeJobId),
      activeJobOutput: clearActiveJobOutput ? null : (activeJobOutput ?? this.activeJobOutput),
      metrics: clearMetrics ? null : (metrics ?? this.metrics),
      streamingText: clearStreaming ? '' : (streamingText ?? this.streamingText),
      streamingReasoning:
          clearStreaming ? '' : (streamingReasoning ?? this.streamingReasoning),
      optimisticPrompt: clearOptimisticPrompt
          ? null
          : (optimisticPrompt ?? this.optimisticPrompt),
      sessionSummaries: sessionSummaries ?? this.sessionSummaries,
      gitStatus: clearGitStatus ? null : (gitStatus ?? this.gitStatus),
      worktrees: worktrees ?? this.worktrees,
      lastFailedPrompt: clearLastFailedPrompt
          ? null
          : (lastFailedPrompt ?? this.lastFailedPrompt),
      lastFailedAttachments: clearLastFailedPrompt
          ? const <WorkbenchAttachment>[]
          : (lastFailedAttachments ?? this.lastFailedAttachments),
      failedPromptNonce: failedPromptNonce ?? this.failedPromptNonce,
      kernelAvailable: kernelAvailable ?? this.kernelAvailable,
      kernelError: clearKernelError ? null : (kernelError ?? this.kernelError),
      inputHistory: inputHistory ?? this.inputHistory,
      drafts: drafts ?? this.drafts,
      draftAppendNonce: draftAppendNonce ?? this.draftAppendNonce,
      pinnedSessionIds: pinnedSessionIds ?? this.pinnedSessionIds,
      unreadSessionIds: unreadSessionIds ?? this.unreadSessionIds,
      summaryStreamConnected: summaryStreamConnected ?? this.summaryStreamConnected,
      gitRefreshNonce: gitRefreshNonce ?? this.gitRefreshNonce,
      skills: skills ?? this.skills,
      skillsLoaded: skillsLoaded ?? this.skillsLoaded,
      trustByTurn: trustByTurn ?? this.trustByTurn,
      planSteps: planSteps ?? this.planSteps,
      showAuditCards: showAuditCards ?? this.showAuditCards,
      actionFeedback: actionFeedback ?? this.actionFeedback,
      actionFeedbackIsError: actionFeedbackIsError ?? this.actionFeedbackIsError,
      actionFeedbackNonce: actionFeedbackNonce ?? this.actionFeedbackNonce,
    );
  }

  @override
  List<Object?> get props => [
        connected,
        turnRunning,
        inspectorOpen,
        inspectorTab,
        showArchived,
        errorMessage,
        errorCode,
        providers,
        models,
        defaultModel,
        activeModel,
        preset,
        approvalPolicy,
        thinkingLevel,
        policyDigest,
        sessions,
        activeSessionId,
        lastSeq,
        turn,
        step,
        cards,
        pendingApprovals,
        pendingQuestions,
        savedRules,
        snapshots,
        activeDiff,
        diffScope,
        diffFromSnapshotId,
        diffToSnapshotId,
        reverts,
        stagedRevertSeq,
        lastPreSnapId,
        lastPreSnapSeq,
        jobs,
        activeJobId,
        activeJobOutput,
        metrics,
        streamingText,
        streamingReasoning,
        optimisticPrompt,
        sessionSummaries,
        gitStatus,
        worktrees,
        lastFailedPrompt,
        lastFailedAttachments,
        failedPromptNonce,
        kernelAvailable,
        kernelError,
        inputHistory,
        drafts,
        draftAppendNonce,
        pinnedSessionIds,
        unreadSessionIds,
        summaryStreamConnected,
        gitRefreshNonce,
        skills,
        skillsLoaded,
        trustByTurn,
        planSteps,
        showAuditCards,
        actionFeedback,
        actionFeedbackIsError,
        actionFeedbackNonce,
      ];
}
