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
import 'package:ruyi_desktop/features/workbench/presentation/pages/workbench_page.dart';
import 'package:ruyi_desktop/features/workbench/presentation/widgets/composer_bar.dart';
import 'package:ruyi_desktop/features/workbench/presentation/widgets/timeline_pane.dart';
import 'package:ruyi_desktop/l10n/app_localizations.dart';

import 'support/fake_workbench_repo.dart';

const _session = SessionEntity(
  sessionId: 'ses_tl',
  workspaceRoots: ['/tmp/ws'],
  createdAt: 1000,
  updatedAt: 2000,
  title: 'Timeline session',
);

class _DiffWorkbenchRepo extends FakeWorkbenchRepo {
  _DiffWorkbenchRepo({super.sessions, required this.diff});

  final SnapshotDiffEntity diff;

  @override
  Future<SnapshotDiffEntity> getSnapshotDiff(
    String sessionId, {
    String? fromSnapshotId,
    String? toSnapshotId,
    String? scope,
  }) async => diff;
}

Future<({WorkbenchBloc wb, HostBloc host})> _pump(WidgetTester tester, FakeWorkbenchRepo repo) async {
  tester.view.physicalSize = const Size(1440, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await sl.unregister<WorkbenchRepository>();
  sl.registerSingleton<WorkbenchRepository>(repo);
  final wb = WorkbenchBloc(repository: repo);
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
        home: const WorkbenchPage(),
      ),
    ),
  );
  wb.add(const WorkbenchHostConnected());
  await tester.pump();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 120));
  await tester.pump(const Duration(milliseconds: 120));
  return (wb: wb, host: host);
}

Future<void> _close(WidgetTester tester, ({WorkbenchBloc wb, HostBloc host}) h) async {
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
    tmpDir = await Directory.systemTemp.createTemp('ruyi_timeline_ux_');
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

  testWidgets('tool group shows running status and expands on failure', (tester) async {
    final repo = FakeWorkbenchRepo(sessions: const [_session]);
    final h = await _pump(tester, repo);
    h.wb.add(const WorkbenchEventsReceived('ses_tl', [
      EventEntity(seq: 1, time: 100, type: 'turn/start', data: {'turn': 1}),
      EventEntity(seq: 2, time: 101, type: 'tool/call', data: {
        'name': 'shell',
        'argumentsRaw': '{"command":"go test ./..."}',
        'callId': 'c1',
        'turn': 1,
      }),
      EventEntity(seq: 3, time: 102, type: 'tool/call', data: {
        'name': 'read',
        'argumentsRaw': '{"path":"a.go"}',
        'callId': 'c2',
        'turn': 1,
      }),
    ]));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.textContaining('Running 1/2'), findsOneWidget);
    expect(find.textContaining('read · a.go'), findsOneWidget);

    h.wb.add(const WorkbenchEventsReceived('ses_tl', [
      EventEntity(seq: 4, time: 104, type: 'tool/result', data: {
        'callId': 'c1',
        'isError': true,
        'message': {
          'isError': true,
          'content': [
            {'type': 'text', 'text': 'boom'}
          ],
        },
      }),
    ]));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.textContaining('1 failed'), findsOneWidget);
    expect(find.textContaining('boom'), findsOneWidget);
    await _close(tester, h);
  });

  testWidgets('streaming content renders inline and thinking indicator shows before tokens',
      (tester) async {
    final repo = FakeWorkbenchRepo(sessions: const [_session]);
    final h = await _pump(tester, repo);
    h.wb.add(const WorkbenchEventsReceived('ses_tl', [
      EventEntity(seq: 1, time: 100, type: 'turn/start', data: {'turn': 1}),
    ]));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));
    expect(find.text('Thinking…'), findsOneWidget);
    h.wb.add(const WorkbenchStreamDeltasReceived(
      sessionId: 'ses_tl',
      textDelta: 'partial answer',
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));
    expect(find.text('Thinking…'), findsNothing);
    expect(find.textContaining('partial answer'), findsWidgets);
    await _close(tester, h);
  });

  testWidgets('optimistic user bubble appears while sending and clears on user/message',
      (tester) async {
    final repo = FakeWorkbenchRepo(sessions: const [_session]);
    final h = await _pump(tester, repo);
    repo.promptDelay = const Duration(milliseconds: 300);
    final composer = find.descendant(
      of: find.byType(ComposerBar),
      matching: find.byType(TextField),
    ).first;
    await tester.tap(composer);
    await tester.pump();
    await tester.enterText(composer, 'hello optimistic');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 30));
    expect(h.wb.state.session.optimisticPrompt, 'hello optimistic');
    expect(find.textContaining('hello optimistic'), findsWidgets);
    await tester.pump(const Duration(milliseconds: 350));
    h.wb.add(const WorkbenchEventsReceived('ses_tl', [
      EventEntity(seq: 1, time: 100, type: 'user/message', data: {
        'text': 'hello optimistic',
        'turn': 1,
      }),
    ]));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));
    expect(h.wb.state.session.optimisticPrompt, isNull);
    await _close(tester, h);
  });

  testWidgets('failed prompt clears optimistic bubble', (tester) async {
    final repo = FakeWorkbenchRepo(sessions: const [_session]);
    final h = await _pump(tester, repo);
    repo.promptError = Exception('boom');
    h.wb.add(const WorkbenchPromptSubmitted(text: 'will fail'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(h.wb.state.session.optimisticPrompt, isNull);
    expect(h.wb.state.lastFailedPrompt, 'will fail');
    await _close(tester, h);
  });

  testWidgets('diff summary expands and collapses without unbounded constraint tween',
      (tester) async {
    final repo = _DiffWorkbenchRepo(
      sessions: const [_session],
      diff: const SnapshotDiffEntity(
        fromSnapshotId: 'snap_1',
        toSnapshotId: 'snap_2',
        paths: ['lib/a.dart'],
        diff: 'diff --git a/lib/a.dart b/lib/a.dart\n'
            '--- a/lib/a.dart\n'
            '+++ b/lib/a.dart\n'
            '@@ -1 +1,2 @@\n'
            '-old\n'
            '+new\n'
            '+added\n',
        truncated: false,
      ),
    );
    final h = await _pump(tester, repo);
    h.wb.add(const WorkbenchSnapshotDiffRequested(
      fromSnapshotId: 'snap_1',
      toSnapshotId: 'snap_2',
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    final timeline = find.byType(TimelinePane);
    final summary = find.descendant(
      of: timeline,
      matching: find.text('1 file changed'),
    );
    expect(summary, findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(summary);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.takeException(), isNull);
    expect(find.text('a.dart'), findsOneWidget);

    await tester.tap(summary);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.takeException(), isNull);
    expect(find.text('a.dart'), findsNothing);
    await _close(tester, h);
  });

  testWidgets('markdown code block copy updates the button and clipboard', (tester) async {
    String? copiedText;
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        final arguments = call.arguments as Map<Object?, Object?>;
        copiedText = arguments['text'] as String?;
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        theme: buildRuyiLightTheme(),
        home: const Scaffold(
          body: SingleChildScrollView(
            child: FormattedMarkdownBody(
              body: '```dart\nfinal answer = 42;\n```',
              parseFences: true,
            ),
          ),
        ),
      ),
    );

    expect(find.text('dart'), findsOneWidget);
    expect(find.text('Copy'), findsOneWidget);

    await tester.tap(find.text('Copy'));
    await tester.pump();

    expect(copiedText, 'final answer = 42;');
    expect(find.text('Copied'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 1400));
    expect(find.text('Copy'), findsOneWidget);
  });

  testWidgets('markdown code block scrolls horizontally for long lines', (tester) async {
    final longLine = 'echo "${List.filled(20, '0123456789').join(' ')}"';
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        theme: buildRuyiLightTheme(),
        home: Scaffold(
          body: SizedBox(
            width: 320,
            child: SingleChildScrollView(
              child: FormattedMarkdownBody(
                body: '```bash\n$longLine\n```',
                parseFences: true,
              ),
            ),
          ),
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    final horizontal = find.descendant(
      of: find.byType(FormattedMarkdownBody),
      matching: find.byWidgetPredicate(
        (widget) => widget is SingleChildScrollView && widget.scrollDirection == Axis.horizontal,
      ),
    );
    expect(horizontal, findsOneWidget);
    final scrollable = find.descendant(of: horizontal, matching: find.byType(Scrollable));
    final position = tester.state<ScrollableState>(scrollable).position;
    expect(position.pixels, 0);
    expect(position.maxScrollExtent, greaterThan(0));

    await tester.drag(horizontal, const Offset(-200, 0));
    await tester.pumpAndSettle();
    expect(position.pixels, greaterThan(0));
    expect(tester.takeException(), isNull);
  });
}
