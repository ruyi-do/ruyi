import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ruyi_desktop/core/network/ruyi_api_client.dart';
import 'package:ruyi_desktop/core/theme/ruyi_theme.dart';
import 'package:ruyi_desktop/features/settings/presentation/widgets/schedules_settings_pane.dart';
import 'package:ruyi_desktop/l10n/app_localizations.dart';

class _FakeSchedulesClient extends RuyiApiClient {
  _FakeSchedulesClient() : super(baseUrl: 'http://localhost');

  final List<String> calls = <String>[];
  final List<ScheduleConfigEntry> entries = <ScheduleConfigEntry>[
    const ScheduleConfigEntry(
      id: 'sch_1',
      name: 'Weekday summary',
      prompt: 'Summarize open work',
      workspaceRoot: '/tmp/project',
      cron: '0 9 * * 1-5',
      enabled: true,
      createdAt: 1700000000000,
      nextRunAt: 1900000000000,
    ),
  ];

  Map<String, dynamic> _view(ScheduleConfigEntry entry) => entry.toJson();

  @override
  Future<Map<String, dynamic>> requestJson(
    String method,
    String path, {
    Object? body,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    calls.add('$method $path');
    if (method == 'GET' && path == '/schedules') {
      return <String, dynamic>{
        'schedules': entries.map(_view).toList(growable: false),
      };
    }
    if (method == 'POST' && path == '/schedules') {
      final payload = body! as Map<String, dynamic>;
      final created = ScheduleConfigEntry(
        id: 'sch_2',
        name: payload['name'] as String? ?? '',
        prompt: payload['prompt'] as String,
        workspaceRoot: payload['workspaceRoot'] as String? ?? '',
        cron: payload['cron'] as String,
        enabled: payload['enabled'] == true,
        createdAt: 1700000001000,
      );
      entries.add(created);
      return _view(created);
    }
    if (method == 'PATCH' && path == '/schedules/sch_1') {
      final payload = body! as Map<String, dynamic>;
      final index = entries.indexWhere((entry) => entry.id == 'sch_1');
      final updated = entries[index].copyWith(
        enabled: payload['enabled'] as bool? ?? entries[index].enabled,
      );
      entries[index] = updated;
      return _view(updated);
    }
    if (method == 'PUT' && path == '/schedules/sch_1') {
      final payload = body! as Map<String, dynamic>;
      final index = entries.indexWhere((entry) => entry.id == 'sch_1');
      final updated = ScheduleConfigEntry(
        id: 'sch_1',
        name: payload['name'] as String? ?? '',
        prompt: payload['prompt'] as String,
        workspaceRoot: payload['workspaceRoot'] as String? ?? '',
        cron: payload['cron'] as String,
        enabled: payload['enabled'] == true,
        createdAt: entries[index].createdAt,
      );
      entries[index] = updated;
      return _view(updated);
    }
    if (method == 'POST' && path == '/schedules/sch_1/run-now') {
      final index = entries.indexWhere((entry) => entry.id == 'sch_1');
      final updated = entries[index].copyWith(lastRunAt: 1800000000000);
      entries[index] = updated;
      return <String, dynamic>{
        'ok': true,
        'sessionId': 'ses_schedule_1',
        'schedule': _view(updated),
      };
    }
    if (method == 'DELETE' && path == '/schedules/sch_1') {
      entries.removeWhere((entry) => entry.id == 'sch_1');
      return <String, dynamic>{};
    }
    throw StateError('unexpected request $method $path');
  }
}

void main() {
  test('ScheduleConfigEntry parses view fields and request payload', () {
    final entry = ScheduleConfigEntry.fromJson(const <String, dynamic>{
      'id': 'sch_1',
      'name': 'Morning',
      'prompt': 'Summarize',
      'workspaceRoot': '/tmp/project',
      'cron': '0 9 * * *',
      'enabled': true,
      'createdAt': 1700000000000,
      'lastRunAt': null,
      'nextRunAt': 1900000000000,
    });
    expect(entry.id, 'sch_1');
    expect(entry.nextRunAt, 1900000000000);
    expect(entry.lastRunAt, isNull);
    expect(entry.toRequestJson(), <String, dynamic>{
      'name': 'Morning',
      'prompt': 'Summarize',
      'workspaceRoot': '/tmp/project',
      'cron': '0 9 * * *',
      'enabled': true,
    });
  });

  testWidgets('SchedulesSettingsPane renders disconnected state', (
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
        home: const Scaffold(body: SchedulesSettingsPane()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Host API is not connected'), findsOneWidget);
    expect(find.textContaining('~/.ruyi/schedules.json'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('SchedulesSettingsPane creates, toggles, runs and deletes', (
    tester,
  ) async {
    final client = _FakeSchedulesClient();
    addTearDown(client.close);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildRuyiLightTheme(),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SchedulesSettingsPane(
            client: client,
            defaultWorkspaceRoot: '/tmp/default',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Weekday summary'), findsOneWidget);
    expect(find.text('0 9 * * 1-5'), findsOneWidget);
    expect(find.text('/tmp/project'), findsOneWidget);

    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    expect(client.calls, contains('PATCH /schedules/sch_1'));
    expect(client.entries.first.enabled, isFalse);

    await tester.tap(find.byTooltip('Run now'));
    await tester.pumpAndSettle();
    expect(client.calls, contains('POST /schedules/sch_1/run-now'));
    expect(find.text('Weekday summary'), findsOneWidget);

    await tester.tap(find.text('Add schedule'));
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    expect(fields, findsNWidgets(4));
    await tester.enterText(fields.at(0), 'Nightly cleanup');
    await tester.enterText(fields.at(3), 'Clean up stale branches');
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    expect(client.calls, contains('POST /schedules'));
    expect(find.text('Nightly cleanup'), findsOneWidget);

    await tester.tap(find.byTooltip('Delete schedule').first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(client.calls, contains('DELETE /schedules/sch_1'));
    expect(tester.takeException(), isNull);
  });
}
