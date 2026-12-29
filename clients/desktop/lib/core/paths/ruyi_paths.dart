import 'dart:io';

import 'package:path/path.dart' as p;

/// Single source of truth for Ruyi's unified `~/.ruyi/` directory layout
/// (overridable via `RUYI_HOME`).
class RuyiPaths {
  const RuyiPaths._();

  static String homeDir({Map<String, String>? env}) {
    final environment = env ?? Platform.environment;
    return environment['HOME'] ?? environment['USERPROFILE'] ?? '.';
  }

  static String ruyiHome({Map<String, String>? env}) {
    final environment = env ?? Platform.environment;
    final explicit = environment['RUYI_HOME']?.trim();
    if (explicit != null && explicit.isNotEmpty) return explicit;
    return p.join(homeDir(env: environment), '.ruyi');
  }

  static String authFile({Map<String, String>? env}) {
    final environment = env ?? Platform.environment;
    final explicit = environment['RUYI_AUTH_FILE']?.trim();
    if (explicit != null && explicit.isNotEmpty) return explicit;
    return p.join(ruyiHome(env: environment), 'auth.json');
  }

  static String mcpConfigFile({Map<String, String>? env}) {
    return p.join(ruyiHome(env: env), 'mcp.json');
  }

  static String globalSkillsDir({Map<String, String>? env}) {
    return p.join(ruyiHome(env: env), 'skills');
  }

  static String workspaceSkillsDir(String workspaceRoot) {
    return p.join(workspaceRoot, '.ruyi', 'skills');
  }
}
