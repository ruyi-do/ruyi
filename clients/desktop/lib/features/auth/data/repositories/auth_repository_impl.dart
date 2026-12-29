import '../../../../core/network/ruyi_api_client_manager.dart';
import '../../domain/repositories/auth_repository.dart';
import '../datasources/auth_local_datasource.dart';

class AuthRepositoryImpl implements AuthRepository {
  AuthRepositoryImpl({
    required AuthLocalDataSource localDataSource,
    required this._apiManager,
  }) : _local = localDataSource;

  final AuthLocalDataSource _local;
  final RuyiApiClientManager _apiManager;

  @override
  Future<Map<String, String>> loadEntries() => _local.loadEntries();

  @override
  Future<void> saveAndReload(Map<String, String> entries) async {
    await _local.saveEntries(entries);
    final client = _apiManager.current;
    if (client != null) {
      await client.reloadProviders();
    }
  }
}
