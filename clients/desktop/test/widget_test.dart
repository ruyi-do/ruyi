import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ruyi_desktop/app/app.dart';
import 'package:ruyi_desktop/app/di/injection.dart';
import 'package:ruyi_desktop/features/host_connection/presentation/bloc/host_bloc.dart';
import 'package:ruyi_desktop/features/workbench/domain/entities/workbench_entities.dart';
import 'package:ruyi_desktop/features/workbench/domain/repositories/workbench_repository.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_bloc.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_event.dart';
import 'package:ruyi_desktop/features/workbench/presentation/pages/workbench_page.dart';

void main() {
  setUp(() async {
    await configureDependencies();
  });

  tearDown(() async {
    await sl.reset();
  });

  testWidgets('RuyiDesktopApp renders Clean Architecture workbench with Bloc and GetIt',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const RuyiDesktopApp(autoConnect: false));
    await tester.pump();

    expect(find.text('ruyi'), findsOneWidget);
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

    wbBloc.add(const WorkbenchEventsReceived([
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
    await tester.tap(find.text('#0 · reasoning'));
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
}

class _TestRepo implements WorkbenchRepository {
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
        defaultModel: 'deepseek/deepseek-flash',
        models: const <ModelEntity>[],
      );

  @override
  Future<List<SessionEntity>> listSessions() async => const [
        SessionEntity(
          sessionId: 'ses_demo',
          workspaceRoots: ['/tmp/ws'],
          createdAt: 1,
          updatedAt: 1,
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
  Future<List<ApprovalEntity>> listApprovals(String sessionId) async => const [];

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
        turns: 1,
        steps: 1,
        eventCount: 4,
        toolResults: 1,
        errors: 0,
        inputTokens: 100,
        outputTokens: 50,
        cacheReadTokens: 40,
        cacheHitRate: 0.4,
        totalCostUsd: 0.001,
      );

  @override
  Stream<EventEntity> subscribe(String sessionId, {int afterSeq = -1}) =>
      const Stream<EventEntity>.empty();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
