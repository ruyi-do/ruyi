part of 'workbench_bloc.dart';

extension _WorkbenchBlocWindow on WorkbenchBloc {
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

  Future<void> _loadRecentEventWindow(
    String sessionId,
    int token,
    Emitter<WorkbenchState> emit, {
    int? focusSeq,
  }) async {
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
          if (token != _selectToken || state.activeSessionId != sessionId) {
            return;
          }
        }
        _eventWindows[sessionId] = events;
        if (events.isEmpty) {
          emit(
            state.copyWith(
              session: state.session.copyWith(
                hasOlderEvents: hasOlder,
                loadingEarlierEvents: false,
              ),
            ),
          );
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
        emit(
          state.copyWith(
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
          ),
        );
      } catch (_) {
        // Older hosts without bounded event pagination still work via SSE replay.
        if (token == _selectToken && state.activeSessionId == sessionId) {
          emit(
            state.copyWith(
              session: state.session.copyWith(
                hasOlderEvents: false,
                loadingEarlierEvents: false,
              ),
            ),
          );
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
      merged = mergeEventWindow(page.events, merged);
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
      emit(
        state.copyWith(session: state.session.copyWith(hasOlderEvents: false)),
      );
      return;
    }
    final extended = await _extendWindowForFocus(
      pager,
      sessionId,
      focusSeq,
      events: mergeEventWindow(page.events, window),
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
          hasOlderEvents: extended.hasOlder,
          loadingEarlierEvents: false,
        ),
      ),
    );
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
        from = snapshots.firstWhere(
          (s) => s.phase == 'pre',
          orElse: () => snapshots.first,
        );
        to = snapshots.last;
      } else {
        final lastTurn = snapshots.last.turn;
        final turnSnaps = snapshots.where((s) => s.turn == lastTurn).toList();
        from = turnSnaps.firstWhere(
          (s) => s.phase == 'pre',
          orElse: () => turnSnaps.first,
        );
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
        nextDiff = await _computeScopedDiff(
          sessionId,
          snapshots,
          state.session.diffScope,
        );
      }
      if (state.activeSessionId != sessionId) return;

      unawaited(
        MacosBridge.setDockBadge(
          _globalPendingCount(
            activeSessionId: sessionId,
            activePending: approvals.length + questions.length,
          ),
        ),
      );
      emit(
        state.copyWith(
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
        ),
      );
    } catch (e) {
      if (state.activeSessionId == sessionId) {
        emit(state.copyWith(errorMessage: e.toString()));
      }
    }
  }

}
