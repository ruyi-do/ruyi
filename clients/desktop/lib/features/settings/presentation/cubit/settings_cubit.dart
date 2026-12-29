import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/platform/macos_bridge.dart';
import '../../data/datasources/settings_local_datasource.dart';
import 'settings_state.dart';

class SettingsCubit extends Cubit<SettingsState> {
  SettingsCubit({required SettingsLocalDataSource localDataSource})
      : _local = localDataSource,
        super(const SettingsState());

  final SettingsLocalDataSource _local;

  Future<void> load() async {
    final data = await _local.load();
    emit(SettingsState(
      themeMode: data.themeMode,
      localeCode: data.localeCode,
      updateChannel: data.updateChannel,
    ));
    await _syncNativeAppearance(data.themeMode);
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    emit(state.copyWith(themeMode: mode));
    await _syncNativeAppearance(mode);
    await _local.save(
      DesktopSettingsData(
        themeMode: mode,
        localeCode: state.localeCode,
        updateChannel: state.updateChannel,
      ),
    );
  }

  Future<void> setLocaleCode(String? code) async {
    final normalized = (code == 'en' || code == 'zh') ? code : null;
    emit(state.copyWith(localeCode: normalized, clearLocale: normalized == null));
    await _local.save(
      DesktopSettingsData(
        themeMode: state.themeMode,
        localeCode: normalized,
        updateChannel: state.updateChannel,
      ),
    );
  }

  Future<void> setUpdateChannel(String channel) async {
    final normalized = channel == 'preview' ? 'preview' : 'stable';
    emit(state.copyWith(updateChannel: normalized));
    await _local.save(
      DesktopSettingsData(
        themeMode: state.themeMode,
        localeCode: state.localeCode,
        updateChannel: normalized,
      ),
    );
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
