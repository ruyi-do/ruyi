import 'package:flutter_bloc/flutter_bloc.dart';

import '../../domain/repositories/auth_repository.dart';
import 'auth_state.dart';

class AuthCubit extends Cubit<AuthState> {
  AuthCubit({required this._repository}) : super(const AuthState());

  final AuthRepository _repository;

  Future<void> load() async {
    emit(state.copyWith(status: AuthStatus.loading, clearError: true));
    try {
      final entries = await _repository.loadEntries();
      emit(state.copyWith(status: AuthStatus.loaded, entries: entries));
    } catch (e) {
      emit(state.copyWith(status: AuthStatus.failure, errorMessage: e.toString()));
    }
  }

  Future<void> saveAndReload(Map<String, String> entries) async {
    emit(state.copyWith(status: AuthStatus.saving, clearError: true));
    try {
      await _repository.saveAndReload(entries);
      emit(state.copyWith(status: AuthStatus.saved, entries: Map<String, String>.from(entries)));
    } catch (e) {
      emit(state.copyWith(status: AuthStatus.failure, errorMessage: e.toString()));
    }
  }
}
