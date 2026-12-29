import 'dart:io';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ruyi_desktop/app/app.dart';
import 'package:ruyi_desktop/app/di/injection.dart';
import 'package:ruyi_desktop/core/theme/ruyi_theme.dart';
import 'package:ruyi_desktop/features/host_connection/presentation/bloc/host_bloc.dart';
import 'package:ruyi_desktop/features/settings/presentation/cubit/settings_cubit.dart';
import 'package:ruyi_desktop/features/workbench/domain/entities/workbench_entities.dart';
import 'package:ruyi_desktop/features/workbench/domain/repositories/workbench_repository.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_bloc.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_event.dart';
import 'package:ruyi_desktop/features/workbench/presentation/pages/workbench_page.dart';

void main() {
  late Directory tmpDir;

  setUp(() async {
    tmpDir = await Directory.systemTemp.createTemp('ruyi_widget_test_');
    await configureDependencies(
      authFilePath: '${tmpDir.path}/auth.json',
      settingsFilePath: '${tmpDir.path}/desktop_settings.json',
    );
  });

  tearDown(() async {
    await sl.reset();
    if (tmpDir.existsSync()) {
      await tmpDir.delete(recursive: true);
    }
  });

  testWidgets('RuyiDesktopApp renders Clean Architecture workbench with Bloc and GetIt',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const RuyiDesktopApp(autoConnect: false));
    await tester.pump();

    expect(find.byType(WorkbenchPage), findsOneWidget);
    expect(find.text('Select or create a session to begin'), findsOneWidget);

    expect(sl.isRegistered<WorkbenchBloc>(), true);
    const ev = EventEntity(seq: 0, time: 1, type: 'user/message', data: {'content': 'hi'});
    expect(ev.type, 'user/message');
    expect(const WorkbenchHostDisconnected(), isA<WorkbenchEvent>());

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('WorkbenchPage renders code blocks, collapsible reasoning, and inspector tabs',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final wbBloc = WorkbenchBloc(repository: _TestRepo());
    final hostBloc = sl<HostBloc>();

    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<HostBloc>.value(value: hostBloc),
          BlocProvider<WorkbenchBloc>.value(value: wbBloc),
        ],
        child: MaterialApp(
          theme: ThemeData.light(useMaterial3: true),
          home: const WorkbenchPage(),
        ),
      ),
    );

    wbBloc.add(const WorkbenchHostConnected());
    await tester.pump();
    await tester.pump();

    wbBloc.add(const WorkbenchEventsReceived('ses_demo', [
      EventEntity(
        seq: 0,
        time: 1,
        type: 'assistant/message',
        data: {
          'message': {
            'content': [
              {'type': 'reasoning', 'thinking': 'hidden trace'},
              {'type': 'text', 'text': 'Here is code:\n```dart\nvoid main() {}\n```'},
            ],
          },
        },
      ),
    ]));
    await tester.pump(const Duration(milliseconds: 50));

    // Reasoning starts collapsed; code block header 'dart' renders cleanly.
    expect(find.text('hidden trace'), findsNothing);
    expect(find.text('dart'), findsOneWidget);
    expect(find.text('void main() {}'), findsOneWidget);

    // Expanding reasoning reveals its body.
    await tester.tap(find.text('Reasoning'));
    await tester.pump();
    expect(find.text('hidden trace'), findsOneWidget);

    // Missing API key banner appears for unconfigured deepseek provider.
    expect(find.text('Configure Key'), findsOneWidget);

    // Overview tab is active by default with Environment & Background Jobs sections.
    expect(find.text('Overview'), findsOneWidget);
    expect(find.text('Environment'), findsOneWidget);
    expect(find.text('Background Jobs'), findsOneWidget);
    expect(find.text('Artifacts & Changes'), findsOneWidget);

    // Workspace-grouped sessions sidebar renders folder name 'ws'.
    expect(find.text('ws'), findsOneWidget);

    // Switch to Policy tab.
    await tester.tap(find.text('Policy').first);
    await tester.pump();
    expect(find.text('Approval Policy'), findsOneWidget);

    // Switch to Diff tab, load diff, and test Split toggle + floating diff pill.
    await tester.tap(find.text('Diff').first);
    await tester.pump();
    await tester.tap(find.text('Diff').last);
    await tester.pump();
    expect(find.text('Unified'), findsOneWidget);
    expect(find.text('Split'), findsOneWidget);
    expect(find.text('1 file changed'), findsOneWidget);
    expect(find.text('+1'), findsOneWidget);
    expect(find.text('-1'), findsOneWidget);
    await tester.tap(find.text('Split'));
    await tester.pump();
    expect(find.text('-oldLine'), findsOneWidget);
    expect(find.text('+newLine'), findsOneWidget);

    // Markdown headings, bullets, inline formatting, and live streaming card.
    wbBloc.add(const WorkbenchEventsReceived('ses_demo', [
      EventEntity(seq: 1, time: 2, type: 'turn/start', data: {'turn': 1}),
    ]));
    wbBloc.add(const WorkbenchStreamDeltasReceived(
      sessionId: 'ses_demo',
      reasoningDelta: 'streaming thought',
      textDelta: '### Plan\n- step **one** with `code`',
    ));
    await tester.pump();
    expect(find.text('Thinking…'), findsOneWidget);
    expect(find.text('streaming thought'), findsOneWidget);
    expect(find.text('Plan'), findsOneWidget);

    // Durable assistant/message clears live streaming buffer.
    wbBloc.add(const WorkbenchEventsReceived('ses_demo', [
      EventEntity(seq: 2, time: 3, type: 'turn/end', data: {'turn': 1, 'reason': 'stop'}),
    ]));
    await tester.pump();
    expect(find.text('Thinking…'), findsNothing);

    // Toggle sidebar via top header button hides and restores 'Workspaces'.
    expect(find.text('Workspaces'), findsOneWidget);
    await tester.tap(find.byTooltip('Hide Sidebar'));
    await tester.pump();
    expect(find.text('Workspaces'), findsNothing);
    await tester.tap(find.byTooltip('Show Sidebar'));
    await tester.pump();
    expect(find.text('Workspaces'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await tester.runAsync(() async {
      await wbBloc.close();
      await hostBloc.close();
    });
  });

  testWidgets('WorkbenchPage fits 980x640 min window with long model ids and pending approval without overflow',
      (tester) async {
    tester.view.physicalSize = const Size(980, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repo = _TestRepo(
      models: const [
        ModelEntity(
          id: 'openrouter/anthropic/claude-sonnet-4',
          providerId: 'openrouter',
          modelId: 'anthropic/claude-sonnet-4',
          name: 'Claude Sonnet 4',
          configured: true,
          contextLimit: 200000,
          reasoning: true,
          toolCall: true,
        ),
      ],
      approvals: const [
        ApprovalEntity(
          approvalId: 'apr_1',
          toolName: 'shell',
          action: 'shell',
          resource: 'git status',
          suggestedRule: RuleEntity(action: 'shell', resource: 'git *'),
          createdAt: 1,
        ),
      ],
    );
    final wbBloc = WorkbenchBloc(repository: repo);
    final hostBloc = sl<HostBloc>();

    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<HostBloc>.value(value: hostBloc),
          BlocProvider<WorkbenchBloc>.value(value: wbBloc),
        ],
        child: MaterialApp(
          theme: ThemeData.light(useMaterial3: true),
          home: const WorkbenchPage(),
        ),
      ),
    );

    wbBloc.add(const WorkbenchHostConnected());
    await tester.pump();
    await tester.pump();
    await tester.pump();

    // Also verify zero overflow while a turn is actively running (Stop + Send buttons).
    wbBloc.add(const WorkbenchEventsReceived('ses_demo', [
      EventEntity(seq: 0, time: 1, type: 'turn/start', data: {'turn': 1}),
    ]));
    await tester.pump(const Duration(milliseconds: 50));

    expect(tester.takeException(), isNull);
    expect(repo.resumedSessionIds, contains('ses_demo'));
    expect(find.text('Allow Once'), findsOneWidget);
    expect(find.byTooltip('Stop turn'), findsOneWidget);
    expect(find.text('8 turns 184 steps · 207 tok/s'), findsOneWidget);
    expect(find.text('48.2M tok · Cache 99%'), findsOneWidget);
    expect(find.text('39%'), findsOneWidget);
    expect(find.text('DRY-RUN'), findsWidgets);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await tester.runAsync(() async {
      await wbBloc.close();
      await hostBloc.close();
    });
  });

  testWidgets(
      'RuyiDesktopApp switches theme to Dark and language to Simplified Chinese via SettingsDialog',
      (tester) async {
    tester.view.physicalSize = const Size(980, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const RuyiDesktopApp(autoConnect: false));
    await tester.pumpAndSettle();

    // Opens Settings dialog from IconRail.
    await tester.tap(find.byTooltip('Appearance & Language'));
    await tester.pumpAndSettle();

    expect(find.text('Theme'), findsOneWidget);
    expect(find.text('Language'), findsOneWidget);

    // Switch theme to Dark and verify dark RuyiPalette is active.
    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();

    final settingsCubit = sl<SettingsCubit>();
    expect(settingsCubit.state.themeMode, ThemeMode.dark);
    final pageCtx = tester.element(find.byType(WorkbenchPage));
    expect(pageCtx.palette.bgCanvas, RuyiPalette.dark.bgCanvas);

    // Switch language to Simplified Chinese and verify dialog + workbench localize cleanly.
    await tester.tap(find.text('简体中文'));
    await tester.pumpAndSettle();

    expect(settingsCubit.state.localeCode, 'zh');
    expect(find.text('主题外观'), findsOneWidget);
    expect(find.text('界面语言'), findsOneWidget);
    expect(find.text('完成'), findsOneWidget);

    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();

    expect(find.text('选择或创建会话以开始'), findsOneWidget);
    expect(find.text('工作区'), findsOneWidget);
    expect(find.text('创建会话'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}

class _TestRepo implements WorkbenchRepository {
  _TestRepo({
    this.models = const <ModelEntity>[],
    this.approvals = const <ApprovalEntity>[],
  });

  final List<ModelEntity> models;
  final List<ApprovalEntity> approvals;
  final List<String> resumedSessionIds = <String>[];

  @override
  Future<void> resumeSession(String sessionId) async {
    resumedSessionIds.add(sessionId);
  }

  @override
  Future<({String defaultModel, List<ProviderEntity> providers})> listProviders() async => (
        defaultModel: 'deepseek/deepseek-flash',
        providers: const [
          ProviderEntity(
            id: 'deepseek',
            name: 'DeepSeek',
            baseUrl: 'https://api.deepseek.com',
            configured: false,
            authSource: 'none',
            authOptional: false,
            modelCount: 1,
          ),
        ],
      );

  @override
  Future<({String defaultModel, List<ModelEntity> models})> listModels({String? provider}) async => (
        defaultModel: models.isNotEmpty ? models.first.id : 'deepseek/deepseek-flash',
        models: models,
      );

  @override
  Future<List<SessionEntity>> listSessions() async => const [
        SessionEntity(
          sessionId: 'ses_demo',
          workspaceRoots: ['/tmp/ws'],
          createdAt: 1,
          updatedAt: 1,
          mode: 'dry-run',
          title: 'Refactor auth flow',
        ),
      ];

  @override
  Future<PolicyEntity> getPolicy(String sessionId) async => const PolicyEntity(
        policyDigest: 'dig_demo',
        preset: 'build',
        approval: 'ask',
        route: 'deepseek/deepseek-flash',
        savedRules: [],
      );

  @override
  Future<List<ApprovalEntity>> listApprovals(String sessionId) async => approvals;

  @override
  Future<List<QuestionEntity>> listQuestions(String sessionId) async => const [];

  @override
  Future<List<SnapshotEntity>> listSnapshots(String sessionId) async => const [
        SnapshotEntity(
          snapshotId: 'snap_1',
          sessionId: 'ses_demo',
          turn: 1,
          step: 1,
          phase: 'pre',
          repoOid: 'abcdef1234567',
        ),
      ];

  @override
  Future<SnapshotDiffEntity> getSnapshotDiff(
    String sessionId, {
    required String fromSnapshotId,
    String? toSnapshotId,
  }) async =>
      const SnapshotDiffEntity(
        fromSnapshotId: 'snap_1',
        toSnapshotId: 'snap_2',
        paths: ['a.dart'],
        diff: 'diff --git a/a.dart b/a.dart\n--- a/a.dart\n+++ b/a.dart\n@@ -1 +1 @@\n-oldLine\n+newLine',
        truncated: false,
      );

  @override
  Future<List<RevertEntity>> listReverts(String sessionId) async => const [];

  @override
  Future<List<JobEntity>> listJobs(String sessionId) async => const [];

  @override
  Future<MetricsEntity> getMetrics(String sessionId) async => const MetricsEntity(
        turns: 8,
        steps: 184,
        eventCount: 400,
        toolResults: 90,
        errors: 0,
        inputTokens: 48000000,
        outputTokens: 200000,
        cacheReadTokens: 47520000,
        cacheHitRate: 0.99,
        totalCostUsd: 1.23,
        contextTokens: 50000,
        llmDurationMs: 966183,
        tps: 207.0,
      );

  @override
  Stream<EventEntity> subscribe(String sessionId, {int afterSeq = -1}) =>
      const Stream<EventEntity>.empty();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
