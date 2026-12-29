import 'dart:io';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../../domain/repositories/host_repository.dart';
import 'host_event.dart';
import 'host_state.dart';

class HostBloc extends Bloc<HostEvent, HostState> {
  HostBloc({
    required this._repository,
    String? initialWorkspaceRoot,
  }) : super(HostState(workspaceRoot: initialWorkspaceRoot ?? _defaultWorkspaceRoot())) {
    on<HostStartManagedRequested>(_onStartManaged);
    on<HostAttachExternalRequested>(_onAttachExternal);
    on<HostWorkspacePicked>(_onWorkspacePicked);
    on<HostStopRequested>(_onStopRequested);
  }

  static String _defaultWorkspaceRoot() {
    final cwd = Directory.current.path;
    if (cwd.isNotEmpty && cwd != '/') return cwd;
    final home = Platform.environment['HOME'];
    if (home != null && home.isNotEmpty) return home;
    return cwd;
  }

  final HostRepository _repository;

  Future<void> _onStartManaged(
    HostStartManagedRequested event,
    Emitter<HostState> emit,
  ) async {
    final root = event.workspaceRoot ?? state.workspaceRoot;
    emit(state.copyWith(
      status: HostConnectionStatus.connecting,
      workspaceRoot: root,
      clearError: true,
    ));
    try {
      final ep = await _repository.startManaged(workspaceRoot: root);
      emit(state.copyWith(
        status: HostConnectionStatus.connected,
        endpoint: ep,
        logs: _repository.logs,
      ));
    } catch (e) {
      emit(state.copyWith(
        status: HostConnectionStatus.failure,
        clearEndpoint: true,
        logs: _repository.logs,
        errorMessage: e.toString(),
      ));
    }
  }

  Future<void> _onAttachExternal(
    HostAttachExternalRequested event,
    Emitter<HostState> emit,
  ) async {
    emit(state.copyWith(
      status: HostConnectionStatus.connecting,
      clearError: true,
    ));
    try {
      final ep = await _repository.attachExternal(
        baseUrl: event.baseUrl,
        token: event.token,
      );
      emit(state.copyWith(
        status: HostConnectionStatus.connected,
        endpoint: ep,
        logs: _repository.logs,
      ));
    } catch (e) {
      emit(state.copyWith(
        status: HostConnectionStatus.failure,
        clearEndpoint: true,
        logs: _repository.logs,
        errorMessage: e.toString(),
      ));
    }
  }

  void _onWorkspacePicked(
    HostWorkspacePicked event,
    Emitter<HostState> emit,
  ) {
    if (event.workspaceRoot.isEmpty) return;
    emit(state.copyWith(workspaceRoot: event.workspaceRoot));
  }

  Future<void> _onStopRequested(
    HostStopRequested event,
    Emitter<HostState> emit,
  ) async {
    await _repository.stop();
    emit(state.copyWith(
      status: HostConnectionStatus.disconnected,
      clearEndpoint: true,
      logs: _repository.logs,
    ));
  }

  @override
  Future<void> close() async {
    await _repository.stop();
    return super.close();
  }
}
