import 'dart:io';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ruyi_desktop/core/theme/ruyi_theme.dart';
import 'package:ruyi_desktop/features/settings/data/datasources/settings_local_datasource.dart';
import 'package:ruyi_desktop/features/settings/presentation/cubit/settings_cubit.dart';
import 'package:ruyi_desktop/features/settings/presentation/widgets/hooks_settings_pane.dart';
import 'package:ruyi_desktop/features/settings/presentation/widgets/settings_dialog.dart';
import 'package:ruyi_desktop/l10n/app_localizations.dart';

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

    await tester.tap(find.text('Hooks'));
    await tester.pumpAndSettle();

    expect(find.text('Host API is not connected'), findsOneWidget);
    expect(find.textContaining('~/.ruyi/hooks.json'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
