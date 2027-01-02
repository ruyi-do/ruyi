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
import 'package:ruyi_desktop/features/workbench/presentation/widgets/inspector_empty_state.dart';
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

Future<({WorkbenchBloc wb, HostBloc host})> _pump(
  WidgetTester tester,
  FakeWorkbenchRepo repo,
) async {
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

  testWidgets('tool group shows running status and expands on failure', (
    tester,
  ) async {
    final repo = FakeWorkbenchRepo(sessions: const [_session]);
    final h = await _pump(tester, repo);
    h.wb.add(
      WorkbenchEventsReceived('ses_tl', [
        EventEntity(seq: 1, time: 100, type: 'turn/start', data: {'turn': 1}),
        EventEntity(
          seq: 2,
          time: 101,
          type: 'tool/call',
          data: {
            'name': 'shell',
            'argumentsRaw': '{"command":"go test ./..."}',
            'callId': 'c1',
            'turn': 1,
          },
        ),
        EventEntity(
          seq: 3,
          time: 102,
          type: 'tool/call',
          data: {
            'name': 'read',
            'argumentsRaw': '{"path":"a.go"}',
            'callId': 'c2',
            'turn': 1,
          },
        ),
      ]),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.textContaining('Running 1/2'), findsOneWidget);
    expect(find.textContaining('read · a.go'), findsOneWidget);

    h.wb.add(
      const WorkbenchEventsReceived('ses_tl', [
        EventEntity(
          seq: 4,
          time: 104,
          type: 'tool/result',
          data: {
            'callId': 'c1',
            'isError': true,
            'message': {
              'isError': true,
              'content': [
                {'type': 'text', 'text': 'boom'},
              ],
            },
          },
        ),
      ]),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.textContaining('1 failed'), findsOneWidget);
    expect(find.textContaining('boom'), findsOneWidget);
    await _close(tester, h);
  });

  testWidgets(
    'tool group summarizes completed steps without swallowing reasoning',
    (tester) async {
      final repo = FakeWorkbenchRepo(sessions: const [_session]);
      final h = await _pump(tester, repo);
      h.wb.add(
        const WorkbenchEventsReceived('ses_tl', [
          EventEntity(seq: 1, time: 100, type: 'turn/start', data: {'turn': 1}),
          EventEntity(
            seq: 2,
            time: 101,
            type: 'assistant/message',
            data: {
              'message': {
                'content': [
                  {
                    'type': 'reasoning',
                    'thinking': 'inspect the workspace first',
                  },
                ],
              },
            },
          ),
          EventEntity(
            seq: 3,
            time: 102,
            type: 'tool/call',
            data: {
              'name': 'read',
              'argumentsRaw': '{"path":"a.go"}',
              'callId': 'c1',
              'turn': 1,
            },
          ),
          EventEntity(
            seq: 4,
            time: 103,
            type: 'tool/call',
            data: {
              'name': 'read',
              'argumentsRaw': '{"path":"b.go"}',
              'callId': 'c2',
              'turn': 1,
            },
          ),
          EventEntity(
            seq: 5,
            time: 104,
            type: 'tool/call',
            data: {
              'name': 'edit',
              'argumentsRaw': '{"path":"c.go"}',
              'callId': 'c3',
              'turn': 1,
            },
          ),
          EventEntity(
            seq: 6,
            time: 105,
            type: 'tool/call',
            data: {
              'name': 'shell',
              'argumentsRaw': '{"command":"go test ./..."}',
              'callId': 'c4',
              'turn': 1,
            },
          ),
          EventEntity(
            seq: 7,
            time: 106,
            type: 'tool/result',
            data: {
              'callId': 'c1',
              'message': {
                'isError': false,
                'content': [
                  {'type': 'text', 'text': 'ok'},
                ],
              },
            },
          ),
          EventEntity(
            seq: 8,
            time: 107,
            type: 'tool/result',
            data: {
              'callId': 'c2',
              'message': {
                'isError': false,
                'content': [
                  {'type': 'text', 'text': 'ok'},
                ],
              },
            },
          ),
          EventEntity(
            seq: 9,
            time: 108,
            type: 'tool/result',
            data: {
              'callId': 'c3',
              'message': {
                'isError': false,
                'content': [
                  {'type': 'text', 'text': 'ok'},
                ],
              },
            },
          ),
          EventEntity(
            seq: 10,
            time: 109,
            type: 'tool/result',
            data: {
              'callId': 'c4',
              'message': {
                'isError': false,
                'content': [
                  {'type': 'text', 'text': 'ok'},
                ],
              },
            },
          ),
        ]),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.textContaining('Executed 4 steps'), findsOneWidget);
      expect(find.textContaining('read ×2 · edit · shell'), findsOneWidget);
      expect(find.text('Reasoning'), findsOneWidget);
      expect(find.text('inspect the workspace first'), findsNothing);
      await _close(tester, h);
    },
  );

  testWidgets(
    'policy, checkpoint, and loop guard notices render readable labels',
    (tester) async {
      final repo = FakeWorkbenchRepo(sessions: const [_session]);
      final h = await _pump(tester, repo);
      h.wb.add(
        const WorkbenchEventsReceived('ses_tl', [
          EventEntity(
            seq: 1,
            time: 100,
            type: 'user/message',
            data: {
              'content': [
                {
                  'type': 'text',
                  'text': '[policy] Approval policy is never: shell, webfetch, and MCP calls that require approval will be rejected without prompting.',
                },
              ],
              'source': {'kind': 'policy-notice'},
            },
          ),
          EventEntity(
            seq: 2,
            time: 101,
            type: 'user/message',
            data: {
              'content': [
                {
                  'type': 'text',
                  'text': '[budget] Step checkpoint reached after 24 steps. Continue the current task without repeating completed work.',
                },
              ],
              'source': {'kind': 'policy-notice'},
            },
          ),
          EventEntity(
            seq: 3,
            time: 102,
            type: 'user/message',
            data: {
              'content': [
                {
                  'type': 'text',
                  'text': '[loop-guard L2] no_progress: user answered Continue',
                },
              ],
              'source': {'kind': 'policy-notice'},
            },
          ),
        ]),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(
        find.text(
          'Approval policy: never (approval-gated commands are rejected)',
        ),
        findsOneWidget,
      );
      expect(
        find.text('Step checkpoint · 24 steps · continuing'),
        findsOneWidget,
      );
      expect(find.text('Loop guard · no progress · Continue'), findsOneWidget);
      expect(find.textContaining('[loop-guard L2]'), findsNothing);
      await _close(tester, h);
    },
  );

  testWidgets(
    'streaming content renders inline and thinking indicator shows before tokens',
    (tester) async {
      final repo = FakeWorkbenchRepo(sessions: const [_session]);
      final h = await _pump(tester, repo);
      h.wb.add(
        const WorkbenchEventsReceived('ses_tl', [
          EventEntity(seq: 1, time: 100, type: 'turn/start', data: {'turn': 1}),
        ]),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 30));
      expect(find.text('Thinking…'), findsOneWidget);
      h.wb.add(
        const WorkbenchStreamDeltasReceived(
          sessionId: 'ses_tl',
          textDelta: 'partial answer',
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 30));
      expect(find.text('Thinking…'), findsNothing);
      expect(find.textContaining('partial answer'), findsWidgets);
      await _close(tester, h);
    },
  );

  testWidgets(
    'goal progress renders above timeline and updates on completion',
    (tester) async {
      final repo = FakeWorkbenchRepo(sessions: const [_session]);
      final h = await _pump(tester, repo);
      h.wb.add(
        const WorkbenchEventsReceived('ses_tl', [
          EventEntity(seq: 1, time: 100, type: 'turn/start', data: {'turn': 1}),
          EventEntity(
            seq: 2,
            time: 101,
            type: 'goal/updated',
            data: {
              'goal': 'ship the desktop goal banner',
              'active': true,
              'rounds': 1,
              'maxRounds': 5,
              'turn': 1,
            },
          ),
        ]),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Goal in progress'), findsOneWidget);
      expect(find.text('rounds 1/5'), findsOneWidget);
      expect(find.text('ship the desktop goal banner'), findsOneWidget);

      h.wb.add(
        const WorkbenchEventsReceived('ses_tl', [
          EventEntity(
            seq: 3,
            time: 102,
            type: 'goal/updated',
            data: {
              'goal': 'ship the desktop goal banner',
              'active': false,
              'rounds': 1,
              'maxRounds': 5,
              'turn': 1,
            },
          ),
        ]),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Goal completed'), findsOneWidget);
      expect(find.text('Goal in progress'), findsNothing);
      await _close(tester, h);
    },
  );

  testWidgets('active goal exposes stop control and clears at host', (
    tester,
  ) async {
    final repo = FakeWorkbenchRepo(sessions: const [_session]);
    final h = await _pump(tester, repo);
    h.wb.add(
      const WorkbenchEventsReceived('ses_tl', [
        EventEntity(seq: 1, time: 100, type: 'turn/start', data: {'turn': 1}),
        EventEntity(
          seq: 2,
          time: 101,
          type: 'goal/updated',
          data: {
            'goal': 'ship the desktop goal banner',
            'active': true,
            'rounds': 1,
            'maxRounds': 5,
            'turn': 1,
          },
        ),
      ]),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    final stop = find.byKey(const ValueKey('goal_stop_btn'));
    expect(stop, findsOneWidget);
    expect(find.text('Stop goal'), findsOneWidget);

    repo.goalClearDelay = const Duration(milliseconds: 100);
    await tester.tap(stop);
    await tester.pump();
    expect(find.text('Stopping…'), findsOneWidget);
    expect(tester.widget<TextButton>(stop).onPressed, isNull);

    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump();
    expect(repo.clearGoalCalls, ['ses_tl']);
    expect(find.text('Goal in progress'), findsNothing);
    expect(stop, findsNothing);
    await _close(tester, h);
  });

  testWidgets('goal pause and resume controls round-trip', (tester) async {
    final repo = FakeWorkbenchRepo(sessions: const [_session]);
    final h = await _pump(tester, repo);
    h.wb.add(
      const WorkbenchEventsReceived('ses_tl', [
        EventEntity(seq: 1, time: 100, type: 'turn/start', data: {'turn': 1}),
        EventEntity(
          seq: 2,
          time: 101,
          type: 'goal/updated',
          data: {
            'goal': 'pause me while I think',
            'active': true,
            'paused': false,
            'rounds': 1,
            'maxRounds': 5,
            'turn': 1,
          },
        ),
      ]),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    final pause = find.byKey(const ValueKey('goal_pause_btn'));
    expect(pause, findsOneWidget);
    expect(find.text('Pause goal'), findsOneWidget);

    repo.goalClearDelay = const Duration(milliseconds: 100);
    await tester.tap(pause);
    await tester.pump();
    expect(find.text('Pausing…'), findsOneWidget);
    expect(
      tester
          .widget<TextButton>(find.byKey(const ValueKey('goal_stop_btn')))
          .onPressed,
      isNull,
    );

    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump();
    expect(repo.pauseGoalCalls, ['ses_tl']);
    expect(find.text('Goal paused'), findsOneWidget);
    expect(find.byKey(const ValueKey('goal_pause_btn')), findsNothing);

    final resume = find.byKey(const ValueKey('goal_resume_btn'));
    expect(resume, findsOneWidget);
    await tester.tap(resume);
    await tester.pump();
    expect(find.text('Resuming…'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump();
    expect(repo.resumeGoalCalls, ['ses_tl']);
    expect(find.text('Goal in progress'), findsOneWidget);
    expect(find.byKey(const ValueKey('goal_pause_btn')), findsOneWidget);
    await _close(tester, h);
  });

  testWidgets(
    'plan card approves via plan.approve control without forged user prompt',
    (tester) async {
      final repo = FakeWorkbenchRepo(
        sessions: const [_session],
        policyPreset: 'plan',
      );
      final h = await _pump(tester, repo);
      h.wb.add(
        const WorkbenchEventsReceived('ses_tl', [
          EventEntity(seq: 1, time: 100, type: 'turn/start', data: {'turn': 1}),
          EventEntity(
            seq: 2,
            time: 101,
            type: 'plan/updated',
            data: {
              'steps': [
                {'content': 'Inspect the code', 'status': 'completed'},
                {'content': 'Implement the fix', 'status': 'in_progress'},
                {'content': 'Verify the result', 'status': 'pending'},
              ],
              'explanation': 'Keep the change narrow and verifiable.',
              'turn': 1,
            },
          ),
        ]),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('Plan (1/3)'), findsOneWidget);
      expect(
        find.text('Keep the change narrow and verifiable.'),
        findsOneWidget,
      );
      expect(find.text('Inspect the code'), findsOneWidget);
      expect(find.textContaining('[x]'), findsNothing);
      final approve = find.byKey(const ValueKey('plan_approve_btn'));
      expect(approve, findsOneWidget);
      expect(find.text('Approve & build'), findsOneWidget);

      repo.planApproveDelay = const Duration(milliseconds: 100);
      await tester.tap(approve);
      await tester.pump();
      expect(find.text('Approving…'), findsOneWidget);
      expect(tester.widget<FilledButton>(approve).onPressed, isNull);

      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump();
      expect(repo.approvePlanCalls, const <String>['ses_tl']);
      expect(repo.modeCalls, isEmpty);
      expect(repo.promptCalls, isEmpty);
      expect(h.wb.state.session.preset, 'build');
      expect(approve, findsNothing);
      await _close(tester, h);
    },
  );

  testWidgets(
    'plan approve failure resets pending state and renders plan-approve input as system notice',
    (tester) async {
      final repo = FakeWorkbenchRepo(
        sessions: const [_session],
        policyPreset: 'plan',
      )..planApproveError = StateError('kernel unavailable');
      final h = await _pump(tester, repo);
      h.wb.add(
        const WorkbenchEventsReceived('ses_tl', [
          EventEntity(
            seq: 1,
            time: 100,
            type: 'plan/updated',
            data: {
              'steps': [
                {'content': 'Step one', 'status': 'pending'},
              ],
            },
          ),
          EventEntity(
            seq: 2,
            time: 101,
            type: 'user/message',
            data: {
              'content': [
                {
                  'type': 'text',
                  'text': 'Plan approved. Policy preset is now build.',
                },
              ],
              'source': {'kind': 'plan-approve'},
            },
          ),
        ]),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // plan-approve continuation renders as system notice, not a user bubble.
      expect(find.text('Plan approved · switched to build'), findsOneWidget);
      expect(
        find.text('Plan approved. Policy preset is now build.'),
        findsNothing,
      );

      await tester.tap(find.byKey(const ValueKey('plan_approve_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(repo.approvePlanCalls, const <String>['ses_tl']);
      expect(h.wb.state.session.planApprovalPending, isFalse);
      expect(h.wb.state.session.preset, 'plan');
      expect(repo.promptCalls, isEmpty);
      await _close(tester, h);
    },
  );

  testWidgets(
    'optimistic user bubble appears while sending and clears on user/message',
    (tester) async {
      final repo = FakeWorkbenchRepo(sessions: const [_session]);
      final h = await _pump(tester, repo);
      repo.promptDelay = const Duration(milliseconds: 300);
      final composer = find
          .descendant(
            of: find.byType(ComposerBar),
            matching: find.byType(TextField),
          )
          .first;
      await tester.tap(composer);
      await tester.pump();
      await tester.enterText(composer, 'hello optimistic');
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump(const Duration(milliseconds: 30));
      expect(h.wb.state.session.optimisticPrompt, 'hello optimistic');
      expect(find.textContaining('hello optimistic'), findsWidgets);
      await tester.pump(const Duration(milliseconds: 350));
      h.wb.add(
        const WorkbenchEventsReceived('ses_tl', [
          EventEntity(
            seq: 1,
            time: 100,
            type: 'user/message',
            data: {'text': 'hello optimistic', 'turn': 1},
          ),
        ]),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 30));
      expect(h.wb.state.session.optimisticPrompt, isNull);
      await _close(tester, h);
    },
  );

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

  testWidgets(
    'diff summary expands and collapses without unbounded constraint tween',
    (tester) async {
      final repo = _DiffWorkbenchRepo(
        sessions: const [_session],
        diff: const SnapshotDiffEntity(
          fromSnapshotId: 'snap_1',
          toSnapshotId: 'snap_2',
          paths: ['lib/a.dart'],
          diff:
              'diff --git a/lib/a.dart b/lib/a.dart\n'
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
      h.wb.add(
        const WorkbenchSnapshotDiffRequested(
          fromSnapshotId: 'snap_1',
          toSnapshotId: 'snap_2',
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final timeline = find.byType(TimelinePane);
      final summary = find.descendant(
        of: timeline,
        matching: find.text('1 file changed'),
      );
      expect(summary, findsOneWidget);
      expect(tester.takeException(), isNull);

      final footer = find.byKey(const ValueKey('timeline_docked_footer'));
      final composer = find.byType(ComposerBar);
      Rect findColumn(Finder root) => tester.getRect(
        find
            .descendant(
              of: root,
              matching: find.byWidgetPredicate(
                (w) =>
                    w is ConstrainedBox &&
                    w.constraints.maxWidth == RuyiLayout.composerMaxWidth,
              ),
            )
            .first,
      );
      final composerCol = findColumn(composer);
      final footerCol = findColumn(footer);
      expect(footerCol.left, closeTo(composerCol.left, 0.1));
      expect(footerCol.right, closeTo(composerCol.right, 0.1));
      expect(tester.getRect(summary).left, greaterThan(composerCol.left));

      await tester.tap(summary);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.takeException(), isNull);
      final fileName = find.text('a.dart');
      expect(fileName, findsOneWidget);
      final expandedRow = find
          .ancestor(of: fileName, matching: find.byType(InkWell))
          .first;
      expect(tester.getRect(expandedRow).left, closeTo(composerCol.left, 0.1));
      expect(
        tester.getRect(expandedRow).right,
        closeTo(composerCol.right, 0.1),
      );

      await tester.tap(summary);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.takeException(), isNull);
      expect(find.text('a.dart'), findsNothing);
      await _close(tester, h);
    },
  );

  testWidgets('markdown code block copy updates the button and clipboard', (
    tester,
  ) async {
    String? copiedText;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        final arguments = call.arguments as Map<Object?, Object?>;
        copiedText = arguments['text'] as String?;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );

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

  testWidgets('markdown code block scrolls horizontally for long lines', (
    tester,
  ) async {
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
        (widget) =>
            widget is SingleChildScrollView &&
            widget.scrollDirection == Axis.horizontal,
      ),
    );
    expect(horizontal, findsOneWidget);
    final scrollable = find.descendant(
      of: horizontal,
      matching: find.byType(Scrollable),
    );
    final position = tester.state<ScrollableState>(scrollable).position;
    expect(position.pixels, 0);
    expect(position.maxScrollExtent, greaterThan(0));

    await tester.drag(horizontal, const Offset(-200, 0));
    await tester.pumpAndSettle();
    expect(position.pixels, greaterThan(0));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'UX-01 docked footer does not overlap timeline and hides jump at bottom',
    (tester) async {
      final repo = FakeWorkbenchRepo(sessions: const [_session]);
      final h = await _pump(tester, repo);
      final events = <EventEntity>[
        for (var i = 1; i <= 40; i++) ...[
          EventEntity(
            seq: i * 2 - 1,
            time: 100 + i,
            type: 'user/message',
            data: {'text': 'Question $i', 'turn': i},
          ),
          EventEntity(
            seq: i * 2,
            time: 100 + i,
            type: 'assistant/message',
            data: {
              'turn': i,
              'message': {
                'content': [
                  {
                    'type': 'text',
                    'text': 'Answer line $i\n\nMore detail for item $i.',
                  },
                ],
              },
            },
          ),
        ],
      ];
      h.wb.add(WorkbenchEventsReceived('ses_tl', events));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final listView = find
          .descendant(
            of: find.byType(TimelinePane),
            matching: find.byType(ListView),
          )
          .first;
      final scrollable = find
          .descendant(of: listView, matching: find.byType(Scrollable))
          .first;
      final pos = tester.state<ScrollableState>(scrollable).position;
      expect(pos.maxScrollExtent, greaterThan(0));

      // Scroll to the middle -> docked footer appears with Jump to latest.
      pos.jumpTo(pos.maxScrollExtent / 2);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final footer = find.byKey(const ValueKey('timeline_docked_footer'));
      expect(footer, findsOneWidget);
      expect(find.text('Jump to latest'), findsOneWidget);

      final listRect = tester.getRect(listView);
      final footerRect = tester.getRect(footer);
      expect(footerRect.top, greaterThanOrEqualTo(listRect.bottom - 1.5));

      // Scroll to bottom -> Jump to latest disappears.
      pos.jumpTo(pos.maxScrollExtent);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Jump to latest'), findsNothing);
      await _close(tester, h);
    },
  );

  testWidgets(
    'UX-02 denied approval collapses into tool card with user-friendly summary',
    (tester) async {
      final repo = FakeWorkbenchRepo(sessions: const [_session]);
      final h = await _pump(tester, repo);
      h.wb.add(
        const WorkbenchEventsReceived('ses_tl', [
          EventEntity(seq: 1, time: 100, type: 'turn/start', data: {'turn': 1}),
          EventEntity(
            seq: 2,
            time: 101,
            type: 'tool/call',
            data: {
              'name': 'shell',
              'argumentsRaw': '{"command":"ls web/src/game"}',
              'callId': 'c_deny',
              'turn': 1,
            },
          ),
          EventEntity(
            seq: 3,
            time: 102,
            type: 'approval/asked',
            data: {
              'approvalId': 'a_deny',
              'toolName': 'shell',
              'resource': 'ls web/src/game',
              'turn': 1,
            },
          ),
          EventEntity(
            seq: 4,
            time: 103,
            type: 'approval/decided',
            data: {'approvalId': 'a_deny', 'outcome': 'rejected', 'turn': 1},
          ),
          EventEntity(
            seq: 5,
            time: 104,
            type: 'tool/result',
            data: {
              'callId': 'c_deny',
              'isError': true,
              'message': {
                'isError': true,
                'content': [
                  {
                    'type': 'text',
                    'text': 'PERMISSION_DENIED: approval outcome rejected',
                  },
                ],
              },
            },
          ),
        ]),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // Single deduplicated shell tool card with Denied badge.
      expect(find.text('shell'), findsOneWidget);
      expect(find.text('Denied'), findsOneWidget);
      expect(find.textContaining('Denied by approval policy'), findsOneWidget);
      expect(find.textContaining('PERMISSION_DENIED'), findsNothing);

      // Expanding Details reveals the raw protocol error.
      await tester.tap(find.text('Details'));
      await tester.pump();
      expect(find.textContaining('PERMISSION_DENIED'), findsOneWidget);
      await _close(tester, h);
    },
  );

  testWidgets(
    'budget stop and repeated approval denial render actionable timeline cards',
    (tester) async {
      final repo = FakeWorkbenchRepo(sessions: const [_session]);
      final h = await _pump(tester, repo);
      h.wb.add(
        const WorkbenchEventsReceived('ses_tl', [
          EventEntity(
            seq: 1,
            time: 100,
            type: 'policy/set',
            data: {'key': 'approval', 'value': 'never'},
          ),
          EventEntity(seq: 2, time: 101, type: 'turn/start', data: {'turn': 1}),
          EventEntity(
            seq: 3,
            time: 102,
            type: 'approval/asked',
            data: {
              'approvalId': 'a1',
              'toolName': 'shell',
              'resource': 'git status',
              'turn': 1,
            },
          ),
          EventEntity(
            seq: 4,
            time: 103,
            type: 'approval/decided',
            data: {'approvalId': 'a1', 'outcome': 'rejected', 'turn': 1},
          ),
          EventEntity(
            seq: 5,
            time: 104,
            type: 'approval/asked',
            data: {
              'approvalId': 'a2',
              'toolName': 'shell',
              'resource': 'git log',
              'turn': 1,
            },
          ),
          EventEntity(
            seq: 6,
            time: 105,
            type: 'approval/decided',
            data: {'approvalId': 'a2', 'outcome': 'rejected', 'turn': 1},
          ),
          EventEntity(
            seq: 7,
            time: 106,
            type: 'loop/tripped',
            data: {
              'rule': 'token_budget',
              'detail': 'turn token budget exhausted (230808/200000)',
              'action': 'L3',
            },
          ),
          EventEntity(
            seq: 8,
            time: 107,
            type: 'turn/end',
            data: {'turn': 1, 'reason': 'budget'},
          ),
        ]),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('Turn budget exhausted'), findsOneWidget);
      expect(
        find.textContaining('Effective tokens exceeded the turn budget'),
        findsOneWidget,
      );
      expect(find.text('Approval blocked this turn'), findsOneWidget);
      expect(
        find.textContaining('approval-required action(s) were not executed'),
        findsOneWidget,
      );
      expect(find.text('Switch to Ask'), findsOneWidget);
      expect(find.textContaining('230808/200000'), findsNothing);
      await tester.tap(find.text('Technical details').first);
      await tester.pump();
      expect(find.textContaining('230808/200000'), findsOneWidget);
      await _close(tester, h);
    },
  );

  testWidgets(
    'cache cold start shows cause and first-request cost in timeline',
    (tester) async {
      final repo = FakeWorkbenchRepo(sessions: const [_session]);
      final h = await _pump(tester, repo);
      h.wb.add(
        const WorkbenchEventsReceived('ses_tl', [
          EventEntity(seq: 1, time: 100, type: 'turn/start', data: {'turn': 1}),
          EventEntity(
            seq: 2,
            time: 101,
            type: 'request/header',
            data: {
              'turn': 1,
              'startsSeries': true,
              'seriesId': 's4',
              'reason': 'change',
              'changeReason': 'route',
              'header': {
                'config': {'model': 'magpie/opencode-go/deepseek-v4.1-flash'},
              },
            },
          ),
          EventEntity(
            seq: 3,
            time: 102,
            type: 'assistant/message',
            data: {
              'turn': 1,
              'message': {
                'model': 'magpie/opencode-go/deepseek-v4.1-flash',
                'content': [
                  {'type': 'text', 'text': 'continuing'},
                ],
              },
              'usage': {
                'inputTokens': 90972,
                'cacheReadTokens': 0,
                'outputTokens': 911,
                'durationMs': 1200,
              },
            },
          ),
          EventEntity(
            seq: 4,
            time: 103,
            type: 'turn/end',
            data: {'turn': 1, 'reason': 'completed'},
          ),
        ]),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final headerCard = h.wb.state.session.cards.firstWhere(
        (c) => c.title == 'request/header',
      );
      expect(headerCard.inputTokens, 90972);
      expect(headerCard.kind, TimelineCardKind.audit);
      expect(find.textContaining('Request series'), findsNothing);

      h.wb.add(const WorkbenchAuditVisibilityChanged(true));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.textContaining('Request series'), findsOneWidget);
      expect(find.textContaining('model or thinking changed'), findsOneWidget);
      expect(find.textContaining('first request 91.0k'), findsOneWidget);
      expect(find.textContaining('uncached 91.0k'), findsOneWidget);
      expect(find.text('Cache 0%'), findsOneWidget);
      await _close(tester, h);
    },
  );

  testWidgets('compaction marker previews and expands the retained summary', (
    tester,
  ) async {
    final repo = FakeWorkbenchRepo(sessions: const [_session]);
    final h = await _pump(tester, repo);
    const summary =
        'Goal: finish the migration.\nFiles: a.go, b.go.\nNext: run tests.';
    h.wb.add(
      const WorkbenchEventsReceived('ses_tl', [
        EventEntity(seq: 1, time: 100, type: 'turn/start', data: {'turn': 1}),
        EventEntity(
          seq: 2,
          time: 101,
          type: 'compaction/summary',
          data: {
            'turn': 1,
            'strategy': 'model',
            'replacedSeqs': [0, 1],
            'beforeTokens': 97000,
            'contextWindow': 128000,
            'summary': summary,
          },
        ),
        EventEntity(
          seq: 3,
          time: 102,
          type: 'turn/end',
          data: {'turn': 1, 'reason': 'completed'},
        ),
      ]),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.textContaining('Context compacted (model)'), findsOneWidget);
    expect(find.text('Compaction summary'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('compaction-summary-collapsed-2')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('compaction-summary-expanded-2')),
      findsNothing,
    );

    await tester.tap(find.byKey(const ValueKey('compaction-summary-toggle-2')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('compaction-summary-collapsed-2')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('compaction-summary-expanded-2')),
      findsOneWidget,
    );
    expect(find.text(summary), findsOneWidget);
    await _close(tester, h);
  });

  testWidgets(
    'UX-04/05 markdown code block wrap toggle and table render cleanly',
    (tester) async {
      final longLine = 'echo "${List.filled(18, '0123456789').join(' ')}"';
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          theme: buildRuyiLightTheme(),
          home: Scaffold(
            body: SizedBox(
              width: 340,
              child: SingleChildScrollView(
                child: FormattedMarkdownBody(
                  body:
                      '```bash\n$longLine\n```\n\n'
                      '| Module | Description |\n'
                      '| --- | --- |\n'
                      '| Renderer | Long description that wraps cleanly without overflowing the viewport |\n',
                  parseFences: true,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.byType(Scrollbar), findsWidgets);

      // Before Wrap: horizontal SingleChildScrollView exists for both code and table.
      final horizontalFinder = find.descendant(
        of: find.byType(FormattedMarkdownBody),
        matching: find.byWidgetPredicate(
          (w) =>
              w is SingleChildScrollView &&
              w.scrollDirection == Axis.horizontal,
        ),
      );
      expect(horizontalFinder, findsNWidgets(2));

      // Toggle Wrap -> code block removes its horizontal scroll view.
      await tester.tap(find.text('Wrap'));
      await tester.pump();
      expect(horizontalFinder, findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'UX-12 assistant copy feedback and overflow menu expose Retry and Fork here',
    (tester) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async => null,
      );
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );

      final repo = FakeWorkbenchRepo(sessions: const [_session]);
      final h = await _pump(tester, repo);
      h.wb.add(
        const WorkbenchEventsReceived('ses_tl', [
          EventEntity(
            seq: 1,
            time: 100,
            type: 'user/message',
            data: {'text': 'Say hi', 'turn': 1},
          ),
          EventEntity(
            seq: 2,
            time: 101,
            type: 'assistant/message',
            data: {
              'turn': 1,
              'message': {
                'content': [
                  {'type': 'text', 'text': 'Hello world'},
                ],
              },
            },
          ),
        ]),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // Last assistant message action bar is visible without hover.
      final copyBtn = find.text('Copy').last;
      expect(copyBtn, findsOneWidget);
      await tester.tap(copyBtn);
      await tester.pump();
      expect(find.text('Copied'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 1450));
      expect(find.text('Copied'), findsNothing);

      // Overflow menu reveals Retry and Fork here.
      await tester.tap(find.byTooltip('More actions').last);
      await tester.pumpAndSettle();
      expect(find.text('Retry'), findsOneWidget);
      expect(find.text('Fork here'), findsOneWidget);
      await _close(tester, h);
    },
  );

  testWidgets(
    'UX-14 InspectorEmptyState renders icon, title, and description',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          theme: buildRuyiLightTheme(),
          home: const Scaffold(
            body: InspectorEmptyState(
              icon: RuyiIcons.fileDiff,
              title: 'No file differences',
              description:
                  'Switch scope above or select another snapshot to compare.',
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('No file differences'), findsOneWidget);
      expect(
        find.text('Switch scope above or select another snapshot to compare.'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'UX-03 cancelled attempt shows quiet Stopped state and error hides details',
    (tester) async {
      final repo = FakeWorkbenchRepo(sessions: const [_session]);
      final h = await _pump(tester, repo);
      h.wb.add(
        const WorkbenchEventsReceived('ses_tl', [
          EventEntity(
            seq: 1,
            time: 100,
            type: 'user/message',
            data: {'text': 'Run query', 'turn': 1},
          ),
          EventEntity(
            seq: 2,
            time: 101,
            type: 'assistant/attempt',
            data: {
              'turn': 1,
              'status': 'error',
              'failure': {'code': 'CANCELLED', 'message': 'context canceled'},
            },
          ),
          EventEntity(
            seq: 3,
            time: 102,
            type: 'assistant/attempt',
            data: {
              'turn': 1,
              'status': 'error',
              'failure': {
                'code': 'PROVIDER_ERROR',
                'message': 'request timeout',
              },
            },
          ),
        ]),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('Stopped'), findsOneWidget);
      expect(find.text('Request timed out'), findsOneWidget);
      expect(find.text('PROVIDER_ERROR: request timeout'), findsNothing);

      await tester.tap(find.text('Technical details').last);
      await tester.pump();
      expect(find.text('PROVIDER_ERROR: request timeout'), findsOneWidget);
      await _close(tester, h);
    },
  );

  testWidgets(
    'UX-08 audit card shows friendly snapshot label and expands raw detail',
    (tester) async {
      final repo = FakeWorkbenchRepo(sessions: const [_session]);
      final h = await _pump(tester, repo);
      h.wb.add(const WorkbenchAuditVisibilityChanged(true));
      h.wb.add(
        const WorkbenchEventsReceived('ses_tl', [
          EventEntity(
            seq: 1,
            time: 100,
            type: 'effect/intent',
            data: {
              'turn': 1,
              'effectId': 'eff_1',
              'kind': 'Snapshot',
              'callId': 'snapshot_post',
            },
          ),
          EventEntity(
            seq: 2,
            time: 101,
            type: 'effect/outcome',
            data: {
              'turn': 1,
              'effectId': 'eff_1',
              'kind': 'Snapshot',
              'status': 'ok',
              'result': {'snapshotId': 'snap_1234567890'},
            },
          ),
        ]),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('Post-edit snapshot'), findsOneWidget);
      expect(
        find.textContaining('effect/Snapshot · toolCall:snapshot_post'),
        findsNothing,
      );

      await tester.tap(find.text('Post-edit snapshot'));
      await tester.pump();
      expect(
        find.textContaining('effect/Snapshot · toolCall:snapshot_post'),
        findsOneWidget,
      );
      await _close(tester, h);
    },
  );

  testWidgets(
    'subagent tool card shows step summary, preview, and structured trace',
    (tester) async {
      final repo = FakeWorkbenchRepo(sessions: const [_session]);
      final h = await _pump(tester, repo);
      h.wb.add(
        const WorkbenchEventsReceived('ses_tl', [
          EventEntity(seq: 1, time: 100, type: 'turn/start', data: {'turn': 1}),
          EventEntity(
            seq: 2,
            time: 101,
            type: 'tool/call',
            data: {
              'turn': 1,
              'callId': 'c1',
              'name': 'subagent',
              'argumentsRaw': '{"task":"find answer"}',
            },
          ),
          EventEntity(
            seq: 3,
            time: 102,
            type: 'subagent/started',
            data: {
              'parentCallId': 'c1',
              'taskId': 'sub_1_1_2',
              'turn': 1,
              'parentStep': 1,
              'mode': 'read',
              'maxSteps': 4,
              'task': 'find answer',
            },
          ),
          EventEntity(
            seq: 4,
            time: 103,
            type: 'subagent/step',
            data: {
              'parentCallId': 'c1',
              'taskId': 'sub_1_1_2',
              'turn': 1,
              'step': 1,
              'finishReason': 'tool_calls',
              'text': '',
              'toolCallCount': 1,
            },
          ),
          EventEntity(
            seq: 5,
            time: 104,
            type: 'subagent/tool-call',
            data: {
              'parentCallId': 'c1',
              'taskId': 'sub_1_1_2',
              'turn': 1,
              'step': 1,
              'childCallId': 'cc1',
              'name': 'read',
              'argumentsRaw': '{"path":"secret.txt"}',
            },
          ),
          EventEntity(
            seq: 6,
            time: 105,
            type: 'subagent/tool-result',
            data: {
              'parentCallId': 'c1',
              'taskId': 'sub_1_1_2',
              'turn': 1,
              'step': 1,
              'childCallId': 'cc1',
              'name': 'read',
              'ok': true,
              'text': 'answer is 42',
              'failureCode': '',
            },
          ),
          EventEntity(
            seq: 7,
            time: 106,
            type: 'subagent/step',
            data: {
              'parentCallId': 'c1',
              'taskId': 'sub_1_1_2',
              'turn': 1,
              'step': 2,
              'finishReason': 'stop',
              'text': 'child summary',
              'toolCallCount': 0,
            },
          ),
          EventEntity(
            seq: 8,
            time: 107,
            type: 'subagent/completed',
            data: {
              'parentCallId': 'c1',
              'taskId': 'sub_1_1_2',
              'turn': 1,
              'mode': 'read',
              'ok': true,
              'code': '',
              'steps': 2,
              'wrote': false,
              'summary': 'child summary',
            },
          ),
        ]),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('Subagent · 2 steps · 1 tool'), findsOneWidget);
      await tester.tap(find.text('subagent'));
      await tester.pump();
      expect(
        find.textContaining('✓ subagent completed · read · 2 steps'),
        findsOneWidget,
      );
      expect(find.textContaining('subagent started'), findsNothing);

      final traceToggleFinder = find.byKey(const ValueKey('subagent-trace-toggle'));
      final traceSemFinder = find
          .ancestor(
            of: traceToggleFinder,
            matching: find.byWidgetPredicate(
              (w) => w is Semantics && w.properties.expanded != null,
            ),
          )
          .first;
      expect(tester.widget<Semantics>(traceSemFinder).properties.expanded, isFalse);
      final traceToggle = tester.widget<InkWell>(traceToggleFinder);
      traceToggle.onTap?.call();
      await tester.pump();
      expect(tester.widget<Semantics>(traceSemFinder).properties.expanded, isTrue);
      expect(find.textContaining('subagent started'), findsOneWidget);
      expect(find.textContaining('read (secret.txt)'), findsOneWidget);
      expect(find.textContaining('read ok: answer is 42'), findsOneWidget);
      await _close(tester, h);
    },
  );

  testWidgets('background job and question notices render readable labels', (
    tester,
  ) async {
    final repo = FakeWorkbenchRepo(sessions: const [_session]);
    final h = await _pump(tester, repo);
    h.wb.add(
      const WorkbenchEventsReceived('ses_tl', [
        EventEntity(seq: 1, time: 100, type: 'turn/start', data: {'turn': 1}),
        EventEntity(
          seq: 2,
          time: 101,
          type: 'job/started',
          data: {'jobId': 'job_1', 'kind': 'shell'},
        ),
        EventEntity(
          seq: 3,
          time: 102,
          type: 'job/exited',
          data: {'jobId': 'job_1', 'exitCode': 0},
        ),
        EventEntity(
          seq: 4,
          time: 103,
          type: 'job/started',
          data: {'jobId': 'job_2', 'kind': 'shell'},
        ),
        EventEntity(
          seq: 5,
          time: 104,
          type: 'job/exited',
          data: {'jobId': 'job_2', 'exitCode': 7},
        ),
        EventEntity(
          seq: 6,
          time: 105,
          type: 'job/killed',
          data: {'jobId': 'job_2'},
        ),
        EventEntity(
          seq: 7,
          time: 106,
          type: 'question/asked',
          data: {'question': 'Which file should I edit?'},
        ),
      ]),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('Background job started · shell · job_1'), findsOneWidget);
    expect(find.text('Background job finished · job_1'), findsOneWidget);
    expect(find.text('Background job failed (exit 7) · job_2'), findsOneWidget);
    expect(find.text('Background job stopped · job_2'), findsOneWidget);
    expect(find.text('Question · Which file should I edit?'), findsOneWidget);
    await _close(tester, h);
  });

  testWidgets(
    'timeline uses one shared SelectionArea across cards for cross-card selection',
    (tester) async {
      final repo = FakeWorkbenchRepo(sessions: const [_session]);
      final h = await _pump(tester, repo);
      h.wb.add(
        WorkbenchEventsReceived('ses_tl', const [
          EventEntity(
            seq: 1,
            time: 101,
            type: 'user/message',
            data: {'text': 'First user question', 'turn': 1},
          ),
          EventEntity(
            seq: 2,
            time: 102,
            type: 'assistant/message',
            data: {
              'turn': 1,
              'message': {
                'content': [
                  {'type': 'text', 'text': 'First assistant answer'},
                ],
              },
            },
          ),
          EventEntity(
            seq: 3,
            time: 103,
            type: 'user/message',
            data: {'text': 'Second user question', 'turn': 2},
          ),
        ]),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final areaFinder = find.descendant(
        of: find.byType(TimelinePane),
        matching: find.byType(SelectionArea),
      );
      expect(areaFinder, findsOneWidget);
      final areaElement = tester.element(areaFinder);
      final ctx1 = find.text('First user question', findRichText: true).first;
      final ctx2 = find.text('Second user question', findRichText: true).first;
      expect(ctx1.evaluate(), isNotEmpty);
      expect(ctx2.evaluate(), isNotEmpty);
      expect(
        find.ancestor(
          of: ctx1,
          matching: find.byWidget(areaFinder.evaluate().single.widget),
        ),
        findsOneWidget,
      );
      expect(
        find.ancestor(
          of: ctx2,
          matching: find.byWidget(areaFinder.evaluate().single.widget),
        ),
        findsOneWidget,
      );
      expect(areaElement, isNotNull);
      await _close(tester, h);
    },
  );
}
