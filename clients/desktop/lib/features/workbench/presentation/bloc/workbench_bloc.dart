import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/network/ruyi_api_client.dart';
import '../../../../core/platform/macos_bridge.dart';
import '../../../../core/utils/app_logger.dart';
import '../../../../core/utils/error_mapper.dart';
import '../../domain/entities/workbench_entities.dart';
import '../../domain/repositories/workbench_repository.dart';
import '../../domain/usecases/event_projector.dart';
import 'session_event_connection.dart';
import 'session_view_state.dart';
import 'workbench_event.dart';
import 'workbench_event_window.dart';
import 'workbench_state.dart';

export 'workbench_event_window.dart' show mergeEventWindow;

part 'workbench_bloc_feedback.dart';
part 'workbench_bloc_review_handlers.dart';
part 'workbench_bloc_jobs_handlers.dart';
part 'workbench_bloc_chrome_handlers.dart';

part 'workbench_bloc_window.dart';
part 'workbench_bloc_actions.dart';

class WorkbenchBloc extends Bloc<WorkbenchEvent, WorkbenchState> {
  WorkbenchBloc({
    required WorkbenchRepository repository,
    this._projector = const EventProjector(),
    this.transcriptPageSize = 200,
    SessionEventConnection? sessionEvents,
  }) : _repo = repository,
       super(const WorkbenchState()) {
    _sessionEvents =
        sessionEvents ??
        SessionEventConnection(
          subscribe: (sessionId, afterSeq) =>
              _repo.subscribe(sessionId, afterSeq: afterSeq),
          latestSeq: (sessionId) =>
              state.activeSessionId == sessionId ? state.session.lastSeq : -1,
          canReconnect: (sessionId) =>
              !isClosed &&
              state.connected &&
              state.activeSessionId == sessionId,
          onEvents: (sessionId, events) {
            if (!isClosed) add(WorkbenchEventsReceived(sessionId, events));
          },
          onDeltas: (sessionId, textDelta, reasoningDelta) {
            if (!isClosed) {
              add(
                WorkbenchStreamDeltasReceived(
                  sessionId: sessionId,
                  textDelta: textDelta,
                  reasoningDelta: reasoningDelta,
                ),
              );
            }
          },
          onError: (sessionId, error) {
            if (!isClosed) {
              add(
                WorkbenchStreamErrorOccurred(
                  sessionId,
                  error.toString(),
                  statusCode: error is RuyiApiException
                      ? error.statusCode
                      : null,
                ),
              );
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
    on<WorkbenchSnapshotDiffRequested>((e, emit) => _onSnapshotDiff(e, emit));
    on<WorkbenchStageRevertRequested>((e, emit) => _onStageRevert(e, emit));
    on<WorkbenchRevertHunkRequested>((e, emit) => _onRevertHunk(e, emit));
    on<WorkbenchCommitWorkspaceRequested>(
      (e, emit) => _onCommitWorkspace(e, emit),
    );
    on<WorkbenchWorktreeMergeRequested>((e, emit) => _onWorktreeMerge(e, emit));
    on<WorkbenchCommitRevertRequested>((e, emit) => _onCommitRevert(e, emit));
    on<WorkbenchCancelRevertRequested>((e, emit) => _onCancelRevert(e, emit));
    on<WorkbenchJobOutputRequested>((e, emit) => _onJobOutput(e, emit));
    on<WorkbenchJobOutputChunk>((e, emit) => _onJobOutputChunk(e, emit));
    on<WorkbenchJobStreamEnded>((e, emit) => _onJobStreamEnded(e, emit));
    on<WorkbenchJobInputSent>((e, emit) => _onJobInput(e, emit));
    on<WorkbenchJobKilled>((e, emit) => _onJobKilled(e, emit));
    on<WorkbenchExportSessionRequested>((e, emit) => _onExportSession(e, emit));
    on<WorkbenchInspectorToggled>((e, emit) => _onInspectorToggled(e, emit));
    on<WorkbenchInspectorOpenSet>((e, emit) => _onInspectorOpenSet(e, emit));
    on<WorkbenchInspectorTabSelected>(
      (e, emit) => _onInspectorTabSelected(e, emit),
    );
    on<WorkbenchErrorCleared>((e, emit) => _onErrorCleared(e, emit));
    on<WorkbenchStreamReconnectRequested>(
      (e, emit) => _onStreamReconnectRequested(e, emit),
    );
    on<WorkbenchEventsReceived>(_onEventsReceived);
    on<WorkbenchLoadEarlierEventsRequested>(_onLoadEarlierEventsRequested);
    on<WorkbenchStreamDeltasReceived>(_onStreamDeltasReceived);
    on<WorkbenchStreamErrorOccurred>(_onStreamError);
    on<WorkbenchSummariesReceived>(_onSummariesReceived);
    on<WorkbenchGitStatusRefreshRequested>(_onGitStatusRefresh);
    on<WorkbenchWorktreeRefreshRequested>(_onWorktreeRefresh);
    on<WorkbenchRetryPrompt>(_onRetryPrompt);
    on<WorkbenchForkAtSeq>(_onForkAtSeq);
    on<WorkbenchRollbackToSnapshot>(
      (e, emit) => _onRollbackToSnapshot(e, emit),
    );
    on<WorkbenchRollbackToSeq>((e, emit) => _onRollbackToSeq(e, emit));
    on<WorkbenchRenameSession>((e, emit) => _onRenameSession(e, emit));
    on<WorkbenchTogglePinSession>((e, emit) => _onTogglePinSession(e, emit));
    on<WorkbenchMarkSessionRead>((e, emit) => _onMarkSessionRead(e, emit));
    on<WorkbenchDraftChanged>((e, emit) => _onDraftChanged(e, emit));
    on<WorkbenchDraftAppended>((e, emit) => _onDraftAppended(e, emit));
    on<WorkbenchSkillsRequested>((e, emit) => _onSkillsRequested(e, emit));
    on<WorkbenchThinkingLevelChanged>(
      (e, emit) => _onThinkingLevelChanged(e, emit),
    );
    on<WorkbenchDiffScopeChanged>((e, emit) => _onDiffScopeChanged(e, emit));
    on<WorkbenchAuditVisibilityChanged>(
      (e, emit) => _onAuditVisibilityChanged(e, emit),
    );
    on<WorkbenchKernelHealthRequested>(
      (e, emit) => _onKernelHealthRequested(e, emit),
    );
    on<WorkbenchSummariesConnectionChanged>(
      (e, emit) => _onSummariesConnectionChanged(e, emit),
    );
    on<WorkbenchSummariesReconnectRequested>(
      (e, emit) => _onSummariesReconnectRequested(e, emit),
    );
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
  StreamSubscription<({String event, Map<String, dynamic> data})>?
  _jobStreamSub;
  String? _jobStreamJobId;
  int _selectToken = 0;
  String? _lastActiveSessionId;
  final Map<String, SessionViewState> _sessionCache =
      <String, SessionViewState>{};
  final Map<String, List<EventEntity>> _eventWindows =
      <String, List<EventEntity>>{};
  final Map<String, EventProjectorIndex> _projectorIndices =
      <String, EventProjectorIndex>{};
  static const int _maxCachedSessions = 12;
  String? _jobPollSessionId;
  String? _jobPollJobId;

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
      total +=
          state.session.pendingApprovals.length +
          state.session.pendingQuestions.length;
    }
    return total;
  }

  Future<void> _loadPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final pinned =
          prefs.getStringList('ruyi_pinned_sessions') ?? const <String>[];
      final thinking = prefs.getString('ruyi_thinking_level');
      final showAudit = prefs.getBool('ruyi_show_audit_cards');
      if (isClosed) return;
      add(
        WorkbenchPrefsLoaded(
          pinned: pinned.toSet(),
          thinkingLevel: thinking,
          showAudit: showAudit,
        ),
      );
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
    await _refreshCatalogAndSessions(emit, retrySessionsOnError: true);
    _subscribeSummaries();
    if (state.connected &&
        state.activeSessionId == null &&
        state.sessions.isNotEmpty) {
      final preferred = _lastActiveSessionId;
      _lastActiveSessionId = null;
      final restored =
          preferred != null &&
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
    emit(
      WorkbenchState(
        pinnedSessionIds: state.pinnedSessionIds,
        thinkingLevel: state.thinkingLevel,
        showAuditCards: state.showAuditCards,
        drafts: state.drafts,
      ),
    );
  }

  void _onPrefsLoaded(
    WorkbenchPrefsLoaded event,
    Emitter<WorkbenchState> emit,
  ) {
    emit(
      state.copyWith(
        pinnedSessionIds: event.pinned,
        thinkingLevel: event.thinkingLevel ?? state.thinkingLevel,
        showAuditCards: event.showAudit,
      ),
    );
  }

  Future<void> _refreshKernelHealthInto(Emitter<WorkbenchState> emit) async {
    try {
      final health = await _repo.checkHealth();
      if (isClosed) return;
      final available = health['kernelAvailable'] != false;
      emit(
        state.copyWith(
          kernelAvailable: available,
          kernelError: available ? null : state.kernelError,
          clearKernelError: available,
        ),
      );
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

  Future<void> _refreshCatalogAndSessions(
    Emitter<WorkbenchState> emit, {
    bool retrySessionsOnError = false,
  }) async {
    Object? firstError;
    var providers = state.providers;
    var defaultModel = state.defaultModel;
    var models = state.models;
    var sessions = state.sessions;
    var worktrees = state.worktrees;
    var hasProviderResult = false;
    var hasModelResult = false;

    try {
      final provRes = await _repo.listProviders();
      providers = provRes.providers;
      defaultModel = provRes.defaultModel;
      hasProviderResult = true;
    } catch (e) {
      firstError ??= e;
    }

    try {
      final modRes = await _repo.listModels();
      models = modRes.models;
      if (!hasProviderResult && modRes.defaultModel.isNotEmpty) {
        defaultModel = modRes.defaultModel;
      }
      hasModelResult = true;
    } catch (e) {
      firstError ??= e;
    }

    try {
      sessions = await _repo.listSessions();
    } catch (e) {
      if (retrySessionsOnError && !isClosed) {
        await Future<void>.delayed(const Duration(milliseconds: 150));
        try {
          sessions = await _repo.listSessions();
        } catch (retryErr) {
          firstError ??= retryErr;
        }
      } else {
        firstError ??= e;
      }
    }

    try {
      worktrees = worktreesToMap(await _repo.listWorktrees());
    } catch (_) {
      // Best-effort: older hosts or fake repositories have no worktree surface.
    }

    String resolvedActiveModel = state.session.activeModel;
    if (hasProviderResult || hasModelResult) {
      bool isConfiguredRef(String ref) {
        if (ref.isEmpty) return false;
        final pid = ref.contains('/') ? ref.split('/').first : 'deepseek';
        return providers.any((p) => p.id == pid && p.configured);
      }

      if (resolvedActiveModel.isEmpty ||
          !isConfiguredRef(resolvedActiveModel)) {
        if (isConfiguredRef(defaultModel)) {
          resolvedActiveModel = defaultModel;
        } else {
          final fallback = models.where((m) => m.configured).toList();
          if (fallback.isNotEmpty) {
            resolvedActiveModel = fallback.first.id;
          } else if (resolvedActiveModel.isEmpty) {
            resolvedActiveModel = defaultModel;
          }
        }
      }
    }

    if (isClosed) return;
    emit(
      state.copyWith(
        providers: providers,
        defaultModel: defaultModel,
        models: models,
        session: state.session.copyWith(activeModel: resolvedActiveModel),
        sessions: sessions,
        worktrees: worktrees,
        errorMessage: firstError?.toString(),
      ),
    );
  }

  Future<void> _onCreateSession(
    WorkbenchCreateSessionRequested event,
    Emitter<WorkbenchState> emit,
  ) async {
    try {
      final desiredRoute =
          event.model ??
          (state.session.activeModel.isNotEmpty &&
                  state.session.activeModel != state.defaultModel
              ? state.session.activeModel
              : null);
      final desiredThinking =
          (event.thinking != null && event.thinking!.trim().isNotEmpty)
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
        emit(
          state.copyWith(
            errorMessage: modeError,
            lastFailedPrompt: promptError != null ? event.initialPrompt : null,
            lastFailedAttachments: promptError != null
                ? event.attachments
                : null,
            failedPromptNonce: promptError != null
                ? state.failedPromptNonce + 1
                : null,
          ),
        );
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
    emit(
      state.copyWith(
        activeSessionId: sid,
        session: selectedSession,
        clearError: true,
        timelineFocusSeq: event.focusSeq,
        clearTimelineFocus: event.focusSeq == null || event.focusSeq! < 0,
        timelineFocusNonce: event.focusSeq != null && event.focusSeq! >= 0
            ? state.timelineFocusNonce + 1
            : state.timelineFocusNonce,
        unreadSessionIds: {...state.unreadSessionIds}..remove(sid),
      ),
    );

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
      await _loadRecentEventWindow(sid, token, emit, focusSeq: event.focusSeq);
      if (token != _selectToken || state.activeSessionId != sid) return;
    } else if (event.focusSeq != null && event.focusSeq! >= 0) {
      await _backfillFocusSeq(sid, event.focusSeq!, token, emit);
      if (token != _selectToken || state.activeSessionId != sid) return;
    }
    _sessionEvents.connect(sid, afterSeq: state.session.lastSeq);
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
      _eventWindows[event.sessionId] = mergeEventWindow(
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
    final shouldClearOptimistic =
        state.session.optimisticPrompt != null &&
        (projectorIndex.lastUserPrompt == state.session.optimisticPrompt ||
            outcome.newCards.any(
              (c) =>
                  c.kind == TimelineCardKind.user &&
                  c.rawPrompt == state.session.optimisticPrompt,
            ));
    final clearSseError =
        state.errorMessage != null &&
        state.errorMessage!.startsWith('SSE stream error:');

    emit(
      state.copyWith(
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
      ),
    );

    final sid = event.sessionId;
    if (sawUserMessage) {
      final hasTitle = state.sessions.any(
        (s) => s.sessionId == sid && s.title.isNotEmpty,
      );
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
      emit(
        state.copyWith(
          session: state.session.copyWith(
            hasOlderEvents: false,
            loadingEarlierEvents: false,
          ),
        ),
      );
      return;
    }
    final oldestSeq = window.first.seq;
    emit(
      state.copyWith(
        clearError: true,
        session: state.session.copyWith(loadingEarlierEvents: true),
      ),
    );
    try {
      final page = await pager.getSessionEventsPage(
        sid,
        limit: transcriptPageSize,
        beforeSeq: oldestSeq,
      );
      if (state.activeSessionId != sid) return;
      final currentWindow = _eventWindows[sid] ?? const <EventEntity>[];
      if (page.events.isEmpty) {
        emit(
          state.copyWith(
            session: state.session.copyWith(
              hasOlderEvents: false,
              loadingEarlierEvents: false,
            ),
          ),
        );
        return;
      }
      final merged = mergeEventWindow(page.events, currentWindow);
      _eventWindows[sid] = merged;
      final outcome = _projectTranscriptFromScratch(
        merged,
        base: state.session,
        runningSeed: state.session.turnRunning,
        sessionId: sid,
      );
      emit(
        state.copyWith(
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
        ),
      );
    } catch (e) {
      if (state.activeSessionId == sid) {
        emit(
          state.copyWith(
            errorMessage: e.toString(),
            session: state.session.copyWith(loadingEarlierEvents: false),
          ),
        );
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
      final failed =
          prev != null &&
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
      final status = await _repo.getWorkspaceGitStatus(
        root: event.workspaceRoot,
      );
      emit(state.copyWith(gitStatus: status));
    } catch (_) {
      // Non-fatal in non-git or offline contexts.
    }
    try {
      emit(
        state.copyWith(worktrees: worktreesToMap(await _repo.listWorktrees())),
      );
    } catch (_) {
      // Non-fatal: worktree listing is optional.
    }
  }

  Future<void> _onWorktreeRefresh(
    WorkbenchWorktreeRefreshRequested event,
    Emitter<WorkbenchState> emit,
  ) async {
    try {
      emit(
        state.copyWith(worktrees: worktreesToMap(await _repo.listWorktrees())),
      );
    } catch (_) {
      // Non-fatal: worktree listing is optional.
    }
  }

  void _onStreamDeltasReceived(
    WorkbenchStreamDeltasReceived event,
    Emitter<WorkbenchState> emit,
  ) {
    if (!state.connected || state.activeSessionId != event.sessionId) return;
    emit(
      state.copyWith(
        session: state.session.copyWith(
          streamingText: event.textDelta.isEmpty
              ? state.session.streamingText
              : '${state.session.streamingText}${event.textDelta}',
          streamingReasoning: event.reasoningDelta.isEmpty
              ? state.session.streamingReasoning
              : '${state.session.streamingReasoning}${event.reasoningDelta}',
        ),
      ),
    );
  }

  void _onStreamError(
    WorkbenchStreamErrorOccurred event,
    Emitter<WorkbenchState> emit,
  ) {
    if (!state.connected || state.activeSessionId != event.sessionId) return;
    final msg = event.message;
    final isPermanent = event.statusCode == 404 || event.statusCode == 401;
    emit(
      state.copyWith(
        errorMessage: 'SSE stream error: $msg',
        errorCode: event.statusCode == null ? null : 'HTTP_${event.statusCode}',
      ),
    );
    if (!isPermanent &&
        state.connected &&
        state.activeSessionId == event.sessionId) {
      _sessionEvents.scheduleReconnect(event.sessionId);
    }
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
