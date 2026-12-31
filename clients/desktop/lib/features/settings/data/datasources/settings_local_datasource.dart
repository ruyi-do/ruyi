import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../../core/theme/ruyi_theme_config.dart';

class DesktopSettingsData {
  const DesktopSettingsData({
    this.themeMode = ThemeMode.system,
    this.localeCode,
    this.updateChannel = 'stable',
    this.themeConfig = const RuyiThemeConfig(),
  });

  final ThemeMode themeMode;
  final String? localeCode;
  final String updateChannel;
  final RuyiThemeConfig themeConfig;
}

/// Persists stateless UI preferences (theme & locale) in desktop_settings.json.
class SettingsLocalDataSource {
  SettingsLocalDataSource({String? settingsFilePath})
      : _explicitPath = settingsFilePath != null,
        settingsFilePath = settingsFilePath ?? defaultSettingsFilePath();

  final bool _explicitPath;
  final String settingsFilePath;

  static String defaultSettingsFilePath({Map<String, String>? env}) {
    final environment = env ?? Platform.environment;
    final explicit = environment['RUYI_SETTINGS_FILE']?.trim();
    if (explicit != null && explicit.isNotEmpty) return explicit;
    final ruyiHome = environment['RUYI_HOME']?.trim();
    if (ruyiHome != null && ruyiHome.isNotEmpty) {
      return p.join(ruyiHome, 'desktop_settings.json');
    }
    final home = environment['HOME'] ?? environment['USERPROFILE'] ?? '.';
    return p.join(home, '.ruyi', 'desktop_settings.json');
  }

  static String legacySettingsFilePath({Map<String, String>? env}) {
    final environment = env ?? Platform.environment;
    final home = environment['HOME'] ?? environment['USERPROFILE'] ?? '.';
    return p.join(home, '.local', 'share', 'ruyi', 'desktop_settings.json');
  }

  Future<void> _migrateLegacyIfNeeded() async {
    if (_explicitPath) return;
    if (Platform.environment['RUYI_SETTINGS_FILE']?.trim().isNotEmpty == true) return;
    final file = File(settingsFilePath);
    if (file.existsSync()) return;
    final legacy = File(legacySettingsFilePath());
    if (!legacy.existsSync()) return;
    try {
      await file.parent.create(recursive: true);
      final content = await legacy.readAsString();
      await file.writeAsString(content, flush: true);
    } catch (_) {
      // Best-effort legacy migration; keep defaults if unreadable.
    }
  }

  Future<DesktopSettingsData> load() async {
    await _migrateLegacyIfNeeded();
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
      final channelRaw = (raw['updateChannel'] as String?)?.trim();
      final channel = channelRaw == 'preview' ? 'preview' : 'stable';
      final themeConfigRaw = raw['themeConfig'];
      final themeConfig = themeConfigRaw is Map
          ? RuyiThemeConfig.fromJson(Map<String, dynamic>.from(themeConfigRaw))
          : const RuyiThemeConfig();
      return DesktopSettingsData(
        themeMode: themeMode,
        localeCode: validLoc,
        updateChannel: channel,
        themeConfig: themeConfig,
      );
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
      'updateChannel': data.updateChannel,
      'themeConfig': data.themeConfig.toJson(),
    };
    final tmp = File('$settingsFilePath.tmp-$pid');
    await tmp.writeAsString('${const JsonEncoder.withIndent('  ').convert(payload)}\n', flush: true);
    await tmp.rename(settingsFilePath);
    try {
      await Process.run('chmod', ['600', settingsFilePath]);
    } catch (_) {
      // Best-effort POSIX permission tightening (unsupported on Windows).
    }
  }
}
