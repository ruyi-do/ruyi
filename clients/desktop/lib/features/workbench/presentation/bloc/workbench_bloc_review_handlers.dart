part of 'workbench_bloc.dart';

extension _WorkbenchBlocReviewHandlers on WorkbenchBloc {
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
}
