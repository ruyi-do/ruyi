import '../../../../core/host/daemon_manager.dart';
import '../../../../core/network/ruyi_api_client_manager.dart';
import '../../domain/entities/host_endpoint.dart';
import '../../domain/repositories/host_repository.dart';

class HostRepositoryImpl implements HostRepository {
  HostRepositoryImpl({
    required HostDaemonManager daemonManager,
    required this._apiManager,
  }) : _daemon = daemonManager;

  final HostDaemonManager _daemon;
  final RuyiApiClientManager _apiManager;

  static HostEndpointEntity _toEntity(DaemonEndpoint ep) {
    return HostEndpointEntity(
      baseUrl: ep.baseUrl,
      token: ep.token,
      managed: ep.managed,
      hostBinary: ep.hostBinary,
      kernelBinary: ep.kernelBinary,
    );
  }

  @override
  HostEndpointEntity? get currentEndpoint {
    final ep = _daemon.endpoint;
    return ep == null ? null : _toEntity(ep);
  }

  @override
  List<String> get logs => _daemon.logs;

  @override
  Stream<int> get unexpectedExits => _daemon.unexpectedExits;

  @override
  Future<HostEndpointEntity> startManaged({String? workspaceRoot}) async {
    final ep = await _daemon.startManaged(workspaceRoot: workspaceRoot);
    _apiManager.configure(baseUrl: ep.baseUrl, token: ep.token);
    return _toEntity(ep);
  }

  @override
  Future<HostEndpointEntity> attachExternal({
    required String baseUrl,
    String? token,
  }) async {
    final ep = await _daemon.attachExternal(baseUrl: baseUrl, token: token);
    _apiManager.configure(baseUrl: ep.baseUrl, token: ep.token);
    return _toEntity(ep);
  }

  @override
  Future<void> stop() async {
    _apiManager.clear();
    await _daemon.stop();
  }
}
