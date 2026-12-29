import 'package:equatable/equatable.dart';

import '../../domain/entities/host_endpoint.dart';

enum HostConnectionStatus { initial, connecting, connected, disconnected, failure }

class HostState extends Equatable {
  const HostState({
    this.status = HostConnectionStatus.initial,
    required this.workspaceRoot,
    this.endpoint,
    this.logs = const [],
    this.errorMessage,
  });

  final HostConnectionStatus status;
  final String workspaceRoot;
  final HostEndpointEntity? endpoint;
  final List<String> logs;
  final String? errorMessage;

  bool get isConnected => status == HostConnectionStatus.connected;
  bool get isConnecting => status == HostConnectionStatus.connecting;

  HostState copyWith({
    HostConnectionStatus? status,
    String? workspaceRoot,
    HostEndpointEntity? endpoint,
    bool clearEndpoint = false,
    List<String>? logs,
    String? errorMessage,
    bool clearError = false,
  }) {
    return HostState(
      status: status ?? this.status,
      workspaceRoot: workspaceRoot ?? this.workspaceRoot,
      endpoint: clearEndpoint ? null : (endpoint ?? this.endpoint),
      logs: logs ?? this.logs,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }

  @override
  List<Object?> get props => [status, workspaceRoot, endpoint, logs, errorMessage];
}
