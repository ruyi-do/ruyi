import 'dart:io';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:ruyi_desktop/app/di/injection.dart';
import 'package:ruyi_desktop/core/theme/ruyi_theme.dart';
import 'package:ruyi_desktop/features/host_connection/presentation/bloc/host_bloc.dart';
import 'package:ruyi_desktop/features/workbench/domain/entities/workbench_entities.dart';
import 'package:ruyi_desktop/features/workbench/domain/repositories/workbench_repository.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/session_view_state.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_bloc.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_state.dart';
import 'package:ruyi_desktop/features/workbench/presentation/widgets/session_overview_panel.dart';
import 'package:ruyi_desktop/l10n/app_localizations.dart';

import 'support/fake_workbench_repo.dart';

class _TestWorkbenchBloc extends WorkbenchBloc {
  _TestWorkbenchBloc(WorkbenchRepository repository) : super(repository: repository);

  void push(WorkbenchState state) => emit(state);
}

Future<({_TestWorkbenchBloc wb, HostBloc host})> _pump(
  WidgetTester tester, {
  Locale locale = const Locale('en'),
  WorkbenchState state = const WorkbenchState(),
}) async {
  tester.view.physicalSize = const Size(900, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final repo = FakeWorkbenchRepo();
  sl.unregister<WorkbenchRepository>();
  sl.registerSingleton<WorkbenchRepository>(repo);
  final wb = _TestWorkbenchBloc(repo);
  final host = sl<HostBloc>();

  await tester.pumpWidget(
    MultiBlocProvider(
      providers: [
        BlocProvider<HostBloc>.value(value: host),
        BlocProvider<WorkbenchBloc>.value(value: wb),
      ],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: locale,
        theme: buildRuyiLightTheme(),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 300,
              child: SessionOverviewContent(onSelectTab: (_) {}),
            ),
          ),
        ),
      ),
    ),
  );
  wb.push(state);
  await tester.pump();
  await tester.pump();
  return (wb: wb, host: host);
}

Future<void> _dispose(
  WidgetTester tester,
  ({_TestWorkbenchBloc wb, HostBloc host}) h,
) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  await tester.runAsync(() async {
    await h.wb.close();
    await h.host.close();
  });
}

void main() {
  late Directory tmpDir;

  setUp(() async {
    tmpDir = await Directory.systemTemp.createTemp('ruyi_overview_test_');
    await configureDependencies(
      authFilePath: '${tmpDir.path}/auth.json',
      settingsFilePath: '${tmpDir.path}/desktop_settings.json',
    );
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  tearDown(() async {
    await sl.reset();
    if (tmpDir.existsSync()) await tmpDir.delete(recursive: true);
  });

  testWidgets('short skill names are not matched inside ordinary tool names',
      (tester) async {
    const skill = SkillEntity(name: 'ea', description: 'Enterprise architecture');
    const falsePositive = TimelineCard(
      seq: 1,
      kind: TimelineCardKind.tool,
      title: 'read_file',
      body: 'search create area near read_file',
    );
    final h = await _pump(
      tester,
      state: const WorkbenchState(
        skills: [skill],
        session: SessionViewState(cards: [falsePositive]),
      ),
    );
    expect(find.text('ea'), findsNothing);

    h.wb.push(
      const WorkbenchState(
        skills: [skill],
        session: SessionViewState(
          cards: [
            TimelineCard(
              seq: 2,
              kind: TimelineCardKind.tool,
              title: 'read_file',
              body: '{"path":"skills/ea/SKILL.md"}',
            ),
          ],
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(h.wb.state.session.cards.first.body, '{"path":"skills/ea/SKILL.md"}');
    expect(find.text('ea'), findsOneWidget);

    h.wb.push(
      const WorkbenchState(
        skills: [skill],
        session: SessionViewState(
          cards: [
            TimelineCard(
              seq: 3,
              kind: TimelineCardKind.tool,
              title: 'read_file',
              body: '{"path":"notskills/ea/notes.md","other":"myea/SKILL.md"}',
            ),
          ],
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('ea'), findsNothing);

    h.wb.push(
      const WorkbenchState(
        skills: [skill],
        session: SessionViewState(
          cards: [
            TimelineCard(
              seq: 4,
              kind: TimelineCardKind.tool,
              title: 'skill',
              body: '{"name":"ea"}',
            ),
          ],
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('ea'), findsOneWidget);
    await _dispose(tester, h);
  });

  testWidgets('turn activity renders only real turns with a three-color legend',
      (tester) async {
    final h = await _pump(
      tester,
      state: const WorkbenchState(
        session: SessionViewState(
          trustByTurn: {
            1: TurnTrustStats(
              turnIndex: 1,
              inputTokens: 120,
              outputTokens: 40,
              cacheReadTokens: 80,
            ),
          },
        ),
      ),
    );
    expect(find.byKey(const ValueKey('turn_activity_bar_0')), findsOneWidget);
    expect(find.byKey(const ValueKey('turn_activity_bar_1')), findsNothing);
    expect(find.text('Cache read'), findsOneWidget);
    expect(find.text('New input'), findsOneWidget);
    expect(find.text('Output'), findsOneWidget);
    expect(find.text('Turn activity'), findsOneWidget);
    await _dispose(tester, h);
  });

  testWidgets('empty background jobs section is omitted', (tester) async {
    final h = await _pump(tester);
    expect(find.text('Background jobs'), findsNothing);
    expect(find.text('No background jobs'), findsNothing);
    await _dispose(tester, h);
  });

  testWidgets('turn tooltip is localized in Chinese', (tester) async {
    final h = await _pump(
      tester,
      locale: const Locale('zh'),
      state: const WorkbenchState(
        session: SessionViewState(
          trustByTurn: {
            1: TurnTrustStats(
              turnIndex: 1,
              inputTokens: 120,
              outputTokens: 40,
              cacheReadTokens: 80,
              effectCount: 2,
            ),
          },
        ),
      ),
    );
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Tooltip &&
            (widget.message ?? '').contains('第 1 轮') &&
            (widget.message ?? '').contains('2 项副作用'),
      ),
      findsOneWidget,
    );
    await _dispose(tester, h);
  });

  testWidgets('environment row is collapsed by default and expands to full details',
      (tester) async {
    const session = SessionEntity(
      sessionId: 'ses_env',
      workspaceRoots: <String>['/tmp/ruyi-demo'],
      createdAt: 1,
      updatedAt: 2,
      title: 'Environment',
    );
    final h = await _pump(
      tester,
      state: const WorkbenchState(
        activeSessionId: 'ses_env',
        sessions: <SessionEntity>[session],
        gitStatus: GitStatusEntity(
          isRepo: true,
          branch: 'main',
          dirty: true,
          changedCount: 1,
        ),
        session: SessionViewState(activeModel: 'deepseek/deepseek-chat'),
      ),
    );
    expect(find.byKey(const ValueKey('inspector_environment_row')), findsOneWidget);
    expect(find.text('ruyi-demo · main · 1'), findsOneWidget);
    expect(find.text('/tmp/ruyi-demo'), findsNothing);
    expect(find.text('deepseek-chat'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('inspector_environment_row')));
    await tester.pump();
    expect(find.text('/tmp/ruyi-demo'), findsOneWidget);
    expect(find.text('deepseek-chat'), findsOneWidget);
    final reveal = find.byKey(const ValueKey('inspector_environment_reveal'));
    expect(reveal, findsOneWidget);
    expect(tester.getSize(reveal), const Size(28, 28));
    await _dispose(tester, h);
  });

  testWidgets('context row uses usage wording and cumulative total',
      (tester) async {
    final h = await _pump(
      tester,
      state: const WorkbenchState(
        session: SessionViewState(
          metrics: MetricsEntity(
            turns: 1,
            steps: 2,
            eventCount: 4,
            toolResults: 1,
            errors: 0,
            inputTokens: 2100,
            outputTokens: 300,
            cacheReadTokens: 1200,
            cacheHitRate: 0.5,
            totalCostUsd: 0,
            contextTokens: 2400,
          ),
        ),
      ),
    );
    expect(find.text('Context usage'), findsOneWidget);
    expect(find.byKey(const ValueKey('inspector_context_row')), findsOneWidget);
    expect(find.textContaining('total 2.4K'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('inspector_context_row')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('context_breakdown_dialog')),
      findsOneWidget,
    );
    expect(find.text('Context Breakdown'), findsOneWidget);
    expect(find.text('2.4K / 128.0K tokens'), findsOneWidget);
    expect(find.text('Cache read'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    await _dispose(tester, h);
  });
}
