import 'dart:convert';
import 'dart:io';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ruyi_desktop/core/theme/ruyi_theme.dart';
import 'package:ruyi_desktop/features/settings/data/datasources/settings_local_datasource.dart';
import 'package:ruyi_desktop/features/settings/presentation/cubit/settings_cubit.dart';
import 'package:ruyi_desktop/features/settings/presentation/widgets/settings_dialog.dart';
import 'package:ruyi_desktop/l10n/app_localizations.dart';

void main() {
  group('RuyiThemeConfig', () {
    test('parses valid hex colors and rejects invalid ones', () {
      expect(RuyiThemeConfig.parseHexColor('#2B5B60'), const Color(0xFF2B5B60));
      expect(RuyiThemeConfig.parseHexColor('4f46e5'), const Color(0xFF4F46E5));
      expect(RuyiThemeConfig.parseHexColor('#123'), isNull);
      expect(RuyiThemeConfig.parseHexColor('not-a-color'), isNull);
      expect(RuyiThemeConfig.formatHexColor(const Color(0xFF4F46E5)), '#4F46E5');
    });

    test('clamps code font size and round-trips JSON', () {
      const cfg = RuyiThemeConfig(
        accentPresetId: 'indigo',
        customAccentHex: '#4F46E5',
        contrast: RuyiContrast.high,
        reduceMotion: true,
        uiFontFamily: 'Inter',
        codeFontFamily: 'JetBrains Mono',
        codeFontSize: 13.5,
      );
      final parsed = RuyiThemeConfig.parseImportedJson(cfg.toPrettyJson());
      expect(parsed, equals(cfg));

      final clamped = RuyiThemeConfig.fromJson(const {'codeFontSize': 99});
      expect(clamped.codeFontSize, RuyiThemeConfig.maxCodeFontSize);
      final clampedLow = RuyiThemeConfig.fromJson(const {'codeFontSize': 4});
      expect(clampedLow.codeFontSize, RuyiThemeConfig.minCodeFontSize);
    });

    test('rejects invalid imported JSON payloads', () {
      expect(
        () => RuyiThemeConfig.parseImportedJson('[]'),
        throwsFormatException,
      );
      expect(
        () => RuyiThemeConfig.parseImportedJson('{"customAccentHex":"#xyz"}'),
        throwsFormatException,
      );
    });
  });

  group('buildRuyiTheme with RuyiThemeConfig', () {
    test('applies accent override, high contrast, reduce motion, and fonts', () {
      const cfg = RuyiThemeConfig(
        customAccentHex: '#BE123C',
        contrast: RuyiContrast.high,
        reduceMotion: true,
        uiFontFamily: 'Inter',
        codeFontFamily: 'Fira Code',
        codeFontSize: 14.0,
      );
      final light = buildRuyiLightTheme(config: cfg);
      final palette = light.extension<RuyiPalette>()!;
      final tokens = light.extension<RuyiTokens>()!;

      expect(palette.accent, const Color(0xFFBE123C));
      expect(palette.textPrimary, RuyiPalette.highContrastLight.textPrimary);
      expect(tokens.reduceMotion, isTrue);
      expect(tokens.mono.fontFamily, 'Fira Code');
      expect(tokens.mono.fontSize, 14.0);
      expect(light.textTheme.bodyMedium?.fontFamily, 'Inter');
    });

    test('high-contrast dark palette differs from standard dark palette', () {
      final standard = buildRuyiDarkTheme();
      final high = buildRuyiDarkTheme(
        config: const RuyiThemeConfig(contrast: RuyiContrast.high),
      );
      expect(
        high.extension<RuyiPalette>()!.bgCanvas,
        isNot(equals(standard.extension<RuyiPalette>()!.bgCanvas)),
      );
    });
  });

  group('SettingsLocalDataSource & SettingsCubit', () {
    test('loads legacy file without themeConfig using defaults', () async {
      final tmp = Directory.systemTemp.createTempSync('ruyi_theme_legacy_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final file = File('${tmp.path}/desktop_settings.json');
      await file.writeAsString(jsonEncode({
        'themeMode': 'dark',
        'localeCode': 'zh',
        'updateChannel': 'preview',
      }));

      final ds = SettingsLocalDataSource(settingsFilePath: file.path);
      final loaded = await ds.load();
      expect(loaded.themeMode, ThemeMode.dark);
      expect(loaded.localeCode, 'zh');
      expect(loaded.updateChannel, 'preview');
      expect(loaded.themeConfig, const RuyiThemeConfig());
    });

    test('persists and resets full appearance config', () async {
      final tmp = Directory.systemTemp.createTempSync('ruyi_theme_cubit_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final file = File('${tmp.path}/desktop_settings.json');
      final ds = SettingsLocalDataSource(settingsFilePath: file.path);
      final cubit = SettingsCubit(localDataSource: ds);
      addTearDown(cubit.close);

      await cubit.setAccentPreset('forest');
      await cubit.setContrast(RuyiContrast.high);
      await cubit.setReduceMotion(true);
      await cubit.setCodeFontFamily('JetBrains Mono');
      await cubit.setCodeFontSize(13.5);
      expect(await cubit.setCustomAccentHex('bad'), isFalse);

      final reloaded = await ds.load();
      expect(reloaded.themeConfig.accentPresetId, 'forest');
      expect(reloaded.themeConfig.highContrast, isTrue);
      expect(reloaded.themeConfig.reduceMotion, isTrue);
      expect(reloaded.themeConfig.codeFontFamily, 'JetBrains Mono');
      expect(reloaded.themeConfig.codeFontSize, 13.5);

      await cubit.resetAppearance();
      expect(cubit.state.themeConfig, const RuyiThemeConfig());
      expect(cubit.state.themeMode, ThemeMode.system);
    });
  });

  testWidgets('SettingsDialog Appearance tab renders preview and controls', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final tmp = Directory.systemTemp.createTempSync('ruyi_theme_widget_');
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

    await tester.tap(find.text('Appearance'));
    await tester.pumpAndSettle();

    expect(find.text('Shape the next step'), findsOneWidget);
    expect(find.text('Contrast'), findsOneWidget);
    expect(find.text('Reduce motion'), findsOneWidget);
    expect(find.text('Accent color'), findsOneWidget);
    expect(find.text('Code font'), findsOneWidget);
    expect(find.text('Import JSON'), findsOneWidget);
    expect(find.text('Export JSON'), findsOneWidget);

    await tester.ensureVisible(find.text('Import JSON'));
    await tester.tap(find.text('Import JSON'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
