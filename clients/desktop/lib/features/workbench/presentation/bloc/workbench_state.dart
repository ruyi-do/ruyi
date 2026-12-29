import 'package:equatable/equatable.dart';

import '../../domain/entities/workbench_entities.dart';

class WorkbenchState extends Equatable {
  const WorkbenchState({
    this.connected = false,
    this.turnRunning = false,
    this.inspectorOpen = true,
    this.showArchived = false,
    this.errorMessage,
    this.providers = const [],
    this.models = const [],
    this.defaultModel = '',
    this.activeModel = '',
    this.preset = 'build',
    this.approvalPolicy = 'ask',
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
    this.sessionSummaries = const {},
    this.gitStatus,
  });

  final bool connected;
  final bool turnRunning;
  final bool inspectorOpen;
  final bool showArchived;
  final String? errorMessage;

  final List<ProviderEntity> providers;
  final List<ModelEntity> models;
  final String defaultModel;
  final String activeModel;
  final String preset;
  final String approvalPolicy;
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
  final Map<String, SessionSummaryEntity> sessionSummaries;
  final GitStatusEntity? gitStatus;

  WorkbenchState copyWith({
    bool? connected,
    bool? turnRunning,
    bool? inspectorOpen,
    bool? showArchived,
    String? errorMessage,
    bool clearError = false,
    List<ProviderEntity>? providers,
    List<ModelEntity>? models,
    String? defaultModel,
    String? activeModel,
    String? preset,
    String? approvalPolicy,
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
    Map<String, SessionSummaryEntity>? sessionSummaries,
    GitStatusEntity? gitStatus,
    bool clearGitStatus = false,
  }) {
    return WorkbenchState(
      connected: connected ?? this.connected,
      turnRunning: turnRunning ?? this.turnRunning,
      inspectorOpen: inspectorOpen ?? this.inspectorOpen,
      showArchived: showArchived ?? this.showArchived,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      providers: providers ?? this.providers,
      models: models ?? this.models,
      defaultModel: defaultModel ?? this.defaultModel,
      activeModel: activeModel ?? this.activeModel,
      preset: preset ?? this.preset,
      approvalPolicy: approvalPolicy ?? this.approvalPolicy,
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
      sessionSummaries: sessionSummaries ?? this.sessionSummaries,
      gitStatus: clearGitStatus ? null : (gitStatus ?? this.gitStatus),
    );
  }

  @override
  List<Object?> get props => [
        connected,
        turnRunning,
        inspectorOpen,
        showArchived,
        errorMessage,
        providers,
        models,
        defaultModel,
        activeModel,
        preset,
        approvalPolicy,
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
        sessionSummaries,
        gitStatus,
      ];
}
