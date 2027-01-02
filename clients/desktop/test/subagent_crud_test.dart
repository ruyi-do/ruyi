import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ruyi_desktop/core/network/ruyi_api_client.dart';
import 'package:ruyi_desktop/core/theme/ruyi_theme.dart';
import 'package:ruyi_desktop/features/settings/presentation/widgets/extensions_settings_pane.dart';
import 'package:ruyi_desktop/l10n/app_localizations.dart';

class _FakeSubagentClient extends RuyiApiClient {
  _FakeSubagentClient() : super(baseUrl: 'http://localhost');

  final List<String> calls = <String>[];
  final List<Object?> bodies = <Object?>[];
  String? failPutMessage;

  final Map<String, Map<String, dynamic>> subagents =
      <String, Map<String, dynamic>>{
        'user-agent': <String, dynamic>{
          'id': 'user-agent',
          'name': 'User Agent',
          'description': 'User defined agent',
          'model': 'mock/m1',
          'maxSteps': 8,
          'readonly': true,
          'systemPrompt': 'You are a helpful reviewer.',
          'allowedTools': <String>['read'],
          'editable': true,
        },
        'ws-agent': <String, dynamic>{
          'id': 'ws-agent',
          'name': 'Workspace Agent',
          'systemPrompt': 'Workspace prompt',
          'readonly': false,
          'editable': false,
        },
      };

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
        'extensions': <Map<String, dynamic>>[],
        'runtimeEnabled': true,
      };
    }
    if (method == 'GET' && path == '/subagents') {
      return <String, dynamic>{
        'subagents': subagents.values.toList(growable: false),
        'runtimeEnabled': true,
        'runtimeStatus': 'parallel-runtime',
        'runtimeNotice': 'subagent manifests run through subagent.parallel',
      };
    }
    if (method == 'PUT' && path.startsWith('/subagents/')) {
      bodies.add(body);
      if (failPutMessage != null) {
        throw RuyiApiException(
          400,
          path,
          '{"error":{"code":"INVALID_SUBAGENT_SPEC","message":"$failPutMessage"}}',
        );
      }
      final map = Map<String, dynamic>.from(body! as Map);
      final id = map['id'] as String;
      map['editable'] = true;
      subagents[id] = map;
      return <String, dynamic>{'ok': true, 'subagent': map};
    }
    if (method == 'DELETE' && path.startsWith('/subagents/')) {
      final id = path.substring('/subagents/'.length);
      if (!subagents.containsKey(id)) {
        throw const RuyiApiException(
          404,
          '/subagents/x',
          '{"error":{"code":"NOT_FOUND"}}',
        );
      }
      subagents.remove(id);
      return <String, dynamic>{'ok': true};
    }
    throw StateError('unexpected request $method $path');
  }
}

Future<void> _pumpPane(WidgetTester tester, _FakeSubagentClient client) async {
  tester.view.physicalSize = const Size(1280, 1600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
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
}

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  test('SubagentManifestEntry parses editable flag with false default', () {
    final editable = SubagentManifestEntry.fromJson(const <String, dynamic>{
      'id': 'a',
      'name': 'A',
      'editable': true,
    });
    expect(editable.editable, isTrue);
    final fallback = SubagentManifestEntry.fromJson(const <String, dynamic>{
      'id': 'b',
    });
    expect(fallback.editable, isFalse);
    expect(fallback.toJson()['id'], 'b');
  });

  testWidgets('renders editable vs workspace read-only subagents', (
    tester,
  ) async {
    final client = _FakeSubagentClient();
    addTearDown(client.close);
    await _pumpPane(tester, client);

    expect(find.text('User Agent'), findsOneWidget);
    expect(find.text('Workspace Agent'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('subagent-edit-user-agent')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('subagent-delete-user-agent')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('subagent-edit-ws-agent')), findsNothing);
    expect(
      find.byKey(const ValueKey('subagent-delete-ws-agent')),
      findsNothing,
    );
    expect(find.text('Workspace manifest (read-only)'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('creates a new user subagent via PUT and refreshes list', (
    tester,
  ) async {
    final client = _FakeSubagentClient();
    addTearDown(client.close);
    await _pumpPane(tester, client);

    await _tapVisible(
      tester,
      find.byKey(const ValueKey('subagent-create-button')),
    );
    await tester.enterText(
      find.byKey(const ValueKey('subagent-field-id')),
      'test-runner',
    );
    await tester.enterText(
      find.byKey(const ValueKey('subagent-field-name')),
      'Test Runner',
    );
    await tester.enterText(
      find.byKey(const ValueKey('subagent-field-maxSteps')),
      '10',
    );
    await tester.enterText(
      find.byKey(const ValueKey('subagent-field-systemPrompt')),
      'Run the tests and report failures.',
    );
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('subagent-editor-save')),
    );

    expect(client.calls, contains('PUT /subagents/test-runner'));
    final body = client.bodies.last! as Map<String, dynamic>;
    expect(body['id'], 'test-runner');
    expect(body['name'], 'Test Runner');
    expect(body['maxSteps'], 10);
    expect(body['systemPrompt'], 'Run the tests and report failures.');
    expect(find.text('Test Runner'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('edits an existing user subagent with read-only id', (
    tester,
  ) async {
    final client = _FakeSubagentClient();
    addTearDown(client.close);
    await _pumpPane(tester, client);

    await _tapVisible(
      tester,
      find.byKey(const ValueKey('subagent-edit-user-agent')),
    );
    final idField = tester.widget<TextField>(
      find.byKey(const ValueKey('subagent-field-id')),
    );
    expect(idField.enabled, isFalse);

    await tester.enterText(
      find.byKey(const ValueKey('subagent-field-name')),
      'User Agent Renamed',
    );
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('subagent-editor-save')),
    );

    expect(client.calls, contains('PUT /subagents/user-agent'));
    expect(find.text('User Agent Renamed'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('deletes an editable subagent after confirmation', (
    tester,
  ) async {
    final client = _FakeSubagentClient();
    addTearDown(client.close);
    await _pumpPane(tester, client);

    await _tapVisible(
      tester,
      find.byKey(const ValueKey('subagent-delete-user-agent')),
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();

    expect(client.calls, contains('DELETE /subagents/user-agent'));
    expect(find.text('User Agent'), findsNothing);
    expect(find.text('Workspace Agent'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('invalid form does not submit and backend error is shown', (
    tester,
  ) async {
    final client = _FakeSubagentClient();
    addTearDown(client.close);
    await _pumpPane(tester, client);

    await _tapVisible(
      tester,
      find.byKey(const ValueKey('subagent-create-button')),
    );
    // Empty id/name/prompt -> no request.
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('subagent-editor-save')),
    );
    expect(client.calls.where((c) => c.startsWith('PUT /subagents')), isEmpty);
    expect(find.byKey(const ValueKey('subagent-form-error')), findsOneWidget);

    // Fill valid id/name but maxSteps above hard max -> still no request.
    await tester.enterText(
      find.byKey(const ValueKey('subagent-field-id')),
      'limit-check',
    );
    await tester.enterText(
      find.byKey(const ValueKey('subagent-field-name')),
      'Limit Check',
    );
    await tester.enterText(
      find.byKey(const ValueKey('subagent-field-systemPrompt')),
      'Prompt body',
    );
    await tester.enterText(
      find.byKey(const ValueKey('subagent-field-maxSteps')),
      '65',
    );
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('subagent-editor-save')),
    );
    expect(client.calls.where((c) => c.startsWith('PUT /subagents')), isEmpty);

    // Valid form with simulated backend rejection -> error message in dialog.
    await tester.enterText(
      find.byKey(const ValueKey('subagent-field-maxSteps')),
      '4',
    );
    client.failPutMessage =
        'readonly subagent cannot allow mutating tool write';
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('subagent-editor-save')),
    );
    expect(client.calls, contains('PUT /subagents/limit-check'));
    expect(
      find.text('readonly subagent cannot allow mutating tool write'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}
