part of 'workbench_bloc.dart';

extension _WorkbenchBlocFeedback on WorkbenchBloc {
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
      emit(state.copyWith(worktrees: worktreesToMap(await _repo.listWorktrees())));
    } catch (_) {
      // Non-fatal: worktree listing is optional.
    }
  }
}
