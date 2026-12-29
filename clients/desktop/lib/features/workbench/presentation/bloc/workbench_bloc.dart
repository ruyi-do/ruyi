import 'dart:async';
import 'dart:io';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/platform/macos_bridge.dart';
import '../../domain/entities/workbench_entities.dart';
import '../../domain/repositories/workbench_repository.dart';
import '../../domain/usecases/event_projector.dart';
import 'workbench_event.dart';
import 'workbench_state.dart';

class WorkbenchBloc extends Bloc<WorkbenchEvent, WorkbenchState> {
  WorkbenchBloc({
    required WorkbenchRepository repository,
    this._projector = const EventProjector(),
  })  : _repo = repository,
        super(const WorkbenchState()) {
    on<WorkbenchHostConnected>(_onHostConnected);
    on<WorkbenchHostDisconnected>(_onHostDisconnected);
    on<WorkbenchCatalogRefreshRequested>(_onCatalogRefresh);
    on<WorkbenchCreateSessionRequested>(_onCreateSession);
    on<WorkbenchSelectSessionRequested>(_onSelectSession);
    on<WorkbenchPromptSubmitted>(_onPromptSubmitted);
    on<WorkbenchPresetChanged>(_onPresetChanged);
    on<WorkbenchModelChanged>(_onModelChanged);
    on<WorkbenchInterruptRequested>(_onInterrupt);
    on<WorkbenchResumeRequested>(_onResume);
    on<WorkbenchForkRequested>(_onFork);
    on<WorkbenchArchiveSessionRequested>(_onArchiveSession);
    on<WorkbenchDeleteSessionRequested>(_onDeleteSession);
    on<WorkbenchArchivedFilterToggled>(_onArchivedFilterToggled);
    on<WorkbenchApprovalPolicyChanged>(_onApprovalPolicyChanged);
    on<WorkbenchRuleRemoved>(_onRuleRemoved);
    on<WorkbenchApprovalResponded>(_onApprovalResponded);
    on<WorkbenchQuestionAnswered>(_onQuestionAnswered);
    on<WorkbenchSnapshotDiffRequested>(_onSnapshotDiff);
    on<WorkbenchStageRevertRequested>(_onStageRevert);
    on<WorkbenchCommitRevertRequested>(_onCommitRevert);
    on<WorkbenchCancelRevertRequested>(_onCancelRevert);
    on<WorkbenchJobOutputRequested>(_onJobOutput);
    on<WorkbenchJobInputSent>(_onJobInput);
    on<WorkbenchJobKilled>(_onJobKilled);
    on<WorkbenchExportSessionRequested>(_onExportSession);
    on<WorkbenchInspectorToggled>(_onInspectorToggled);
    on<WorkbenchErrorCleared>(_onErrorCleared);
    on<WorkbenchEventsReceived>(_onEventsReceived);
    on<WorkbenchStreamErrorOccurred>(_onStreamError);
  }

  final WorkbenchRepository _repo;
  final EventProjector _projector;

  StreamSubscription<EventEntity>? _sseSub;
  Timer? _flushTimer;
  Timer? _reconnectTimer;
  Timer? _jobPollTimer;
  final List<EventEntity> _pendingEvents = <EventEntity>[];

  Future<void> _onHostConnected(
    WorkbenchHostConnected event,
    Emitter<WorkbenchState> emit,
  ) async {
    emit(state.copyWith(connected: true, clearError: true));
    await _refreshCatalogAndSessions(emit);
    if (state.sessions.isNotEmpty) {
      add(WorkbenchSelectSessionRequested(state.sessions.first.sessionId));
    }
  }

  Future<void> _onHostDisconnected(
    WorkbenchHostDisconnected event,
    Emitter<WorkbenchState> emit,
  ) async {
    await _cancelStream();
    emit(const WorkbenchState());
  }

  Future<void> _onCatalogRefresh(
    WorkbenchCatalogRefreshRequested event,
    Emitter<WorkbenchState> emit,
  ) async {
    await _refreshCatalogAndSessions(emit);
  }

  Future<void> _refreshCatalogAndSessions(Emitter<WorkbenchState> emit) async {
    try {
      final provRes = await _repo.listProviders();
      final modRes = await _repo.listModels();
      final sessions = await _repo.listSessions();
      emit(state.copyWith(
        providers: provRes.providers,
        defaultModel: provRes.defaultModel,
        models: modRes.models,
        activeModel: state.activeModel.isEmpty ? modRes.defaultModel : state.activeModel,
        sessions: sessions,
      ));
    } catch (e) {
      emit(state.copyWith(errorMessage: e.toString()));
    }
  }

  Future<void> _onCreateSession(
    WorkbenchCreateSessionRequested event,
    Emitter<WorkbenchState> emit,
  ) async {
    try {
      final desiredRoute = state.activeModel.isNotEmpty &&
              state.activeModel != state.defaultModel
          ? state.activeModel
          : null;
      final created = await _repo.createSession(
        workspaceRoots: <String>[event.workspaceRoot],
        mode: event.mode,
      );
      if (created.sessionId.isNotEmpty && desiredRoute != null) {
        await _repo.setMode(created.sessionId, route: desiredRoute);
      }
      await _refreshCatalogAndSessions(emit);
      if (created.sessionId.isNotEmpty) {
        add(WorkbenchSelectSessionRequested(created.sessionId));
      }
    } catch (e) {
      emit(state.copyWith(errorMessage: e.toString()));
    }
  }

  Future<void> _onSelectSession(
    WorkbenchSelectSessionRequested event,
    Emitter<WorkbenchState> emit,
  ) async {
    await _cancelStream();
    final sid = event.sessionId;
    emit(state.copyWith(
      activeSessionId: sid,
      lastSeq: -1,
      turnRunning: false,
      turn: 0,
      step: 0,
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
      clearError: true,
    ));

    try {
      await _repo.resumeSession(sid);
    } catch (e) {
      if (state.activeSessionId == sid) {
        emit(state.copyWith(errorMessage: e.toString()));
      }
    }
    if (state.activeSessionId != sid) return;

    await _refreshSessionAuxiliary(sid, emit);
    _subscribeStream(sid, afterSeq: -1);
  }

  Future<void> _refreshSessionAuxiliary(
    String sessionId,
    Emitter<WorkbenchState> emit,
  ) async {
    if (state.activeSessionId != sessionId) return;
    try {
      final results = await Future.wait<dynamic>(<Future<dynamic>>[
        _repo.getPolicy(sessionId),
        _repo.listApprovals(sessionId),
        _repo.listQuestions(sessionId),
        _repo.listSnapshots(sessionId),
        _repo.listReverts(sessionId),
        _repo.listJobs(sessionId),
        _repo.getMetrics(sessionId),
      ]);
      if (state.activeSessionId != sessionId) return;

      final pol = results[0] as PolicyEntity;
      final approvals = results[1] as List<ApprovalEntity>;
      final questions = results[2] as List<QuestionEntity>;
      final snapshots = results[3] as List<SnapshotEntity>;
      final reverts = results[4] as List<RevertEntity>;
      final jobs = results[5] as List<JobEntity>;
      final metrics = results[6] as MetricsEntity;

      int? staged;
      for (final rv in reverts) {
        if (rv.status == 'staged') staged = rv.targetSeq;
      }

      unawaited(MacosBridge.setDockBadge(approvals.length + questions.length));
      emit(state.copyWith(
        preset: pol.preset,
        approvalPolicy: pol.approval,
        policyDigest: pol.policyDigest,
        activeModel: pol.route.isNotEmpty
            ? pol.route
            : (state.defaultModel.isNotEmpty ? state.defaultModel : state.activeModel),
        savedRules: pol.savedRules,
        pendingApprovals: approvals,
        pendingQuestions: questions,
        snapshots: snapshots,
        reverts: reverts,
        stagedRevertSeq: staged,
        clearStagedRevertSeq: staged == null,
        jobs: jobs,
        metrics: metrics,
      ));
    } catch (e) {
      emit(state.copyWith(errorMessage: e.toString()));
    }
  }

  void _subscribeStream(String sessionId, {required int afterSeq}) {
    _sseSub?.cancel();
    _sseSub = _repo.subscribe(sessionId, afterSeq: afterSeq).listen(
      (ev) {
        _pendingEvents.add(ev);
        _flushTimer ??= Timer(const Duration(milliseconds: 24), _flushBatch);
      },
      onError: (Object err) {
        if (!isClosed) {
          add(WorkbenchStreamErrorOccurred(sessionId, err.toString()));
        }
      },
      onDone: () {
        _flushBatch();
        if (!isClosed && state.connected && state.activeSessionId == sessionId) {
          _scheduleReconnect(sessionId);
        }
      },
    );
  }

  void _flushBatch() {
    _flushTimer?.cancel();
    _flushTimer = null;
    if (_pendingEvents.isEmpty || isClosed) return;
    final batch = List<EventEntity>.from(_pendingEvents);
    _pendingEvents.clear();
    add(WorkbenchEventsReceived(batch));
  }

  void _scheduleReconnect(String sessionId) {
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(const Duration(seconds: 2), () {
      if (!isClosed && state.connected && state.activeSessionId == sessionId) {
        _subscribeStream(sessionId, afterSeq: state.lastSeq);
      }
    });
  }

  Future<void> _onEventsReceived(
    WorkbenchEventsReceived event,
    Emitter<WorkbenchState> emit,
  ) async {
    final fresh = event.events.where((e) => e.seq > state.lastSeq).toList();
    if (fresh.isEmpty) return;

    final outcome = _projector.applyBatch(
      events: fresh,
      lastSeq: state.lastSeq,
      turnRunning: state.turnRunning,
      turn: state.turn,
      step: state.step,
      preset: state.preset,
      approvalPolicy: state.approvalPolicy,
      activeModel: state.activeModel,
      lastPreSnapId: state.lastPreSnapId,
      lastPreSnapSeq: state.lastPreSnapSeq,
      stagedRevertSeq: state.stagedRevertSeq,
    );

    final nextCards = outcome.newCards.isEmpty
        ? state.cards
        : <TimelineCard>[...state.cards, ...outcome.newCards];

    emit(state.copyWith(
      lastSeq: fresh.last.seq,
      turnRunning: outcome.turnRunning,
      turn: outcome.turn,
      step: outcome.step,
      preset: outcome.preset,
      approvalPolicy: outcome.approvalPolicy,
      activeModel: outcome.activeModel,
      lastPreSnapId: outcome.lastPreSnapId,
      lastPreSnapSeq: outcome.lastPreSnapSeq,
      stagedRevertSeq: outcome.stagedRevertSeq,
      clearStagedRevertSeq: outcome.stagedRevertSeq == null,
      cards: nextCards,
    ));

    final sid = state.activeSessionId;
    if (outcome.refreshAux && sid != null) {
      await _refreshSessionAuxiliary(sid, emit);
    }
    if (outcome.notifyUser &&
        (state.pendingApprovals.isNotEmpty || state.pendingQuestions.isNotEmpty)) {
      unawaited(
        MacosBridge.postNotification(
          title: 'ruyi needs your input',
          body: 'An approval or question is waiting in the active session.',
        ),
      );
    }
  }

  void _onStreamError(
    WorkbenchStreamErrorOccurred event,
    Emitter<WorkbenchState> emit,
  ) {
    emit(state.copyWith(errorMessage: 'SSE stream error: ${event.message}'));
    if (state.connected && state.activeSessionId == event.sessionId) {
      _scheduleReconnect(event.sessionId);
    }
  }

  Future<void> _onPromptSubmitted(
    WorkbenchPromptSubmitted event,
    Emitter<WorkbenchState> emit,
  ) async {
    final sid = state.activeSessionId;
    final trimmed = event.text.trim();
    if (sid == null || trimmed.isEmpty) return;
    try {
      await _repo.prompt(sid, text: trimmed, delivery: event.delivery);
    } catch (e) {
      emit(state.copyWith(errorMessage: e.toString()));
    }
  }

  Future<void> _onPresetChanged(
    WorkbenchPresetChanged event,
    Emitter<WorkbenchState> emit,
  ) async {
    final sid = state.activeSessionId;
    if (sid == null) return;
    try {
      await _repo.setMode(sid, preset: event.preset);
      emit(state.copyWith(preset: event.preset));
    } catch (e) {
      emit(state.copyWith(errorMessage: e.toString()));
    }
  }

  Future<void> _onModelChanged(
    WorkbenchModelChanged event,
    Emitter<WorkbenchState> emit,
  ) async {
    final sid = state.activeSessionId;
    if (sid == null) {
      emit(state.copyWith(activeModel: event.route));
      return;
    }
    try {
      await _repo.setMode(sid, route: event.route);
      emit(state.copyWith(activeModel: event.route));
    } catch (e) {
      emit(state.copyWith(errorMessage: e.toString()));
    }
  }

  Future<void> _onInterrupt(
    WorkbenchInterruptRequested event,
    Emitter<WorkbenchState> emit,
  ) async {
    final sid = state.activeSessionId;
    if (sid == null) return;
    try {
      await _repo.interruptSession(sid);
    } catch (e) {
      emit(state.copyWith(errorMessage: e.toString()));
    }
  }

  Future<void> _onResume(
    WorkbenchResumeRequested event,
    Emitter<WorkbenchState> emit,
  ) async {
    final sid = state.activeSessionId;
    if (sid == null) return;
    try {
      await _repo.resumeSession(sid);
      await _refreshSessionAuxiliary(sid, emit);
    } catch (e) {
      emit(state.copyWith(errorMessage: e.toString()));
    }
  }

  Future<void> _onFork(
    WorkbenchForkRequested event,
    Emitter<WorkbenchState> emit,
  ) async {
    final sid = state.activeSessionId;
    if (sid == null) return;
    try {
      final forked = await _repo.forkSession(sid);
      await _refreshCatalogAndSessions(emit);
      if (forked.childId.isNotEmpty) {
        add(WorkbenchSelectSessionRequested(forked.childId));
      }
    } catch (e) {
      emit(state.copyWith(errorMessage: e.toString()));
    }
  }

  Future<void> _onArchiveSession(
    WorkbenchArchiveSessionRequested event,
    Emitter<WorkbenchState> emit,
  ) async {
    try {
      await _repo.archiveSession(event.sessionId, archived: event.archived);
      await _refreshCatalogAndSessions(emit);
    } catch (e) {
      emit(state.copyWith(errorMessage: e.toString()));
    }
  }

  Future<void> _onDeleteSession(
    WorkbenchDeleteSessionRequested event,
    Emitter<WorkbenchState> emit,
  ) async {
    try {
      if (state.activeSessionId == event.sessionId) {
        await _cancelStream();
        emit(state.copyWith(
          clearActiveSession: true,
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
        ));
      }
      await _repo.deleteSession(event.sessionId);
      await _refreshCatalogAndSessions(emit);
    } catch (e) {
      emit(state.copyWith(errorMessage: e.toString()));
    }
  }

  void _onArchivedFilterToggled(
    WorkbenchArchivedFilterToggled event,
    Emitter<WorkbenchState> emit,
  ) {
    emit(state.copyWith(showArchived: !state.showArchived));
  }

  Future<void> _onApprovalPolicyChanged(
    WorkbenchApprovalPolicyChanged event,
    Emitter<WorkbenchState> emit,
  ) async {
    final sid = state.activeSessionId;
    if (sid == null) return;
    try {
      await _repo.setMode(sid, approval: event.approval);
      emit(state.copyWith(approvalPolicy: event.approval));
      await _refreshSessionAuxiliary(sid, emit);
    } catch (e) {
      emit(state.copyWith(errorMessage: e.toString()));
    }
  }

  Future<void> _onRuleRemoved(
    WorkbenchRuleRemoved event,
    Emitter<WorkbenchState> emit,
  ) async {
    final sid = state.activeSessionId;
    if (sid == null) return;
    try {
      await _repo.removeRule(sid, event.ruleId);
      await _refreshSessionAuxiliary(sid, emit);
    } catch (e) {
      emit(state.copyWith(errorMessage: e.toString()));
    }
  }

  Future<void> _onApprovalResponded(
    WorkbenchApprovalResponded event,
    Emitter<WorkbenchState> emit,
  ) async {
    final sid = state.activeSessionId;
    if (sid == null) return;
    try {
      await _repo.respondApproval(
        sid,
        event.approval.approvalId,
        decision: event.decision,
        savedRule: event.saveRule ? event.approval.suggestedRule : null,
      );
      await _refreshSessionAuxiliary(sid, emit);
    } catch (e) {
      emit(state.copyWith(errorMessage: e.toString()));
    }
  }

  Future<void> _onQuestionAnswered(
    WorkbenchQuestionAnswered event,
    Emitter<WorkbenchState> emit,
  ) async {
    final sid = state.activeSessionId;
    if (sid == null) return;
    try {
      await _repo.answerQuestion(sid, event.questionId, event.answer);
      await _refreshSessionAuxiliary(sid, emit);
    } catch (e) {
      emit(state.copyWith(errorMessage: e.toString()));
    }
  }

  Future<void> _onSnapshotDiff(
    WorkbenchSnapshotDiffRequested event,
    Emitter<WorkbenchState> emit,
  ) async {
    final sid = state.activeSessionId;
    if (sid == null) return;
    try {
      final diff = await _repo.getSnapshotDiff(
        sid,
        fromSnapshotId: event.fromSnapshotId,
        toSnapshotId: event.toSnapshotId,
      );
      emit(state.copyWith(activeDiff: diff));
    } catch (e) {
      emit(state.copyWith(errorMessage: e.toString()));
    }
  }

  Future<void> _onStageRevert(
    WorkbenchStageRevertRequested event,
    Emitter<WorkbenchState> emit,
  ) async {
    final sid = state.activeSessionId;
    if (sid == null) return;
    try {
      await _repo.stageRevert(
        sid,
        targetSeq: event.targetSeq,
        snapshotId: event.snapshotId,
      );
      await _refreshSessionAuxiliary(sid, emit);
    } catch (e) {
      emit(state.copyWith(errorMessage: e.toString()));
    }
  }

  Future<void> _onCommitRevert(
    WorkbenchCommitRevertRequested event,
    Emitter<WorkbenchState> emit,
  ) async {
    final sid = state.activeSessionId;
    if (sid == null) return;
    try {
      await _repo.commitRevert(sid, targetSeq: state.stagedRevertSeq);
      await _refreshSessionAuxiliary(sid, emit);
    } catch (e) {
      emit(state.copyWith(errorMessage: e.toString()));
    }
  }

  Future<void> _onCancelRevert(
    WorkbenchCancelRevertRequested event,
    Emitter<WorkbenchState> emit,
  ) async {
    final sid = state.activeSessionId;
    if (sid == null) return;
    try {
      await _repo.cancelRevert(sid, targetSeq: state.stagedRevertSeq);
      await _refreshSessionAuxiliary(sid, emit);
    } catch (e) {
      emit(state.copyWith(errorMessage: e.toString()));
    }
  }

  Future<void> _onJobOutput(
    WorkbenchJobOutputRequested event,
    Emitter<WorkbenchState> emit,
  ) async {
    final sid = state.activeSessionId;
    if (sid == null) return;
    try {
      final out = await _repo.getJobOutput(sid, event.jobId);
      emit(state.copyWith(activeJobId: event.jobId, activeJobOutput: out));
      _syncJobPollTimer(sid, event.jobId);
    } catch (e) {
      emit(state.copyWith(errorMessage: e.toString()));
    }
  }

  void _syncJobPollTimer(String sessionId, String jobId) {
    _jobPollTimer?.cancel();
    final isRunning = state.jobs.any((j) => j.jobId == jobId && j.status == 'running');
    if (!isRunning) return;
    _jobPollTimer = Timer.periodic(const Duration(milliseconds: 1200), (_) {
      if (isClosed || state.activeSessionId != sessionId || state.activeJobId != jobId) {
        _jobPollTimer?.cancel();
        return;
      }
      final stillRunning = state.jobs.any((j) => j.jobId == jobId && j.status == 'running');
      if (!stillRunning) {
        _jobPollTimer?.cancel();
        return;
      }
      add(WorkbenchJobOutputRequested(jobId));
    });
  }

  Future<void> _onExportSession(
    WorkbenchExportSessionRequested event,
    Emitter<WorkbenchState> emit,
  ) async {
    try {
      final content = await _repo.exportSessionJsonl(event.sessionId);
      await File(event.outputPath).writeAsString(content, flush: true);
    } catch (e) {
      emit(state.copyWith(errorMessage: e.toString()));
    }
  }

  Future<void> _onJobInput(
    WorkbenchJobInputSent event,
    Emitter<WorkbenchState> emit,
  ) async {
    final sid = state.activeSessionId;
    if (sid == null) return;
    try {
      await _repo.sendJobInput(sid, event.jobId, event.data);
      final out = await _repo.getJobOutput(sid, event.jobId);
      emit(state.copyWith(activeJobId: event.jobId, activeJobOutput: out));
    } catch (e) {
      emit(state.copyWith(errorMessage: e.toString()));
    }
  }

  Future<void> _onJobKilled(
    WorkbenchJobKilled event,
    Emitter<WorkbenchState> emit,
  ) async {
    final sid = state.activeSessionId;
    if (sid == null) return;
    try {
      await _repo.killJob(sid, event.jobId);
      await _refreshSessionAuxiliary(sid, emit);
    } catch (e) {
      emit(state.copyWith(errorMessage: e.toString()));
    }
  }

  void _onInspectorToggled(
    WorkbenchInspectorToggled event,
    Emitter<WorkbenchState> emit,
  ) {
    emit(state.copyWith(inspectorOpen: !state.inspectorOpen));
  }

  void _onErrorCleared(
    WorkbenchErrorCleared event,
    Emitter<WorkbenchState> emit,
  ) {
    emit(state.copyWith(clearError: true));
  }

  Future<void> _cancelStream() async {
    _flushTimer?.cancel();
    _flushTimer = null;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _jobPollTimer?.cancel();
    _jobPollTimer = null;
    _pendingEvents.clear();
    await _sseSub?.cancel();
    _sseSub = null;
  }

  @override
  Future<void> close() async {
    await _cancelStream();
    return super.close();
  }
}
