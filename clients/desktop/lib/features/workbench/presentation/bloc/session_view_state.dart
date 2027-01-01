import 'package:equatable/equatable.dart';

import '../../domain/entities/workbench_entities.dart';

class SessionViewState extends Equatable {
  const SessionViewState({
    this.lastSeq = -1,
    this.hasOlderEvents = false,
    this.loadingEarlierEvents = false,
    this.turnRunning = false,
    this.turn = 0,
    this.step = 0,
    this.preset = 'build',
    this.approvalPolicy = 'ask',
    this.activeModel = '',
    this.policyDigest = '',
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
    this.trustByTurn = const {},
    this.planSteps = const [],
    this.goal,
    this.planApprovalPending = false,
    this.goalPendingAction,
  });

  final int lastSeq;
  final bool hasOlderEvents;
  final bool loadingEarlierEvents;
  final bool turnRunning;
  final int turn;
  final int step;
  final String preset;
  final String approvalPolicy;
  final String activeModel;
  final String policyDigest;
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
  final Map<int, TurnTrustStats> trustByTurn;
  final List<PlanStep> planSteps;
  final GoalEntity? goal;
  final bool planApprovalPending;
  final String? goalPendingAction;

  SessionViewState copyWith({
    int? lastSeq,
    bool? hasOlderEvents,
    bool? loadingEarlierEvents,
    bool? turnRunning,
    int? turn,
    int? step,
    String? preset,
    String? approvalPolicy,
    String? activeModel,
    String? policyDigest,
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
    Map<int, TurnTrustStats>? trustByTurn,
    List<PlanStep>? planSteps,
    GoalEntity? goal,
    bool clearGoal = false,
    bool? planApprovalPending,
    String? goalPendingAction,
    bool clearGoalPendingAction = false,
  }) {
    return SessionViewState(
      lastSeq: lastSeq ?? this.lastSeq,
      hasOlderEvents: hasOlderEvents ?? this.hasOlderEvents,
      loadingEarlierEvents: loadingEarlierEvents ?? this.loadingEarlierEvents,
      turnRunning: turnRunning ?? this.turnRunning,
      turn: turn ?? this.turn,
      step: step ?? this.step,
      preset: preset ?? this.preset,
      approvalPolicy: approvalPolicy ?? this.approvalPolicy,
      activeModel: activeModel ?? this.activeModel,
      policyDigest: policyDigest ?? this.policyDigest,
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
      stagedRevertSeq: clearStagedRevertSeq
          ? null
          : (stagedRevertSeq ?? this.stagedRevertSeq),
      lastPreSnapId: clearLastPreSnapId
          ? null
          : (lastPreSnapId ?? this.lastPreSnapId),
      lastPreSnapSeq: clearLastPreSnapSeq
          ? null
          : (lastPreSnapSeq ?? this.lastPreSnapSeq),
      jobs: jobs ?? this.jobs,
      activeJobId: clearActiveJobId ? null : (activeJobId ?? this.activeJobId),
      activeJobOutput: clearActiveJobOutput
          ? null
          : (activeJobOutput ?? this.activeJobOutput),
      metrics: clearMetrics ? null : (metrics ?? this.metrics),
      streamingText: clearStreaming
          ? ''
          : (streamingText ?? this.streamingText),
      streamingReasoning: clearStreaming
          ? ''
          : (streamingReasoning ?? this.streamingReasoning),
      optimisticPrompt: clearOptimisticPrompt
          ? null
          : (optimisticPrompt ?? this.optimisticPrompt),
      trustByTurn: trustByTurn ?? this.trustByTurn,
      planSteps: planSteps ?? this.planSteps,
      goal: clearGoal ? null : (goal ?? this.goal),
      planApprovalPending: planApprovalPending ?? this.planApprovalPending,
      goalPendingAction: clearGoalPendingAction
          ? null
          : (goalPendingAction ?? this.goalPendingAction),
    );
  }

  SessionViewState clearedForRemovedSession() {
    return copyWith(
      cards: const [],
      pendingApprovals: const [],
      pendingQuestions: const [],
      savedRules: const [],
      snapshots: const [],
      clearActiveDiff: true,
      reverts: const [],
      clearStagedRevertSeq: true,
      clearLastPreSnapId: true,
      clearLastPreSnapSeq: true,
      jobs: const [],
      clearActiveJobId: true,
      clearActiveJobOutput: true,
      clearMetrics: true,
      clearStreaming: true,
      clearGoal: true,
      planApprovalPending: false,
      clearGoalPendingAction: true,
    );
  }

  @override
  List<Object?> get props => [
        lastSeq,
        hasOlderEvents,
        loadingEarlierEvents,
        turnRunning,
        turn,
        step,
        preset,
        approvalPolicy,
        activeModel,
        policyDigest,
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
        trustByTurn,
        planSteps,
        goal,
        planApprovalPending,
        goalPendingAction,
      ];
}
