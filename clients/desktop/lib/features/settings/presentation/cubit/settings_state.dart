import 'package:equatable/equatable.dart';
import 'package:material_ui/material_ui.dart';

class SettingsState extends Equatable {
  const SettingsState({
    this.themeMode = ThemeMode.system,
    this.localeCode,
  });

  final ThemeMode themeMode;
  final String? localeCode;

  Locale? get locale => localeCode == null ? null : Locale(localeCode!);

  SettingsState copyWith({
    ThemeMode? themeMode,
    String? localeCode,
    bool clearLocale = false,
  }) {
    return SettingsState(
      themeMode: themeMode ?? this.themeMode,
      localeCode: clearLocale ? null : (localeCode ?? this.localeCode),
    );
  }

  @override
  List<Object?> get props => [themeMode, localeCode];
}
