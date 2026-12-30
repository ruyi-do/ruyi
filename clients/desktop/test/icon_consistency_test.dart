import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('desktop lib uses HugeIcons exclusively with no Material or Cupertino icons', () {
    final libDir = Directory('lib');
    expect(libDir.existsSync(), isTrue);

    final violations = <String>[];
    final legacyIconRe = RegExp(r'\b(?:Icons|CupertinoIcons)\.[a-zA-Z0-9_]+|\bIcon\(');

    for (final entity in libDir.listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final lines = entity.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final line = lines[i];
        if (line.trimLeft().startsWith('//')) continue;
        final match = legacyIconRe.firstMatch(line);
        if (match != null) {
          violations.add('${entity.path}:${i + 1}: ${match.group(0)}');
        }
      }
    }

    expect(
      violations,
      isEmpty,
      reason: 'Replace legacy icons with RuyiIcons:\n${violations.join('\n')}',
    );
  });

  test('desktop lib references HugeIcons only through core/theme/ruyi_icons.dart', () {
    final libDir = Directory('lib');
    expect(libDir.existsSync(), isTrue);

    final violations = <String>[];
    final hugeIconRe = RegExp(r'\bHugeIcons\.[a-zA-Z0-9_]+');

    for (final entity in libDir.listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      if (entity.path.endsWith('core/theme/ruyi_icons.dart')) continue;
      final lines = entity.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final line = lines[i];
        if (line.trimLeft().startsWith('//')) continue;
        final match = hugeIconRe.firstMatch(line);
        if (match != null) {
          violations.add('${entity.path}:${i + 1}: ${match.group(0)}');
        }
      }
    }

    expect(
      violations,
      isEmpty,
      reason: 'Use RuyiIcons.* from core/theme/ruyi_icons.dart instead of HugeIcons.*:\n${violations.join('\n')}',
    );
  });

  test('ruyi_icons.dart is exported by ruyi_theme.dart and avoids duplicate icon aliases', () {
    final iconsFile = File('lib/core/theme/ruyi_icons.dart');
    final themeFile = File('lib/core/theme/ruyi_theme.dart');
    expect(iconsFile.existsSync(), isTrue);
    expect(themeFile.readAsStringSync(), contains("export 'ruyi_icons.dart';"));

    final targets = <String, String>{};
    final defRe = RegExp(r'static const (\w+) = (HugeIcons\.[a-zA-Z0-9_]+);');
    final duplicates = <String>[];
    for (final line in iconsFile.readAsLinesSync()) {
      final m = defRe.firstMatch(line);
      if (m == null) continue;
      final name = m.group(1)!;
      final target = m.group(2)!;
      if (targets.containsKey(target)) {
        duplicates.add('$name duplicates ${targets[target]} ($target)');
      } else {
        targets[target] = name;
      }
    }
    expect(
      duplicates,
      isEmpty,
      reason: 'Remove duplicate HugeIcons targets in ruyi_icons.dart:\n${duplicates.join('\n')}',
    );
  });
}
