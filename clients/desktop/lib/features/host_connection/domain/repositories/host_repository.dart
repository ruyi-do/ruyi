import '../entities/host_endpoint.dart';

abstract interface class HostRepository {
  HostEndpointEntity? get currentEndpoint;
  List<String> get logs;
  Stream<int> get unexpectedExits;

  Future<HostEndpointEntity> startManaged({String? workspaceRoot});
  Future<HostEndpointEntity> attachExternal({required String baseUrl, String? token});
  Future<void> stop();
}
