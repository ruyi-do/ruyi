import 'package:material_ui/material_ui.dart';
import 'package:ruyi_desktop/core/theme/ruyi_theme.dart';
import 'package:ruyi_desktop/features/host_connection/domain/entities/host_endpoint.dart';
import 'package:ruyi_desktop/features/host_connection/domain/repositories/host_repository.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/session_event_connection.dart';
import 'package:ruyi_desktop/l10n/app_localizations.dart';

class RecordingSessionEvents extends SessionEventConnection {
  RecordingSessionEvents()
      : super(
          subscribe: (_, _) => const Stream.empty(),
          latestSeq: (_) => -1,
          canReconnect: (_) => true,
          onEvents: (_, _) {},
          onDeltas: (_, _, _) {},
          onError: (_, _) {},
        );

  final List<String> reconnectCalls = <String>[];

  @override
  void connect(String sessionId, {required int afterSeq}) {}

  @override
  Future<void> disconnect() async {}

  @override
  void scheduleReconnect(String sessionId) {
    reconnectCalls.add(sessionId);
  }
}

class FakeHostRepository implements HostRepository {
  FakeHostRepository({this.failStart = false});

  final bool failStart;

  @override
  HostEndpointEntity? get currentEndpoint => null;

  @override
  List<String> get logs => const <String>[];

  @override
  Stream<int> get unexpectedExits => const Stream<int>.empty();

  @override
  Future<HostEndpointEntity> startManaged({String? workspaceRoot}) async {
    if (failStart) {
      throw StateError('ruyi-host is not running');
    }
    return const HostEndpointEntity(
      baseUrl: 'http://127.0.0.1:43123',
      managed: true,
    );
  }

  @override
  Future<HostEndpointEntity> attachExternal({
    required String baseUrl,
    String? token,
  }) async {
    return HostEndpointEntity(baseUrl: baseUrl, token: token, managed: false);
  }

  @override
  Future<void> stop() async {}
}

Widget testMaterialApp(Widget home, {Locale locale = const Locale('en')}) {
  return MaterialApp(
    theme: buildRuyiLightTheme(),
    locale: locale,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: home,
  );
}
