import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ruyi_desktop/core/platform/macos_bridge.dart';
import 'package:ruyi_desktop/core/theme/ruyi_theme.dart';
import 'package:ruyi_desktop/features/auth/data/datasources/auth_local_datasource.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('feature layer contains no raw Color(0x...) literals', () {
    final featuresDir = Directory('lib/features');
    expect(featuresDir.existsSync(), isTrue);
    final rawColor = RegExp(r'Color\(0x[0-9A-Fa-f]{6,8}\)');
    final violations = <String>[];
    for (final entity in featuresDir.listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final lines = entity.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        if (rawColor.hasMatch(lines[i])) {
          violations.add('${entity.path}:${i + 1}: ${lines[i].trim()}');
        }
      }
    }
    expect(
      violations,
      isEmpty,
      reason: 'Use RuyiPalette / theme tokens instead of raw Color(0x...) in lib/features:\n${violations.join('\n')}',
    );
  });

  test('desktop lib does not import forbidden local database packages', () {
    final libDir = Directory('lib');
    final forbidden = RegExp(r"""import\s+['"]package:(sqflite|drift|isar|hive)/""");
    final violations = <String>[];
    for (final entity in libDir.listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final content = entity.readAsStringSync();
      if (forbidden.hasMatch(content)) {
        violations.add(entity.path);
      }
    }
    expect(violations, isEmpty, reason: 'Stateless desktop invariant A1 violated: $violations');
  });

  test('raw fontSize and Menlo usage in feature layer must not grow', () {
    // Ratchet: existing debt is grandfathered; migrate toward RuyiTextStyles
    // and monospace tokens instead of adding new raw values.
    const maxRawFontSizes = 1;
    const maxRawMenlo = 0;
    var fontSizeCount = 0;
    var menloCount = 0;
    final featuresDir = Directory('lib/features');
    for (final entity in featuresDir.listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      for (final line in entity.readAsLinesSync()) {
        if (line.contains('fontSize:')) fontSizeCount++;
        if (line.contains("fontFamily: 'Menlo'")) menloCount++;
      }
    }
    expect(
      fontSizeCount,
      lessThanOrEqualTo(maxRawFontSizes),
      reason: 'Raw fontSize debt grew ($fontSizeCount > $maxRawFontSizes); use RuyiTextStyles tokens.',
    );
    expect(
      menloCount,
      lessThanOrEqualTo(maxRawMenlo),
      reason: 'Raw Menlo usage grew ($menloCount > $maxRawMenlo); use the monospace token.',
    );
  });

  test('feature layer contains no raw numeric BorderRadius.circular literals', () {
    final featuresDir = Directory('lib/features');
    expect(featuresDir.existsSync(), isTrue);
    final rawRadius = RegExp(r'BorderRadius\.circular\(\s*\d');
    final violations = <String>[];
    for (final entity in featuresDir.listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final lines = entity.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        if (rawRadius.hasMatch(lines[i])) {
          violations.add('${entity.path}:${i + 1}: ${lines[i].trim()}');
        }
      }
    }
    expect(
      violations,
      isEmpty,
      reason: 'Use RuyiRadius tokens instead of raw BorderRadius.circular(N):\n${violations.join('\n')}',
    );
  });

  test('light and dark themes expose non-null RuyiPalette tokens', () {
    final light = buildRuyiLightTheme();
    final dark = buildRuyiDarkTheme();
    expect(light.extension<RuyiPalette>(), isNotNull);
    expect(dark.extension<RuyiPalette>(), isNotNull);
    expect(
      light.extension<RuyiPalette>()!.bgCanvas,
      isNot(equals(dark.extension<RuyiPalette>()!.bgCanvas)),
    );
  });

  test('AuthLocalDataSource mirrors to macOS Keychain when enabled', () async {
    const channel = MethodChannel('run.oldbird.ruyi/native');
    final store = <String, String>{};
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      final args = Map<String, dynamic>.from((call.arguments as Map?) ?? const {});
      final key = '${args['service']}:${args['account']}';
      switch (call.method) {
        case 'keychainSet':
          store[key] = '${args['value']}';
          return true;
        case 'keychainGet':
          return store[key];
        case 'keychainDelete':
          store.remove(key);
          return true;
        default:
          return null;
      }
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    final tmpDir = Directory.systemTemp.createTempSync('ruyi_auth_kc_test_');
    addTearDown(() => tmpDir.deleteSync(recursive: true));
    final authFile = File('${tmpDir.path}/auth.json');
    final ds = AuthLocalDataSource(authFilePath: authFile.path, useKeychain: true);

    await ds.saveEntries(const {'openai': 'sk-test-123'});
    expect(store.containsKey('run.oldbird.ruyi.auth:auth_entries_v1'), isTrue);
    expect(authFile.existsSync(), isTrue);

    // Delete file to prove Keychain read-first works.
    authFile.deleteSync();
    final loaded = await ds.loadEntries();
    expect(loaded, equals({'openai': 'sk-test-123'}));

    // Delete entry removes Keychain item.
    await ds.saveEntries(const {});
    expect(await MacosBridge.keychainGet(account: 'auth_entries_v1'), isNull);
  });
}
