import 'package:equatable/equatable.dart';

sealed class HostEvent extends Equatable {
  const HostEvent();

  @override
  List<Object?> get props => const [];
}

final class HostStartManagedRequested extends HostEvent {
  const HostStartManagedRequested({this.workspaceRoot});

  final String? workspaceRoot;

  @override
  List<Object?> get props => [workspaceRoot];
}

final class HostAttachExternalRequested extends HostEvent {
  const HostAttachExternalRequested({required this.baseUrl, this.token});

  final String baseUrl;
  final String? token;

  @override
  List<Object?> get props => [baseUrl, token];
}

final class HostWorkspacePicked extends HostEvent {
  const HostWorkspacePicked(this.workspaceRoot);

  final String workspaceRoot;

  @override
  List<Object?> get props => [workspaceRoot];
}

final class HostStopRequested extends HostEvent {
  const HostStopRequested();
}

final class HostProcessExited extends HostEvent {
  const HostProcessExited(this.exitCode);

  final int exitCode;

  @override
  List<Object?> get props => [exitCode];
}

final class HostErrorCleared extends HostEvent {
  const HostErrorCleared();
}
