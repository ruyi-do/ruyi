part of 'workbench_bloc.dart';

extension _WorkbenchBlocActions on WorkbenchBloc {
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
    emit(
      state.copyWith(
        session: state.session.copyWith(optimisticPrompt: trimmed),
        clearError: true,
      ),
    );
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
      emit(
        state.copyWith(
          inputHistory: recordHistory
              ? {...state.inputHistory, sid: nextHist}
              : state.inputHistory,
          clearError: true,
          clearLastFailedPrompt: true,
        ),
      );
    } catch (e) {
      if (isClosed) return;
      final parsed = _parseApiError(e);
      final kernelDown =
          parsed.code == 'KERNEL_UNAVAILABLE' ||
          (e is RuyiApiException && e.statusCode == 503);
      emit(
        state.copyWith(
          errorMessage: e.toString(),
          errorCode: parsed.code,
          lastFailedPrompt: rawText,
          lastFailedAttachments: attachments,
          failedPromptNonce: state.failedPromptNonce + 1,
          session: state.session.copyWith(clearOptimisticPrompt: true),
          kernelAvailable: kernelDown ? false : state.kernelAvailable,
          kernelError: kernelDown ? parsed.message : state.kernelError,
          clearKernelError: !kernelDown && state.kernelError == null,
        ),
      );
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
        emit(
          state.copyWith(session: state.session.copyWith(preset: event.preset)),
        );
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
    emit(
      state.copyWith(
        clearError: true,
        session: state.session.copyWith(planApprovalPending: true),
      ),
    );
    try {
      // Host-owned plan.approve control switches policy/set atomically and
      // enqueues a typed internal continuation (source.kind=plan-approve),
      // never a forged plain user prompt.
      await _repo.approvePlan(sid);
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
      emit(
        state.copyWith(
          clearError: true,
          session: state.session.copyWith(
            preset: 'build',
            planApprovalPending: false,
          ),
        ),
      );
    } catch (e) {
      if (isClosed || state.activeSessionId != sid) return;
      emit(
        state.copyWith(
          errorMessage: e.toString(),
          session: state.session.copyWith(planApprovalPending: false),
        ),
      );
    }
  }

  Future<void> _onModelChanged(
    WorkbenchModelChanged event,
    Emitter<WorkbenchState> emit,
  ) async {
    final sid = state.activeSessionId;
    if (sid == null) {
      emit(
        state.copyWith(
          session: state.session.copyWith(activeModel: event.route),
        ),
      );
      return;
    }
    try {
      await _repo.setMode(sid, route: event.route);
      if (state.activeSessionId == sid) {
        emit(
          state.copyWith(
            session: state.session.copyWith(activeModel: event.route),
          ),
        );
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
  ) => _setGoalControl('clear', emit);

  Future<void> _onGoalPaused(
    WorkbenchGoalPaused event,
    Emitter<WorkbenchState> emit,
  ) => _setGoalControl('pause', emit);

  Future<void> _onGoalResumed(
    WorkbenchGoalResumed event,
    Emitter<WorkbenchState> emit,
  ) => _setGoalControl('resume', emit);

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
    emit(
      state.copyWith(
        clearError: true,
        session: state.session.copyWith(goalPendingAction: action),
      ),
    );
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
      emit(
        state.copyWith(
          clearError: true,
          session: state.session.copyWith(
            clearGoal: action == 'clear',
            goal: nextGoal,
            clearGoalPendingAction: true,
          ),
        ),
      );
    } catch (e) {
      if (isClosed || state.activeSessionId != sid) return;
      emit(
        state.copyWith(
          errorMessage: e.toString(),
          session: state.session.copyWith(clearGoalPendingAction: true),
        ),
      );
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
    unawaited(
      MacosBridge.setDockBadge(
        _globalPendingCount(activeSessionId: sessionId, activePending: 0),
      ),
    );
    emit(
      state.copyWith(
        clearActiveSession: true,
        session: state.session.clearedForRemovedSession(),
      ),
    );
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
      await _repo.deleteSession(
        event.sessionId,
        cleanupWorktree: event.cleanupWorktree,
      );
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
      emit(
        state.copyWith(
          session: state.session.copyWith(approvalPolicy: event.approval),
        ),
      );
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
      _emitActionFeedback(
        emit,
        'Could not remove rule: ${_humanError(e)}',
        error: true,
      );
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
        emit(
          state.copyWith(
            session: state.session.copyWith(
              pendingApprovals: state.session.pendingApprovals
                  .where((a) => a.approvalId != approvalId)
                  .toList(growable: false),
            ),
          ),
        );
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

}
