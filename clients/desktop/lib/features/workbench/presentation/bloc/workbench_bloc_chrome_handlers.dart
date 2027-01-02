part of 'workbench_bloc.dart';

extension _WorkbenchBlocChromeHandlers on WorkbenchBloc {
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
}
