import 'dart:io';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:ruyi_desktop/app/di/injection.dart';
import 'package:ruyi_desktop/core/theme/ruyi_theme.dart';
import 'package:ruyi_desktop/features/host_connection/presentation/bloc/host_bloc.dart';
import 'package:ruyi_desktop/features/workbench/domain/entities/workbench_entities.dart';
import 'package:ruyi_desktop/features/workbench/domain/repositories/workbench_repository.dart';
import 'package:ruyi_desktop/features/workbench/domain/usecases/event_projector.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_bloc.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_event.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_state.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/session_view_state.dart';
import 'package:ruyi_desktop/features/workbench/presentation/pages/workbench_page.dart';
import 'package:ruyi_desktop/features/workbench/presentation/widgets/timeline_pane.dart';
import 'package:ruyi_desktop/l10n/app_localizations.dart';

import 'support/fake_workbench_repo.dart';

const _session = SessionEntity(
  sessionId: 'ses_noise',
  workspaceRoots: ['/tmp/ws'],
  createdAt: 1000,
  updatedAt: 2000,
  title: 'Noise session',
);

class _PushableWorkbenchBloc extends WorkbenchBloc {
  _PushableWorkbenchBloc(WorkbenchRepository repository)
      : super(repository: repository);

  void push(WorkbenchState state) => emit(state);
}

Future<({WorkbenchBloc wb, HostBloc host})> _pump(
  WidgetTester tester,
  FakeWorkbenchRepo repo, {
  Locale locale = const Locale('en'),
  Size size = const Size(1440, 900),
}) async {
  tester.view.physicalSize = size;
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
        locale: locale,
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

Future<void> _close(
  WidgetTester tester,
  ({WorkbenchBloc wb, HostBloc host}) h,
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
    tmpDir = await Directory.systemTemp.createTemp('ruyi_timeline_noise_');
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

  test('projector stores request/header as audit card and still attaches cold-start usage', () {
    const projector = EventProjector();
    final out = projector.applyBatch(
      events: const [
        EventEntity(seq: 0, time: 100, type: 'turn/start', data: {'turn': 1}),
        EventEntity(
          seq: 1,
          time: 101,
          type: 'request/header',
          data: {
            'turn': 1,
            'startsSeries': true,
            'reason': 'change',
            'changeReason': 'route',
          },
        ),
        EventEntity(
          seq: 2,
          time: 102,
          type: 'assistant/message',
          data: {
            'turn': 1,
            'message': {
              'content': [
                {'type': 'text', 'text': 'hello'},
              ],
            },
            'usage': {
              'inputTokens': 1800,
              'cacheReadTokens': 0,
              'outputTokens': 236,
              'durationMs': 1200,
            },
          },
        ),
      ],
      lastSeq: -1,
      turnRunning: true,
      turn: 0,
      step: 0,
      preset: 'build',
      approvalPolicy: 'ask',
      activeModel: '',
      lastPreSnapId: null,
      lastPreSnapSeq: null,
      stagedRevertSeq: null,
    );
    final header = out.updatedCards.firstWhere((c) => c.title == 'request/header');
    expect(header.kind, TimelineCardKind.audit);
    expect(header.inputTokens, 1800);
    expect(header.body, contains('cache series reset (route)'));
  });

  testWidgets('series divider stays out of normal conversation and renders localized in audit mode',
      (tester) async {
    final repo = FakeWorkbenchRepo(sessions: const [_session]);
    final h = await _pump(tester, repo);
    h.wb.add(
      const WorkbenchEventsReceived('ses_noise', [
        EventEntity(seq: 1, time: 100, type: 'turn/start', data: {'turn': 1}),
        EventEntity(
          seq: 2,
          time: 101,
          type: 'request/header',
          data: {
            'turn': 1,
            'startsSeries': true,
            'reason': 'new series',
            'changeReason': 'new series',
          },
        ),
        EventEntity(
          seq: 3,
          time: 102,
          type: 'assistant/message',
          data: {
            'turn': 1,
            'message': {
              'content': [
                {'type': 'text', 'text': 'first answer'},
              ],
            },
            'usage': {
              'inputTokens': 1800,
              'cacheReadTokens': 0,
              'outputTokens': 236,
              'durationMs': 1200,
            },
          },
        ),
        EventEntity(seq: 4, time: 103, type: 'turn/end', data: {'turn': 1}),
      ]),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));

    expect(find.textContaining('Request series'), findsNothing);
    expect(find.textContaining('first request'), findsNothing);

    h.wb.add(const WorkbenchAuditVisibilityChanged(true));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));

    expect(find.textContaining('Request series'), findsOneWidget);
    expect(find.textContaining('New cache series'), findsOneWidget);
    expect(find.textContaining('first request 1.8k'), findsOneWidget);
    await _close(tester, h);
  });

  testWidgets('legacy system cache-series cards stay hidden until audit mode',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final repo = FakeWorkbenchRepo(sessions: const [_session]);
    await sl.unregister<WorkbenchRepository>();
    sl.registerSingleton<WorkbenchRepository>(repo);
    final wb = _PushableWorkbenchBloc(repo);
    final host = sl<HostBloc>();
    final scrollController = ScrollController();
    addTearDown(scrollController.dispose);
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
            body: TimelinePane(scrollController: scrollController),
          ),
        ),
      ),
    );
    const legacyCard = TimelineCard(
      seq: 1,
      kind: TimelineCardKind.system,
      title: 'cache series',
      body: 'cache series reset (new series)',
    );
    wb.push(
      const WorkbenchState(
        connected: true,
        activeSessionId: 'ses_noise',
        session: SessionViewState(cards: [legacyCard]),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.textContaining('Request series'), findsNothing);
    expect(find.textContaining('new series'), findsNothing);

    wb.push(
      const WorkbenchState(
        connected: true,
        activeSessionId: 'ses_noise',
        showAuditCards: true,
        session: SessionViewState(cards: [legacyCard]),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.textContaining('Request series'), findsOneWidget);
    expect(find.textContaining('New cache series'), findsOneWidget);
    expect(find.textContaining('new series'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await tester.runAsync(() async {
      await wb.close();
      await host.close();
    });
  });

  testWidgets('intermediate assistant usage meta is hidden until audit mode is enabled',
      (tester) async {
    final repo = FakeWorkbenchRepo(sessions: const [_session]);
    final h = await _pump(tester, repo);
    h.wb.add(
      const WorkbenchEventsReceived('ses_noise', [
        EventEntity(seq: 1, time: 100, type: 'turn/start', data: {'turn': 1}),
        EventEntity(
          seq: 2,
          time: 101,
          type: 'assistant/message',
          data: {
            'turn': 1,
            'message': {
              'content': [
                {'type': 'text', 'text': 'let me check that file'},
              ],
            },
            'usage': {
              'inputTokens': 1800,
              'cacheReadTokens': 0,
              'outputTokens': 236,
              'durationMs': 1200,
            },
          },
        ),
        EventEntity(
          seq: 3,
          time: 102,
          type: 'tool/call',
          data: {
            'turn': 1,
            'callId': 'c1',
            'name': 'read_file',
            'argumentsRaw': '{"path":"a.txt"}',
          },
        ),
        EventEntity(
          seq: 4,
          time: 103,
          type: 'tool/result',
          data: {
            'turn': 1,
            'callId': 'c1',
            'name': 'read_file',
            'result': 'ok',
          },
        ),
        EventEntity(
          seq: 5,
          time: 104,
          type: 'assistant/message',
          data: {
            'turn': 1,
            'message': {
              'content': [
                {'type': 'text', 'text': 'final answer'},
              ],
            },
          },
        ),
        EventEntity(seq: 6, time: 105, type: 'turn/end', data: {'turn': 1}),
      ]),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));

    expect(find.textContaining('let me check that file'), findsOneWidget);
    expect(find.textContaining('out 236'), findsNothing);

    h.wb.add(const WorkbenchAuditVisibilityChanged(true));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));

    expect(find.textContaining('out 236'), findsNWidgets(2));
    await _close(tester, h);
  });

  testWidgets('final assistant usage meta returns in audit mode',
      (tester) async {
    final repo = FakeWorkbenchRepo(sessions: const [_session]);
    final h = await _pump(tester, repo);
    h.wb.add(
      const WorkbenchEventsReceived('ses_noise', [
        EventEntity(seq: 1, time: 100, type: 'turn/start', data: {'turn': 1}),
        EventEntity(
          seq: 2,
          time: 101,
          type: 'assistant/message',
          data: {
            'turn': 1,
            'message': {
              'content': [
                {'type': 'text', 'text': 'final answer'},
              ],
            },
            'usage': {
              'inputTokens': 1800,
              'cacheReadTokens': 0,
              'outputTokens': 236,
              'durationMs': 1200,
            },
          },
        ),
        EventEntity(seq: 3, time: 102, type: 'turn/end', data: {'turn': 1}),
      ]),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));

    expect(find.text('final answer'), findsOneWidget);
    expect(find.textContaining('out 236'), findsNothing);

    h.wb.add(const WorkbenchAuditVisibilityChanged(true));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));

    expect(find.textContaining('out 236'), findsOneWidget);
    await _close(tester, h);
  });

  testWidgets('streaming assistant prose stays within the reading column',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final repo = FakeWorkbenchRepo(sessions: const [_session]);
    await sl.unregister<WorkbenchRepository>();
    sl.registerSingleton<WorkbenchRepository>(repo);
    final wb = _PushableWorkbenchBloc(repo);
    final host = sl<HostBloc>();
    final scrollController = ScrollController();
    addTearDown(scrollController.dispose);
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
            body: TimelinePane(scrollController: scrollController),
          ),
        ),
      ),
    );
    const longParagraph =
        'Streaming prose should keep the same readable measure before and after the final assistant card replaces the live buffer in the timeline.';
    wb.push(
      const WorkbenchState(
        connected: true,
        activeSessionId: 'ses_noise',
        session: SessionViewState(streamingText: longParagraph),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));

    final body = find.byType(FormattedMarkdownBody);
    expect(body, findsOneWidget);
    expect(
      tester.getSize(body).width,
      lessThanOrEqualTo(RuyiLayout.proseMaxWidth),
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await tester.runAsync(() async {
      await wb.close();
      await host.close();
    });
  });

  testWidgets('assistant actions show a two-pixel accent focus ring',
      (tester) async {
    final repo = FakeWorkbenchRepo(sessions: const [_session]);
    final h = await _pump(tester, repo);
    h.wb.add(
      const WorkbenchEventsReceived('ses_noise', [
        EventEntity(seq: 1, time: 100, type: 'turn/start', data: {'turn': 1}),
        EventEntity(
          seq: 2,
          time: 101,
          type: 'assistant/message',
          data: {
            'turn': 1,
            'message': {
              'content': [
                {'type': 'text', 'text': 'final answer'},
              ],
            },
          },
        ),
      ]),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));

    expect(find.text('final answer'), findsOneWidget);
    final copy = find.byTooltip('Copy');
    expect(copy, findsOneWidget);
    BoxDecoration surfaceDecoration() => tester
        .widgetList<AnimatedContainer>(
          find.descendant(of: copy, matching: find.byType(AnimatedContainer)),
        )
        .firstWhere((widget) => widget.decoration != null)
        .decoration! as BoxDecoration;
    expect(surfaceDecoration().border, isNull);

    final label = find.descendant(of: copy, matching: find.byType(Text));
    Focus.of(tester.element(label.first)).requestFocus();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final palette = tester.element(copy).palette;
    final border = surfaceDecoration().border! as Border;
    expect(border.top.width, 2);
    expect(border.top.color, palette.accent);
    await _close(tester, h);
  });

  testWidgets('assistant prose column is capped at RuyiLayout.proseMaxWidth',
      (tester) async {
    final repo = FakeWorkbenchRepo(sessions: const [_session]);
    final h = await _pump(tester, repo);
    const longParagraph =
        'This is a deliberately long paragraph of assistant prose that should wrap well before the old 820 pixel canvas width when the window is wide.';
    h.wb.add(
      const WorkbenchEventsReceived('ses_noise', [
        EventEntity(seq: 1, time: 100, type: 'turn/start', data: {'turn': 1}),
        EventEntity(
          seq: 2,
          time: 101,
          type: 'assistant/message',
          data: {
            'turn': 1,
            'message': {
              'content': [
                {'type': 'text', 'text': longParagraph},
              ],
            },
          },
        ),
        EventEntity(seq: 3, time: 102, type: 'turn/end', data: {'turn': 1}),
      ]),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));

    final bodies = find.byType(FormattedMarkdownBody);
    expect(bodies, findsWidgets);
    for (final element in bodies.evaluate()) {
      final box = element.renderObject! as RenderBox;
      expect(
        box.size.width,
        lessThanOrEqualTo(RuyiLayout.proseMaxWidth),
        reason: (element.widget as FormattedMarkdownBody).body,
      );
    }
    await _close(tester, h);
  });

  testWidgets('reading columns stay bounded at 1280x800', (tester) async {
    final repo = FakeWorkbenchRepo(sessions: const [_session]);
    final h = await _pump(tester, repo, size: const Size(1280, 800));
    const userText =
        'Please summarize the layout constraints for this workspace and keep the prompt bubble within its maximum width.';
    const assistantText =
        'This deliberately long assistant response verifies that prose stays within the readable column even when the window is resized to 1280 by 800.';
    h.wb.add(
      const WorkbenchEventsReceived('ses_noise', [
        EventEntity(seq: 1, time: 100, type: 'user/message', data: {
          'content': [
            {'type': 'text', 'text': userText},
          ],
        }),
        EventEntity(
          seq: 2,
          time: 101,
          type: 'assistant/message',
          data: {
            'turn': 1,
            'message': {
              'content': [
                {'type': 'text', 'text': assistantText},
              ],
            },
          },
        ),
      ]),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));

    expect(find.textContaining(userText), findsOneWidget);
    expect(find.textContaining(assistantText), findsOneWidget);

    final proseColumns = find.ancestor(
      of: find.textContaining(assistantText),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is ConstrainedBox &&
            widget.constraints.maxWidth == RuyiLayout.proseMaxWidth,
      ),
    );
    expect(proseColumns, findsWidgets);
    expect(
      tester.getSize(proseColumns.first).width,
      lessThanOrEqualTo(RuyiLayout.proseMaxWidth),
    );

    final bubbleColumns = find.byWidgetPredicate(
      (widget) =>
          widget is ConstrainedBox &&
          widget.constraints.maxWidth == RuyiLayout.userBubbleMaxWidth,
    );
    expect(bubbleColumns, findsWidgets);
    expect(
      tester.getSize(bubbleColumns.first).width,
      lessThanOrEqualTo(RuyiLayout.userBubbleMaxWidth),
    );

    final composerColumns = find.byWidgetPredicate(
      (widget) =>
          widget is ConstrainedBox &&
          widget.constraints.maxWidth == RuyiLayout.composerMaxWidth,
    );
    expect(composerColumns, findsWidgets);
    expect(
      tester.getSize(composerColumns.first).width,
      lessThanOrEqualTo(RuyiLayout.composerMaxWidth),
    );

    await _close(tester, h);
  });

  testWidgets('tool rows keep 32px height, 20px approval badge, and focused copy action',
      (tester) async {
    final repo = FakeWorkbenchRepo(sessions: const [_session]);
    final h = await _pump(tester, repo);
    h.wb.add(
      const WorkbenchEventsReceived('ses_noise', [
        EventEntity(seq: 1, time: 100, type: 'turn/start', data: {'turn': 1}),
        EventEntity(seq: 2, time: 101, type: 'tool/call', data: {
          'turn': 1,
          'callId': 'c_tool',
          'name': 'shell',
          'argumentsRaw': '{"command":"ls"}',
        }),
        EventEntity(seq: 3, time: 102, type: 'approval/asked', data: {
          'turn': 1,
          'approvalId': 'a_tool',
          'toolName': 'shell',
          'resource': 'ls',
        }),
        EventEntity(seq: 4, time: 103, type: 'approval/decided', data: {
          'turn': 1,
          'approvalId': 'a_tool',
          'outcome': 'allowed-once',
        }),
        EventEntity(seq: 5, time: 104, type: 'tool/result', data: {
          'turn': 1,
          'callId': 'c_tool',
          'name': 'shell',
          'result': 'ok',
        }),
      ]),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));

    expect(find.text('shell'), findsOneWidget);
    expect(find.text('Allowed'), findsOneWidget);
    final badge = find.ancestor(
      of: find.text('Allowed'),
      matching: find.byType(Container),
    );
    expect(tester.getSize(badge.first).height, 20);
    final badgeDecoration =
        tester.widget<Container>(badge.first).decoration! as BoxDecoration;
    expect(
      badgeDecoration.borderRadius,
      BorderRadius.circular(RuyiRadius.sm),
    );
    final row = find.ancestor(
      of: find.text('shell'),
      matching: find.byType(InkWell),
    );
    expect(tester.getSize(row.first).height, greaterThanOrEqualTo(32));

    await tester.tap(find.text('shell'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    final copy = find.byTooltip('Copy');
    expect(copy, findsWidgets);
    expect(tester.getSize(copy.first), const Size(28, 28));

    Focus.of(
      tester.element(
        find.descendant(of: copy.first, matching: find.byType(HugeIcon)),
      ),
    ).requestFocus();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final ring = tester
        .widgetList<AnimatedContainer>(
          find.descendant(
            of: copy.first,
            matching: find.byType(AnimatedContainer),
          ),
        )
        .firstWhere((widget) => widget.decoration != null);
    final border =
        (ring.decoration! as BoxDecoration).border! as Border;
    final palette = tester.element(copy.first).palette;
    expect(border.top.width, 2);
    expect(border.top.color, palette.accent);
    await _close(tester, h);
  });
}
