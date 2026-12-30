import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:ruyi_desktop/app/di/injection.dart';
import 'package:ruyi_desktop/core/theme/ruyi_theme.dart';
import 'package:ruyi_desktop/features/host_connection/presentation/bloc/host_bloc.dart';
import 'package:ruyi_desktop/features/workbench/data/models/workbench_dtos.dart';
import 'package:ruyi_desktop/features/workbench/domain/entities/workbench_entities.dart';
import 'package:ruyi_desktop/features/workbench/domain/repositories/workbench_repository.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_bloc.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_event.dart';
import 'package:ruyi_desktop/features/workbench/presentation/pages/workbench_page.dart';
import 'package:ruyi_desktop/features/workbench/presentation/widgets/worktree_branch_badge.dart';
import 'package:ruyi_desktop/l10n/app_localizations.dart';

class _WorktreeFakeRepo implements WorkbenchRepository {
  _WorktreeFakeRepo({List<SessionEntity>? sessions, this.worktrees = const []})
      : sessions = sessions ?? const <SessionEntity>[];

  List<SessionEntity> sessions;
  List<WorktreeStatusEntity> worktrees;
  final List<({String mode, List<String> roots, bool worktree})> createCalls =
      <({String mode, List<String> roots, bool worktree})>[];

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
      List<WorktreeStatusEntity>.from(worktrees);

  @override
  Future<WorktreeStatusEntity> getWorktreeStatus(String sessionId) async {
    for (final w in worktrees) {
      if (w.sessionId == sessionId) return w;
    }
    return const WorktreeStatusEntity();
  }

  @override
  Future<void> removeWorktree(String sessionId, {bool force = false}) async {}

  @override
  Future<({String sessionId, String mode})> createSession({
    String? sessionId,
    List<String>? workspaceRoots,
    String mode = 'real',
    bool worktree = false,
    String? worktreeBase,
  }) async {
    createCalls.add((mode: mode, roots: workspaceRoots ?? const <String>[], worktree: worktree));
    return (sessionId: sessionId ?? 'ses_wt_new', mode: mode);
  }

  @override
  Future<void> resumeSession(String sessionId) async {}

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
}

void main() {
  late Directory tmpDir;

  setUp(() async {
    tmpDir = await Directory.systemTemp.createTemp('ruyi_worktree_ui_test_');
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

  test('WorktreeStatusEntity parses host worktree payload', () {
    final entity = WorkbenchDtos.worktreeStatusFromJson(<String, dynamic>{
      'sessionId': 'ses_wt',
      'exists': true,
      'path': '/tmp/worktrees/ses_wt',
      'repoRoot': '/tmp/repo',
      'branch': 'ruyi/wt-ses_wt',
      'baseBranch': 'main',
      'dirty': true,
      'changedCount': 3,
      'ahead': 2,
      'behind': 1,
    });
    expect(entity.sessionId, 'ses_wt');
    expect(entity.exists, isTrue);
    expect(entity.branch, 'ruyi/wt-ses_wt');
    expect(entity.dirty, isTrue);
    expect(entity.changedCount, 3);
    expect(entity.ahead, 2);
    expect(entity.behind, 1);
    expect(entity.baseBranch, 'main');
  });

  testWidgets('worktree badge shows branch and dirty status in sidebar and top bar',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const wtSession = SessionEntity(
      sessionId: 'ses_wt_ui',
      workspaceRoots: ['/tmp/worktrees/ses_wt_ui'],
      createdAt: 1000,
      updatedAt: 2000,
      title: 'Worktree session',
    );
    const wt = WorktreeStatusEntity(
      sessionId: 'ses_wt_ui',
      exists: true,
      path: '/tmp/worktrees/ses_wt_ui',
      repoRoot: '/tmp/repo',
      branch: 'ruyi/wt-ses_wt_ui',
      baseBranch: 'main',
      dirty: true,
      changedCount: 2,
    );
    final repo = _WorktreeFakeRepo(sessions: const [wtSession], worktrees: const [wt]);
    final wbBloc = WorkbenchBloc(repository: repo);
    final hostBloc = sl<HostBloc>();
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<HostBloc>.value(value: hostBloc),
          BlocProvider<WorkbenchBloc>.value(value: wbBloc),
        ],
        child: const MaterialApp(home: WorkbenchPage()),
      ),
    );
    wbBloc.add(const WorkbenchHostConnected());
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(wbBloc.state.worktrees['ses_wt_ui']?.branch, 'ruyi/wt-ses_wt_ui');
    expect(find.byType(WorktreeBranchBadge), findsWidgets);
    expect(find.textContaining('ruyi/wt-ses_wt_ui'), findsWidgets);
    expect(find.textContaining('dirty'), findsWidgets);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await tester.runAsync(() async {
      await wbBloc.close();
      await hostBloc.close();
    });
  });

  testWidgets('new session dialog worktree toggle creates a worktree session',
      (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repo = _WorktreeFakeRepo();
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

    await tester.sendKeyDownEvent(LogicalKeyboardKey.meta);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.meta);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('Worktree isolation'), findsOneWidget);

    await tester.tap(find.text('Worktree isolation'));
    await tester.pump();
    await tester.tap(find.text('Create Session').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();
    expect(repo.createCalls, isNotEmpty);
    expect(repo.createCalls.last.worktree, isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await tester.runAsync(() async {
      await wbBloc.close();
      await hostBloc.close();
    });
  });
}