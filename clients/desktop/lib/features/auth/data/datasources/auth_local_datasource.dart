import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// Reads and writes ~/.local/share/ruyi/auth.json using the exact same JSON schema
/// and 0600 permissions as clients/tui/auth.go.
class AuthLocalDataSource {
  AuthLocalDataSource({String? authFilePath})
      : authFilePath = authFilePath ?? defaultAuthFilePath();

  final String authFilePath;

  static String defaultAuthFilePath({Map<String, String>? env}) {
    final environment = env ?? Platform.environment;
    final explicit = environment['RUYI_AUTH_FILE']?.trim();
    if (explicit != null && explicit.isNotEmpty) return explicit;
    final home = environment['HOME'] ?? environment['USERPROFILE'] ?? '.';
    return p.join(home, '.local', 'share', 'ruyi', 'auth.json');
  }

  Future<Map<String, String>> loadEntries() async {
    final file = File(authFilePath);
    if (!file.existsSync()) return <String, String>{};
    try {
      final raw = jsonDecode(await file.readAsString());
      if (raw is! Map) return <String, String>{};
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
    } catch (_) {
      return <String, String>{};
    }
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
