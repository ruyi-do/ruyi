import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ruyi_desktop/core/network/ruyi_api_client.dart';
import 'package:ruyi_desktop/core/theme/ruyi_theme.dart';
import 'package:ruyi_desktop/features/settings/presentation/widgets/extensions_settings_pane.dart';
import 'package:ruyi_desktop/features/settings/presentation/widgets/hooks_settings_pane.dart';
import 'package:ruyi_desktop/l10n/app_localizations.dart';

class _FakeExtensionsClient extends RuyiApiClient {
  _FakeExtensionsClient({this.includeSkill = false})
      : super(baseUrl: 'http://localhost');

  final List<String> calls = <String>[];
  final bool includeSkill;
  bool enabled = true;
  bool skillEnabled = true;
  bool deleted = false;
  bool failSubagents = false;

  @override
  Future<Map<String, dynamic>> requestJson(
    String method,
    String path, {
    Object? body,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    calls.add('$method $path');
    if (method == 'GET' && path == '/extensions') {
      return <String, dynamic>{
        'extensions': deleted
            ? <Map<String, dynamic>>[]
            : <Map<String, dynamic>>[
                <String, dynamic>{
                  'id': 'lint-on-write',
                  'name': 'Lint on write',
                  'version': '1.2.0',
                  'description': 'Runs gofmt',
                  'kind': 'hook',
                  'enabled': enabled,
                  'capabilities': <String>['fs.write'],
                  'event': 'postTool',
                  'tools': <String>['write'],
                  'command': 'gofmt -w .',
                },
                if (includeSkill)
                  <String, dynamic>{
                    'id': 'notes-skill',
                    'name': 'Release notes',
                    'version': '0.2.0',
                    'description': 'Writes release notes',
                    'kind': 'skill',
                    'enabled': skillEnabled,
                    'capabilities': <String>['fs.read'],
                    'skillPath': 'release-notes',
                  },
              ],
        'runtimeEnabled': true,
        'runtimeNotice': 'hook and skill runtimes are enabled',
      };
    }
    if (method == 'POST' && path == '/extensions/lint-on-write/enabled') {
      enabled = (body as Map<String, dynamic>)['enabled'] == true;
      return <String, dynamic>{
        'ok': true,
        'extension': <String, dynamic>{
          'id': 'lint-on-write',
          'name': 'Lint on write',
          'version': '1.2.0',
          'kind': 'hook',
          'enabled': enabled,
          'event': 'postTool',
          'tools': <String>['write'],
          'command': 'gofmt -w .',
        },
      };
    }
    if (method == 'POST' && path == '/extensions/notes-skill/enabled') {
      skillEnabled = (body as Map<String, dynamic>)['enabled'] == true;
      return <String, dynamic>{
        'ok': true,
        'extension': <String, dynamic>{
          'id': 'notes-skill',
          'name': 'Release notes',
          'version': '0.2.0',
          'kind': 'skill',
          'enabled': skillEnabled,
          'skillPath': 'release-notes',
        },
      };
    }
    if (method == 'DELETE' && path == '/extensions/lint-on-write') {
      deleted = true;
      return <String, dynamic>{'ok': true};
    }
    if (method == 'GET' && path == '/subagents') {
      if (failSubagents) {
        throw StateError('subagent manifests unavailable');
      }
      return <String, dynamic>{
        'subagents': <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 'reviewer',
            'name': 'README reviewer',
            'description': 'Checks repository conventions.',
            'model': 'mock/m1',
            'maxSteps': 6,
            'readonly': true,
            'systemPrompt': 'Review the requested files carefully.',
            'allowedTools': <String>['read'],
          },
        ],
        'runtimeEnabled': true,
        'runtimeStatus': 'parallel-runtime',
        'runtimeNotice': 'subagent manifests run through subagent.parallel',
      };
    }
    throw StateError('unexpected request $method $path');
  }
}

void main() {
  test('extension and hooks settings expose the same supported tools', () {
    expect(kExtensionHookTools, orderedEquals(kHookToolNames));
    expect(kExtensionHookEvents, orderedEquals(kHookEventNames));
  });

  test('ExtensionConfigEntry round-trips hook and skill fields', () {
    final hook = ExtensionConfigEntry.fromJson(const <String, dynamic>{
      'id': 'lint-on-write',
      'name': 'Lint on write',
      'version': '1.2.0',
      'description': 'Runs gofmt',
      'kind': 'hook',
      'enabled': false,
      'limits': <String, dynamic>{'maxSteps': 4, 'maxJobs': 1},
      'event': 'postTool',
      'tools': ['write', 'edit'],
      'command': 'gofmt -w .',
    });
    expect(hook.id, 'lint-on-write');
    expect(hook.kind, 'hook');
    expect(hook.enabled, isFalse);
    expect(hook.maxSteps, 4);
    expect(hook.maxJobs, 1);
    expect(hook.toJson(), <String, dynamic>{
      'id': 'lint-on-write',
      'name': 'Lint on write',
      'version': '1.2.0',
      'description': 'Runs gofmt',
      'kind': 'hook',
      'enabled': false,
      'limits': <String, dynamic>{'maxSteps': 4, 'maxJobs': 1},
      'event': 'postTool',
      'tools': ['write', 'edit'],
      'command': 'gofmt -w .',
    });

    final skill = ExtensionConfigEntry.fromJson(const <String, dynamic>{
      'id': 'release-notes',
      'name': 'Release notes',
      'kind': 'skill',
      'skillPath': 'release-notes-skill',
    });
    expect(skill.version, '0.1.0');
    expect(skill.enabled, isTrue);
    expect(skill.toJson()['skillPath'], 'release-notes-skill');
  });

  test('SubagentManifestEntry parses runtime fields with safe defaults', () {
    final entry = SubagentManifestEntry.fromJson(const <String, dynamic>{
      'id': 'reviewer',
      'name': 'Reviewer',
      'readonly': true,
      'maxSteps': 6,
      'allowedTools': <String>['read', 'list_dir'],
    });
    expect(entry.id, 'reviewer');
    expect(entry.name, 'Reviewer');
    expect(entry.readonly, isTrue);
    expect(entry.maxSteps, 6);
    expect(entry.allowedTools, orderedEquals(<String>['read', 'list_dir']));
    expect(entry.model, isEmpty);

    final fallback = SubagentManifestEntry.fromJson(const <String, dynamic>{});
    expect(fallback.id, isEmpty);
    expect(fallback.readonly, isFalse);
    expect(fallback.maxSteps, 0);
    expect(fallback.allowedTools, isEmpty);
  });

  testWidgets('ExtensionsSettingsPane renders disconnected state', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildRuyiLightTheme(),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(body: ExtensionsSettingsPane()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Host API is not connected'), findsOneWidget);
    expect(find.textContaining('~/.ruyi/extensions'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ExtensionsSettingsPane lists, toggles and deletes manifests', (
    tester,
  ) async {
    final client = _FakeExtensionsClient();
    addTearDown(client.close);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildRuyiLightTheme(),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: ExtensionsSettingsPane(client: client)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Lint on write'), findsOneWidget);
    expect(find.text('hook'), findsOneWidget);
    expect(find.text('fs.write'), findsOneWidget);
    expect(find.text('hook and skill runtimes are enabled'), findsOneWidget);
    expect(find.text('Subagent manifests'), findsOneWidget);
    expect(find.text('README reviewer'), findsOneWidget);
    expect(find.text('reviewer · mock/m1'), findsOneWidget);
    expect(find.text('read-only'), findsOneWidget);
    expect(find.text('≤ 6 steps'), findsOneWidget);
    expect(find.text('read'), findsOneWidget);
    expect(
      find.text('subagent manifests run through subagent.parallel'),
      findsOneWidget,
    );

    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    expect(client.calls, contains('POST /extensions/lint-on-write/enabled'));
    expect(client.enabled, isFalse);

    await tester.tap(find.byTooltip('Delete extension'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(client.calls, contains('DELETE /extensions/lint-on-write'));
    expect(find.text('No extension manifests'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'ExtensionsSettingsPane keeps extensions visible when subagents fail',
    (tester) async {
      final client = _FakeExtensionsClient()..failSubagents = true;
      addTearDown(client.close);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildRuyiLightTheme(),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: ExtensionsSettingsPane(client: client)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Lint on write'), findsOneWidget);
      expect(find.text('Could not load subagent manifests'), findsOneWidget);
      expect(
        find.textContaining('subagent manifests unavailable'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ExtensionsSettingsPane filters by kind and batch toggles editable entries',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final client = _FakeExtensionsClient(includeSkill: true)
        ..skillEnabled = false;
      addTearDown(client.close);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildRuyiLightTheme(),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: ExtensionsSettingsPane(client: client)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Lint on write'), findsOneWidget);
      expect(find.text('Release notes'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('ext-kind-filter-hook')));
      await tester.pumpAndSettle();
      expect(find.text('Lint on write'), findsOneWidget);
      expect(find.text('Release notes'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('ext-disable-all')));
      await tester.pumpAndSettle();
      expect(client.enabled, isFalse);
      expect(client.skillEnabled, isFalse);
      expect(
        client.calls
            .where((c) => c == 'POST /extensions/lint-on-write/enabled')
            .length,
        1,
      );
      expect(find.text('disabled'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('ext-kind-filter-all')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('ext-enable-all')));
      await tester.pumpAndSettle();
      expect(client.enabled, isTrue);
      expect(client.skillEnabled, isTrue);
      expect(
        client.calls
            .where((c) => c == 'POST /extensions/notes-skill/enabled')
            .length,
        1,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
