import 'package:equatable/equatable.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/ruyi_theme_config.dart';

class SettingsState extends Equatable {
  const SettingsState({
    this.themeMode = ThemeMode.system,
    this.localeCode,
    this.updateChannel = 'stable',
    this.themeConfig = const RuyiThemeConfig(),
  });

  final ThemeMode themeMode;
  final String? localeCode;
  final String updateChannel;
  final RuyiThemeConfig themeConfig;

  Locale? get locale => localeCode == null ? null : Locale(localeCode!);

  SettingsState copyWith({
    ThemeMode? themeMode,
    String? localeCode,
    bool clearLocale = false,
    String? updateChannel,
    RuyiThemeConfig? themeConfig,
  }) {
    return SettingsState(
      themeMode: themeMode ?? this.themeMode,
      localeCode: clearLocale ? null : (localeCode ?? this.localeCode),
      updateChannel: updateChannel ?? this.updateChannel,
      themeConfig: themeConfig ?? this.themeConfig,
    );
  }

  @override
  List<Object?> get props => [themeMode, localeCode, updateChannel, themeConfig];
}
