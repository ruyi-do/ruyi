import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('lib/ contains no inline tr(context, en:, zh:) calls', () {
    final libDir = Directory('lib');
    expect(libDir.existsSync(), isTrue);
    final inlineTr = RegExp(r'\btr\s*\(');
    final violations = <String>[];
    for (final entity in libDir.listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      if (entity.path.contains('/l10n/')) continue;
      final lines = entity.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final line = lines[i];
        final trimmed = line.trimLeft();
        if (trimmed.startsWith('//')) continue;
        if (inlineTr.hasMatch(line)) {
          violations.add('${entity.path}:${i + 1}: $trimmed');
        }
      }
    }
    expect(
      violations,
      isEmpty,
      reason:
          'Use AppLocalizations ARB keys (context.l10n.<key>) instead of inline tr():\n${violations.join('\n')}',
    );
  });

  test('app_en.arb and app_zh.arb have identical key sets and placeholders', () {
    final en = jsonDecode(File('lib/l10n/app_en.arb').readAsStringSync())
        as Map<String, dynamic>;
    final zh = jsonDecode(File('lib/l10n/app_zh.arb').readAsStringSync())
        as Map<String, dynamic>;

    final enKeys = en.keys.where((k) => !k.startsWith('@')).toSet();
    final zhKeys = zh.keys.where((k) => !k.startsWith('@')).toSet();

    expect(
      zhKeys.difference(enKeys),
      isEmpty,
      reason: 'Keys present in app_zh.arb but missing from template app_en.arb',
    );
    expect(
      enKeys.difference(zhKeys),
      isEmpty,
      reason: 'Keys present in app_en.arb but missing from app_zh.arb',
    );

    final placeholderRe = RegExp(r'\{([a-zA-Z_][a-zA-Z0-9_]*)\}');
    final mismatches = <String>[];
    for (final key in enKeys) {
      final enVal = en[key] as String;
      final zhVal = zh[key] as String;
      // Skip ICU plural blocks where placeholder syntax differs per language grammar.
      if (enVal.contains(', plural,') || zhVal.contains(', plural,')) continue;
      final enPhs =
          placeholderRe.allMatches(enVal).map((m) => m.group(1)!).toSet();
      final zhPhs =
          placeholderRe.allMatches(zhVal).map((m) => m.group(1)!).toSet();
      if (!enPhs.containsAll(zhPhs) || !zhPhs.containsAll(enPhs)) {
        mismatches.add('$key: en=$enPhs vs zh=$zhPhs');
      }
    }
    expect(
      mismatches,
      isEmpty,
      reason: 'ICU placeholder mismatch between app_en.arb and app_zh.arb:\n${mismatches.join('\n')}',
    );
  });
}
