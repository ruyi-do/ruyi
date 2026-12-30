import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Normalizes a route template (both OpenAPI `{id}` and Dart `${...}` forms)
/// to a comparable shape.
String _shape(String path) =>
    path.replaceAll(RegExp(r'\{[^}]+\}'), '{param}').replaceAll(RegExp(r'\$\{[^}]*\}'), '{param}');

/// Extracts the GET/POST/... path templates the desktop client actually calls
/// from `lib/**/*.dart` (requestJson/requestText/subscribeSse literals).
List<String> _desktopCallShapes() {
  final callRE = RegExp(
      r"request(?:Json|Text)\(\s*'(GET|POST|PUT|DELETE|PATCH)'\s*,\s*'([^']*)'");
  final sseRE = RegExp(r"subscribeSse\(\s*'([^']*)'");
  final out = <String>{};
  for (final entity in Directory('lib').listSync(recursive: true)) {
    if (entity is! File || !entity.path.endsWith('.dart')) continue;
    final src = entity.readAsStringSync();
    for (final m in callRE.allMatches(src)) {
      out.add('${m.group(1)} ${_callPathShape(m.group(2)!)}');
    }
    for (final m in sseRE.allMatches(src)) {
      out.add('GET ${_callPathShape(m.group(1)!)}');
    }
  }
  return out.toList()..sort();
}

String _callPathShape(String raw) {
  var path = raw.split('?').first;
  path = path.replaceAll(RegExp(r'\$\{[^}]*\}'), '{param}');
  path = path.replaceAll(RegExp(r'\$[A-Za-z_][A-Za-z0-9_]*'), '');
  return path;
}

void main() {
  group('host-go /openapi.json desktop contract', () {
    late Map<String, dynamic> spec;
    late Map<String, Set<String>> documented;

    setUpAll(() {
      final file = File('test/fixtures/openapi.json');
      expect(file.existsSync(), isTrue,
          reason: 'golden fixture missing: ${file.path}');
      spec = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      documented = <String, Set<String>>{};
      (spec['paths'] as Map<String, dynamic>).forEach((path, raw) {
        documented[path] =
            (raw as Map<String, dynamic>).keys.map((m) => m.toUpperCase()).toSet();
      });
    });

    test('is OpenAPI 3.1 with host title and VERSION-synced host version', () {
      expect(spec['openapi'], '3.1.0');
      final info = spec['info'] as Map<String, dynamic>;
      expect(info['title'], 'Ruyi Go Host API');
      final version = File('../../VERSION').readAsStringSync().trim();
      expect(info['version'], version);
    });

    test('documents every path/method the desktop client calls', () {
      final calls = _desktopCallShapes();
      expect(calls, isNotEmpty);
      final byShape = <String, String>{};
      for (final path in documented.keys) {
        byShape[_shape(path)] = path;
      }
      final missing = <String>[];
      for (final call in calls) {
        final space = call.indexOf(' ');
        final method = call.substring(0, space);
        final shape = call.substring(space + 1);
        final documentedPath = byShape[shape];
        if (documentedPath == null) {
          missing.add('$call (no path template in /openapi.json)');
        } else if (!documented[documentedPath]!.contains(method)) {
          missing.add(
              '$call (spec methods for $documentedPath: ${documented[documentedPath]})');
        }
      }
      expect(missing, isEmpty,
          reason: 'desktop client calls missing from /openapi.json: $missing');
    });

    test('documents a complete host route surface (>= 60 operations)', () {
      var ops = 0;
      for (final methods in documented.values) {
        ops += methods.length;
      }
      expect(ops, greaterThanOrEqualTo(60));
    });
  });
}