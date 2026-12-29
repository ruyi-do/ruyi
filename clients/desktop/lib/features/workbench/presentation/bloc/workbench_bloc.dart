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
    on<WorkbenchCompactRequested>(_onCompact);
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
    on<WorkbenchStreamDeltasReceived>(_onStreamDeltasReceived);
    on<WorkbenchStreamErrorOccurred>(_onStreamError);
    on<WorkbenchSummariesReceived>(_onSummariesReceived);
    on<WorkbenchGitStatusRefreshRequested>(_onGitStatusRefresh);
  }

  final WorkbenchRepository _repo;
  final EventProjector _projector;

  StreamSubscription<EventEntity>? _sseSub;
  StreamSubscription<List<SessionSummaryEntity>>? _summarySub;
  Timer? _flushTimer;
  Timer? _reconnectTimer;
  Timer? _jobPollTimer;
  String? _streamSessionId;
  int _reconnectAttempts = 0;
  int _selectToken = 0;
  final List<EventEntity> _pendingEvents = <EventEntity>[];
  final StringBuffer _pendingTextDelta = StringBuffer();
  final StringBuffer _pendingReasoningDelta = StringBuffer();
  final Map<String, _CachedSessionView> _sessionCache = <String, _CachedSessionView>{};
  static const int _maxCachedSessions = 12;

  void _saveActiveToCache() {
    final sid = state.activeSessionId;
    if (sid == null || sid.isEmpty || state.lastSeq < 0) return;
    _sessionCache.remove(sid);
    _sessionCache[sid] = _CachedSessionView(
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
      cards: state.cards,
      snapshots: state.snapshots,
      activeDiff: state.activeDiff,
      reverts: state.reverts,
      jobs: state.jobs,
      metrics: state.metrics,
    );
    while (_sessionCache.length > _maxCachedSessions) {
      _sessionCache.remove(_sessionCache.keys.first);
    }
  }

  int _globalPendingCount({String? activeSessionId, int? activePending}) {
    var total = 0;
    final activeId = activeSessionId ?? state.activeSessionId;
    var activeIncluded = false;
    for (final entry in state.sessionSummaries.entries) {
      if (entry.key == activeId && activePending != null) {
        total += activePending;
        activeIncluded = true;
      } else {
        total += entry.value.pendingCount;
      }
    }
    if (!activeIncluded && activePending != null) {
      total += activePending;
    } else if (!activeIncluded) {
      total += state.pendingApprovals.length + state.pendingQuestions.length;
    }
    return total;
  }

  void _subscribeSummaries() {
    _summarySub?.cancel();
    _summarySub = _repo.subscribeSummaries().listen(
      (items) {
        if (!isClosed && state.connected && items.isNotEmpty) {
          add(WorkbenchSummariesReceived(items));
        }
      },
      onError: (_) {
        // Non-fatal: summary stream is progressive enhancement over single-session SSE.
      },
    );
  }

  Future<void> _onHostConnected(
    WorkbenchHostConnected event,
    Emitter<WorkbenchState> emit,
  ) async {
    await _cancelStream();
    _summarySub?.cancel();
    _summarySub = null;
    _sessionCache.clear();
    ++_selectToken;
    unawaited(MacosBridge.setDockBadge(0));
    emit(const WorkbenchState(connected: true));
    await _refreshCatalogAndSessions(emit);
    _subscribeSummaries();
    if (state.connected && state.activeSessionId == null && state.sessions.isNotEmpty) {
      add(WorkbenchSelectSessionRequested(state.sessions.first.sessionId));
    }
  }

  Future<void> _onHostDisconnected(
    WorkbenchHostDisconnected event,
    Emitter<WorkbenchState> emit,
  ) async {
    await _cancelStream();
    _summarySub?.cancel();
    _summarySub = null;
    _sessionCache.clear();
    ++_selectToken;
    unawaited(MacosBridge.setDockBadge(0));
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
      String? modeError;
      if (created.sessionId.isNotEmpty && desiredRoute != null) {
        try {
          await _repo.setMode(created.sessionId, route: desiredRoute);
        } catch (e) {
          modeError = e.toString();
        }
      }
      await _refreshCatalogAndSessions(emit);
      if (modeError != null) {
        emit(state.copyWith(errorMessage: modeError));
      }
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
    final token = ++_selectToken;
    final sid = event.sessionId;
    _saveActiveToCache();
    await _cancelStream();
    if (token != _selectToken) return;
    final cached = _sessionCache[sid];
    emit(state.copyWith(
      activeSessionId: sid,
      lastSeq: cached?.lastSeq ?? -1,
      turnRunning: cached?.turnRunning ?? false,
      turn: cached?.turn ?? 0,
      step: cached?.step ?? 0,
      preset: cached?.preset ?? state.preset,
      approvalPolicy: cached?.approvalPolicy ?? state.approvalPolicy,
      activeModel: cached?.activeModel ?? state.activeModel,
      cards: cached?.cards ?? const [],
      pendingApprovals: const [],
      pendingQuestions: const [],
      savedRules: const [],
      snapshots: cached?.snapshots ?? const [],
      activeDiff: cached?.activeDiff,
      clearActiveDiff: cached?.activeDiff == null,
      reverts: cached?.reverts ?? const [],
      stagedRevertSeq: cached?.stagedRevertSeq,
      clearStagedRevertSeq: cached?.stagedRevertSeq == null,
      lastPreSnapId: cached?.lastPreSnapId,
      clearLastPreSnapId: cached?.lastPreSnapId == null,
      lastPreSnapSeq: cached?.lastPreSnapSeq,
      clearLastPreSnapSeq: cached?.lastPreSnapSeq == null,
      jobs: cached?.jobs ?? const [],
      clearActiveJobId: true,
      clearActiveJobOutput: true,
      metrics: cached?.metrics,
      clearMetrics: cached?.metrics == null,
      clearStreaming: true,
      clearError: true,
    ));

    try {
      await _repo.resumeSession(sid);
    } catch (e) {
      if (token == _selectToken && state.activeSessionId == sid) {
        emit(state.copyWith(errorMessage: e.toString()));
      }
    }
    if (token != _selectToken || state.activeSessionId != sid) return;

    await _refreshSessionAuxiliary(sid, emit);
    if (token != _selectToken || state.activeSessionId != sid) return;
    _subscribeStream(sid, afterSeq: cached?.lastSeq ?? -1);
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

      SnapshotDiffEntity? nextDiff = state.activeDiff;
      if (snapshots.length >= 2 &&
          (nextDiff == null || nextDiff.toSnapshotId != snapshots.last.snapshotId)) {
        try {
          nextDiff = await _repo.getSnapshotDiff(
            sessionId,
            fromSnapshotId: snapshots.first.snapshotId,
            toSnapshotId: snapshots.last.snapshotId,
          );
        } catch (_) {
          // Non-fatal: snapshot diff may be unavailable in non-git workspaces.
        }
      }
      if (state.activeSessionId != sessionId) return;

      unawaited(MacosBridge.setDockBadge(
        _globalPendingCount(
          activeSessionId: sessionId,
          activePending: approvals.length + questions.length,
        ),
      ));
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
        activeDiff: nextDiff,
        reverts: reverts,
        stagedRevertSeq: staged,
        clearStagedRevertSeq: staged == null,
        jobs: jobs,
        metrics: metrics,
      ));
    } catch (e) {
      if (state.activeSessionId == sessionId) {
        emit(state.copyWith(errorMessage: e.toString()));
      }
    }
  }

  void _subscribeStream(String sessionId, {required int afterSeq}) {
    _sseSub?.cancel();
    _streamSessionId = sessionId;
    _sseSub = _repo.subscribe(sessionId, afterSeq: afterSeq).listen(
      (ev) {
        if (_streamSessionId != sessionId) return;
        _reconnectAttempts = 0;
        if (ev.type == 'stream.delta') {
          final kind = ev.data['type'] as String? ?? '';
          final text = ev.data['text'] as String? ?? '';
          if (text.isNotEmpty) {
            if (kind == 'reasoning-delta') {
              _pendingReasoningDelta.write(text);
            } else {
              _pendingTextDelta.write(text);
            }
            _flushTimer ??= Timer(const Duration(milliseconds: 24), _flushBatch);
          }
          return;
        }
        _pendingEvents.add(ev);
        _flushTimer ??= Timer(const Duration(milliseconds: 24), _flushBatch);
      },
      onError: (Object err) {
        if (!isClosed && _streamSessionId == sessionId) {
          add(WorkbenchStreamErrorOccurred(sessionId, err.toString()));
        }
      },
      onDone: () {
        if (_streamSessionId != sessionId) return;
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
    if (isClosed) return;
    final sid = _streamSessionId;
    if (sid == null) {
      _pendingTextDelta.clear();
      _pendingReasoningDelta.clear();
      _pendingEvents.clear();
      return;
    }
    if (_pendingTextDelta.isNotEmpty || _pendingReasoningDelta.isNotEmpty) {
      final t = _pendingTextDelta.toString();
      final r = _pendingReasoningDelta.toString();
      _pendingTextDelta.clear();
      _pendingReasoningDelta.clear();
      add(WorkbenchStreamDeltasReceived(sessionId: sid, textDelta: t, reasoningDelta: r));
    }
    if (_pendingEvents.isNotEmpty) {
      final batch = List<EventEntity>.from(_pendingEvents);
      _pendingEvents.clear();
      add(WorkbenchEventsReceived(sid, batch));
    }
  }

  void _scheduleReconnect(String sessionId) {
    _reconnectTimer?.cancel();
    final delaySecs = (1 << _reconnectAttempts.clamp(0, 4)).clamp(1, 15);
    _reconnectAttempts = (_reconnectAttempts + 1).clamp(0, 10);
    _reconnectTimer = Timer(Duration(seconds: delaySecs), () {
      if (!isClosed && state.connected && state.activeSessionId == sessionId) {
        _subscribeStream(sessionId, afterSeq: state.lastSeq);
      }
    });
  }

  Future<void> _onEventsReceived(
    WorkbenchEventsReceived event,
    Emitter<WorkbenchState> emit,
  ) async {
    if (event.sessionId != state.activeSessionId) return;
    final fresh = event.events.where((e) => e.seq > state.lastSeq).toList()
      ..sort((a, b) => a.seq.compareTo(b.seq));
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
      existingCards: state.cards,
    );

    final nextCards = outcome.updatedCards;
    final shouldClearStreaming = fresh.any(
      (e) =>
          e.type == 'assistant/message' ||
          e.type == 'assistant/attempt' ||
          e.type == 'turn/end',
    );
    final sawUserMessage = fresh.any((e) => e.type == 'user/message');
    final clearSseError =
        state.errorMessage != null && state.errorMessage!.startsWith('SSE stream error:');

    emit(state.copyWith(
      lastSeq: fresh.last.seq,
      turnRunning: outcome.turnRunning,
      turn: outcome.turn,
      step: outcome.step,
      preset: outcome.preset,
      approvalPolicy: outcome.approvalPolicy,
      activeModel: outcome.activeModel,
      lastPreSnapId: outcome.lastPreSnapId,
      clearLastPreSnapId: outcome.lastPreSnapId == null,
      lastPreSnapSeq: outcome.lastPreSnapSeq,
      clearLastPreSnapSeq: outcome.lastPreSnapSeq == null,
      stagedRevertSeq: outcome.stagedRevertSeq,
      clearStagedRevertSeq: outcome.stagedRevertSeq == null,
      cards: nextCards,
      clearStreaming: shouldClearStreaming,
      clearError: clearSseError,
    ));

    final sid = event.sessionId;
    if (sawUserMessage) {
      final hasTitle = state.sessions.any((s) => s.sessionId == sid && s.title.isNotEmpty);
      if (!hasTitle) {
        try {
          final updated = await _repo.listSessions();
          if (state.activeSessionId == sid) {
            emit(state.copyWith(sessions: updated));
          }
        } catch (_) {}
      }
    }
    if (outcome.refreshAux && state.activeSessionId == sid) {
      await _refreshSessionAuxiliary(sid, emit);
    }
    if (outcome.notifyUser &&
        state.activeSessionId == sid &&
        (state.pendingApprovals.isNotEmpty || state.pendingQuestions.isNotEmpty)) {
      unawaited(
        MacosBridge.postNotification(
          title: 'ruyi needs your input',
          body: 'An approval or question is waiting in the active session.',
          sessionId: sid,
        ),
      );
    }
  }

  void _onSummariesReceived(
    WorkbenchSummariesReceived event,
    Emitter<WorkbenchState> emit,
  ) {
    final nextMap = event.isSnapshot
        ? <String, SessionSummaryEntity>{}
        : Map<String, SessionSummaryEntity>.from(state.sessionSummaries);
    for (final item in event.summaries) {
      final prev = state.sessionSummaries[item.sessionId];
      nextMap[item.sessionId] = item;
      // Notify user when an inactive session newly hits a pending approval/question.
      if (item.sessionId != state.activeSessionId &&
          item.pendingCount > (prev?.pendingCount ?? 0)) {
        unawaited(
          MacosBridge.postNotification(
            title: 'ruyi needs your input',
            body: 'Session ${item.sessionId} has a pending approval or question.',
            sessionId: item.sessionId,
          ),
        );
      }
    }
    emit(state.copyWith(sessionSummaries: nextMap));
    unawaited(MacosBridge.setDockBadge(_globalPendingCount()));
  }

  Future<void> _onGitStatusRefresh(
    WorkbenchGitStatusRefreshRequested event,
    Emitter<WorkbenchState> emit,
  ) async {
    try {
      final status = await _repo.getWorkspaceGitStatus(root: event.workspaceRoot);
      emit(state.copyWith(gitStatus: status));
    } catch (_) {
      // Non-fatal in non-git or offline contexts.
    }
  }

  void _onStreamDeltasReceived(
    WorkbenchStreamDeltasReceived event,
    Emitter<WorkbenchState> emit,
  ) {
    if (!state.connected || state.activeSessionId != event.sessionId) return;
    emit(state.copyWith(
      streamingText: event.textDelta.isEmpty
          ? state.streamingText
          : '${state.streamingText}${event.textDelta}',
      streamingReasoning: event.reasoningDelta.isEmpty
          ? state.streamingReasoning
          : '${state.streamingReasoning}${event.reasoningDelta}',
    ));
  }

  void _onStreamError(
    WorkbenchStreamErrorOccurred event,
    Emitter<WorkbenchState> emit,
  ) {
    if (!state.connected || state.activeSessionId != event.sessionId) return;
    final msg = event.message;
    // Stop reconnecting on permanent 404 (session deleted) or 401 (unauthorized).
    final isPermanent = msg.contains('RuyiApiException(404') ||
        msg.contains('RuyiApiException(401');
    emit(state.copyWith(errorMessage: 'SSE stream error: $msg'));
    if (!isPermanent && state.connected && state.activeSessionId == event.sessionId) {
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
      if (state.activeSessionId == sid) {
        emit(state.copyWith(preset: event.preset));
      }
    } catch (e) {
      if (state.activeSessionId == sid) {
        emit(state.copyWith(errorMessage: e.toString()));
      }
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
      if (state.activeSessionId == sid) {
        emit(state.copyWith(activeModel: event.route));
      }
    } catch (e) {
      if (state.activeSessionId == sid) {
        emit(state.copyWith(errorMessage: e.toString()));
      }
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

  Future<void> _onCompact(
    WorkbenchCompactRequested event,
    Emitter<WorkbenchState> emit,
  ) async {
    final sid = state.activeSessionId;
    if (sid == null) return;
    try {
      await _repo.compactSession(sid);
      await _refreshSessionAuxiliary(sid, emit);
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
      if (event.archived &&
          !state.showArchived &&
          state.activeSessionId == event.sessionId) {
        await _cancelStream();
        ++_selectToken;
        unawaited(MacosBridge.setDockBadge(0));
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
          clearStreaming: true,
        ));
      }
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
      await _repo.deleteSession(event.sessionId);
      if (state.activeSessionId == event.sessionId) {
        await _cancelStream();
        ++_selectToken;
        unawaited(MacosBridge.setDockBadge(0));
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
          clearStreaming: true,
        ));
      }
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
      if (state.activeSessionId == sid) {
        emit(state.copyWith(activeDiff: diff));
      }
    } catch (e) {
      if (state.activeSessionId == sid) {
        emit(state.copyWith(errorMessage: e.toString()));
      }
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

  String? _jobPollSessionId;
  String? _jobPollJobId;

  Future<void> _onJobOutput(
    WorkbenchJobOutputRequested event,
    Emitter<WorkbenchState> emit,
  ) async {
    final sid = state.activeSessionId;
    if (sid == null) return;
    try {
      final out = await _repo.getJobOutput(sid, event.jobId);
      if (state.activeSessionId != sid) return;
      emit(state.copyWith(activeJobId: event.jobId, activeJobOutput: out));
      _syncJobPollTimer(sid, event.jobId);
    } catch (e) {
      if (state.activeSessionId == sid) {
        emit(state.copyWith(errorMessage: e.toString()));
      }
    }
  }

  void _syncJobPollTimer(String sessionId, String jobId) {
    final isRunning = state.jobs.any((j) => j.jobId == jobId && j.status == 'running');
    if (!isRunning) {
      _jobPollTimer?.cancel();
      _jobPollTimer = null;
      _jobPollSessionId = null;
      _jobPollJobId = null;
      return;
    }
    if (_jobPollTimer != null &&
        _jobPollSessionId == sessionId &&
        _jobPollJobId == jobId) {
      return;
    }
    _jobPollTimer?.cancel();
    _jobPollSessionId = sessionId;
    _jobPollJobId = jobId;
    _jobPollTimer = Timer.periodic(const Duration(milliseconds: 1200), (_) {
      if (isClosed || state.activeSessionId != sessionId || state.activeJobId != jobId) {
        _jobPollTimer?.cancel();
        _jobPollTimer = null;
        return;
      }
      final stillRunning = state.jobs.any((j) => j.jobId == jobId && j.status == 'running');
      if (!stillRunning) {
        _jobPollTimer?.cancel();
        _jobPollTimer = null;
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
      final content = await _repo.exportSessionJsonl(
        event.sessionId,
        format: event.format,
      );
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
    _streamSessionId = null;
    _reconnectAttempts = 0;
    _flushTimer?.cancel();
    _flushTimer = null;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _jobPollTimer?.cancel();
    _jobPollTimer = null;
    _jobPollSessionId = null;
    _jobPollJobId = null;
    _pendingEvents.clear();
    _pendingTextDelta.clear();
    _pendingReasoningDelta.clear();
    await _sseSub?.cancel();
    _sseSub = null;
  }

  @override
  Future<void> close() async {
    await _cancelStream();
    await _summarySub?.cancel();
    _summarySub = null;
    return super.close();
  }
}

class _CachedSessionView {
  const _CachedSessionView({
    required this.lastSeq,
    required this.turnRunning,
    required this.turn,
    required this.step,
    required this.preset,
    required this.approvalPolicy,
    required this.activeModel,
    required this.lastPreSnapId,
    required this.lastPreSnapSeq,
    required this.stagedRevertSeq,
    required this.cards,
    required this.snapshots,
    required this.activeDiff,
    required this.reverts,
    required this.jobs,
    required this.metrics,
  });

  final int lastSeq;
  final bool turnRunning;
  final int turn;
  final int step;
  final String preset;
  final String approvalPolicy;
  final String activeModel;
  final String? lastPreSnapId;
  final int? lastPreSnapSeq;
  final int? stagedRevertSeq;
  final List<TimelineCard> cards;
  final List<SnapshotEntity> snapshots;
  final SnapshotDiffEntity? activeDiff;
  final List<RevertEntity> reverts;
  final List<JobEntity> jobs;
  final MetricsEntity? metrics;
}
