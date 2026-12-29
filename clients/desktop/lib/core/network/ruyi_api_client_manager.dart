import 'ruyi_api_client.dart';

/// Holds the active authenticated [RuyiApiClient] for injected repositories.
class RuyiApiClientManager {
  RuyiApiClient? _client;

  RuyiApiClient? get current => _client;

  RuyiApiClient requireClient() {
    final c = _client;
    if (c == null) {
      throw StateError('No active ruyi-host connection.');
    }
    return c;
  }

  void configure({required String baseUrl, String? token}) {
    _client?.close();
    _client = RuyiApiClient(baseUrl: baseUrl, clientToken: token);
  }

  void clear() {
    _client?.close();
    _client = null;
  }
}
