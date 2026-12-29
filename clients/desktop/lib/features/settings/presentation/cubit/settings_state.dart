import 'package:equatable/equatable.dart';
import 'package:material_ui/material_ui.dart';

class SettingsState extends Equatable {
  const SettingsState({
    this.themeMode = ThemeMode.system,
    this.localeCode,
    this.updateChannel = 'stable',
  });

  final ThemeMode themeMode;
  final String? localeCode;
  final String updateChannel;

  Locale? get locale => localeCode == null ? null : Locale(localeCode!);

  SettingsState copyWith({
    ThemeMode? themeMode,
    String? localeCode,
    bool clearLocale = false,
    String? updateChannel,
  }) {
    return SettingsState(
      themeMode: themeMode ?? this.themeMode,
      localeCode: clearLocale ? null : (localeCode ?? this.localeCode),
      updateChannel: updateChannel ?? this.updateChannel,
    );
  }

  @override
  List<Object?> get props => [themeMode, localeCode, updateChannel];
}
