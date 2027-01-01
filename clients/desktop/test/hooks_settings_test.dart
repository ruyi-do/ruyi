import 'dart:io';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ruyi_desktop/core/network/ruyi_api_client.dart';
import 'package:ruyi_desktop/core/theme/ruyi_theme.dart';
import 'package:ruyi_desktop/features/settings/data/datasources/settings_local_datasource.dart';
import 'package:ruyi_desktop/features/settings/presentation/cubit/settings_cubit.dart';
import 'package:ruyi_desktop/features/settings/presentation/widgets/hooks_settings_pane.dart';
import 'package:ruyi_desktop/features/settings/presentation/widgets/settings_dialog.dart';
import 'package:ruyi_desktop/l10n/app_localizations.dart';

class _FakeHooksClient extends RuyiApiClient {
  _FakeHooksClient() : super(baseUrl: 'http://localhost');

  final List<String> calls = <String>[];
  bool enabled = true;

  @override
  Future<Map<String, dynamic>> requestJson(
    String method,
    String path, {
    Object? body,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    calls.add('$method $path');
    if (method == 'GET' && path == '/hooks') {
      return <String, dynamic>{
        'hooks': <Map<String, dynamic>>[
          <String, dynamic>{
            'event': 'postTool',
            'tools': <String>['write'],
            'command': 'gofmt -w .',
            'priority': 5,
          },
        ],
        'runtime': <String, dynamic>{
          'sinceUnixMs': 1700000000000,
          'total': 5,
          'ok': 3,
          'nonZero': 1,
          'errors': 1,
          'timeouts': 0,
          'totalDurationMs': 120,
          'lastDurationMs': 9,
          'lastRunAtUnixMs': 1700000005000,
          'lastExitCode': -1,
          'lastError': 'exit code 3',
          'lastFailedEvent': 'postTool',
          'lastFailedAtUnixMs': 1700000005000,
          'byEvent': <String, dynamic>{
            'preTool': <String, dynamic>{
              'total': 4,
              'ok': 2,
              'nonZero': 1,
              'errors': 1,
              'timeouts': 0,
            },
            'postTool': <String, dynamic>{
              'total': 1,
              'ok': 1,
              'nonZero': 0,
              'errors': 0,
              'timeouts': 0,
            },
          },
        },
      };
    }
    if (method == 'GET' && path == '/extensions') {
      return <String, dynamic>{
        'extensions': <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 'lint-on-write',
            'name': 'Lint on write',
            'version': '1.2.0',
            'kind': 'hook',
            'enabled': enabled,
            'editable': true,
            'event': 'postTool',
            'tools': <String>['write'],
            'command': 'gofmt -w .',
          },
          <String, dynamic>{
            'id': 'ws-hook',
            'name': 'Workspace hook',
            'version': '1.0.0',
            'kind': 'hook',
            'enabled': true,
            'editable': false,
            'event': 'preTool',
            'command': 'exit 0',
          },
          <String, dynamic>{
            'id': 'notes-skill',
            'name': 'Notes skill',
            'version': '1.0.0',
            'kind': 'skill',
            'enabled': true,
            'skillPath': 'notes',
          },
        ],
      };
    }
    if (method == 'POST' && path == '/extensions/lint-on-write/enabled') {
      enabled = (body as Map<String, dynamic>)['enabled'] == true;
      return <String, dynamic>{'ok': true};
    }
    throw StateError('unexpected request $method $path');
  }
}

class _EmptyHooksClient extends RuyiApiClient {
  _EmptyHooksClient() : super(baseUrl: 'http://localhost');

  @override
  Future<Map<String, dynamic>> requestJson(
    String method,
    String path, {
    Object? body,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    if (method == 'GET' && path == '/hooks') {
      return <String, dynamic>{
        'hooks': <Map<String, dynamic>>[],
        'runtime': <String, dynamic>{
          'sinceUnixMs': 0,
          'total': 0,
          'ok': 0,
          'nonZero': 0,
          'errors': 0,
          'timeouts': 0,
        },
      };
    }
    if (method == 'GET' && path == '/extensions') {
      return <String, dynamic>{
        'extensions': <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 'notes-skill',
            'name': 'Notes skill',
            'version': '1.0.0',
            'kind': 'skill',
            'enabled': true,
          },
        ],
      };
    }
    throw StateError('unexpected request $method $path');
  }
}

Widget _hooksPaneApp(
  RuyiApiClient client, {
  VoidCallback? onOpenExtensions,
}) {
  return MaterialApp(
    theme: buildRuyiLightTheme(),
    locale: const Locale('zh'),
    localizationsDelegates: const [
      AppLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
    ],
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(
      body: SingleChildScrollView(
        child: HooksSettingsPane(
          client: client,
          onOpenExtensions: onOpenExtensions,
        ),
      ),
    ),
  );
}

void main() {
  test('HookConfigEntry round-trips JSON with defaults', () {
    final entry = HookConfigEntry.fromJson(const <String, dynamic>{
      'event': 'postTool',
      'tools': ['write', 'patch'],
      'command': 'gofmt -l .',
      'priority': 10,
    });
    expect(entry.event, 'postTool');
    expect(entry.tools, ['write', 'patch']);
    expect(entry.command, 'gofmt -l .');
    expect(entry.priority, 10);
    expect(entry.toJson(), <String, dynamic>{
      'event': 'postTool',
      'tools': ['write', 'patch'],
      'command': 'gofmt -l .',
      'priority': 10,
    });

    final fallback = HookConfigEntry.fromJson(const <String, dynamic>{});
    expect(fallback.event, 'preTool');
    expect(fallback.tools, isEmpty);
    expect(fallback.command, '');
    expect(fallback.priority, 0);
    expect(fallback.toJson().containsKey('tools'), isFalse);
  });

  test('HookConfigEntry supports prompt and stop lifecycle events', () {
    for (final event in ['userPromptSubmit', 'stop', 'preLLM', 'postLLM']) {
      final entry = HookConfigEntry.fromJson(<String, dynamic>{
        'event': event,
        'command': 'exit 0',
        'priority': 1,
      });
      expect(entry.event, event);
      expect(entry.toJson()['event'], event);
      expect(entry.toJson().containsKey('tools'), isFalse);
    }
  });

  test('HookRuntimeSnapshot parses totals and per-event counters', () {
    final snapshot = HookRuntimeSnapshot.fromJson(const <String, dynamic>{
      'sinceUnixMs': 100,
      'total': 3,
      'ok': 2,
      'nonZero': 1,
      'errors': 0,
      'byEvent': <String, dynamic>{
        'preTool': <String, dynamic>{
          'total': 3,
          'ok': 2,
          'nonZero': 1,
        },
      },
    });
    expect(snapshot.sinceUnixMs, 100);
    expect(snapshot.totals.total, 3);
    expect(snapshot.totals.issues, 1);
    expect(snapshot.byEvent['preTool']!.nonZero, 1);

    final fallback = HookRuntimeSnapshot.fromJson(const <String, dynamic>{});
    expect(fallback.sinceUnixMs, 0);
    expect(fallback.totals.total, 0);
    expect(fallback.byEvent, isEmpty);
  });

  testWidgets('SettingsDialog Hooks tab renders disconnected state', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final tmp = Directory.systemTemp.createTempSync('ruyi_hooks_widget_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final ds = SettingsLocalDataSource(settingsFilePath: '${tmp.path}/s.json');
    final cubit = SettingsCubit(localDataSource: ds);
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
          home: const Scaffold(body: SettingsDialog()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Hook'));
    await tester.pumpAndSettle();

    expect(find.text('Host API is not connected'), findsOneWidget);
    expect(find.textContaining('~/.ruyi/hooks.json'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('SettingsDialog Hooks empty state opens Extensions', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final tmp = Directory.systemTemp.createTempSync('ruyi_hooks_nav_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final cubit = SettingsCubit(
      localDataSource: SettingsLocalDataSource(
        settingsFilePath: '${tmp.path}/s.json',
      ),
    );
    addTearDown(cubit.close);
    final client = _EmptyHooksClient();
    addTearDown(client.close);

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
          home: Scaffold(body: SettingsDialog(hooksClient: client)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Hook'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('hooks_empty_state')), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey('hooks_empty_browse_extensions')),
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('settings_header')),
        matching: find.text('Extensions'),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('HooksSettingsPane lists extension hooks and toggles user ones', (
    tester,
  ) async {
    final client = _FakeHooksClient();
    addTearDown(client.close);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildRuyiLightTheme(),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SingleChildScrollView(child: HooksSettingsPane(client: client)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('gofmt -w .'), findsNWidgets(2));
    expect(find.text('Lint on write'), findsOneWidget);
    expect(find.text('Workspace hook'), findsOneWidget);
    expect(find.text('Notes skill'), findsNothing);
    expect(find.text('Read-only'), findsOneWidget);
    expect(find.text('Runtime statistics'), findsOneWidget);
    expect(find.textContaining('5 runs'), findsOneWidget);
    expect(find.textContaining('preTool ×4 · 2 issues'), findsOneWidget);
    expect(find.text('postTool ×1'), findsOneWidget);
    expect(find.byKey(const ValueKey('hook-runtime-last-error')), findsOneWidget);
    expect(find.textContaining('postTool · exit code 3'), findsOneWidget);

    final editableSwitch = tester.widget<Switch>(
      find.byKey(const ValueKey('ext-hook-switch-lint-on-write')),
    );
    expect(editableSwitch.value, isTrue);
    await tester.tap(
      find.byKey(const ValueKey('ext-hook-switch-lint-on-write')),
    );
    await tester.pumpAndSettle();
    expect(client.calls, contains('POST /extensions/lint-on-write/enabled'));
    expect(client.enabled, isFalse);
    expect(find.textContaining('Disabled'), findsOneWidget);
    final readOnlySwitch = tester.widget<Switch>(
      find.byKey(const ValueKey('ext-hook-switch-ws-hook')),
    );
    expect(readOnlySwitch.onChanged, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('HooksSettingsPane collapses empty state into one card', (
    tester,
  ) async {
    final client = _EmptyHooksClient();
    addTearDown(client.close);
    var openedExtensions = false;
    await tester.pumpWidget(
      _hooksPaneApp(
        client,
        onOpenExtensions: () => openedExtensions = true,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('hooks_empty_state')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('hook-runtime-empty-hint')),
      findsOneWidget,
    );
    expect(find.text('尚未配置任何 Hook'), findsOneWidget);
    expect(find.text('新建 Hook'), findsOneWidget);
    expect(find.text('浏览扩展'), findsOneWidget);
    expect(find.textContaining('priority'), findsNothing);
    final visibleTexts = tester
        .widgetList<Text>(find.byType(Text))
        .map((widget) => widget.data ?? '')
        .toList(growable: false);
    expect(
      visibleTexts.where((text) => text.contains('hook')),
      isEmpty,
    );

    await tester.tap(find.byKey(const ValueKey('hooks_empty_browse_extensions')));
    await tester.pumpAndSettle();
    expect(openedExtensions, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('HooksSettingsPane empty state opens the Hook editor', (
    tester,
  ) async {
    final client = _EmptyHooksClient();
    addTearDown(client.close);
    await tester.pumpWidget(_hooksPaneApp(client));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('hooks_empty_new')));
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('新建 Hook'),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}
