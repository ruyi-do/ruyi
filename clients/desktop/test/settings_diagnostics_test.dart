import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ruyi_desktop/app/di/injection.dart';
import 'package:ruyi_desktop/core/host/daemon_manager.dart';
import 'package:ruyi_desktop/core/utils/app_logger.dart';
import 'package:ruyi_desktop/core/network/ruyi_api_client.dart';
import 'package:ruyi_desktop/core/theme/ruyi_theme.dart';
import 'package:ruyi_desktop/features/settings/data/datasources/settings_local_datasource.dart';
import 'package:ruyi_desktop/features/settings/presentation/cubit/settings_cubit.dart';
import 'package:ruyi_desktop/features/settings/presentation/widgets/settings_dialog.dart';
import 'package:ruyi_desktop/l10n/app_localizations.dart';

class _FakeDaemonManager extends HostDaemonManager {
  @override
  Map<String, Object?> getDiagnostics() => <String, Object?>{
    'logTail': <String>[
      'listening with --token 0123456789abcdef',
      'attached to external host',
    ],
  };
}

class _FakeDiagnosticsClient extends RuyiApiClient {
  _FakeDiagnosticsClient() : super(baseUrl: 'http://localhost');

  @override
  Future<Map<String, dynamic>> health() async => <String, dynamic>{
    'version': '0.9.0',
    'kernelAvailable': true,
    'capabilities': <String, dynamic>{
      'platform': 'darwin',
      'sandbox': <String, dynamic>{'available': true},
      'pty': <String, dynamic>{'available': true},
      'browser': <String, dynamic>{'available': true},
      'computerUse': <String, dynamic>{'available': false},
    },
  };

  @override
  Future<Map<String, dynamic>> providersHealth() async => <String, dynamic>{
    'routing': <String, dynamic>{
      'maxRetries': 2,
      'initialBackoffMs': 500,
      'maxBackoffMs': 5000,
      'circuitThreshold': 3,
      'circuitCooldownSec': 30,
      'fallbacks': <String, dynamic>{
        'deepseek/deepseek-chat': <String>['moonshot/kimi'],
      },
    },
    'health': <Map<String, dynamic>>[
      <String, dynamic>{
        'modelRef': 'deepseek/deepseek-chat',
        'providerId': 'deepseek',
        'modelId': 'deepseek-chat',
        'state': 'open',
        'consecutiveFailures': 3,
        'totalSuccesses': 10,
        'totalFailures': 3,
        'lastErrorCode': 'RATE_LIMITED',
      },
    ],
  };

  @override
  Future<Map<String, dynamic>> requestJson(
    String method,
    String path, {
    Object? body,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    if (method == 'GET' && path == '/blobs') {
      return <String, dynamic>{'blobs': <dynamic>[]};
    }
    if (method == 'GET' && path == '/sessions/summary') {
      return <String, dynamic>{'summaries': <dynamic>[]};
    }
    return <String, dynamic>{'ok': true};
  }
}

void main() {
  testWidgets('data diagnostics surfaces provider routing and circuit health', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final client = _FakeDiagnosticsClient();
    addTearDown(client.close);
    final cubit = SettingsCubit(
      localDataSource: SettingsLocalDataSource(
        settingsFilePath: '/tmp/ruyi_diagnostics_settings.json',
      ),
    );
    addTearDown(cubit.close);

    await tester.pumpWidget(
      BlocProvider<SettingsCubit>.value(
        value: cubit,
        child: MaterialApp(
          theme: buildRuyiLightTheme(),
          darkTheme: buildRuyiDarkTheme(),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: SettingsDialog(diagnosticsClient: client)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final check = find.text('Run health check');
    await tester.ensureVisible(check);
    await tester.pumpAndSettle();
    await tester.tap(check);
    await tester.pumpAndSettle();

    final summaryFinder = find.byKey(const ValueKey('provider-health-summary'));
    expect(summaryFinder, findsOneWidget);
    final summary = tester.widget<Text>(summaryFinder).data ?? '';
    expect(summary, contains('1/1 degraded'));
    expect(summary, contains('deepseek/deepseek-chat open'));
    expect(summary, contains('RATE_LIMITED'));
    expect(summary, contains('retries 2'));
    expect(summary, contains('circuit 3/30s'));
    expect(summary, contains('fallbacks 1'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('copy diagnostics includes redacted app and host log tails', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final messenger = tester.binding.defaultBinaryMessenger;
    const nativeChannel = MethodChannel('run.oldbird.ruyi/native');
    messenger.setMockMethodCallHandler(nativeChannel, (call) async {
      if (call.method == 'getAppVersion') {
        return {'version': '0.12.0', 'build': '1'};
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(nativeChannel, null));

    String? copied;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String?;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );

    AppLogger.clear();
    addTearDown(AppLogger.clear);
    AppLogger.warn(
      'stream',
      'turn failed token=abc123secret',
      error: StateError('Bearer tok_live_secret_99'),
    );

    sl.registerSingleton<HostDaemonManager>(_FakeDaemonManager());
    addTearDown(() => sl.unregister<HostDaemonManager>());

    final client = _FakeDiagnosticsClient();
    addTearDown(client.close);
    final cubit = SettingsCubit(
      localDataSource: SettingsLocalDataSource(
        settingsFilePath: '/tmp/ruyi_diagnostics_logs_settings.json',
      ),
    );
    addTearDown(cubit.close);

    await tester.pumpWidget(
      BlocProvider<SettingsCubit>.value(
        value: cubit,
        child: MaterialApp(
          theme: buildRuyiLightTheme(),
          darkTheme: buildRuyiDarkTheme(),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: SettingsDialog(diagnosticsClient: client)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final copyButton = find.text('Copy diagnostics');
    await tester.ensureVisible(copyButton);
    await tester.pumpAndSettle();
    await tester.tap(copyButton);
    await tester.pumpAndSettle();

    expect(copied, isNotNull);
    expect(copied, contains('desktop app logs'));
    expect(copied, contains('turn failed token=***'));
    expect(copied, contains('ruyi-host log tail'));
    expect(copied, contains('listening with --token ***'));
    expect(copied, contains('attached to external host'));
    expect(copied, isNot(contains('0123456789abcdef')));
    expect(copied, isNot(contains('abc123secret')));
    expect(copied, isNot(contains('tok_live_secret_99')));
    expect(tester.takeException(), isNull);
  });
}
