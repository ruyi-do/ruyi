import 'dart:async';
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
    on<HostProcessExited>(_onProcessExited);
    on<HostErrorCleared>(_onErrorCleared);
    _exitSub = _repository.unexpectedExits.listen((code) {
      if (!isClosed) add(HostProcessExited(code));
    });
  }

  static String _defaultWorkspaceRoot() {
    final cwd = Directory.current.path;
    if (cwd.isNotEmpty && cwd != '/') return cwd;
    final home = Platform.environment['HOME'];
    if (home != null && home.isNotEmpty) return home;
    return cwd;
  }

  final HostRepository _repository;
  StreamSubscription<int>? _exitSub;
  Timer? _restartTimer;
  int _generation = 0;
  int _restartAttempts = 0;
  static const int _maxRestartAttempts = 8;

  void _cancelRestart({bool resetAttempts = true}) {
    _restartTimer?.cancel();
    _restartTimer = null;
    if (resetAttempts) _restartAttempts = 0;
  }

  int _scheduleRestart(Emitter<HostState> emit, String reason) {
    if (isClosed) return 0;
    if (_restartAttempts >= _maxRestartAttempts) {
      emit(state.copyWith(
        status: HostConnectionStatus.failure,
        clearEndpoint: true,
        logs: _repository.logs,
        errorMessage:
            '$reason Auto-restart limit ($_maxRestartAttempts) reached. Use Connect Host to retry manually.',
      ));
      return 0;
    }
    _restartAttempts += 1;
    final delaySecs = (1 << (_restartAttempts - 1)).clamp(1, 30);
    emit(state.copyWith(
      status: HostConnectionStatus.connecting,
      clearEndpoint: true,
      logs: _repository.logs,
      errorMessage:
          '$reason Restarting in ${delaySecs}s (attempt $_restartAttempts/$_maxRestartAttempts)…',
    ));
    _restartTimer?.cancel();
    _restartTimer = Timer(Duration(seconds: delaySecs), () {
      _restartTimer = null;
      if (!isClosed) {
        add(HostStartManagedRequested(workspaceRoot: state.workspaceRoot));
      }
    });
    return delaySecs;
  }

  Future<void> _onStartManaged(
    HostStartManagedRequested event,
    Emitter<HostState> emit,
  ) async {
    final gen = ++_generation;
    final root = event.workspaceRoot ?? state.workspaceRoot;
    _restartTimer?.cancel();
    _restartTimer = null;
    final wasRestart = _restartAttempts > 0;
    emit(state.copyWith(
      status: HostConnectionStatus.connecting,
      workspaceRoot: root,
      clearEndpoint: true,
      clearError: true,
    ));
    try {
      final ep = await _repository.startManaged(workspaceRoot: root);
      if (gen != _generation) return;
      _restartAttempts = 0;
      emit(state.copyWith(
        status: HostConnectionStatus.connected,
        endpoint: ep,
        logs: _repository.logs,
        clearError: true,
      ));
    } catch (e) {
      if (gen != _generation) return;
      if (wasRestart && _restartAttempts > 0) {
        _scheduleRestart(emit, 'ruyi-host failed to restart: $e.');
        return;
      }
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
    final gen = ++_generation;
    _cancelRestart();
    emit(state.copyWith(
      status: HostConnectionStatus.connecting,
      clearEndpoint: true,
      clearError: true,
    ));
    try {
      final ep = await _repository.attachExternal(
        baseUrl: event.baseUrl,
        token: event.token,
      );
      if (gen != _generation) return;
      emit(state.copyWith(
        status: HostConnectionStatus.connected,
        endpoint: ep,
        logs: _repository.logs,
      ));
    } catch (e) {
      if (gen != _generation) return;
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
    final next = event.workspaceRoot.trim();
    if (next.isEmpty) return;
    final changed = next != state.workspaceRoot;
    emit(state.copyWith(workspaceRoot: next));
    if (changed && state.isConnected && (state.endpoint?.managed ?? false)) {
      add(HostStartManagedRequested(workspaceRoot: next));
    }
  }

  Future<void> _onStopRequested(
    HostStopRequested event,
    Emitter<HostState> emit,
  ) async {
    ++_generation;
    _cancelRestart();
    await _repository.stop();
    emit(state.copyWith(
      status: HostConnectionStatus.disconnected,
      clearEndpoint: true,
      logs: _repository.logs,
    ));
  }

  void _onProcessExited(
    HostProcessExited event,
    Emitter<HostState> emit,
  ) {
    if (!state.isConnected) return;
    final managed = state.endpoint?.managed ?? false;
    ++_generation;
    if (managed) {
      _scheduleRestart(
        emit,
        'ruyi-host exited unexpectedly (code ${event.exitCode}).',
      );
      return;
    }
    emit(state.copyWith(
      status: HostConnectionStatus.failure,
      clearEndpoint: true,
      logs: _repository.logs,
      errorMessage: 'ruyi-host exited unexpectedly (code ${event.exitCode}).',
    ));
  }

  void _onErrorCleared(
    HostErrorCleared event,
    Emitter<HostState> emit,
  ) {
    emit(state.copyWith(clearError: true));
  }

  @override
  Future<void> close() async {
    ++_generation;
    _cancelRestart();
    await _exitSub?.cancel();
    await _repository.stop();
    return super.close();
  }
}
