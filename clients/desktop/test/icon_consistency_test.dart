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
      reason: 'Replace legacy icons with HugeIcons:\n${violations.join('\n')}',
    );
  });
}
