import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ruyi_desktop/core/theme/ruyi_theme.dart';
import 'package:ruyi_desktop/features/settings/data/datasources/settings_local_datasource.dart';
import 'package:ruyi_desktop/features/settings/presentation/cubit/settings_cubit.dart';
import 'package:ruyi_desktop/features/settings/presentation/widgets/settings_dialog.dart';
import 'package:ruyi_desktop/l10n/app_localizations.dart';

Future<SettingsCubit> _pumpSettings(
  WidgetTester tester, {
  bool withProviderKeys = false,
}) async {
  tester.view.physicalSize = const Size(1200, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final tmp = Directory.systemTemp.createTempSync('ruyi_settings_dialog_');
  addTearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });
  final cubit = SettingsCubit(
    localDataSource: SettingsLocalDataSource(settingsFilePath: '${tmp.path}/s.json'),
  );
  addTearDown(cubit.close);

  await tester.pumpWidget(
    BlocProvider<SettingsCubit>.value(
      value: cubit,
      child: MaterialApp(
        theme: buildRuyiLightTheme(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('zh'),
        home: Scaffold(
          body: SettingsDialog(
            onOpenProviderKeys: withProviderKeys ? () {} : null,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return cubit;
}

void main() {
  testWidgets('general settings show a unified title and no duplicate theme entry',
      (tester) async {
    await _pumpSettings(tester);

    expect(find.text('设置'), findsOneWidget);
    expect(find.text('通用'), findsNWidgets(2));
    expect(find.text('界面语言'), findsOneWidget);
    expect(find.text('主题外观'), findsNothing);
    expect(find.textContaining('Blob'), findsNothing);
    expect(find.text('环境自检'), findsOneWidget);
    expect(find.text('清理无用缓存'), findsOneWidget);
    expect(find.text('复制诊断报告'), findsOneWidget);
    expect(find.text('完成'), findsNothing);
  });

  testWidgets('appearance keeps the single theme entry and stable control keys',
      (tester) async {
    await _pumpSettings(tester);
    await tester.tap(find.text('外观'));
    await tester.pumpAndSettle();

    expect(find.text('设置'), findsOneWidget);
    expect(find.text('主题外观'), findsOneWidget);
    expect(find.byKey(const ValueKey('settings_theme_mode')), findsOneWidget);
    expect(find.byKey(const ValueKey('settings_contrast')), findsOneWidget);
    expect(find.byKey(const ValueKey('settings_reduce_motion')), findsOneWidget);
    expect(find.text('一起推进下一步'), findsOneWidget);
    final preview = find.byKey(
      const ValueKey('settings_theme_preview'),
    );
    expect(preview, findsOneWidget);
    expect(tester.getSize(preview).height, 72);

    final viewport = tester.getRect(find.byType(SingleChildScrollView));
    for (final preset in RuyiAccentPreset.all) {
      final swatch = find.byKey(
        ValueKey('settings_accent_${preset.id}'),
      );
      expect(swatch, findsOneWidget, reason: preset.id);
      final rect = tester.getRect(swatch);
      expect(rect.top, greaterThanOrEqualTo(viewport.top), reason: preset.id);
      expect(rect.bottom, lessThanOrEqualTo(viewport.bottom), reason: preset.id);
    }
  });

  testWidgets('model providers page has only one filled primary action',
      (tester) async {
    await _pumpSettings(tester, withProviderKeys: true);
    await tester.tap(find.text('模型接入'));
    await tester.pumpAndSettle();

    expect(find.byType(FilledButton), findsOneWidget);
  });

  testWidgets('escape closes the settings dialog', (tester) async {
    final tmp = Directory.systemTemp.createTempSync('ruyi_settings_escape_');
    addTearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });
    final cubit = SettingsCubit(
      localDataSource: SettingsLocalDataSource(settingsFilePath: '${tmp.path}/s.json'),
    );
    addTearDown(cubit.close);

    await tester.pumpWidget(
      BlocProvider<SettingsCubit>.value(
        value: cubit,
        child: MaterialApp(
          theme: buildRuyiLightTheme(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => const SettingsDialog(),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsDialog), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(SettingsDialog), findsNothing);
  });
}
