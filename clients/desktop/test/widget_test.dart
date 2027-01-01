import 'dart:io';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ruyi_desktop/app/app.dart';
import 'package:ruyi_desktop/app/di/injection.dart';
import 'package:ruyi_desktop/core/theme/ruyi_theme.dart';
import 'package:ruyi_desktop/features/host_connection/presentation/bloc/host_bloc.dart';
import 'package:ruyi_desktop/features/auth/domain/repositories/auth_repository.dart';
import 'package:ruyi_desktop/features/auth/presentation/cubit/auth_cubit.dart';
import 'package:ruyi_desktop/features/auth/presentation/widgets/provider_auth_dialog.dart';
import 'package:ruyi_desktop/features/settings/presentation/cubit/settings_cubit.dart';
import 'package:ruyi_desktop/features/workbench/domain/entities/workbench_entities.dart';
import 'package:ruyi_desktop/features/workbench/domain/repositories/workbench_repository.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_bloc.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_event.dart';
import 'package:ruyi_desktop/features/workbench/presentation/pages/workbench_page.dart';
import 'package:ruyi_desktop/features/workbench/presentation/widgets/sessions_sidebar.dart';
import 'package:ruyi_desktop/features/workbench/presentation/widgets/top_toolbar.dart';
import 'package:ruyi_desktop/l10n/app_localizations.dart';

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

    // Right sidebar is collapsed by default; single inspector toggle opens Overview.
    expect(find.byKey(const ValueKey('show_session_panel_btn')), findsNothing);
    expect(find.byKey(const ValueKey('toggle_inspector_btn')), findsOneWidget);
    expect(find.byTooltip('Overview'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('toggle_inspector_btn')));
    await tester.pumpAndSettle();

    // Popover shows Review / Files / Terminal / Browser and hides the empty
    // Background Jobs section, with NO Plugins entry.
    expect(find.byKey(const ValueKey('overview_entry_diff')), findsOneWidget);
    expect(find.byKey(const ValueKey('overview_entry_files')), findsOneWidget);
    expect(find.byKey(const ValueKey('overview_entry_terminal')), findsOneWidget);
    expect(find.byKey(const ValueKey('overview_entry_browser')), findsOneWidget);
    expect(find.text('Background Jobs'), findsNothing);
    expect(find.text('Plugins'), findsNothing);

    // Clicking Review opens Diff in the right sidebar, then verify Unified/Split.
    await tester.tap(find.byKey(const ValueKey('overview_entry_diff')));
    await tester.pumpAndSettle();
    expect(find.text('Unified'), findsOneWidget);
    expect(find.text('Split'), findsOneWidget);
    expect(find.text('1 file changed'), findsOneWidget);
    expect(find.text('+1'), findsOneWidget);
    expect(find.text('-1'), findsOneWidget);
    expect(find.text('41'), findsOneWidget);
    expect(find.text('71'), findsOneWidget);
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
    await tester.pump(const Duration(milliseconds: 50));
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
    expect(find.text('207 tok/s'), findsOneWidget);
    expect(find.text('Total 48.2M tok · Cache 99%'), findsOneWidget);
    expect(find.text('Context 39%'), findsOneWidget);
    expect(find.text('Dry-run'), findsWidgets);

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
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();

    expect(find.text('Language'), findsOneWidget);
    expect(find.text('Theme'), findsNothing);

    await tester.tap(find.text('Appearance'));
    await tester.pumpAndSettle();
    expect(find.text('Theme'), findsOneWidget);

    // Switch theme to Dark and verify dark RuyiPalette is active.
    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();

    final settingsCubit = sl<SettingsCubit>();
    expect(settingsCubit.state.themeMode, ThemeMode.dark);
    final pageCtx = tester.element(find.byType(WorkbenchPage));
    expect(pageCtx.palette.bgCanvas, RuyiPalette.dark.bgCanvas);

    await tester.tap(find.text('General'));
    await tester.pumpAndSettle();

    // Switch language to Simplified Chinese and verify dialog + workbench localize cleanly.
    await tester.tap(find.text('简体中文'));
    await tester.pumpAndSettle();

    expect(settingsCubit.state.localeCode, 'zh');
    expect(find.text('界面语言'), findsOneWidget);
    expect(find.text('主题外观'), findsNothing);
    expect(find.text('设置'), findsOneWidget);

    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();

    expect(find.text('选择或创建会话以开始'), findsOneWidget);
    expect(find.text('工作区'), findsOneWidget);
    expect(find.text('创建会话'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets(
      'TopToolbar fits collapsed sidebar with navigation history at 1047x875',
      (tester) async {
    tester.view.physicalSize = const Size(1047, 875);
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
          theme: buildRuyiLightTheme(),
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: TopToolbar(
              sidebarOpen: false,
              canGoBack: true,
              canGoForward: false,
              onToggleSidebar: () {},
              onGoBack: () {},
              onGoForward: () {},
              onOpenAuth: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 260));

    expect(tester.takeException(), isNull);
    expect(find.byTooltip('显示侧边栏'), findsOneWidget);
    expect(find.byTooltip('上一个会话'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await tester.runAsync(() async {
      await wbBloc.close();
      await hostBloc.close();
    });
  });

  testWidgets(
      'ProviderAuthDialog renders DeepSeek & Magpie cards, updates live count, shows error, and preserves legacy keys',
      (tester) async {
    tester.view.physicalSize = const Size(980, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final authRepo = _TestAuthRepo({
      'deepseek': 'sk-ds-init',
      'legacy_provider': 'sk-keep-me',
    });
    final authCubit = AuthCubit(repository: authRepo)..load();
    Map<String, String>? syncedDraft;
    var callCount = 0;

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        theme: buildRuyiLightTheme(),
        home: Scaffold(
          body: BlocProvider<AuthCubit>.value(
            value: authCubit,
            child: ProviderAuthDialog(
              providers: const [
                ProviderEntity(
                  id: 'deepseek',
                  name: 'DeepSeek',
                  baseUrl: 'https://api.deepseek.com',
                  configured: true,
                  authSource: 'auth-file',
                  authOptional: false,
                  modelCount: 3,
                ),
                ProviderEntity(
                  id: 'magpie',
                  name: 'Magpie',
                  baseUrl: 'http://127.0.0.1:3425/v1',
                  configured: true,
                  authSource: 'optional',
                  authOptional: true,
                  modelCount: 0,
                ),
              ],
              onSaved: () {},
              onSyncMagpie: (draft) async {
                syncedDraft = draft;
                callCount++;
                if (callCount == 1) {
                  return (count: 0, error: 'HTTP 401 unauthorized');
                }
                return (count: 5, error: null);
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('DeepSeek Official'), findsOneWidget);
    expect(find.text('Magpie Local Gateway'), findsOneWidget);
    expect(find.text('0 models'), findsOneWidget);

    // First sync surfaces the real error message instead of a generic notice.
    await tester.ensureVisible(find.text('Sync Models'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sync Models'));
    await tester.pumpAndSettle();
    expect(find.text('HTTP 401 unauthorized'), findsOneWidget);

    // Enter a draft Magpie key and sync again — draft is passed and badge updates live.
    await tester.ensureVisible(find.byType(TextField).last);
    await tester.enterText(find.byType(TextField).last, 'sk-magpie-new');
    await tester.pump();
    await tester.ensureVisible(find.text('Sync Models'));
    await tester.tap(find.text('Sync Models'));
    await tester.pumpAndSettle();
    expect(syncedDraft?['magpie'], 'sk-magpie-new');
    expect(find.text('Synced 5 models'), findsOneWidget);
    expect(find.text('5 models'), findsOneWidget);

    // Save preserves unrelated legacy auth.json entries.
    await tester.tap(find.text('Save & Reload'));
    await tester.pumpAndSettle();
    expect(authRepo.savedEntries, {
      'deepseek': 'sk-ds-init',
      'magpie': 'sk-magpie-new',
      'legacy_provider': 'sk-keep-me',
    });

    await authCubit.close();
  });

  testWidgets('Command palette keyboard flow toggles audit and resize handle exposes semantics',
      (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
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
        child: const MaterialApp(home: WorkbenchPage()),
      ),
    );
    wbBloc.add(const WorkbenchHostConnected());
    await tester.pump();
    await tester.pump();

    final semantics = tester.ensureSemantics();
    expect(find.bySemanticsLabel(RegExp('Resize sidebar')), findsWidgets);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.meta);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.meta);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byType(Dialog), findsOneWidget);

    await tester.enterText(find.byType(TextField).last, 'audit');
    await tester.pump();
    expect(find.textContaining('audit trail'), findsWidgets);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(wbBloc.state.showAuditCards, isTrue);

    final before = tester.getSize(find.byType(SessionsSidebar)).width;
    await tester.pumpAndSettle();
    await tester.timedDrag(
      find.byTooltip('Resize sidebar'),
      const Offset(60, 0),
      const Duration(milliseconds: 200),
    );
    await tester.pumpAndSettle();
    final after = tester.getSize(find.byType(SessionsSidebar)).width;
    expect(after, greaterThan(before));
    semantics.dispose();

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await tester.runAsync(() async {
      await wbBloc.close();
      await hostBloc.close();
    });
  });

  testWidgets('New session dialog supports Replay mode and creates session with that mode',
      (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repo = _TestRepo();
    final wbBloc = WorkbenchBloc(repository: repo);
    final hostBloc = sl<HostBloc>();
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<HostBloc>(create: (_) => hostBloc),
          BlocProvider<WorkbenchBloc>(create: (_) => wbBloc),
        ],
        child: const MaterialApp(home: WorkbenchPage()),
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
    expect(find.text('New session'), findsOneWidget);
    await tester.tap(find.text('More options'));
    await tester.pump();
    expect(find.text('Execution mode'), findsOneWidget);

    await tester.tap(find.text('Replay'));
    await tester.pump();
    await tester.tap(find.text('Create Session').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();
    expect(repo.createCalls, isNotEmpty);
    expect(repo.createCalls.last.mode, 'replay');
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

}

class _TestAuthRepo implements AuthRepository {
  _TestAuthRepo(this.initial);

  final Map<String, String> initial;
  Map<String, String>? savedEntries;

  @override
  Future<Map<String, String>> loadEntries() async => Map<String, String>.from(initial);

  @override
  Future<void> saveAndReload(Map<String, String> entries) async {
    savedEntries = Map<String, String>.from(entries);
  }
}

class _TestRepo implements WorkbenchRepository {
  _TestRepo({
    this.models = const <ModelEntity>[],
    this.approvals = const <ApprovalEntity>[],
  });

  final List<ModelEntity> models;
  final List<ApprovalEntity> approvals;
  final List<String> resumedSessionIds = <String>[];
  final List<({String mode, List<String> roots})> createCalls =
      <({String mode, List<String> roots})>[];

  @override
  Future<void> resumeSession(String sessionId) async {
    resumedSessionIds.add(sessionId);
  }

  @override
  Future<({String sessionId, String mode})> createSession({
    String? sessionId,
    List<String>? workspaceRoots,
    String mode = 'real',
    bool worktree = false,
    String? worktreeBase,
  }) async {
    createCalls.add((mode: mode, roots: workspaceRoots ?? const <String>[]));
    return (sessionId: sessionId ?? 'ses_new', mode: mode);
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
  Stream<List<SessionSummaryEntity>> subscribeSummaries() =>
      const Stream<List<SessionSummaryEntity>>.empty();

  @override
  Future<List<WorkspaceFileEntity>> listWorkspaceFiles({
    String? root,
    String? query,
    int limit = 40,
  }) async =>
      const [];

  @override
  Future<GitStatusEntity> getWorkspaceGitStatus({String? root}) async =>
      const GitStatusEntity();

  @override
  Future<({bool runtimeAttached, List<McpServerStatusEntity> servers})>
      listMcpServers() async =>
          (runtimeAttached: false, servers: const <McpServerStatusEntity>[]);

  @override
  Future<SnapshotDiffEntity> getSnapshotDiff(
    String sessionId, {
    String? fromSnapshotId,
    String? toSnapshotId,
    String? scope,
  }) async =>
      const SnapshotDiffEntity(
        fromSnapshotId: 'snap_1',
        toSnapshotId: 'snap_2',
        paths: ['a.dart'],
        diff: 'diff --git a/a.dart b/a.dart\n--- a/a.dart\n+++ b/a.dart\n@@ -41 +71 @@\n-oldLine\n+newLine',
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
