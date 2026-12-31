import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/platform/macos_bridge.dart';
import '../../../../core/theme/ruyi_theme_config.dart';
import '../../data/datasources/settings_local_datasource.dart';
import 'settings_state.dart';

class SettingsCubit extends Cubit<SettingsState> {
  SettingsCubit({required SettingsLocalDataSource localDataSource})
      : _local = localDataSource,
        super(const SettingsState());

  final SettingsLocalDataSource _local;

  Future<void> _persist(SettingsState next) {
    return _local.save(
      DesktopSettingsData(
        themeMode: next.themeMode,
        localeCode: next.localeCode,
        updateChannel: next.updateChannel,
        themeConfig: next.themeConfig,
      ),
    );
  }

  Future<void> load() async {
    final data = await _local.load();
    emit(SettingsState(
      themeMode: data.themeMode,
      localeCode: data.localeCode,
      updateChannel: data.updateChannel,
      themeConfig: data.themeConfig,
    ));
    await _syncNativeAppearance(data.themeMode);
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    final next = state.copyWith(themeMode: mode);
    emit(next);
    await _syncNativeAppearance(mode);
    await _persist(next);
  }

  Future<void> setLocaleCode(String? code) async {
    final normalized = (code == 'en' || code == 'zh') ? code : null;
    final next = state.copyWith(
      localeCode: normalized,
      clearLocale: normalized == null,
    );
    emit(next);
    await _persist(next);
  }

  Future<void> setUpdateChannel(String channel) async {
    final normalized = channel == 'preview' ? 'preview' : 'stable';
    final next = state.copyWith(updateChannel: normalized);
    emit(next);
    await _persist(next);
  }

  Future<void> setThemeConfig(RuyiThemeConfig config) async {
    final next = state.copyWith(themeConfig: config);
    emit(next);
    await _persist(next);
  }

  Future<void> setAccentPreset(String presetId) {
    return setThemeConfig(
      state.themeConfig.copyWith(
        accentPresetId: presetId,
        clearCustomAccent: true,
      ),
    );
  }

  Future<bool> setCustomAccentHex(String? rawHex) async {
    final trimmed = rawHex?.trim() ?? '';
    if (trimmed.isEmpty) {
      await setThemeConfig(
        state.themeConfig.copyWith(clearCustomAccent: true),
      );
      return true;
    }
    final parsed = RuyiThemeConfig.parseHexColor(trimmed);
    if (parsed == null) return false;
    await setThemeConfig(
      state.themeConfig.copyWith(
        customAccentHex: RuyiThemeConfig.formatHexColor(parsed),
      ),
    );
    return true;
  }

  Future<void> setContrast(RuyiContrast contrast) {
    return setThemeConfig(state.themeConfig.copyWith(contrast: contrast));
  }

  Future<void> setReduceMotion(bool enabled) {
    return setThemeConfig(state.themeConfig.copyWith(reduceMotion: enabled));
  }

  Future<void> setUiFontFamily(String? family) {
    final trimmed = family?.trim() ?? '';
    return setThemeConfig(
      state.themeConfig.copyWith(
        uiFontFamily: trimmed.isEmpty ? null : trimmed,
        clearUiFont: trimmed.isEmpty,
      ),
    );
  }

  Future<void> setCodeFontFamily(String family) {
    final trimmed = family.trim();
    if (trimmed.isEmpty) return Future<void>.value();
    return setThemeConfig(state.themeConfig.copyWith(codeFontFamily: trimmed));
  }

  Future<void> setCodeFontSize(double size) {
    return setThemeConfig(state.themeConfig.copyWith(codeFontSize: size));
  }

  Future<void> resetAppearance() async {
    final next = state.copyWith(
      themeMode: ThemeMode.system,
      themeConfig: const RuyiThemeConfig(),
    );
    emit(next);
    await _syncNativeAppearance(ThemeMode.system);
    await _persist(next);
  }

  Future<void> importThemeJson(String rawJson) async {
    final parsed = RuyiThemeConfig.parseImportedJson(rawJson);
    await setThemeConfig(parsed);
  }

  static Future<void> _syncNativeAppearance(ThemeMode mode) {
    final name = switch (mode) {
      ThemeMode.light => 'light',
      ThemeMode.dark => 'dark',
      ThemeMode.system => 'system',
    };
    return MacosBridge.setAppearance(name);
  }
}
