import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:ruyi_desktop/app/di/injection.dart';
import 'package:ruyi_desktop/core/theme/ruyi_theme.dart';
import 'package:ruyi_desktop/features/host_connection/presentation/bloc/host_bloc.dart';
import 'package:ruyi_desktop/features/workbench/domain/entities/workbench_entities.dart';
import 'package:ruyi_desktop/features/workbench/domain/repositories/workbench_repository.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_bloc.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_event.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/inspector_tab.dart';
import 'package:ruyi_desktop/features/workbench/presentation/pages/workbench_page.dart';
import 'package:ruyi_desktop/l10n/app_localizations.dart';

Future<void> _settle() async {
  for (var i = 0; i < 12; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

class _GitFakeRepo implements WorkbenchRepository {
  _GitFakeRepo({
    required this.sessions,
    List<WorktreeStatusEntity> worktrees = const [],
    this.workspaceFiles = const <WorkspaceFileEntity>[],
  })
      : _worktrees = List<WorktreeStatusEntity>.from(worktrees);

  final List<SessionEntity> sessions;
  List<WorktreeStatusEntity> _worktrees;
  final List<WorkspaceFileEntity> workspaceFiles;
  final List<({String? root, String? query, int limit})> listFilesCalls = [];
  final List<({String sessionId, String message, List<String>? paths})> commitCalls = [];
  final List<({String sessionId, String? message})> mergeCalls = [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<({String defaultModel, List<ProviderEntity> providers})> listProviders() async =>
      (defaultModel: 'deepseek/deepseek-chat', providers: const <ProviderEntity>[]);

  @override
  Future<({String defaultModel, List<ModelEntity> models})> listModels({String? provider}) async =>
      (defaultModel: 'deepseek/deepseek-chat', models: const <ModelEntity>[]);

  @override
  Future<List<SessionEntity>> listSessions() async => List<SessionEntity>.from(sessions);

  @override
  Future<List<WorktreeStatusEntity>> listWorktrees() async =>
      List<WorktreeStatusEntity>.from(_worktrees);

  @override
  Future<WorktreeStatusEntity> getWorktreeStatus(String sessionId) async {
    for (final w in _worktrees) {
      if (w.sessionId == sessionId) return w;
    }
    return const WorktreeStatusEntity();
  }

  @override
  Future<PolicyEntity> getPolicy(String sessionId) async => const PolicyEntity(
        policyDigest: 'd',
        preset: 'build',
        approval: 'ask',
        route: '',
        savedRules: <RuleEntity>[],
      );

  @override
  Future<List<ApprovalEntity>> listApprovals(String sessionId) async => const <ApprovalEntity>[];

  @override
  Future<List<QuestionEntity>> listQuestions(String sessionId) async => const <QuestionEntity>[];

  @override
  Future<List<SnapshotEntity>> listSnapshots(String sessionId) async => const <SnapshotEntity>[];

  @override
  Future<List<RevertEntity>> listReverts(String sessionId) async => const <RevertEntity>[];

  @override
  Future<List<JobEntity>> listJobs(String sessionId) async => const <JobEntity>[];

  @override
  Future<MetricsEntity> getMetrics(String sessionId) async => const MetricsEntity(
        turns: 0,
        steps: 0,
        eventCount: 0,
        toolResults: 0,
        errors: 0,
        inputTokens: 0,
        outputTokens: 0,
        cacheReadTokens: 0,
        cacheHitRate: 0,
        totalCostUsd: 0,
      );

  @override
  Stream<EventEntity> subscribe(String sessionId, {int afterSeq = -1}) =>
      const Stream<EventEntity>.empty();

  @override
  Stream<List<SessionSummaryEntity>> subscribeSummaries() =>
      const Stream<List<SessionSummaryEntity>>.empty();

  @override
  Future<Map<String, dynamic>> checkHealth() async => <String, dynamic>{'ok': true};

  @override
  Future<GitStatusEntity> getWorkspaceGitStatus({String? root}) async => const GitStatusEntity();

  @override
  Future<List<SkillEntity>> listSkills({String? root}) async => const <SkillEntity>[];

  @override
  Future<List<WorkspaceFileEntity>> listWorkspaceFiles({
    String? root,
    String? query,
    int limit = 40,
  }) async {
    listFilesCalls.add((root: root, query: query, limit: limit));
    if (query == null || query.isEmpty) return List<WorkspaceFileEntity>.from(workspaceFiles);
    return workspaceFiles
        .where((f) => f.path.toLowerCase().contains(query.toLowerCase()))
        .toList(growable: false);
  }

  @override
  Future<({String commit, String branch})> commitWorkspace(
    String sessionId, {
    required String message,
    List<String>? paths,
  }) async {
    commitCalls.add((sessionId: sessionId, message: message, paths: paths));
    _worktrees = _worktrees
        .map((w) => WorktreeStatusEntity(
              sessionId: w.sessionId,
              exists: w.exists,
              path: w.path,
              repoRoot: w.repoRoot,
              branch: w.branch,
              baseBranch: w.baseBranch,
              dirty: false,
              changedCount: 0,
              ahead: w.ahead,
              behind: w.behind,
            ))
        .toList(growable: false);
    return (commit: 'abc1234', branch: 'ruyi/wt-ses_git');
  }

  @override
  Future<({String commit, String baseBranch})> mergeWorktree(
    String sessionId, {
    String? message,
  }) async {
    mergeCalls.add((sessionId: sessionId, message: message));
    _worktrees = _worktrees
        .map((w) => WorktreeStatusEntity(
              sessionId: w.sessionId,
              exists: w.exists,
              path: w.path,
              repoRoot: w.repoRoot,
              branch: w.branch,
              baseBranch: w.baseBranch,
              dirty: w.dirty,
              changedCount: w.changedCount,
              ahead: 0,
              behind: w.behind + 1,
            ))
        .toList(growable: false);
    return (commit: 'def5678', baseBranch: 'main');
  }
}

void main() {
  late Directory tmpDir;

  setUp(() async {
    tmpDir = await Directory.systemTemp.createTemp('ruyi_git_handoff_test_');
    await configureDependencies(
      authFilePath: '${tmpDir.path}/auth.json',
      settingsFilePath: '${tmpDir.path}/desktop_settings.json',
    );
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  tearDown(() async {
    await sl.reset();
    if (tmpDir.existsSync()) {
      await tmpDir.delete(recursive: true);
    }
  });

  const session = SessionEntity(
    sessionId: 'ses_git',
    workspaceRoots: ['/tmp/worktrees/ses_git'],
    createdAt: 1000,
    updatedAt: 2000,
    title: 'Git handoff session',
  );
  const worktree = WorktreeStatusEntity(
    sessionId: 'ses_git',
    exists: true,
    path: '/tmp/worktrees/ses_git',
    repoRoot: '/tmp/repo',
    branch: 'ruyi/wt-ses_git',
    baseBranch: 'main',
    dirty: true,
    changedCount: 1,
    ahead: 2,
    behind: 0,
  );

  test('bloc forwards commit and merge requests and refreshes worktrees', () async {
    final repo = _GitFakeRepo(sessions: const [session], worktrees: const [worktree]);
    final bloc = WorkbenchBloc(repository: repo);
    bloc.add(const WorkbenchHostConnected());
    await _settle();
    expect(bloc.state.activeSessionId, 'ses_git');
    final nonceBefore = bloc.state.gitRefreshNonce;

    bloc.add(const WorkbenchCommitWorkspaceRequested(message: 'feat: handoff'));
    await _settle();
    expect(repo.commitCalls, hasLength(1));
    expect(repo.commitCalls.first.sessionId, 'ses_git');
    expect(repo.commitCalls.first.message, 'feat: handoff');
    expect(bloc.state.gitRefreshNonce, nonceBefore + 1);

    bloc.add(const WorkbenchWorktreeMergeRequested(message: 'merge it'));
    await _settle();
    expect(repo.mergeCalls, hasLength(1));
    expect(repo.mergeCalls.first.message, 'merge it');
    expect(bloc.state.worktrees['ses_git']?.ahead, 0);
    await bloc.close();
  });

  testWidgets('review panel commit and merge buttons invoke the bloc', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final repo = _GitFakeRepo(sessions: const [session], worktrees: const [worktree]);
    final wbBloc = WorkbenchBloc(repository: repo);
    final hostBloc = sl<HostBloc>();
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<HostBloc>.value(value: hostBloc),
          BlocProvider<WorkbenchBloc>.value(value: wbBloc),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          theme: buildRuyiLightTheme(),
          home: const WorkbenchPage(),
        ),
      ),
    );
    wbBloc.add(const WorkbenchHostConnected());
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    wbBloc.add(const WorkbenchInspectorTabSelected(InspectorTabKind.review));
    await tester.pumpAndSettle();
    wbBloc.add(const WorkbenchDiffScopeChanged(scope: 'worktree'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('Commit changes'), findsOneWidget);
    await tester.tap(find.text('Commit changes'));
    await tester.pumpAndSettle();
    expect(find.text('Commit workspace changes'), findsOneWidget);
    final field = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField));
    await tester.enterText(field, 'fix: review follow-up');
    await tester.tap(find.text('Commit'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(repo.commitCalls, hasLength(1));
    expect(repo.commitCalls.first.message, 'fix: review follow-up');

    expect(find.text('Merge into main'), findsOneWidget);
    await tester.tap(find.text('Merge into main'));
    await tester.pumpAndSettle();
    expect(find.text('Merge worktree back?'), findsOneWidget);
    await tester.tap(find.text('Merge').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(repo.mergeCalls, hasLength(1));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await tester.runAsync(() async {
      await wbBloc.close();
      await hostBloc.close();
    });
  });

  testWidgets('files tab lists workspace files and adds previewed file to chat', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final libDir = Directory('${tmpDir.path}/lib')..createSync(recursive: true);
    File('${libDir.path}/main.dart').writeAsStringSync('void main() {}\n');
    final session = SessionEntity(
      sessionId: 'ses_files',
      workspaceRoots: [tmpDir.path],
      createdAt: 1000,
      updatedAt: 2000,
      title: 'Files session',
    );
    final repo = _GitFakeRepo(
      sessions: [session],
      workspaceFiles: const [WorkspaceFileEntity(path: 'lib/main.dart', name: 'main.dart')],
    );
    await sl.unregister<WorkbenchRepository>();
    sl.registerSingleton<WorkbenchRepository>(repo);
    final wbBloc = WorkbenchBloc(repository: repo);
    final hostBloc = sl<HostBloc>();
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<HostBloc>.value(value: hostBloc),
          BlocProvider<WorkbenchBloc>.value(value: wbBloc),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          theme: buildRuyiLightTheme(),
          home: const WorkbenchPage(),
        ),
      ),
    );
    wbBloc.add(const WorkbenchHostConnected());
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    wbBloc.add(const WorkbenchInspectorTabSelected(InspectorTabKind.files));
    await tester.pumpAndSettle();

    expect(find.text('Files'), findsOneWidget);
    expect(find.text('lib'), findsOneWidget);
    expect(find.text('main.dart'), findsOneWidget);
    expect(repo.listFilesCalls, isNotEmpty);
    expect(repo.listFilesCalls.last.root, tmpDir.path);

    final hover = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await hover.addPointer(location: Offset.zero);
    addTearDown(hover.removePointer);
    await hover.moveTo(tester.getCenter(find.text('main.dart')));
    await tester.pump();
    await tester.tap(find.text('@'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(wbBloc.state.drafts['ses_files'] ?? '', contains('@lib/main.dart'));

    await tester.tap(find.text('main.dart'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Add to chat'), findsOneWidget);
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await tester.pump();
    await tester.tap(find.text('Add to chat'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(wbBloc.state.drafts['ses_files'] ?? '', contains('@lib/main.dart'));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await tester.runAsync(() async {
      await wbBloc.close();
      await hostBloc.close();
    });
  });
}
