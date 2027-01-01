import 'dart:io';

import 'package:flutter/services.dart';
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
import 'package:ruyi_desktop/features/workbench/presentation/widgets/composer_bar.dart';
import 'package:ruyi_desktop/l10n/app_localizations.dart';

import 'support/fake_workbench_repo.dart';

class _Harness {
  _Harness(this.wbBloc, this.hostBloc);
  final WorkbenchBloc wbBloc;
  final HostBloc hostBloc;

  Future<void> close() async {
    await wbBloc.close();
    await hostBloc.close();
  }
}

const _session = SessionEntity(
  sessionId: 'ses_test',
  workspaceRoots: ['/tmp/ws'],
  createdAt: 1000,
  updatedAt: 2000,
  title: 'Test session',
);

Future<_Harness> _pumpWorkbench(WidgetTester tester, FakeWorkbenchRepo repo) async {
  tester.view.physicalSize = const Size(1440, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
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
  await tester.pump(const Duration(milliseconds: 100));
  return _Harness(wbBloc, hostBloc);
}

Future<void> _tearDownHarness(WidgetTester tester, _Harness h) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  await tester.runAsync(h.close);
}

void main() {
  late Directory tmpDir;

  setUp(() async {
    tmpDir = await Directory.systemTemp.createTemp('ruyi_composer_reliability_');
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

  testWidgets('IME composing Enter does not submit; finishing composition submits',
      (tester) async {
    final repo = FakeWorkbenchRepo(sessions: const [_session]);
    final h = await _pumpWorkbench(tester, repo);
    final composer = find.descendant(
      of: find.byType(ComposerBar),
      matching: find.byType(TextField),
    ).first;
    await tester.tap(composer);
    await tester.pump();
    await tester.enterText(composer, 'nihao');
    await tester.pump();
    // Simulate an active IME composition (pinyin candidates).
    tester.testTextInput.updateEditingValue(const TextEditingValue(
      text: 'nihao',
      selection: TextSelection.collapsed(offset: 5),
      composing: TextRange(start: 0, end: 5),
    ));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 50));
    expect(repo.promptCalls, isEmpty, reason: 'Enter during IME composition must not send');
    final controller = tester.widget<TextField>(composer).controller!;
    expect(controller.text, 'nihao');
    // Commit the composition, then Enter sends once.
    tester.testTextInput.updateEditingValue(const TextEditingValue(
      text: 'nihao',
      selection: TextSelection.collapsed(offset: 5),
      composing: TextRange.empty,
    ));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 50));
    expect(repo.promptCalls, hasLength(1));
    expect(repo.promptCalls.first.text, 'nihao');
    await _tearDownHarness(tester, h);
  });

  testWidgets('Esc closes file suggestions without clearing the prompt text', (tester) async {
    final repo = FakeWorkbenchRepo(
      sessions: const [_session],
      workspaceFiles: const [WorkspaceFileEntity(path: 'lib/main.dart', name: 'main.dart')],
    );
    final h = await _pumpWorkbench(tester, repo);
    final composer = find.descendant(
      of: find.byType(ComposerBar),
      matching: find.byType(TextField),
    ).first;
    await tester.tap(composer);
    await tester.pump();
    await tester.enterText(composer, 'hello @main');
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    final controller = tester.widget<TextField>(composer).controller!;
    expect(controller.text, 'hello @main');
    await _tearDownHarness(tester, h);
  });

  testWidgets('empty state send auto-creates a session with the initial prompt',
      (tester) async {
    final repo = FakeWorkbenchRepo();
    final h = await _pumpWorkbench(tester, repo);
    expect(h.wbBloc.state.activeSessionId, isNull);
    final composer = find.descendant(
      of: find.byType(ComposerBar),
      matching: find.byType(TextField),
    ).first;
    await tester.tap(composer);
    await tester.pump();
    await tester.enterText(composer, 'explain this repo');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump(const Duration(milliseconds: 150));
    expect(repo.createCalls, hasLength(1));
    expect(repo.promptCalls, hasLength(1));
    expect(repo.promptCalls.first.text, 'explain this repo');
    expect(repo.promptCalls.first.sessionId, 'ses_new_1');
    await _tearDownHarness(tester, h);
  });

  testWidgets('empty state quick template sends and creates a session', (tester) async {
    final repo = FakeWorkbenchRepo();
    final h = await _pumpWorkbench(tester, repo);
    expect(find.text('Explain this repo'), findsOneWidget);
    await tester.tap(find.text('Explain this repo'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump(const Duration(milliseconds: 150));
    expect(repo.createCalls, hasLength(1));
    expect(repo.promptCalls, hasLength(1));
    expect(repo.promptCalls.first.text, contains('structure of this repository'));
    await _tearDownHarness(tester, h);
  });

  testWidgets('failed prompt restores text and attachment payload', (tester) async {
    final repo = FakeWorkbenchRepo(sessions: const [_session]);
    final h = await _pumpWorkbench(tester, repo);
    expect(h.wbBloc.state.activeSessionId, 'ses_test');
    repo.promptError = Exception('network down');
    const att = WorkbenchAttachment(
      name: 'shot.png',
      mimeType: 'image/png',
      sizeBytes: 68,
      dataBase64: 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
    );
    h.wbBloc.add(const WorkbenchPromptSubmitted(
      text: 'retry me',
      attachments: [att],
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));
    expect(h.wbBloc.state.lastFailedPrompt, 'retry me');
    expect(h.wbBloc.state.lastFailedAttachments, hasLength(1));
    expect(h.wbBloc.state.lastFailedAttachments.first.name, 'shot.png');
    final composer = find.descendant(
      of: find.byType(ComposerBar),
      matching: find.byType(TextField),
    ).first;
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.widget<TextField>(composer).controller!.text, 'retry me');
    expect(find.textContaining('shot.png'), findsWidgets);
    await _tearDownHarness(tester, h);
  });

  testWidgets('inspector keeps Overview tab visible and folds snapshot history',
      (tester) async {
    final repo = FakeWorkbenchRepo(sessions: const [_session]);
    final h = await _pumpWorkbench(tester, repo);
    expect(find.byKey(const ValueKey('show_session_panel_btn')), findsNothing);
    expect(find.byKey(const ValueKey('toggle_inspector_btn')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('toggle_inspector_btn')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('overview_entry_diff')), findsOneWidget);
    expect(find.byKey(const ValueKey('overview_entry_files')), findsOneWidget);
    expect(find.byKey(const ValueKey('overview_entry_terminal')), findsOneWidget);
    expect(find.byKey(const ValueKey('overview_entry_browser')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('overview_entry_diff')));
    await tester.pumpAndSettle();
    expect(find.text('Review'), findsWidgets);
    expect(find.text('Snapshot history'), findsOneWidget);
    expect(find.text('Commit changes'), findsOneWidget);
    await _tearDownHarness(tester, h);
  });

  testWidgets('inspector shell routes to Review, Files, and Jobs', (tester) async {
    final repo = FakeWorkbenchRepo(sessions: const [_session]);
    final h = await _pumpWorkbench(tester, repo);

    h.wbBloc.add(const WorkbenchInspectorTabSelected(InspectorTabKind.overview));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('overview_entry_diff')));
    await tester.pumpAndSettle();
    expect(find.text('Snapshot history'), findsOneWidget);
    expect(find.text('Commit changes'), findsOneWidget);

    h.wbBloc.add(const WorkbenchInspectorTabSelected(InspectorTabKind.overview));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('overview_entry_files')));
    await tester.pumpAndSettle();
    expect(find.text('Filter files…'), findsOneWidget);
    expect(find.text('No matching files'), findsOneWidget);

    h.wbBloc.add(const WorkbenchInspectorTabSelected(InspectorTabKind.overview));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('overview_entry_terminal')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Jobs'));
    await tester.pumpAndSettle();
    expect(find.text('No background jobs'), findsOneWidget);

    await _tearDownHarness(tester, h);
  });

  testWidgets('inspector closes the active tab to a neighbor and syncs external selection',
      (tester) async {
    final repo = FakeWorkbenchRepo(sessions: const [_session]);
    final h = await _pumpWorkbench(tester, repo);

    h.wbBloc.add(const WorkbenchInspectorTabSelected(InspectorTabKind.overview));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('overview_entry_diff')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('inspector_new_tab_btn')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('overview_entry_files')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('inspector_open_tab_2')), findsOneWidget);
    expect(find.text('Filter files…'), findsOneWidget);

    final closeFiles = find.descendant(
      of: find.byKey(const ValueKey('inspector_open_tab_2')),
      matching: find.byType(InkWell),
    );
    expect(closeFiles, findsOneWidget);
    await tester.tap(closeFiles);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('inspector_open_tab_2')), findsNothing);
    expect(find.text('Snapshot history'), findsOneWidget);

    h.wbBloc.add(const WorkbenchInspectorTabSelected(InspectorTabKind.files));
    await tester.pumpAndSettle();
    expect(find.text('Filter files…'), findsOneWidget);

    await _tearDownHarness(tester, h);
  });

  testWidgets('inspector replaces a blank tab and reuses an existing tab', (tester) async {
    final repo = FakeWorkbenchRepo(sessions: const [_session]);
    final h = await _pumpWorkbench(tester, repo);
    await tester.tap(find.byKey(const ValueKey('toggle_inspector_btn')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('overview_entry_diff')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('inspector_open_tab_1')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('inspector_new_tab_btn')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('inspector_open_tab_2')), findsOneWidget);
    expect(find.byKey(const ValueKey('overview_entry_files')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('overview_entry_files')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('inspector_open_tab_2')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('inspector_new_tab_btn')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('inspector_open_tab_3')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('overview_entry_files')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('inspector_open_tab_2')), findsOneWidget);
    expect(find.byKey(const ValueKey('inspector_open_tab_3')), findsNothing);

    await _tearDownHarness(tester, h);
  });

  testWidgets('sidebar New Session opens the configuration dialog', (tester) async {
    final repo = FakeWorkbenchRepo(sessions: const [_session]);
    final h = await _pumpWorkbench(tester, repo);
    await tester.tap(find.text('New Session'));
    await tester.pumpAndSettle();
    expect(find.text('Worktree isolation'), findsOneWidget);
    // approval=never is fail-closed in the host: the UI must not present it
    // as an auto-approve mode.
    expect(find.text('Deny'), findsOneWidget);
    expect(
      find.descendant(of: find.byType(AlertDialog), matching: find.text('Auto')),
      findsNothing,
    );
    expect(find.text('Sensitive actions ask for confirmation.'), findsOneWidget);
    await tester.tap(find.text('Deny'));
    await tester.pump();
    expect(find.text('Approval-required actions are rejected without prompting.'), findsOneWidget);
    await _tearDownHarness(tester, h);
  });

  testWidgets('sidebar unread filter can be toggled back to all sessions', (tester) async {
    final repo = FakeWorkbenchRepo(sessions: const [_session]);
    final h = await _pumpWorkbench(tester, repo);
    expect(find.text('Test session'), findsWidgets);
    await tester.tap(find.text('Unread'));
    await tester.pump();
    expect(find.text('No unread sessions'), findsOneWidget);
    expect(find.text('Show all'), findsOneWidget);
    await tester.tap(find.text('Show all'));
    await tester.pump();
    expect(find.text('Test session'), findsWidgets);
    await _tearDownHarness(tester, h);
  });

  testWidgets('Markdown file preview renders headings instead of raw markdown',
      (tester) async {
    File('${tmpDir.path}/README.md').writeAsStringSync('# Release Notes\n\nBody text\n');
    final session = SessionEntity(
      sessionId: 'ses_md',
      workspaceRoots: [tmpDir.path],
      createdAt: 1000,
      updatedAt: 2000,
      title: 'Markdown session',
    );
    final repo = FakeWorkbenchRepo(
      sessions: [session],
      workspaceFiles: const [WorkspaceFileEntity(path: 'README.md', name: 'README.md')],
    );
    final h = await _pumpWorkbench(tester, repo);
    h.wbBloc.add(const WorkbenchInspectorTabSelected(InspectorTabKind.files));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.text('README.md'), findsWidgets);
    await tester.tap(find.text('README.md').first);
    await tester.pump();
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump(const Duration(milliseconds: 50));
      if (find.text('Release Notes').evaluate().isNotEmpty) break;
    }
    expect(find.text('Release Notes'), findsOneWidget);
    expect(find.text('Body text'), findsOneWidget);
    await _tearDownHarness(tester, h);
  });
}
