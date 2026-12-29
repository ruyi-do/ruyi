import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

class DesktopSettingsData {
  const DesktopSettingsData({
    this.themeMode = ThemeMode.system,
    this.localeCode,
  });

  final ThemeMode themeMode;
  final String? localeCode;
}

/// Persists stateless UI preferences (theme & locale) in desktop_settings.json.
class SettingsLocalDataSource {
  SettingsLocalDataSource({String? settingsFilePath})
      : settingsFilePath = settingsFilePath ?? defaultSettingsFilePath();

  final String settingsFilePath;

  static String defaultSettingsFilePath({Map<String, String>? env}) {
    final environment = env ?? Platform.environment;
    final explicit = environment['RUYI_SETTINGS_FILE']?.trim();
    if (explicit != null && explicit.isNotEmpty) return explicit;
    final home = environment['HOME'] ?? environment['USERPROFILE'] ?? '.';
    return p.join(home, '.local', 'share', 'ruyi', 'desktop_settings.json');
  }

  Future<DesktopSettingsData> load() async {
    final file = File(settingsFilePath);
    if (!file.existsSync()) return const DesktopSettingsData();
    try {
      final raw = jsonDecode(await file.readAsString());
      if (raw is! Map) return const DesktopSettingsData();
      final themeRaw = raw['themeMode'] as String?;
      final themeMode = switch (themeRaw) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      };
      final loc = (raw['localeCode'] as String?)?.trim();
      final validLoc = (loc == 'en' || loc == 'zh') ? loc : null;
      return DesktopSettingsData(themeMode: themeMode, localeCode: validLoc);
    } catch (_) {
      return const DesktopSettingsData();
    }
  }

  Future<void> save(DesktopSettingsData data) async {
    final file = File(settingsFilePath);
    await file.parent.create(recursive: true);
    final payload = <String, dynamic>{
      'themeMode': switch (data.themeMode) {
        ThemeMode.light => 'light',
        ThemeMode.dark => 'dark',
        ThemeMode.system => 'system',
      },
      'localeCode': data.localeCode,
    };
    final tmp = File('$settingsFilePath.tmp-$pid');
    await tmp.writeAsString('${const JsonEncoder.withIndent('  ').convert(payload)}\n', flush: true);
    await tmp.rename(settingsFilePath);
  }
}
