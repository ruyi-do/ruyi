import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../../core/paths/ruyi_paths.dart';

class SkillEntry {
  const SkillEntry({
    required this.name,
    required this.description,
    required this.sourceLabel,
    required this.directoryPath,
    required this.skillFilePath,
    required this.content,
  });

  final String name;
  final String description;
  final String sourceLabel;
  final String directoryPath;
  final String skillFilePath;
  final String content;
}

class McpServerEntry {
  const McpServerEntry({
    required this.name,
    this.transport = 'stdio',
    this.command = '',
    this.args = const <String>[],
    this.url = '',
    this.enabled = true,
  });

  final String name;
  final String transport;
  final String command;
  final List<String> args;
  final String url;
  final bool enabled;

  String get displayTarget {
    if (transport == 'http' || (command.isEmpty && url.isNotEmpty)) {
      return url;
    }
    if (args.isEmpty) return command;
    return '$command ${args.join(' ')}';
  }

  Map<String, dynamic> toJson() {
    final map = <String, dynamic>{};
    if (transport == 'http' || (command.isEmpty && url.isNotEmpty)) {
      map['url'] = url;
      map['transport'] = 'http';
    } else {
      map['command'] = command;
      if (args.isNotEmpty) map['args'] = args;
    }
    if (!enabled) {
      map['disabled'] = true;
    }
    return map;
  }

  static McpServerEntry fromJson(String name, Map<String, dynamic> raw) {
    final url = (raw['url'] as String?)?.trim() ?? '';
    final command = (raw['command'] as String?)?.trim() ?? '';
    final transport = ((raw['transport'] as String?)?.trim().isNotEmpty == true)
        ? (raw['transport'] as String).trim()
        : (url.isNotEmpty && command.isEmpty ? 'http' : 'stdio');
    final rawArgs = raw['args'];
    final args = rawArgs is List
        ? rawArgs.map((e) => e.toString()).toList(growable: false)
        : const <String>[];
    final disabled = raw['disabled'] == true || raw['enabled'] == false;
    return McpServerEntry(
      name: name,
      transport: transport,
      command: command,
      args: args,
      url: url,
      enabled: !disabled,
    );
  }
}

class LocalPluginsService {
  const LocalPluginsService();

  static String get homeDir => RuyiPaths.homeDir();

  static String get mcpConfigPath => RuyiPaths.mcpConfigFile();

  List<(String sourceLabel, String dirPath)> _skillRoots(String workspaceRoot) {
    final roots = <(String, String)>[];
    if (workspaceRoot.isNotEmpty) {
      roots.add(('workspace', RuyiPaths.workspaceSkillsDir(workspaceRoot)));
      roots.add(('workspace', p.join(workspaceRoot, '.agents', 'skills')));
      roots.add(('workspace', p.join(workspaceRoot, '.claude', 'skills')));
    }
    roots.add(('~/.ruyi', RuyiPaths.globalSkillsDir()));
    if (homeDir.isNotEmpty) {
      roots.add(('~/.agents', p.join(homeDir, '.agents', 'skills')));
      roots.add(('~/.claude', p.join(homeDir, '.claude', 'skills')));
      roots.add(('~/.gemini', p.join(homeDir, '.gemini', 'config', 'skills')));
    }
    return roots;
  }

  Future<List<SkillEntry>> loadSkills({String workspaceRoot = ''}) async {
    final out = <SkillEntry>[];
    final seenPaths = <String>{};

    for (final (label, rootPath) in _skillRoots(workspaceRoot)) {
      final rootDir = Directory(rootPath);
      if (!rootDir.existsSync()) continue;
      List<FileSystemEntity> entities;
      try {
        entities = rootDir.listSync(followLinks: false);
      } on FileSystemException {
        continue;
      }
      for (final entity in entities) {
        if (entity is! Directory) continue;
        final skillFile = File(p.join(entity.path, 'SKILL.md'));
        if (!skillFile.existsSync()) continue;
        final canonical = skillFile.path;
        if (!seenPaths.add(canonical)) continue;
        String content;
        try {
          content = await skillFile.readAsString();
        } on FileSystemException {
          continue;
        }
        final parsed = parseSkillFrontmatter(content);
        final fallbackName = p.basename(entity.path);
        out.add(
          SkillEntry(
            name: parsed.name.isNotEmpty ? parsed.name : fallbackName,
            description: parsed.description,
            sourceLabel: label,
            directoryPath: entity.path,
            skillFilePath: skillFile.path,
            content: content,
          ),
        );
      }
    }
    out.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return out;
  }

  static ({String name, String description}) parseSkillFrontmatter(String raw) {
    final normalized = raw.replaceAll('\r\n', '\n');
    if (!normalized.startsWith('---\n')) {
      return (name: '', description: '');
    }
    final endIdx = normalized.indexOf('\n---', 4);
    if (endIdx < 0) {
      return (name: '', description: '');
    }
    final lines = normalized.substring(4, endIdx).split('\n');
    var name = '';
    var desc = '';

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (line.isEmpty || line.startsWith(' ') || line.startsWith('\t')) {
        continue;
      }
      final colonIdx = line.indexOf(':');
      if (colonIdx <= 0) continue;
      final key = line.substring(0, colonIdx).trim();
      final rawVal = line.substring(colonIdx + 1).trim();

      if (key != 'name' && key != 'description') continue;

      String parsedValue;
      if (_isYamlBlockIndicator(rawVal)) {
        final folded = rawVal.startsWith('>');
        final blockLines = <String>[];
        var j = i + 1;
        while (j < lines.length) {
          final next = lines[j];
          if (next.trim().isEmpty) {
            blockLines.add('');
            j++;
            continue;
          }
          if (next.startsWith(' ') || next.startsWith('\t')) {
            blockLines.add(next.trim());
            j++;
            continue;
          }
          break;
        }
        i = j - 1;
        while (blockLines.isNotEmpty && blockLines.last.isEmpty) {
          blockLines.removeLast();
        }
        if (folded) {
          final paragraphs = <String>[];
          final current = <String>[];
          for (final b in blockLines) {
            if (b.isEmpty) {
              if (current.isNotEmpty) {
                paragraphs.add(current.join(' '));
                current.clear();
              }
            } else {
              current.add(b);
            }
          }
          if (current.isNotEmpty) paragraphs.add(current.join(' '));
          parsedValue = paragraphs.join('\n\n');
        } else {
          parsedValue = blockLines.join('\n');
        }
      } else {
        parsedValue = _stripYamlQuotes(rawVal);
      }

      if (key == 'name') {
        name = parsedValue;
      } else {
        desc = parsedValue;
      }
    }
    return (name: name, description: desc);
  }

  static bool _isYamlBlockIndicator(String value) {
    return RegExp(r'^[>|][+-]?$').hasMatch(value);
  }

  static String _stripYamlQuotes(String value) {
    if (value.length >= 2) {
      if (value.startsWith('"') && value.endsWith('"')) {
        return value
            .substring(1, value.length - 1)
            .replaceAll(r'\"', '"')
            .replaceAll(r'\\', '\\')
            .trim();
      }
      if (value.startsWith("'") && value.endsWith("'")) {
        return value
            .substring(1, value.length - 1)
            .replaceAll("''", "'")
            .trim();
      }
    }
    return value;
  }

  Future<SkillEntry> createSkill({
    required String name,
    required String description,
    required String targetRootDir,
    required String sourceLabel,
  }) async {
    final slug = name
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9_-]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    final safeName = slug.isEmpty ? 'new-skill' : slug;
    final dir = Directory(p.join(targetRootDir, safeName));
    if (!dir.existsSync()) {
      await dir.create(recursive: true);
    }
    final file = File(p.join(dir.path, 'SKILL.md'));
    final body = '''---
name: $safeName
description: ${description.trim().isEmpty ? 'Describe when to use this skill.' : description.trim()}
---

# $safeName

Write instructions for the agent here.
''';
    await file.writeAsString(body);
    return SkillEntry(
      name: safeName,
      description: description.trim(),
      sourceLabel: sourceLabel,
      directoryPath: dir.path,
      skillFilePath: file.path,
      content: body,
    );
  }

  Future<List<McpServerEntry>> loadMcpServers({String? configPath}) async {
    final file = File(configPath ?? mcpConfigPath);
    if (!file.existsSync()) return const <McpServerEntry>[];
    try {
      final raw = await file.readAsString();
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return const <McpServerEntry>[];
      final servers = decoded['mcpServers'];
      if (servers is! Map<String, dynamic>) return const <McpServerEntry>[];
      final out = <McpServerEntry>[];
      for (final entry in servers.entries) {
        if (entry.value is Map<String, dynamic>) {
          out.add(
            McpServerEntry.fromJson(
              entry.key,
              entry.value as Map<String, dynamic>,
            ),
          );
        }
      }
      out.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      return out;
    } on Object {
      return const <McpServerEntry>[];
    }
  }

  Future<void> saveMcpServers(
    List<McpServerEntry> servers, {
    String? configPath,
  }) async {
    final file = File(configPath ?? mcpConfigPath);
    if (!file.parent.existsSync()) {
      await file.parent.create(recursive: true);
    }
    final map = <String, dynamic>{};
    for (final s in servers) {
      final name = s.name.trim();
      if (name.isEmpty) continue;
      map[name] = s.toJson();
    }
    const encoder = JsonEncoder.withIndent('  ');
    await file.writeAsString('${encoder.convert({'mcpServers': map})}\n');
  }
}
