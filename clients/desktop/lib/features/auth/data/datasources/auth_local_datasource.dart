import 'dart:convert';
import 'dart:io';

import '../../../../core/paths/ruyi_paths.dart';
import '../../../../core/utils/app_logger.dart';
import '../../../../core/platform/macos_bridge.dart';

/// Reads and writes provider credentials.
///
/// On macOS default paths, entries are mirrored to macOS Keychain via
/// `MacosBridge` while retaining `~/.ruyi/auth.json` (mode 0600) so standalone
/// `ruyi-host` processes remain compatible without external Dart dependencies.
class AuthLocalDataSource {
  AuthLocalDataSource({String? authFilePath, bool? useKeychain})
      : _useKeychain = useKeychain ?? (authFilePath == null && Platform.isMacOS),
        authFilePath = authFilePath ?? defaultAuthFilePath();

  static const String _keychainAccount = 'auth_entries_v1';

  final bool _useKeychain;
  final String authFilePath;

  static String defaultAuthFilePath({Map<String, String>? env}) =>
      RuyiPaths.authFile(env: env);

  Future<Map<String, String>> loadEntries() async {
    if (_useKeychain) {
      final kcRaw = await MacosBridge.keychainGet(account: _keychainAccount);
      if (kcRaw != null && kcRaw.trim().isNotEmpty) {
        try {
          final parsed = _parseEntries(kcRaw);
          if (parsed.isNotEmpty) return parsed;
        } catch (e, st) {
          AppLogger.warn('auth.keychainRead', 'ignored error', error: e, stackTrace: st);
          // Fall back to auth.json when Keychain payload is unreadable.
        }
      }
    }
    final file = File(authFilePath);
    if (!file.existsSync()) return <String, String>{};
    return _parseEntries(await file.readAsString());
  }

  Map<String, String> _parseEntries(String text) {
    final raw = jsonDecode(text);
    if (raw is! Map) {
      throw FormatException('auth.json at $authFilePath must be a JSON object');
    }
    final out = <String, String>{};
    raw.forEach((key, value) {
      final k = key.toString();
      if (value is String && value.trim().isNotEmpty) {
        out[k] = value.trim();
      } else if (value is Map && value['key'] is String) {
        final v = (value['key'] as String).trim();
        if (v.isNotEmpty) out[k] = v;
      }
    });
    return out;
  }

  Future<void> saveEntries(Map<String, String> entries) async {
    final file = File(authFilePath);
    await file.parent.create(recursive: true);

    final payload = <String, Map<String, String>>{};
    final keys = entries.keys.toList()..sort();
    for (final k in keys) {
      final v = entries[k]?.trim() ?? '';
      if (v.isNotEmpty) {
        payload[k] = <String, String>{'key': v};
      }
    }
    final encoded = '${const JsonEncoder.withIndent('  ').convert(payload)}\n';
    if (_useKeychain) {
      if (payload.isEmpty) {
        await MacosBridge.keychainDelete(account: _keychainAccount);
      } else {
        await MacosBridge.keychainSet(account: _keychainAccount, value: encoded);
      }
    }
    final tmp = File('$authFilePath.tmp-$pid');
    await tmp.writeAsString(encoded, flush: true);
    if (!Platform.isWindows) {
      await Process.run('chmod', <String>['600', tmp.path]);
    }
    await tmp.rename(authFilePath);
    if (!Platform.isWindows) {
      await Process.run('chmod', <String>['600', authFilePath]);
    }
  }
}
