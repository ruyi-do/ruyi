import 'dart:io';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ruyi_desktop/app/di/injection.dart';
import 'package:ruyi_desktop/features/host_connection/presentation/bloc/host_bloc.dart';
import 'package:ruyi_desktop/features/workbench/domain/entities/workbench_entities.dart';
import 'package:ruyi_desktop/features/workbench/domain/repositories/workbench_repository.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_bloc.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_event.dart';
import 'package:ruyi_desktop/features/workbench/presentation/pages/workbench_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_workbench_repo.dart';

void main() {
  late Directory tmpDir;

  setUp(() async {
    tmpDir = await Directory.systemTemp.createTemp('ruyi_search_palette_test_');
    SharedPreferences.setMockInitialValues(<String, Object>{});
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

  SessionEntity session(String id, String title) => SessionEntity(
        sessionId: id,
        workspaceRoots: const <String>['/tmp/ws'],
        createdAt: 1,
        updatedAt: 1,
        title: title,
      );

  Future<({WorkbenchBloc wbBloc, HostBloc hostBloc})> pumpWorkbench(
    WidgetTester tester,
    FakeWorkbenchRepo repo,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    sl.unregister<WorkbenchRepository>();
    sl.registerSingleton<WorkbenchRepository>(repo);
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
    return (wbBloc: wbBloc, hostBloc: hostBloc);
  }

  Future<void> openPalette(WidgetTester tester) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.meta);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.meta);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byType(Dialog), findsOneWidget);
  }

  Future<void> disposeWorkbench(WidgetTester tester, WorkbenchBloc wbBloc) async {
    // Disconnecting cancels the fake stream's reconnect timer before closing.
    // Disconnecting cancels the fake stream's reconnect timer so no fake timer is
    // left pending when the widget tree is torn down.
    wbBloc.add(const WorkbenchHostDisconnected());
    await tester.pump();
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  }

  testWidgets('palette shows message hits for query >= 2 chars and selecting a hit switches session',
      (tester) async {
    final repo = FakeWorkbenchRepo(
      sessions: [session('ses_target', 'Deploy notes'), session('ses_other', 'Other session')],
      sessionSearchHits: const [
        SessionSearchHitEntity(
          sessionId: 'ses_target',
          sessionTitle: 'Deploy notes',
          seq: 4,
          type: 'assistant/message',
          snippet: 'we discussed the deploy pipeline in detail',
        ),
        SessionSearchHitEntity(
          sessionId: 'ses_other',
          sessionTitle: 'Other session',
          seq: 1,
          type: 'tool/result',
          snippet: 'deploy script finished',
        ),
      ],
    );
    final ctx = await pumpWorkbench(tester, repo);
    await openPalette(tester);

    // A single character does not trigger full-text message search.
    await tester.enterText(find.byType(TextField).last, 'd');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 130));
    expect(repo.sessionSearchCalls, isEmpty);
    expect(find.text('MESSAGES'), findsNothing);

    await tester.enterText(find.byType(TextField).last, 'deploy');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 130));
    await tester.pump();

    expect(repo.sessionSearchCalls, isNotEmpty);
    expect(repo.sessionSearchCalls.last.query, 'deploy');
    expect(repo.sessionSearchCalls.last.limit, 20);
    expect(find.text('MESSAGES'), findsOneWidget);
    expect(find.textContaining('we discussed the deploy pipeline in detail'), findsOneWidget);
    expect(find.textContaining('deploy script finished'), findsOneWidget);
    final snippetText = tester
        .widgetList<Text>(find.byType(Text))
        .firstWhere((t) => (t.textSpan?.toPlainText() ?? '').contains('we discussed the deploy'));
    final spans = (snippetText.textSpan as TextSpan).children ?? const <InlineSpan>[];
    expect(
      spans.any((s) =>
          s is TextSpan &&
          s.text?.toLowerCase() == 'deploy' &&
          s.style?.fontWeight == FontWeight.w700),
      isTrue,
    );

    await tester.tap(find.textContaining('we discussed the deploy pipeline in detail'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();
    expect(find.byType(Dialog), findsNothing);
    expect(ctx.wbBloc.state.activeSessionId, 'ses_target');
    expect(ctx.wbBloc.state.timelineFocusSeq, 4);

    await disposeWorkbench(tester, ctx.wbBloc);
  });

  testWidgets('palette requests up to 20 message hits', (tester) async {
    final repo = FakeWorkbenchRepo(
      sessions: [session('ses_target', 'Deploy notes')],
      sessionSearchHits: const [
        SessionSearchHitEntity(
          sessionId: 'ses_target',
          sessionTitle: 'Deploy notes',
          seq: 4,
          type: 'assistant/message',
          snippet: 'deploy result',
        ),
      ],
    );
    final ctx = await pumpWorkbench(tester, repo);
    await openPalette(tester);
    await tester.enterText(find.byType(TextField).last, 'deploy');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 130));
    await tester.pump();
    expect(repo.sessionSearchCalls.last.limit, 20);
    await disposeWorkbench(tester, ctx.wbBloc);
  });

  testWidgets('clearing the query clears message hits and prevents stale responses from reappearing',
      (tester) async {
    final repo = FakeWorkbenchRepo(
      sessions: [session('ses_target', 'Deploy notes'), session('ses_other', 'Other session')],
      sessionSearchHits: const [
        SessionSearchHitEntity(
          sessionId: 'ses_target',
          sessionTitle: 'Deploy notes',
          seq: 4,
          type: 'assistant/message',
          snippet: 'stale deploy hit',
        ),
        SessionSearchHitEntity(
          sessionId: 'ses_other',
          sessionTitle: 'Other session',
          seq: 1,
          type: 'tool/result',
          snippet: 'fresh other hit',
        ),
      ],
      sessionSearchDelays: const {'deploy': Duration(milliseconds: 300)},
    );
    final ctx = await pumpWorkbench(tester, repo);
    await openPalette(tester);

    await tester.enterText(find.byType(TextField).last, 'deploy');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 130));
    expect(repo.sessionSearchCalls.map((c) => c.query), contains('deploy'));

    // A newer query starts while the slow deploy request is still in flight.
    await tester.enterText(find.byType(TextField).last, 'other');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 130));
    await tester.pump();
    expect(find.text('MESSAGES'), findsOneWidget);
    expect(find.textContaining('fresh other hit'), findsOneWidget);

    // The late deploy response must be ignored via the sequence counter.
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    expect(find.textContaining('stale deploy hit'), findsNothing);
    expect(find.textContaining('fresh other hit'), findsOneWidget);

    // Clearing the query removes the message section entirely.
    await tester.enterText(find.byType(TextField).last, '');
    await tester.pump();
    expect(find.text('MESSAGES'), findsNothing);
    expect(find.textContaining('fresh other hit'), findsNothing);

    await disposeWorkbench(tester, ctx.wbBloc);
  });

  testWidgets('message search failure is ignored and does not break the palette', (tester) async {
    final repo = FakeWorkbenchRepo(
      sessions: [session('ses_target', 'Deploy notes')],
      sessionSearchHits: const [
        SessionSearchHitEntity(
          sessionId: 'ses_target',
          sessionTitle: 'Deploy notes',
          seq: 4,
          type: 'assistant/message',
          snippet: 'deploy pipeline',
        ),
      ],
    )..sessionSearchError = StateError('search endpoint unavailable');
    final ctx = await pumpWorkbench(tester, repo);
    await openPalette(tester);
    await tester.enterText(find.byType(TextField).last, 'deploy');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 130));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.byType(Dialog), findsOneWidget);
    expect(find.text('MESSAGES'), findsNothing);
    await disposeWorkbench(tester, ctx.wbBloc);
  });
}
