import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/network/ruyi_api_client.dart';
import '../../../../core/platform/macos_bridge.dart';
import '../../../../core/utils/error_mapper.dart';
import '../../domain/entities/workbench_entities.dart';
import '../../domain/repositories/workbench_repository.dart';
import '../../domain/usecases/event_projector.dart';
import 'session_event_connection.dart';
import 'session_view_state.dart';
import 'workbench_event.dart';
import 'workbench_state.dart';

Map<String, WorktreeStatusEntity> _worktreesToMap(List<WorktreeStatusEntity> items) {
  final out = <String, WorktreeStatusEntity>{};
  for (final item in items) {
    if (item.exists) out[item.sessionId] = item;
  }
  return out;
}

bool _isStrictlyIncreasingSeq(List<EventEntity> events) {
  for (var i = 1; i < events.length; i++) {
    if (events[i].seq <= events[i - 1].seq) return false;
  }
  return true;
}

/// Merges two event lists in ascending `seq` order, deduplicating by `seq`
/// (with [newer] taking precedence on duplicate `seq`).
///
/// Fast path: skips map allocation and O(M log M) sorting when inputs are
/// strictly increasing and non-overlapping (`older.last.seq < newer.first.seq`).
List<EventEntity> mergeEventWindow(
  List<EventEntity> older,
  List<EventEntity> newer,
) {
  if (older.isEmpty) {
    if (_isStrictlyIncreasingSeq(newer)) {
      return List<EventEntity>.of(newer);
    }
  } else if (newer.isEmpty) {
    if (_isStrictlyIncreasingSeq(older)) {
      return List<EventEntity>.of(older);
    }
  } else if (older.last.seq < newer.first.seq &&
      _isStrictlyIncreasingSeq(older) &&
      _isStrictlyIncreasingSeq(newer)) {
    return <EventEntity>[...older, ...newer];
  }
  final bySeq = <int, EventEntity>{};
  for (final event in older) {
    bySeq[event.seq] = event;
  }
  for (final event in newer) {
    bySeq[event.seq] = event;
  }
  final seqs = bySeq.keys.toList()..sort();
  return seqs.map((seq) => bySeq[seq]!).toList();
}

class WorkbenchBloc extends Bloc<WorkbenchEvent, WorkbenchState> {
  WorkbenchBloc({
    required WorkbenchRepository repository,
    this._projector = const EventProjector(),
    this.transcriptPageSize = 200,
    SessionEventConnection? sessionEvents,
  })  : _repo = repository,
        super(const WorkbenchState()) {
    _sessionEvents = sessionEvents ??
        SessionEventConnection(
      subscribe: (sessionId, afterSeq) =>
          _repo.subscribe(sessionId, afterSeq: afterSeq),
      latestSeq: (sessionId) =>
          state.activeSessionId == sessionId ? state.session.lastSeq : -1,
      canReconnect: (sessionId) =>
          !isClosed && state.connected && state.activeSessionId == sessionId,
      onEvents: (sessionId, events) {
        if (!isClosed) add(WorkbenchEventsReceived(sessionId, events));
      },
      onDeltas: (sessionId, textDelta, reasoningDelta) {
        if (!isClosed) {
          add(WorkbenchStreamDeltasReceived(
            sessionId: sessionId,
            textDelta: textDelta,
            reasoningDelta: reasoningDelta,
          ));
        }
      },
      onError: (sessionId, error) {
        if (!isClosed) {
          add(WorkbenchStreamErrorOccurred(
            sessionId,
            error.toString(),
            statusCode: error is RuyiApiException ? error.statusCode : null,
          ));
        }
      },
    );
    on<WorkbenchHostConnected>(_onHostConnected);
    on<WorkbenchHostDisconnected>(_onHostDisconnected);
    on<WorkbenchCatalogRefreshRequested>(_onCatalogRefresh);
    on<WorkbenchCreateSessionRequested>(_onCreateSession);
    on<WorkbenchSelectSessionRequested>(_onSelectSession);
    on<WorkbenchPromptSubmitted>(_onPromptSubmitted);
    on<WorkbenchPresetChanged>(_onPresetChanged);
    on<WorkbenchPlanApproved>(_onPlanApproved);
    on<WorkbenchModelChanged>(_onModelChanged);
    on<WorkbenchInterruptRequested>(_onInterrupt);
    on<WorkbenchCompactRequested>(_onCompact);
    on<WorkbenchGoalCleared>(_onGoalCleared);
    on<WorkbenchGoalPaused>(_onGoalPaused);
    on<WorkbenchGoalResumed>(_onGoalResumed);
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
    on<WorkbenchRevertHunkRequested>(_onRevertHunk);
    on<WorkbenchCommitWorkspaceRequested>(_onCommitWorkspace);
    on<WorkbenchWorktreeMergeRequested>(_onWorktreeMerge);
    on<WorkbenchCommitRevertRequested>(_onCommitRevert);
    on<WorkbenchCancelRevertRequested>(_onCancelRevert);
    on<WorkbenchJobOutputRequested>(_onJobOutput);
    on<WorkbenchJobOutputChunk>(_onJobOutputChunk);
    on<WorkbenchJobStreamEnded>(_onJobStreamEnded);
    on<WorkbenchJobInputSent>(_onJobInput);
    on<WorkbenchJobKilled>(_onJobKilled);
    on<WorkbenchExportSessionRequested>(_onExportSession);
    on<WorkbenchInspectorToggled>(_onInspectorToggled);
    on<WorkbenchInspectorOpenSet>(_onInspectorOpenSet);
    on<WorkbenchInspectorTabSelected>(_onInspectorTabSelected);
    on<WorkbenchErrorCleared>(_onErrorCleared);
    on<WorkbenchStreamReconnectRequested>(_onStreamReconnectRequested);
    on<WorkbenchEventsReceived>(_onEventsReceived);
    on<WorkbenchLoadEarlierEventsRequested>(_onLoadEarlierEventsRequested);
    on<WorkbenchStreamDeltasReceived>(_onStreamDeltasReceived);
    on<WorkbenchStreamErrorOccurred>(_onStreamError);
    on<WorkbenchSummariesReceived>(_onSummariesReceived);
    on<WorkbenchGitStatusRefreshRequested>(_onGitStatusRefresh);
    on<WorkbenchWorktreeRefreshRequested>(_onWorktreeRefresh);
    on<WorkbenchRetryPrompt>(_onRetryPrompt);
    on<WorkbenchForkAtSeq>(_onForkAtSeq);
    on<WorkbenchRollbackToSnapshot>(_onRollbackToSnapshot);
    on<WorkbenchRollbackToSeq>(_onRollbackToSeq);
    on<WorkbenchRenameSession>(_onRenameSession);
    on<WorkbenchTogglePinSession>(_onTogglePinSession);
    on<WorkbenchMarkSessionRead>(_onMarkSessionRead);
    on<WorkbenchDraftChanged>(_onDraftChanged);
    on<WorkbenchDraftAppended>(_onDraftAppended);
    on<WorkbenchSkillsRequested>(_onSkillsRequested);
    on<WorkbenchThinkingLevelChanged>(_onThinkingLevelChanged);
    on<WorkbenchDiffScopeChanged>(_onDiffScopeChanged);
    on<WorkbenchAuditVisibilityChanged>(_onAuditVisibilityChanged);
    on<WorkbenchKernelHealthRequested>(_onKernelHealthRequested);
    on<WorkbenchSummariesConnectionChanged>(_onSummariesConnectionChanged);
    on<WorkbenchSummariesReconnectRequested>(_onSummariesReconnectRequested);
    on<WorkbenchPrefsLoaded>(_onPrefsLoaded);
    on<WorkbenchKernelHealthUpdated>(_onKernelHealthUpdatedEvent);
    on<WorkbenchSkillsUpdated>(_onSkillsUpdatedEvent);
  }

  final WorkbenchRepository _repo;
  final EventProjector _projector;
  final int transcriptPageSize;
  late final SessionEventConnection _sessionEvents;

  StreamSubscription<List<SessionSummaryEntity>>? _summarySub;
  Timer? _summaryReconnectTimer;
  int _summaryReconnectAttempts = 0;
  bool _suppressSummaryReconnect = false;
  Timer? _jobPollTimer;
  StreamSubscription<({String event, Map<String, dynamic> data})>? _jobStreamSub;
  String? _jobStreamJobId;
  int _selectToken = 0;
  String? _lastActiveSessionId;
  final Map<String, SessionViewState> _sessionCache = <String, SessionViewState>{};
  final Map<String, List<EventEntity>> _eventWindows =
      <String, List<EventEntity>>{};
  final Map<String, EventProjectorIndex> _projectorIndices =
      <String, EventProjectorIndex>{};
  static const int _maxCachedSessions = 12;

  void _saveActiveToCache() {
    final sid = state.activeSessionId;
    if (sid == null || sid.isEmpty || state.session.lastSeq < 0) return;
    _sessionCache.remove(sid);
    _sessionCache[sid] = state.session;
    while (_sessionCache.length > _maxCachedSessions) {
      final evicted = _sessionCache.keys.first;
      _sessionCache.remove(evicted);
      _eventWindows.remove(evicted);
      _projectorIndices.remove(evicted);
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
      total += state.session.pendingApprovals.length + state.session.pendingQuestions.length;
    }
    return total;
  }

  Future<void> _loadPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final pinned = prefs.getStringList('ruyi_pinned_sessions') ?? const <String>[];
      final thinking = prefs.getString('ruyi_thinking_level');
      final showAudit = prefs.getBool('ruyi_show_audit_cards');
      if (isClosed) return;
      add(WorkbenchPrefsLoaded(
        pinned: pinned.toSet(),
        thinkingLevel: thinking,
        showAudit: showAudit,
      ));
    } catch (_) {
      // Preferences are optional; defaults remain in effect.
    }
  }

  void _subscribeSummaries() {
    _summaryReconnectTimer?.cancel();
    _summaryReconnectTimer = null;
    _suppressSummaryReconnect = true;
    _summarySub?.cancel();
    _suppressSummaryReconnect = false;
    _summarySub = _repo.subscribeSummaries().listen(
      (items) {
        _summaryReconnectAttempts = 0;
        if (!isClosed && state.connected) {
          if (!state.summaryStreamConnected) {
            add(const WorkbenchSummariesConnectionChanged(true));
          }
          add(WorkbenchSummariesReceived(items, isSnapshot: false));
        }
      },
      onError: (_) {
        if (!_suppressSummaryReconnect) {
          _scheduleSummaryReconnect();
        }
      },
      onDone: () {
        if (!_suppressSummaryReconnect) {
          _scheduleSummaryReconnect();
        }
      },
    );
  }

  void _scheduleSummaryReconnect() {
    if (isClosed || _summaryReconnectTimer != null) return;
    if (!state.connected) return;
    if (state.summaryStreamConnected) {
      add(const WorkbenchSummariesConnectionChanged(false));
    }
    final delaySecs = (1 << _summaryReconnectAttempts.clamp(0, 5)).clamp(1, 30);
    _summaryReconnectAttempts = (_summaryReconnectAttempts + 1).clamp(0, 8);
    _summaryReconnectTimer = Timer(Duration(seconds: delaySecs), () {
      _summaryReconnectTimer = null;
      if (!isClosed && state.connected) {
        _subscribeSummaries();
      }
    });
  }

  Future<void> _cancelSummaries() async {
    _summaryReconnectTimer?.cancel();
    _summaryReconnectTimer = null;
    _summaryReconnectAttempts = 0;
    _suppressSummaryReconnect = true;
    await _summarySub?.cancel();
    _summarySub = null;
    _suppressSummaryReconnect = false;
  }

  Future<void> _onHostConnected(
    WorkbenchHostConnected event,
    Emitter<WorkbenchState> emit,
  ) async {
    await _cancelStream();
    await _cancelSummaries();
    _sessionCache.clear();
    _eventWindows.clear();
    _projectorIndices.clear();
    ++_selectToken;
    final currentActive = state.activeSessionId;
    if (currentActive != null && currentActive.isNotEmpty) {
      _lastActiveSessionId = currentActive;
    }
    unawaited(MacosBridge.setDockBadge(0));
    emit(const WorkbenchState(connected: true));
    unawaited(_loadPrefs());
    await _refreshCatalogAndSessions(emit);
    _subscribeSummaries();
    if (state.connected && state.activeSessionId == null && state.sessions.isNotEmpty) {
      final preferred = _lastActiveSessionId;
      _lastActiveSessionId = null;
      final restored = preferred != null &&
              state.sessions.any((s) => s.sessionId == preferred)
          ? preferred
          : state.sessions.first.sessionId;
      add(WorkbenchSelectSessionRequested(restored, autoRestore: true));
    }
  }

  Future<void> _onHostDisconnected(
    WorkbenchHostDisconnected event,
    Emitter<WorkbenchState> emit,
  ) async {
    await _cancelStream();
    await _cancelSummaries();
    _sessionCache.clear();
    _eventWindows.clear();
    _projectorIndices.clear();
    ++_selectToken;
    final currentActive = state.activeSessionId;
    if (currentActive != null && currentActive.isNotEmpty) {
      _lastActiveSessionId = currentActive;
    }
    unawaited(MacosBridge.setDockBadge(0));
    emit(WorkbenchState(
      pinnedSessionIds: state.pinnedSessionIds,
      thinkingLevel: state.thinkingLevel,
      showAuditCards: state.showAuditCards,
      drafts: state.drafts,
    ));
  }

  void _onPrefsLoaded(
    WorkbenchPrefsLoaded event,
    Emitter<WorkbenchState> emit,
  ) {
    emit(state.copyWith(
      pinnedSessionIds: event.pinned,
      thinkingLevel: event.thinkingLevel ?? state.thinkingLevel,
      showAuditCards: event.showAudit,
    ));
  }

  Future<void> _refreshKernelHealthInto(Emitter<WorkbenchState> emit) async {
    try {
      final health = await _repo.checkHealth();
      if (isClosed) return;
      final available = health['kernelAvailable'] != false;
      emit(state.copyWith(
        kernelAvailable: available,
        kernelError: available ? null : state.kernelError,
        clearKernelError: available,
      ));
    } catch (_) {
      // Health probe failure is non-fatal; connected state drives UI.
    }
  }

  Future<void> _loadSkillsInto(Emitter<WorkbenchState> emit) async {
    try {
      final skills = await _repo.listSkills();
      if (isClosed) return;
      emit(state.copyWith(skills: skills, skillsLoaded: true));
    } catch (_) {
      if (isClosed) return;
      emit(state.copyWith(skills: const <SkillEntity>[], skillsLoaded: true));
    }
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
      var worktrees = state.worktrees;
      try {
        worktrees = _worktreesToMap(await _repo.listWorktrees());
      } catch (_) {
        // Best-effort: older hosts or fake repositories have no worktree surface.
      }
      String resolvedActiveModel = state.session.activeModel;
      bool isConfiguredRef(String ref) {
        if (ref.isEmpty) return false;
        final pid = ref.contains('/') ? ref.split('/').first : 'deepseek';
        return provRes.providers.any((p) => p.id == pid && p.configured);
      }
      if (resolvedActiveModel.isEmpty || !isConfiguredRef(resolvedActiveModel)) {
        if (isConfiguredRef(modRes.defaultModel)) {
          resolvedActiveModel = modRes.defaultModel;
        } else {
          final fallback = modRes.models.where((m) => m.configured).toList();
          if (fallback.isNotEmpty) {
            resolvedActiveModel = fallback.first.id;
          } else if (resolvedActiveModel.isEmpty) {
            resolvedActiveModel = modRes.defaultModel;
          }
        }
      }
      emit(state.copyWith(
        providers: provRes.providers,
        defaultModel: provRes.defaultModel,
        models: modRes.models,
        session: state.session.copyWith(activeModel: resolvedActiveModel),
        sessions: sessions,
        worktrees: worktrees,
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
      final desiredRoute = event.model ??
          (state.session.activeModel.isNotEmpty &&
                  state.session.activeModel != state.defaultModel
              ? state.session.activeModel
              : null);
      final desiredThinking = (event.thinking != null && event.thinking!.trim().isNotEmpty)
          ? event.thinking!.trim()
          : (state.thinkingLevel.isNotEmpty && state.thinkingLevel != 'auto'
              ? state.thinkingLevel
              : null);
      final created = await _repo.createSession(
        workspaceRoots: <String>[event.workspaceRoot],
        mode: event.mode,
        worktree: event.worktree,
        worktreeBase: event.worktreeBase,
      );
      if (event.thinking != null &&
          event.thinking!.trim().isNotEmpty &&
          event.thinking!.trim() != state.thinkingLevel) {
        final nextThinking = event.thinking!.trim();
        emit(state.copyWith(thinkingLevel: nextThinking));
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('ruyi_thinking_level', nextThinking);
        } catch (_) {
          // Best-effort preference persistence.
        }
      }
      String? modeError;
      Object? promptError;
      if (created.sessionId.isNotEmpty &&
          (desiredRoute != null ||
              event.preset != null ||
              event.approval != null ||
              desiredThinking != null)) {
        try {
          await _repo.setMode(
            created.sessionId,
            route: desiredRoute,
            preset: event.preset,
            approval: event.approval,
            thinking: desiredThinking,
          );
        } catch (e) {
          modeError = e.toString();
        }
      }
      if (created.sessionId.isNotEmpty &&
          event.initialPrompt != null &&
          event.initialPrompt!.trim().isNotEmpty) {
        try {
          await _repo.prompt(
            created.sessionId,
            text: event.initialPrompt!.trim(),
            delivery: 'steer',
            attachments: event.attachments,
          );
        } catch (e) {
          modeError ??= e.toString();
          promptError = e;
        }
      }
      await _refreshCatalogAndSessions(emit);
      if (modeError != null) {
        emit(state.copyWith(
          errorMessage: modeError,
          lastFailedPrompt: promptError != null ? event.initialPrompt : null,
          lastFailedAttachments: promptError != null ? event.attachments : null,
          failedPromptNonce: promptError != null ? state.failedPromptNonce + 1 : null,
        ));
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
    if (event.autoRestore &&
        state.activeSessionId != null &&
        state.activeSessionId!.isNotEmpty) {
      return;
    }
    final token = ++_selectToken;
    final sid = event.sessionId;
    _saveActiveToCache();
    await _cancelStream();
    if (token != _selectToken) return;
    final cached = _sessionCache[sid];
    final fallback = SessionViewState(
      preset: state.session.preset,
      approvalPolicy: state.session.approvalPolicy,
      activeModel: state.session.activeModel,
      diffScope: state.session.diffScope,
      diffFromSnapshotId: state.session.diffFromSnapshotId,
      diffToSnapshotId: state.session.diffToSnapshotId,
    );
    final selectedSession = (cached ?? fallback).copyWith(
      diffScope: state.session.diffScope,
      diffFromSnapshotId: state.session.diffFromSnapshotId,
      clearDiffFromSnapshotId: state.session.diffFromSnapshotId == null,
      diffToSnapshotId: state.session.diffToSnapshotId,
      clearDiffToSnapshotId: state.session.diffToSnapshotId == null,
      pendingApprovals: const [],
      pendingQuestions: const [],
      savedRules: const [],
      clearActiveJobId: true,
      clearActiveJobOutput: true,
      clearStreaming: true,
      clearOptimisticPrompt: true,
      planApprovalPending: false,
      clearGoalPendingAction: true,
    );
    emit(state.copyWith(
      activeSessionId: sid,
      session: selectedSession,
      clearError: true,
      timelineFocusSeq: event.focusSeq,
      clearTimelineFocus: event.focusSeq == null || event.focusSeq! < 0,
      timelineFocusNonce: event.focusSeq != null && event.focusSeq! >= 0
          ? state.timelineFocusNonce + 1
          : state.timelineFocusNonce,
      unreadSessionIds: {...state.unreadSessionIds}..remove(sid),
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
    if (cached == null) {
      await _loadRecentEventWindow(
        sid,
        token,
        emit,
        focusSeq: event.focusSeq,
      );
      if (token != _selectToken || state.activeSessionId != sid) return;
    } else if (event.focusSeq != null && event.focusSeq! >= 0) {
      await _backfillFocusSeq(sid, event.focusSeq!, token, emit);
      if (token != _selectToken || state.activeSessionId != sid) return;
    }
    _sessionEvents.connect(sid, afterSeq: state.session.lastSeq);
  }

  ProjectionOutcome _projectTranscriptFromScratch(
    List<EventEntity> events, {
    required SessionViewState base,
    required bool runningSeed,
    String? sessionId,
  }) {
    final index = EventProjectorIndex();
    final outcome = _projector.applyBatch(
      events: events,
      lastSeq: -1,
      turnRunning: runningSeed,
      turn: 0,
      step: 0,
      preset: base.preset,
      approvalPolicy: base.approvalPolicy,
      activeModel: base.activeModel,
      lastPreSnapId: base.lastPreSnapId,
      lastPreSnapSeq: base.lastPreSnapSeq,
      stagedRevertSeq: base.stagedRevertSeq,
      index: index,
    );
    if (sessionId != null && sessionId.isNotEmpty) {
      _projectorIndices[sessionId] = index;
    }
    return outcome;
  }

  List<EventEntity> _mergeEventWindow(
    List<EventEntity> older,
    List<EventEntity> newer,
  ) =>
      mergeEventWindow(older, newer);

  Future<void> _loadRecentEventWindow(
    String sessionId,
    int token,
    Emitter<WorkbenchState> emit,
    {int? focusSeq}
  ) async {
    final repo = _repo;
    if (repo case final SessionEventPagingRepository pager) {
      try {
        final page = await pager.getSessionEventsPage(
          sessionId,
          limit: transcriptPageSize,
        );
        if (token != _selectToken || state.activeSessionId != sessionId) return;
        var events = List<EventEntity>.from(page.events);
        var hasOlder = page.hasMore;
        if (focusSeq != null && focusSeq >= 0 && events.isNotEmpty) {
          final extended = await _extendWindowForFocus(
            pager,
            sessionId,
            focusSeq,
            events: events,
            hasOlder: hasOlder,
            token: token,
          );
          events = extended.events;
          hasOlder = extended.hasOlder;
          if (token != _selectToken || state.activeSessionId != sessionId) return;
        }
        _eventWindows[sessionId] = events;
        if (events.isEmpty) {
          emit(state.copyWith(
            session: state.session.copyWith(
              hasOlderEvents: hasOlder,
              loadingEarlierEvents: false,
            ),
          ));
          return;
        }
        final runningSeed =
            state.sessionSummaries[sessionId]?.turnRunning ??
                state.session.turnRunning;
        final outcome = _projectTranscriptFromScratch(
          events,
          base: state.session,
          runningSeed: runningSeed,
          sessionId: sessionId,
        );
        emit(state.copyWith(
          session: state.session.copyWith(
            lastSeq: events.last.seq,
            turnRunning: outcome.turnRunning,
            turn: outcome.turn,
            step: outcome.step,
            cards: outcome.updatedCards,
            trustByTurn: outcome.trustByTurn,
            planSteps: outcome.planSteps,
            goal: outcome.goal,
            clearGoal: outcome.goal == null,
            hasOlderEvents: hasOlder,
            loadingEarlierEvents: false,
          ),
        ));
      } catch (_) {
        // Older hosts without bounded event pagination still work via SSE replay.
        if (token == _selectToken && state.activeSessionId == sessionId) {
          emit(state.copyWith(
            session: state.session.copyWith(
              hasOlderEvents: false,
              loadingEarlierEvents: false,
            ),
          ));
        }
      }
      return;
    }
  }

  bool _windowContainsSeq(String sessionId, int seq) {
    final window = _eventWindows[sessionId];
    if (window == null) return false;
    return window.any((event) => event.seq == seq);
  }

  Future<({List<EventEntity> events, bool hasOlder})> _extendWindowForFocus(
    SessionEventPagingRepository pager,
    String sessionId,
    int focusSeq, {
    required List<EventEntity> events,
    required bool hasOlder,
    required int token,
  }) async {
    var merged = events;
    var older = hasOlder;
    var pages = 0;
    while (merged.isNotEmpty &&
        focusSeq < merged.first.seq &&
        older &&
        pages < 100) {
      final page = await pager.getSessionEventsPage(
        sessionId,
        limit: 1000,
        beforeSeq: merged.first.seq,
      );
      if (token != _selectToken || state.activeSessionId != sessionId) {
        return (events: merged, hasOlder: older);
      }
      if (page.events.isEmpty) {
        older = false;
        break;
      }
      merged = _mergeEventWindow(page.events, merged);
      older = page.hasMore;
      pages++;
    }
    return (events: merged, hasOlder: older);
  }

  Future<void> _backfillFocusSeq(
    String sessionId,
    int focusSeq,
    int token,
    Emitter<WorkbenchState> emit,
  ) async {
    final repo = _repo;
    if (repo is! SessionEventPagingRepository) return;
    final window = _eventWindows[sessionId];
    if (window == null ||
        window.isEmpty ||
        focusSeq > window.last.seq ||
        _windowContainsSeq(sessionId, focusSeq)) {
      return;
    }
    final pager = repo as SessionEventPagingRepository;
    final page = await pager.getSessionEventsPage(
      sessionId,
      limit: 1000,
      beforeSeq: window.first.seq,
    );
    if (token != _selectToken || state.activeSessionId != sessionId) return;
    if (page.events.isEmpty) {
      emit(state.copyWith(
        session: state.session.copyWith(hasOlderEvents: false),
      ));
      return;
    }
    final extended = await _extendWindowForFocus(
      pager,
      sessionId,
      focusSeq,
      events: _mergeEventWindow(page.events, window),
      hasOlder: page.hasMore,
      token: token,
    );
    if (token != _selectToken || state.activeSessionId != sessionId) return;
    _eventWindows[sessionId] = extended.events;
    final outcome = _projectTranscriptFromScratch(
      extended.events,
      base: state.session,
      runningSeed: state.session.turnRunning,
      sessionId: sessionId,
    );
    emit(state.copyWith(
      session: state.session.copyWith(
        turnRunning: outcome.turnRunning,
        turn: outcome.turn,
        step: outcome.step,
        cards: outcome.updatedCards,
        trustByTurn: outcome.trustByTurn,
        planSteps: outcome.planSteps,
        goal: outcome.goal,
        clearGoal: outcome.goal == null,
        hasOlderEvents: extended.hasOlder,
        loadingEarlierEvents: false,
      ),
    ));
  }

  Future<SnapshotDiffEntity?> _computeScopedDiff(
    String sessionId,
    List<SnapshotEntity> snapshots,
    String scope,
  ) async {
    try {
      if (scope == 'worktree') {
        return await _repo.getSnapshotDiff(sessionId, scope: 'worktree');
      }
      if (snapshots.isEmpty) return state.session.activeDiff;
      SnapshotEntity from;
      SnapshotEntity to;
      if (scope == 'session') {
        from = snapshots.firstWhere((s) => s.phase == 'pre', orElse: () => snapshots.first);
        to = snapshots.last;
      } else {
        final lastTurn = snapshots.last.turn;
        final turnSnaps = snapshots.where((s) => s.turn == lastTurn).toList();
        from = turnSnaps.firstWhere((s) => s.phase == 'pre', orElse: () => turnSnaps.first);
        to = snapshots.last;
        if (from.snapshotId == to.snapshotId && snapshots.length >= 2) {
          to = snapshots[snapshots.length - 2];
        }
      }
      return await _repo.getSnapshotDiff(
        sessionId,
        fromSnapshotId: from.snapshotId,
        toSnapshotId: to.snapshotId,
      );
    } catch (_) {
      return state.session.activeDiff;
    }
  }

  Future<void> _refreshSessionAuxiliary(
    String sessionId,
    Emitter<WorkbenchState> emit,
  ) async {
    if (state.activeSessionId != sessionId) return;
    try {
      final (
        policy,
        approvals,
        questions,
        snapshots,
        reverts,
        jobs,
        metrics,
      ) = await (
        _repo.getPolicy(sessionId),
        _repo.listApprovals(sessionId),
        _repo.listQuestions(sessionId),
        _repo.listSnapshots(sessionId),
        _repo.listReverts(sessionId),
        _repo.listJobs(sessionId),
        _repo.getMetrics(sessionId),
      ).wait;
      if (state.activeSessionId != sessionId) return;

      int? staged;
      for (final rv in reverts) {
        if (rv.status == 'staged') staged = rv.targetSeq;
      }

      SnapshotDiffEntity? nextDiff;
      if (state.session.diffFromSnapshotId != null &&
          state.session.diffFromSnapshotId!.isNotEmpty) {
        try {
          nextDiff = await _repo.getSnapshotDiff(
            sessionId,
            fromSnapshotId: state.session.diffFromSnapshotId,
            toSnapshotId: state.session.diffToSnapshotId,
          );
        } catch (_) {
          nextDiff = state.session.activeDiff;
        }
      } else {
        nextDiff =
            await _computeScopedDiff(sessionId, snapshots, state.session.diffScope);
      }
      if (state.activeSessionId != sessionId) return;

      unawaited(MacosBridge.setDockBadge(
        _globalPendingCount(
          activeSessionId: sessionId,
          activePending: approvals.length + questions.length,
        ),
      ));
      emit(state.copyWith(
        session: state.session.copyWith(
          preset: policy.preset,
          approvalPolicy: policy.approval,
          policyDigest: policy.policyDigest,
          activeModel: policy.route.isNotEmpty
              ? policy.route
              : (state.defaultModel.isNotEmpty
                  ? state.defaultModel
                  : state.session.activeModel),
          savedRules: policy.savedRules,
          pendingApprovals: approvals,
          pendingQuestions: questions,
          snapshots: snapshots,
          activeDiff: nextDiff,
          reverts: reverts,
          stagedRevertSeq: staged,
          clearStagedRevertSeq: staged == null,
          jobs: jobs,
          metrics: metrics,
        ),
      ));
    } catch (e) {
      if (state.activeSessionId == sessionId) {
        emit(state.copyWith(errorMessage: e.toString()));
      }
    }
  }

  Future<void> _onEventsReceived(
    WorkbenchEventsReceived event,
    Emitter<WorkbenchState> emit,
  ) async {
    if (event.sessionId != state.activeSessionId) return;
    final fresh = <EventEntity>[];
    var freshStrictlyIncreasing = true;
    var prevSeq = state.session.lastSeq;
    for (final e in event.events) {
      if (e.seq <= state.session.lastSeq) continue;
      if (e.seq <= prevSeq) freshStrictlyIncreasing = false;
      prevSeq = e.seq;
      fresh.add(e);
    }
    if (fresh.isEmpty) return;
    if (!freshStrictlyIncreasing) {
      fresh.sort((a, b) => a.seq.compareTo(b.seq));
    }
    final existingWindow = _eventWindows[event.sessionId];
    if (existingWindow != null &&
        existingWindow.isNotEmpty &&
        freshStrictlyIncreasing &&
        existingWindow.last.seq < fresh.first.seq) {
      existingWindow.addAll(fresh);
    } else {
      _eventWindows[event.sessionId] = _mergeEventWindow(
        existingWindow ?? const <EventEntity>[],
        fresh,
      );
    }

    final projectorIndex = _projectorIndices.putIfAbsent(
      event.sessionId,
      EventProjectorIndex.new,
    );
    final outcome = _projector.applyBatch(
      events: fresh,
      lastSeq: state.session.lastSeq,
      turnRunning: state.session.turnRunning,
      turn: state.session.turn,
      step: state.session.step,
      preset: state.session.preset,
      approvalPolicy: state.session.approvalPolicy,
      activeModel: state.session.activeModel,
      lastPreSnapId: state.session.lastPreSnapId,
      lastPreSnapSeq: state.session.lastPreSnapSeq,
      stagedRevertSeq: state.session.stagedRevertSeq,
      existingCards: state.session.cards,
      existingTrustByTurn: state.session.trustByTurn,
      existingPlanSteps: state.session.planSteps,
      existingGoal: state.session.goal,
      index: projectorIndex,
    );

    final nextCards = outcome.updatedCards;
    final shouldClearStreaming = fresh.any(
      (e) =>
          e.type == 'assistant/message' ||
          e.type == 'assistant/attempt' ||
          e.type == 'turn/end',
    );
    final sawUserMessage = fresh.any((e) => e.type == 'user/message');
    final shouldClearOptimistic = state.session.optimisticPrompt != null &&
        nextCards.any((c) =>
            c.kind == TimelineCardKind.user &&
            c.rawPrompt == state.session.optimisticPrompt);
    final clearSseError =
        state.errorMessage != null && state.errorMessage!.startsWith('SSE stream error:');

    emit(state.copyWith(
      session: state.session.copyWith(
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
        clearOptimisticPrompt: shouldClearOptimistic,
        trustByTurn: outcome.trustByTurn,
        planSteps: outcome.planSteps,
        goal: outcome.goal,
        clearGoal: outcome.goal == null,
      ),
      clearError: clearSseError,
      gitRefreshNonce: outcome.refreshAux
          ? state.gitRefreshNonce + 1
          : state.gitRefreshNonce,
      unreadSessionIds: {...state.unreadSessionIds}..remove(event.sessionId),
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
        } catch (_) {
          // Best-effort session title refresh.
        }
      }
    }
    if (outcome.refreshAux && state.activeSessionId == sid) {
      await _refreshSessionAuxiliary(sid, emit);
    }
    if (outcome.notifyUser &&
        state.activeSessionId == sid &&
        (state.session.pendingApprovals.isNotEmpty ||
            state.session.pendingQuestions.isNotEmpty)) {
      unawaited(
        MacosBridge.postNotification(
          title: 'Ruyi needs your input',
          body: 'An approval or question is waiting in the active session.',
          sessionId: sid,
        ),
      );
    }
  }

  Future<void> _onLoadEarlierEventsRequested(
    WorkbenchLoadEarlierEventsRequested event,
    Emitter<WorkbenchState> emit,
  ) async {
    final sid = state.activeSessionId;
    final repo = _repo;
    if (sid == null ||
        sid.isEmpty ||
        !state.session.hasOlderEvents ||
        state.session.loadingEarlierEvents ||
        repo is! SessionEventPagingRepository) {
      return;
    }
    final pager = repo as SessionEventPagingRepository;
    final window = _eventWindows[sid];
    if (window == null || window.isEmpty) {
      emit(state.copyWith(
        session: state.session.copyWith(
          hasOlderEvents: false,
          loadingEarlierEvents: false,
        ),
      ));
      return;
    }
    final oldestSeq = window.first.seq;
    emit(state.copyWith(
      clearError: true,
      session: state.session.copyWith(loadingEarlierEvents: true),
    ));
    try {
      final page = await pager.getSessionEventsPage(
        sid,
        limit: transcriptPageSize,
        beforeSeq: oldestSeq,
      );
      if (state.activeSessionId != sid) return;
      final currentWindow =
          _eventWindows[sid] ?? const <EventEntity>[];
      if (page.events.isEmpty) {
        emit(state.copyWith(
          session: state.session.copyWith(
            hasOlderEvents: false,
            loadingEarlierEvents: false,
          ),
        ));
        return;
      }
      final merged = _mergeEventWindow(page.events, currentWindow);
      _eventWindows[sid] = merged;
      final outcome = _projectTranscriptFromScratch(
        merged,
        base: state.session,
        runningSeed: state.session.turnRunning,
        sessionId: sid,
      );
      emit(state.copyWith(
        session: state.session.copyWith(
          turnRunning: outcome.turnRunning,
          turn: outcome.turn,
          step: outcome.step,
          cards: outcome.updatedCards,
          trustByTurn: outcome.trustByTurn,
          planSteps: outcome.planSteps,
          goal: outcome.goal,
          clearGoal: outcome.goal == null,
          hasOlderEvents: page.hasMore,
          loadingEarlierEvents: false,
        ),
      ));
    } catch (e) {
      if (state.activeSessionId == sid) {
        emit(state.copyWith(
          errorMessage: e.toString(),
          session: state.session.copyWith(loadingEarlierEvents: false),
        ));
      }
    }
  }

  void _onSummariesReceived(
    WorkbenchSummariesReceived event,
    Emitter<WorkbenchState> emit,
  ) {
    final nextMap = event.isSnapshot
        ? <String, SessionSummaryEntity>{}
        : Map<String, SessionSummaryEntity>.from(state.sessionSummaries);
    var unread = {...state.unreadSessionIds};
    for (final item in event.summaries) {
      final prev = state.sessionSummaries[item.sessionId];
      nextMap[item.sessionId] = item;
      if (item.sessionId == state.activeSessionId) {
        unread.remove(item.sessionId);
        continue;
      }
      final finished = prev != null && prev.turnRunning && !item.turnRunning;
      final needsInput = prev != null && item.pendingCount > prev.pendingCount;
      final failed = prev != null &&
          (prev.lastError ?? '').isEmpty &&
          (item.lastError ?? '').isNotEmpty;
      if (finished || needsInput || failed) {
        unread.add(item.sessionId);
        final title = finished
            ? 'Ruyi finished a turn'
            : failed
                ? 'Ruyi hit an error'
                : 'Ruyi needs your input';
        final body = item.title != null && item.title!.isNotEmpty
            ? item.title!
            : finished
                ? 'A background session finished its turn.'
                : failed
                    ? (item.lastError ?? 'A background session failed.')
                    : 'An approval or question is waiting in a background session.';
        unawaited(
          MacosBridge.postNotification(
            title: title,
            body: body,
            sessionId: item.sessionId,
          ),
        );
      }
    }
    emit(state.copyWith(sessionSummaries: nextMap, unreadSessionIds: unread));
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
    try {
      emit(state.copyWith(worktrees: _worktreesToMap(await _repo.listWorktrees())));
    } catch (_) {
      // Non-fatal: worktree listing is optional.
    }
  }

  Future<void> _onWorktreeRefresh(
    WorkbenchWorktreeRefreshRequested event,
    Emitter<WorkbenchState> emit,
  ) async {
    try {
      emit(state.copyWith(worktrees: _worktreesToMap(await _repo.listWorktrees())));
    } catch (_) {
      // Non-fatal: worktree listing is optional.
    }
  }

  void _onStreamDeltasReceived(
    WorkbenchStreamDeltasReceived event,
    Emitter<WorkbenchState> emit,
  ) {
    if (!state.connected || state.activeSessionId != event.sessionId) return;
    emit(state.copyWith(
      session: state.session.copyWith(
        streamingText: event.textDelta.isEmpty
            ? state.session.streamingText
            : '${state.session.streamingText}${event.textDelta}',
        streamingReasoning: event.reasoningDelta.isEmpty
            ? state.session.streamingReasoning
            : '${state.session.streamingReasoning}${event.reasoningDelta}',
      ),
    ));
  }

  void _onStreamError(
    WorkbenchStreamErrorOccurred event,
    Emitter<WorkbenchState> emit,
  ) {
    if (!state.connected || state.activeSessionId != event.sessionId) return;
    final msg = event.message;
    final isPermanent = event.statusCode == 404 ||
        event.statusCode == 401;
    emit(state.copyWith(
      errorMessage: 'SSE stream error: $msg',
      errorCode: event.statusCode == null ? null : 'HTTP_${event.statusCode}',
    ));
    if (!isPermanent && state.connected && state.activeSessionId == event.sessionId) {
      _sessionEvents.scheduleReconnect(event.sessionId);
    }
  }

  Future<void> _onPromptSubmitted(
    WorkbenchPromptSubmitted event,
    Emitter<WorkbenchState> emit,
  ) async {
    await _submitPrompt(
      event.text,
      emit,
      delivery: event.delivery,
      attachments: event.attachments,
    );
  }

  Future<void> _onRetryPrompt(
    WorkbenchRetryPrompt event,
    Emitter<WorkbenchState> emit,
  ) async {
    await _submitPrompt(event.text, emit);
  }

  Future<void> _submitPrompt(
    String rawText,
    Emitter<WorkbenchState> emit, {
    String delivery = 'steer',
    List<WorkbenchAttachment> attachments = const <WorkbenchAttachment>[],
    bool recordHistory = true,
  }) async {
    final sid = state.activeSessionId;
    final trimmed = rawText.trim();
    if (sid == null || trimmed.isEmpty) return;
    emit(state.copyWith(
      session: state.session.copyWith(optimisticPrompt: trimmed),
      clearError: true,
    ));
    try {
      await _repo.prompt(
        sid,
        text: trimmed,
        delivery: delivery,
        attachments: attachments,
      );
      if (isClosed) return;
      final prev = state.inputHistory[sid] ?? const <String>[];
      final nextHist = <String>[...prev];
      if (recordHistory && (nextHist.isEmpty || nextHist.last != trimmed)) {
        nextHist.add(trimmed);
        if (nextHist.length > 50) {
          nextHist.removeRange(0, nextHist.length - 50);
        }
      }
      emit(state.copyWith(
        inputHistory: recordHistory
            ? {...state.inputHistory, sid: nextHist}
            : state.inputHistory,
        clearError: true,
        clearLastFailedPrompt: true,
      ));
    } catch (e) {
      if (isClosed) return;
      final parsed = _parseApiError(e);
      final kernelDown = parsed.code == 'KERNEL_UNAVAILABLE' ||
          (e is RuyiApiException && e.statusCode == 503);
      emit(state.copyWith(
        errorMessage: e.toString(),
        errorCode: parsed.code,
        lastFailedPrompt: rawText,
        lastFailedAttachments: attachments,
        failedPromptNonce: state.failedPromptNonce + 1,
        session: state.session.copyWith(clearOptimisticPrompt: true),
        kernelAvailable: kernelDown ? false : state.kernelAvailable,
        kernelError: kernelDown ? parsed.message : state.kernelError,
        clearKernelError: !kernelDown && state.kernelError == null,
      ));
    }
  }

  ({String? code, String message}) _parseApiError(Object error) {
    String message = error.toString();
    String? code;
    if (error is RuyiApiException) {
      try {
        final decoded = jsonDecode(error.body);
        if (decoded is Map) {
          final err = decoded['error'];
          if (err is Map) {
            code = err['code'] as String?;
            final m = err['message'];
            if (m is String && m.isNotEmpty) message = m;
          } else {
            code = decoded['code'] as String?;
          }
        }
      } catch (_) {
        // Body may be non-JSON.
      }
      if (code == null && error.statusCode == 404) code = 'NOT_FOUND';
      if (code == null && error.statusCode == 503) code = 'KERNEL_UNAVAILABLE';
      if (code == null && error.statusCode == 401) code = 'UNAUTHORIZED';
      code ??= 'HTTP_${error.statusCode}';
    }
    return (code: code, message: message);
  }

  Future<void> _onPresetChanged(
    WorkbenchPresetChanged event,
    Emitter<WorkbenchState> emit,
  ) async {
    final sid = state.activeSessionId;
    if (sid == null || state.session.planApprovalPending) return;
    try {
      await _repo.setMode(sid, preset: event.preset);
      if (state.activeSessionId == sid) {
        emit(state.copyWith(
          session: state.session.copyWith(preset: event.preset),
        ));
      }
    } catch (e) {
      if (state.activeSessionId == sid) {
        emit(state.copyWith(errorMessage: e.toString()));
      }
    }
  }

  Future<void> _onPlanApproved(
    WorkbenchPlanApproved event,
    Emitter<WorkbenchState> emit,
  ) async {
    final sid = state.activeSessionId;
    if (sid == null ||
        state.session.preset != 'plan' ||
        state.session.planApprovalPending) {
      return;
    }
    emit(state.copyWith(
      clearError: true,
      session: state.session.copyWith(planApprovalPending: true),
    ));
    try {
      await _repo.setMode(sid, preset: 'build');
      if (isClosed) return;
      if (state.activeSessionId != sid) {
        final cached = _sessionCache[sid];
        if (cached != null) {
          _sessionCache[sid] = cached.copyWith(
            preset: 'build',
            planApprovalPending: false,
          );
        }
        return;
      }
      emit(state.copyWith(
        clearError: true,
        session: state.session.copyWith(
          preset: 'build',
          planApprovalPending: false,
        ),
      ));
      await _submitPrompt(
        'Plan approved. Implement the plan above now, keep plan and todo '
        'progress updated as you go, and verify the result before finishing. '
        'If you hit a blocker, report the exact blocker instead of stopping '
        'silently.',
        emit,
        recordHistory: false,
      );
    } catch (e) {
      if (isClosed || state.activeSessionId != sid) return;
      emit(state.copyWith(
        errorMessage: e.toString(),
        session: state.session.copyWith(planApprovalPending: false),
      ));
    }
  }

  Future<void> _onModelChanged(
    WorkbenchModelChanged event,
    Emitter<WorkbenchState> emit,
  ) async {
    final sid = state.activeSessionId;
    if (sid == null) {
      emit(state.copyWith(
        session: state.session.copyWith(activeModel: event.route),
      ));
      return;
    }
    try {
      await _repo.setMode(sid, route: event.route);
      if (state.activeSessionId == sid) {
        emit(state.copyWith(
          session: state.session.copyWith(activeModel: event.route),
        ));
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

  Future<void> _onGoalCleared(
    WorkbenchGoalCleared event,
    Emitter<WorkbenchState> emit,
  ) =>
      _setGoalControl('clear', emit);

  Future<void> _onGoalPaused(
    WorkbenchGoalPaused event,
    Emitter<WorkbenchState> emit,
  ) =>
      _setGoalControl('pause', emit);

  Future<void> _onGoalResumed(
    WorkbenchGoalResumed event,
    Emitter<WorkbenchState> emit,
  ) =>
      _setGoalControl('resume', emit);

  Future<void> _setGoalControl(
    String action,
    Emitter<WorkbenchState> emit,
  ) async {
    final sid = state.activeSessionId;
    final goal = state.session.goal;
    if (sid == null ||
        goal == null ||
        !goal.active ||
        state.session.goalPendingAction != null) {
      return;
    }
    if ((action == 'pause' && goal.paused) ||
        (action == 'resume' && !goal.paused)) {
      return;
    }
    emit(state.copyWith(
      clearError: true,
      session: state.session.copyWith(goalPendingAction: action),
    ));
    try {
      switch (action) {
        case 'pause':
          await _repo.pauseGoal(sid);
          break;
        case 'resume':
          await _repo.resumeGoal(sid);
          break;
        default:
          await _repo.clearGoal(sid);
          break;
      }
      final nextGoal = action == 'clear'
          ? null
          : GoalEntity(
              text: goal.text,
              active: goal.active,
              paused: action == 'pause',
              rounds: goal.rounds,
              maxRounds: goal.maxRounds,
              turn: goal.turn,
            );
      if (isClosed) return;
      if (state.activeSessionId != sid) {
        final cached = _sessionCache[sid];
        if (cached != null) {
          _sessionCache[sid] = cached.copyWith(
            clearGoal: action == 'clear',
            goal: nextGoal,
            clearGoalPendingAction: true,
          );
        }
        return;
      }
      emit(state.copyWith(
        clearError: true,
        session: state.session.copyWith(
          clearGoal: action == 'clear',
          goal: nextGoal,
          clearGoalPendingAction: true,
        ),
      ));
    } catch (e) {
      if (isClosed || state.activeSessionId != sid) return;
      emit(state.copyWith(
        errorMessage: e.toString(),
        session: state.session.copyWith(clearGoalPendingAction: true),
      ));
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
    await _forkSession(emit, upToSeq: event.upToSeq);
  }

  Future<void> _onForkAtSeq(
    WorkbenchForkAtSeq event,
    Emitter<WorkbenchState> emit,
  ) async {
    await _forkSession(emit, upToSeq: event.upToSeq);
  }

  Future<void> _forkSession(
    Emitter<WorkbenchState> emit, {
    int? upToSeq,
  }) async {
    final sid = state.activeSessionId;
    if (sid == null) return;
    try {
      final forked = await _repo.forkSession(sid, upToSeq: upToSeq);
      await _refreshCatalogAndSessions(emit);
      if (forked.childId.isNotEmpty) {
        add(WorkbenchSelectSessionRequested(forked.childId));
      }
    } catch (e) {
      emit(state.copyWith(errorMessage: e.toString()));
    }
  }

  Future<void> _clearActiveSessionView(
    String sessionId,
    Emitter<WorkbenchState> emit,
  ) async {
    await _cancelStream();
    _eventWindows.remove(sessionId);
    _projectorIndices.remove(sessionId);
    ++_selectToken;
    unawaited(MacosBridge.setDockBadge(
      _globalPendingCount(activeSessionId: sessionId, activePending: 0),
    ));
    emit(state.copyWith(
      clearActiveSession: true,
      session: state.session.clearedForRemovedSession(),
    ));
  }

  Future<void> _onArchiveSession(
    WorkbenchArchiveSessionRequested event,
    Emitter<WorkbenchState> emit,
  ) async {
    try {
      await _repo.archiveSession(
        event.sessionId,
        archived: event.archived,
        cleanupWorktree: event.cleanupWorktree,
      );
      if (event.archived &&
          !state.showArchived &&
          state.activeSessionId == event.sessionId) {
        await _clearActiveSessionView(event.sessionId, emit);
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
      await _repo.deleteSession(event.sessionId, cleanupWorktree: event.cleanupWorktree);
      _projectorIndices.remove(event.sessionId);
      if (state.activeSessionId == event.sessionId) {
        await _clearActiveSessionView(event.sessionId, emit);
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
      emit(state.copyWith(
        session: state.session.copyWith(approvalPolicy: event.approval),
      ));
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
      _emitActionFeedback(emit, 'Saved rule removed');
    } catch (e) {
      emit(state.copyWith(errorMessage: e.toString()));
      _emitActionFeedback(emit, 'Could not remove rule: ${_humanError(e)}', error: true);
    }
  }

  Future<void> _onApprovalResponded(
    WorkbenchApprovalResponded event,
    Emitter<WorkbenchState> emit,
  ) async {
    final sid = state.activeSessionId;
    if (sid == null) return;
    final approvalId = event.approval.approvalId;
    try {
      await _repo.respondApproval(
        sid,
        approvalId,
        decision: event.decision,
        savedRule: event.saveRule ? event.approval.suggestedRule : null,
      );
      if (state.activeSessionId == sid) {
        emit(state.copyWith(
          session: state.session.copyWith(
            pendingApprovals: state.session.pendingApprovals
                .where((a) => a.approvalId != approvalId)
                .toList(growable: false),
          ),
        ));
      }
      await _refreshSessionAuxiliary(sid, emit);
    } catch (e) {
      emit(state.copyWith(errorMessage: e.toString()));
      // Reconcile pending list so stale/already-decided approvals do not stick.
      try {
        await _refreshSessionAuxiliary(sid, emit);
      } catch (_) {
        // Best-effort auxiliary state reconciliation.
      }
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
        var next = state.copyWith(
          session: state.session.copyWith(activeDiff: diff),
        );
        next = next.copyWith(
          session: next.session.copyWith(
            diffFromSnapshotId: event.fromSnapshotId,
            diffToSnapshotId: event.toSnapshotId,
          ),
        );
        emit(next);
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
        paths: event.paths,
      );
      emit(state.copyWith(gitRefreshNonce: state.gitRefreshNonce + 1));
      await _refreshSessionAuxiliary(sid, emit);
      _emitActionFeedback(emit, 'Revert staged');
    } catch (e) {
      emit(state.copyWith(errorMessage: e.toString()));
      _emitActionFeedback(emit, 'Revert staging failed: ${_humanError(e)}', error: true);
    }
  }

  Future<void> _onRevertHunk(
    WorkbenchRevertHunkRequested event,
    Emitter<WorkbenchState> emit,
  ) async {
    final sid = state.activeSessionId;
    if (sid == null) return;
    try {
      await _repo.revertHunk(sid, path: event.path, patch: event.patch);
      emit(state.copyWith(gitRefreshNonce: state.gitRefreshNonce + 1));
      await _refreshSessionAuxiliary(sid, emit);
      _emitActionFeedback(emit, 'Hunk reverted');
    } catch (e) {
      emit(state.copyWith(errorMessage: e.toString()));
      _emitActionFeedback(emit, 'Hunk revert failed: ${_humanError(e)}', error: true);
    }
  }

  Future<void> _onCommitRevert(
    WorkbenchCommitRevertRequested event,
    Emitter<WorkbenchState> emit,
  ) async {
    final sid = state.activeSessionId;
    if (sid == null) return;
    try {
      await _repo.commitRevert(sid, targetSeq: state.session.stagedRevertSeq);
      emit(state.copyWith(gitRefreshNonce: state.gitRefreshNonce + 1));
      await _refreshSessionAuxiliary(sid, emit);
      _emitActionFeedback(emit, 'Revert committed');
    } catch (e) {
      emit(state.copyWith(errorMessage: e.toString()));
      _emitActionFeedback(emit, 'Revert failed: ${_humanError(e)}', error: true);
    }
  }

  Future<void> _onCommitWorkspace(
    WorkbenchCommitWorkspaceRequested event,
    Emitter<WorkbenchState> emit,
  ) async {
    final sid = state.activeSessionId;
    if (sid == null) return;
    try {
      final res = await _repo.commitWorkspace(sid, message: event.message, paths: event.paths);
      emit(state.copyWith(gitRefreshNonce: state.gitRefreshNonce + 1));
      await _refreshSessionAuxiliary(sid, emit);
      await _refreshWorktrees(emit);
      final short = res.commit.length > 7 ? res.commit.substring(0, 7) : res.commit;
      _emitActionFeedback(
        emit,
        'Committed $short${res.branch.isEmpty ? '' : ' on ${res.branch}'}',
      );
    } catch (e) {
      emit(state.copyWith(errorMessage: e.toString()));
      _emitActionFeedback(emit, 'Commit failed: ${_humanError(e)}', error: true);
    }
  }

  Future<void> _onWorktreeMerge(
    WorkbenchWorktreeMergeRequested event,
    Emitter<WorkbenchState> emit,
  ) async {
    final sid = state.activeSessionId;
    if (sid == null) return;
    try {
      final res = await _repo.mergeWorktree(sid, message: event.message);
      emit(state.copyWith(gitRefreshNonce: state.gitRefreshNonce + 1));
      await _refreshSessionAuxiliary(sid, emit);
      await _refreshWorktrees(emit);
      _emitActionFeedback(emit, 'Merged into ${res.baseBranch.isEmpty ? 'base' : res.baseBranch}');
      try {
        final root = state.activeWorkspaceRoot();
        final status = await _repo.getWorkspaceGitStatus(
          root: root.isEmpty ? null : root,
        );
        emit(state.copyWith(gitStatus: status));
      } catch (_) {
        // Best-effort git status refresh after worktree change.
      }
    } catch (e) {
      emit(state.copyWith(errorMessage: e.toString()));
      _emitActionFeedback(emit, 'Merge failed: ${_humanError(e)}', error: true);
    }
  }

  void _emitActionFeedback(Emitter<WorkbenchState> emit, String message, {bool error = false}) {
    emit(state.copyWith(
      actionFeedback: message,
      actionFeedbackIsError: error,
      actionFeedbackNonce: state.actionFeedbackNonce + 1,
    ));
  }

  String _humanError(Object e) {
    return humanizeError(e);
  }

  Future<void> _refreshWorktrees(Emitter<WorkbenchState> emit) async {
    try {
      emit(state.copyWith(worktrees: _worktreesToMap(await _repo.listWorktrees())));
    } catch (_) {
      // Non-fatal: worktree listing is optional.
    }
  }

  Future<void> _onCancelRevert(
    WorkbenchCancelRevertRequested event,
    Emitter<WorkbenchState> emit,
  ) async {
    final sid = state.activeSessionId;
    if (sid == null) return;
    try {
      await _repo.cancelRevert(sid, targetSeq: state.session.stagedRevertSeq);
      emit(state.copyWith(gitRefreshNonce: state.gitRefreshNonce + 1));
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
      emit(state.copyWith(
        session: state.session.copyWith(
          activeJobId: event.jobId,
          activeJobOutput: out,
        ),
      ));
      _subscribeJobStream(sid, event.jobId, offset: out.nextOffset);
    } catch (e) {
      if (state.activeSessionId == sid) {
        emit(state.copyWith(errorMessage: e.toString()));
      }
    }
  }

  void _subscribeJobStream(String sessionId, String jobId, {required int offset}) {
    if (_jobStreamJobId == jobId && _jobStreamSub != null) return;
    _jobStreamSub?.cancel();
    _jobStreamJobId = jobId;
    try {
      _jobStreamSub = _repo
          .subscribeJobOutputStream(sessionId, jobId, offset: offset)
          .listen(
        (ev) {
          if (isClosed) return;
          if (ev.event == 'output') {
            final d = ev.data;
            add(WorkbenchJobOutputChunk(
              jobId: jobId,
              content: '${d['content'] ?? ''}',
              nextOffset: (d['nextOffset'] as num?)?.toInt() ?? 0,
              totalBytes: (d['totalBytes'] as num?)?.toInt() ?? 0,
              truncated: d['truncated'] == true,
              eof: d['eof'] == true,
            ));
          } else if (ev.event == 'done') {
            add(WorkbenchJobStreamEnded(jobId));
          }
        },
        onError: (_) {
          // Older host without job SSE: fall back to polling.
          if (!isClosed &&
              state.activeSessionId == sessionId &&
              state.session.activeJobId == jobId) {
            _syncJobPollTimer(sessionId, jobId);
          }
        },
        onDone: () {
          if (_jobStreamJobId == jobId) {
            _jobStreamSub = null;
            _jobStreamJobId = null;
          }
        },
      );
    } catch (_) {
      _jobStreamSub = null;
      _jobStreamJobId = null;
      _syncJobPollTimer(sessionId, jobId);
    }
  }

  void _onJobOutputChunk(
    WorkbenchJobOutputChunk event,
    Emitter<WorkbenchState> emit,
  ) {
    if (state.session.activeJobId != event.jobId) return;
    _jobPollTimer?.cancel();
    _jobPollTimer = null;
    final prev = state.session.activeJobOutput;
    final next = JobOutputEntity(
      content: '${prev?.content ?? ''}${event.content}',
      offset: prev?.offset ?? 0,
      nextOffset: event.nextOffset,
      totalBytes: event.totalBytes > 0 ? event.totalBytes : (prev?.totalBytes ?? 0),
      truncated: (prev?.truncated ?? false) || event.truncated,
      eof: event.eof || (prev?.eof ?? false),
    );
    emit(state.copyWith(
      session: state.session.copyWith(
        activeJobOutput: next,
        jobs: [
          for (final j in state.session.jobs)
            if (j.jobId == event.jobId && event.eof && j.status == 'running')
              JobEntity(
                jobId: j.jobId,
                sessionId: j.sessionId,
                command: j.command,
                status: 'exited',
                exitCode: j.exitCode,
              )
            else
              j,
        ],
      ),
    ));
  }

  void _onJobStreamEnded(
    WorkbenchJobStreamEnded event,
    Emitter<WorkbenchState> emit,
  ) {
    if (_jobPollJobId == event.jobId) {
      _jobPollTimer?.cancel();
      _jobPollTimer = null;
      _jobPollSessionId = null;
      _jobPollJobId = null;
    }
    if (_jobStreamJobId == event.jobId) {
      _jobStreamSub?.cancel();
      _jobStreamSub = null;
      _jobStreamJobId = null;
    }
  }

  void _syncJobPollTimer(String sessionId, String jobId) {
    final isRunning =
        state.session.jobs.any((j) => j.jobId == jobId && j.status == 'running');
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
    _jobPollTimer = Timer.periodic(const Duration(milliseconds: 600), (_) {
      if (isClosed ||
          state.activeSessionId != sessionId ||
          state.session.activeJobId != jobId) {
        _jobPollTimer?.cancel();
        _jobPollTimer = null;
        return;
      }
      final stillRunning =
          state.session.jobs.any((j) => j.jobId == jobId && j.status == 'running');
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
      emit(state.copyWith(
        session: state.session.copyWith(
          activeJobId: event.jobId,
          activeJobOutput: out,
        ),
      ));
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

  void _onInspectorOpenSet(
    WorkbenchInspectorOpenSet event,
    Emitter<WorkbenchState> emit,
  ) {
    if (state.inspectorOpen == event.open) return;
    emit(state.copyWith(inspectorOpen: event.open));
  }

  void _onInspectorTabSelected(
    WorkbenchInspectorTabSelected event,
    Emitter<WorkbenchState> emit,
  ) {
    final tab = event.tab;
    if (event.toggleIfActive && state.inspectorOpen && state.inspectorTab == tab) {
      emit(state.copyWith(inspectorOpen: false));
      return;
    }
    emit(state.copyWith(inspectorOpen: true, inspectorTab: tab));
  }

  void _onErrorCleared(
    WorkbenchErrorCleared event,
    Emitter<WorkbenchState> emit,
  ) {
    emit(state.copyWith(clearError: true, clearLastFailedPrompt: true));
  }

  Future<void> _onStreamReconnectRequested(
    WorkbenchStreamReconnectRequested event,
    Emitter<WorkbenchState> emit,
  ) async {
    emit(state.copyWith(clearError: true, clearErrorCode: true));
    final sessionId = state.activeSessionId;
    if (sessionId != null && state.connected) {
      _sessionEvents.scheduleReconnect(sessionId);
    }
    await _refreshKernelHealthInto(emit);
  }

  Future<void> _onRollbackToSnapshot(
    WorkbenchRollbackToSnapshot event,
    Emitter<WorkbenchState> emit,
  ) async {
    final sid = state.activeSessionId;
    if (sid == null) return;
    try {
      await _repo.stageRevert(sid, snapshotId: event.snapshotId);
      emit(state.copyWith(gitRefreshNonce: state.gitRefreshNonce + 1));
      await _refreshSessionAuxiliary(sid, emit);
    } catch (e) {
      emit(state.copyWith(errorMessage: e.toString()));
    }
  }

  Future<void> _onRollbackToSeq(
    WorkbenchRollbackToSeq event,
    Emitter<WorkbenchState> emit,
  ) async {
    final sid = state.activeSessionId;
    if (sid == null) return;
    try {
      await _repo.stageRevert(sid, targetSeq: event.targetSeq);
      emit(state.copyWith(gitRefreshNonce: state.gitRefreshNonce + 1));
      await _refreshSessionAuxiliary(sid, emit);
    } catch (e) {
      emit(state.copyWith(errorMessage: e.toString()));
    }
  }

  Future<void> _onRenameSession(
    WorkbenchRenameSession event,
    Emitter<WorkbenchState> emit,
  ) async {
    final title = event.title.trim();
    if (title.isEmpty) return;
    try {
      await _repo.renameSession(event.sessionId, title);
      final sessions = await _repo.listSessions();
      if (isClosed) return;
      final nextSummaries = Map<String, SessionSummaryEntity>.from(state.sessionSummaries);
      final existing = nextSummaries[event.sessionId];
      if (existing != null) {
        nextSummaries[event.sessionId] = existing.copyWith(title: title);
      }
      emit(state.copyWith(sessions: sessions, sessionSummaries: nextSummaries));
    } catch (e) {
      emit(state.copyWith(errorMessage: e.toString()));
    }
  }

  Future<void> _onTogglePinSession(
    WorkbenchTogglePinSession event,
    Emitter<WorkbenchState> emit,
  ) async {
    final next = {...state.pinnedSessionIds};
    if (!next.add(event.sessionId)) {
      next.remove(event.sessionId);
    }
    emit(state.copyWith(pinnedSessionIds: next));
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList('ruyi_pinned_sessions', next.toList(growable: false));
    } catch (_) {
      // Best-effort preference persistence.
    }
  }

  void _onMarkSessionRead(
    WorkbenchMarkSessionRead event,
    Emitter<WorkbenchState> emit,
  ) {
    if (!state.unreadSessionIds.contains(event.sessionId)) return;
    emit(state.copyWith(
      unreadSessionIds: {...state.unreadSessionIds}..remove(event.sessionId),
    ));
  }

  void _onDraftChanged(
    WorkbenchDraftChanged event,
    Emitter<WorkbenchState> emit,
  ) {
    final existing = state.drafts[event.sessionId];
    if (existing == event.text) return;
    final next = Map<String, String>.from(state.drafts);
    if (event.text.isEmpty) {
      next.remove(event.sessionId);
    } else {
      next[event.sessionId] = event.text;
    }
    emit(state.copyWith(drafts: next));
  }

  void _onDraftAppended(
    WorkbenchDraftAppended event,
    Emitter<WorkbenchState> emit,
  ) {
    final sid = state.activeSessionId;
    if (sid == null) return;
    final prev = state.drafts[sid] ?? '';
    final sep = prev.isEmpty || prev.endsWith('\n') ? '' : '\n\n';
    emit(state.copyWith(
      drafts: {...state.drafts, sid: '$prev$sep${event.text}'},
      draftAppendNonce: state.draftAppendNonce + 1,
    ));
  }

  Future<void> _onSkillsRequested(
    WorkbenchSkillsRequested event,
    Emitter<WorkbenchState> emit,
  ) async {
    await _loadSkillsInto(emit);
  }

  Future<void> _onThinkingLevelChanged(
    WorkbenchThinkingLevelChanged event,
    Emitter<WorkbenchState> emit,
  ) async {
    final level = event.level.trim();
    if (level.isEmpty) return;
    emit(state.copyWith(thinkingLevel: level));
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('ruyi_thinking_level', level);
    } catch (_) {
      // Best-effort preference persistence.
    }
    final sid = state.activeSessionId;
    if (sid == null) return;
    try {
      await _repo.setMode(sid, thinking: level);
    } catch (e) {
      if (!isClosed && state.activeSessionId == sid) {
        emit(state.copyWith(errorMessage: e.toString()));
      }
    }
  }

  Future<void> _onDiffScopeChanged(
    WorkbenchDiffScopeChanged event,
    Emitter<WorkbenchState> emit,
  ) async {
    final sid = state.activeSessionId;
    final scope = event.scope ?? state.session.diffScope;
    final customFrom = event.fromSnapshotId;
    final customTo = event.toSnapshotId;
    emit(state.copyWith(
      session: state.session.copyWith(
        diffScope: scope,
        diffFromSnapshotId: customFrom,
        clearDiffFromSnapshotId: customFrom == null || customFrom.isEmpty,
        diffToSnapshotId: customTo,
        clearDiffToSnapshotId: customTo == null || customTo.isEmpty,
      ),
    ));
    if (sid == null) return;
    try {
      SnapshotDiffEntity? diff;
      if (customFrom != null && customFrom.isNotEmpty) {
        diff = await _repo.getSnapshotDiff(
          sid,
          fromSnapshotId: customFrom,
          toSnapshotId: customTo,
        );
      } else {
        var snaps = state.session.snapshots;
        if (snaps.isEmpty) {
          try {
            snaps = await _repo.listSnapshots(sid);
          } catch (_) {
            // Best-effort snapshot fallback lookup.
          }
        }
        diff = await _computeScopedDiff(sid, snaps, scope);
      }
      if (!isClosed && state.activeSessionId == sid && diff != null) {
        emit(state.copyWith(
          session: state.session.copyWith(activeDiff: diff),
        ));
      }
    } catch (e) {
      if (!isClosed && state.activeSessionId == sid) {
        emit(state.copyWith(errorMessage: e.toString()));
      }
    }
  }

  Future<void> _onAuditVisibilityChanged(
    WorkbenchAuditVisibilityChanged event,
    Emitter<WorkbenchState> emit,
  ) async {
    emit(state.copyWith(showAuditCards: event.show));
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('ruyi_show_audit_cards', event.show);
    } catch (_) {
      // Best-effort preference persistence.
    }
  }

  Future<void> _onKernelHealthRequested(
    WorkbenchKernelHealthRequested event,
    Emitter<WorkbenchState> emit,
  ) async {
    await _refreshKernelHealthInto(emit);
  }

  void _onSummariesConnectionChanged(
    WorkbenchSummariesConnectionChanged event,
    Emitter<WorkbenchState> emit,
  ) {
    if (state.summaryStreamConnected == event.connected) return;
    emit(state.copyWith(summaryStreamConnected: event.connected));
  }

  void _onSummariesReconnectRequested(
    WorkbenchSummariesReconnectRequested event,
    Emitter<WorkbenchState> emit,
  ) {
    if (!state.connected) return;
    _subscribeSummaries();
  }

  void _onKernelHealthUpdatedEvent(
    WorkbenchKernelHealthUpdated event,
    Emitter<WorkbenchState> emit,
  ) {
    emit(state.copyWith(
      kernelAvailable: event.available,
      kernelError: event.available
          ? null
          : (event.reason ?? state.kernelError),
      clearKernelError: event.available,
    ));
  }

  void _onSkillsUpdatedEvent(
    WorkbenchSkillsUpdated event,
    Emitter<WorkbenchState> emit,
  ) {
    emit(state.copyWith(skills: event.skills, skillsLoaded: true));
  }

  Future<void> _cancelStream() async {
    await _sessionEvents.disconnect();
    _jobPollTimer?.cancel();
    _jobPollTimer = null;
    _jobPollSessionId = null;
    _jobPollJobId = null;
  }

  @override
  Future<void> close() async {
    await _cancelStream();
    await _cancelSummaries();
    return super.close();
  }
}
