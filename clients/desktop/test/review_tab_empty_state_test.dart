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
import 'package:ruyi_desktop/features/workbench/presentation/bloc/inspector_tab.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/session_view_state.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_bloc.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_state.dart';
import 'package:ruyi_desktop/features/workbench/presentation/widgets/inspector_shell.dart';
import 'package:ruyi_desktop/l10n/app_localizations.dart';

import 'support/fake_workbench_repo.dart';

class _TestWorkbenchBloc extends WorkbenchBloc {
  _TestWorkbenchBloc(WorkbenchRepository repository) : super(repository: repository);

  void push(WorkbenchState state) => emit(state);
}

class _ReviewRepo extends FakeWorkbenchRepo {
  _ReviewRepo({super.sessions});

  @override
  Future<SnapshotDiffEntity> getSnapshotDiff(
    String sessionId, {
    String? fromSnapshotId,
    String? toSnapshotId,
    String? scope,
  }) async =>
      const SnapshotDiffEntity(
        fromSnapshotId: 'snap_a',
        toSnapshotId: 'snap_b',
        paths: [],
        diff: '',
        truncated: false,
      );
}

const _session = SessionEntity(
  sessionId: 'ses_review_empty',
  workspaceRoots: ['/tmp/review_ws'],
  createdAt: 1000,
  updatedAt: 2000,
  title: 'Review empty state',
);

const _sampleDiff = SnapshotDiffEntity(
  fromSnapshotId: 'snap_a',
  toSnapshotId: 'snap_b',
  paths: ['lib/a.dart'],
  diff: '''diff --git a/lib/a.dart b/lib/a.dart
--- a/lib/a.dart
+++ b/lib/a.dart
@@ -1 +1 @@
-final oldValue = 1;
+final newValue = 2;
''',
  truncated: false,
);

Future<({_TestWorkbenchBloc wb, HostBloc host})> _pump(
  WidgetTester tester,
  WorkbenchState state,
) async {
  tester.view.physicalSize = const Size(1280, 720);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final repo = _ReviewRepo(sessions: const [_session]);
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
        locale: const Locale('en'),
        theme: buildRuyiLightTheme(),
        home: Scaffold(
          body: SizedBox(
            width: 420,
            height: 720,
            child: InspectorPane(
              selectedTab: InspectorTabKind.review,
              onSelectTab: (_) {},
              width: 420,
            ),
          ),
        ),
      ),
    ),
  );
  wb.push(state);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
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

WorkbenchState _state({
  required bool dirty,
  int changedCount = 0,
  SnapshotDiffEntity? diff,
  String scope = 'turn',
  List<SnapshotEntity> snapshots = const [],
}) =>
    WorkbenchState(
      activeSessionId: _session.sessionId,
      sessions: const [_session],
      gitStatus: GitStatusEntity(
        isRepo: true,
        branch: 'main',
        dirty: dirty,
        changedCount: changedCount,
      ),
      session: SessionViewState(
        activeDiff: diff,
        diffScope: scope,
        snapshots: snapshots,
      ),
    );

void main() {
  late Directory tmpDir;

  setUp(() async {
    tmpDir = await Directory.systemTemp.createTemp('ruyi_review_empty_');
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

  testWidgets('empty turn with dirty worktree promotes view-uncommitted action',
      (tester) async {
    final h = await _pump(tester, _state(dirty: true, changedCount: 3));
    expect(find.text('No files changed in this turn'), findsOneWidget);
    expect(
      find.text('Switch scope above, or review changes in another scope.'),
      findsOneWidget,
    );
    expect(find.widgetWithText(FilledButton, 'Commit changes'), findsNothing);
    expect(find.widgetWithText(OutlinedButton, 'Commit changes'), findsOneWidget);
    final action = find.byKey(const ValueKey('review_view_uncommitted'));
    expect(action, findsOneWidget);
    expect(find.text('View uncommitted (3)'), findsOneWidget);
    expect(find.byType(FilledButton), findsOneWidget);

    await tester.tap(action);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(h.wb.state.session.diffScope, 'worktree');
    await _dispose(tester, h);
  });

  testWidgets('current-scope diff keeps primary commit action', (tester) async {
    final h = await _pump(
      tester,
      _state(dirty: true, changedCount: 1, diff: _sampleDiff),
    );
    expect(find.widgetWithText(FilledButton, 'Commit changes'), findsOneWidget);
    expect(find.byKey(const ValueKey('review_view_uncommitted')), findsNothing);
    expect(find.text('No files changed in this turn'), findsNothing);
    await _dispose(tester, h);
  });

  testWidgets('empty scope with clean worktree disables commit and hides action',
      (tester) async {
    final h = await _pump(tester, _state(dirty: false));
    final commit = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Commit changes'),
    );
    expect(commit.onPressed, isNull);
    expect(find.byKey(const ValueKey('review_view_uncommitted')), findsNothing);
    expect(find.text('No files changed in this turn'), findsOneWidget);
    await _dispose(tester, h);
  });

  testWidgets('empty titles follow the selected diff scope', (tester) async {
    final h = await _pump(
      tester,
      _state(dirty: false, diff: _sampleDiff, scope: 'session'),
    );
    // Replace with an empty session-scope state after the first pump so the
    // title assertions exercise each scope branch directly.
    h.wb.push(_state(dirty: false, scope: 'session'));
    await tester.pump();
    await tester.pump();
    expect(find.text('No file changes in this session'), findsOneWidget);

    h.wb.push(_state(dirty: false, scope: 'worktree'));
    await tester.pump();
    await tester.pump();
    expect(find.text('No uncommitted changes'), findsOneWidget);
    await _dispose(tester, h);
  });

  testWidgets('snapshot history with zero entries renders as a static row',
      (tester) async {
    final h = await _pump(tester, _state(dirty: false));
    final staticRow = find.byKey(const ValueKey('snapshot_history_static'));
    expect(staticRow, findsOneWidget);
    expect(
      find.descendant(of: staticRow, matching: find.text('Snapshot history')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: staticRow, matching: find.text('No snapshots')),
      findsOneWidget,
    );
    expect(find.text('No snapshots recorded'), findsNothing);
    await _dispose(tester, h);
  });
}
