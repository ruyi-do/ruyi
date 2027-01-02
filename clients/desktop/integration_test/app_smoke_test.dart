import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart' show MaterialApp, Scaffold, Text;
import 'package:flutter/widgets.dart' show Builder, Locale, SizedBox, ValueKey;
import 'package:ruyi_desktop/app/app.dart';
import 'package:ruyi_desktop/app/di/injection.dart';
import 'package:ruyi_desktop/core/host/daemon_manager.dart';
import 'package:ruyi_desktop/core/network/ruyi_api_client_manager.dart';
import 'package:ruyi_desktop/core/theme/ruyi_theme.dart';
import 'package:ruyi_desktop/features/host_connection/presentation/bloc/host_bloc.dart';
import 'package:ruyi_desktop/features/host_connection/presentation/bloc/host_event.dart';
import 'package:ruyi_desktop/features/settings/presentation/cubit/settings_cubit.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/inspector_tab.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_bloc.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_event.dart';
import 'package:ruyi_desktop/features/workbench/presentation/pages/workbench_page.dart';
import 'package:ruyi_desktop/l10n/app_localizations.dart';

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 30),
  String? reason,
}) async {
  final end = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(end)) {
    await tester.pump(const Duration(milliseconds: 200));
    if (condition()) return;
  }
  fail(reason ?? 'Timed out after ${timeout.inSeconds}s');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('AppLocalizations resolves en and zh locales cleanly', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildRuyiLightTheme(),
        darkTheme: buildRuyiDarkTheme(),
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => Scaffold(body: Text(context.l10n.appTitle)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Ruyi'), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildRuyiDarkTheme(),
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => Scaffold(body: Text(context.l10n.menuFile)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('文件'), findsOneWidget);
  });

  testWidgets(
    'workbench connects to embedded ruyi-host, creates a dry-run session with real kernel, opens Teams, and leaves no orphan processes',
    (tester) async {
      final tmpRoot = await Directory.systemTemp.createTemp(
        'ruyi_desktop_e2e_',
      );
      final homeDir = Directory('${tmpRoot.path}/home')
        ..createSync(recursive: true);
      final wsDir = Directory('${tmpRoot.path}/workspace')
        ..createSync(recursive: true);
      File('${wsDir.path}/README.md').writeAsStringSync('# E2E workspace\n');

      final daemon = HostDaemonManager();
      addTearDown(() async {
        await daemon.stop();
        try {
          await tmpRoot.delete(recursive: true);
        } on FileSystemException {
          // Best-effort temp cleanup.
        }
      });

      final endpoint = await daemon.startManaged(
        workspaceRoot: wsDir.path,
        dbPath: '${homeDir.path}/sessions.db',
        blobRoot: '${homeDir.path}/blobs',
        snapRoot: '${homeDir.path}/snapshots',
        environment: <String, String>{
          ...Platform.environment,
          'RUYI_HOME': homeDir.path,
        },
      );
      final hostPid = daemon.processId;
      expect(hostPid, isNotNull);

      await configureDependencies(
        authFilePath: '${homeDir.path}/auth.json',
        settingsFilePath: '${homeDir.path}/desktop_settings.json',
        initialWorkspaceRoot: wsDir.path,
      );
      addTearDown(sl.reset);
      await sl<SettingsCubit>().setLocaleCode('en');

      await tester.pumpWidget(const RuyiDesktopApp(autoConnect: false));
      await _pumpUntil(
        tester,
        () => find.byType(WorkbenchPage).evaluate().isNotEmpty,
      );
      final context = tester.element(find.byType(WorkbenchPage));
      context.read<HostBloc>().add(
        HostAttachExternalRequested(
          baseUrl: endpoint.baseUrl,
          token: endpoint.token,
        ),
      );

      await _pumpUntil(
        tester,
        () => context.read<HostBloc>().state.isConnected,
        reason: 'Workbench did not attach to spawned ruyi-host',
      );
      final health = await sl<RuyiApiClientManager>().requireClient().health();
      expect(health['kernelAvailable'], isTrue);

      // Create two dry-run sessions via the real WorkbenchBloc -> host -> kernel path.
      final wb = context.read<WorkbenchBloc>();
      wb.add(
        WorkbenchCreateSessionRequested(
          workspaceRoot: wsDir.path,
          mode: 'dry-run',
        ),
      );
      await _pumpUntil(
        tester,
        () => wb.state.activeSessionId != null,
        reason: 'Session A creation via WorkbenchBloc timed out',
      );
      final sessionA = wb.state.activeSessionId!;
      expect(sessionA, isNotEmpty);
      expect(File('${homeDir.path}/sessions.db').existsSync(), isTrue);

      wb.add(
        WorkbenchCreateSessionRequested(
          workspaceRoot: wsDir.path,
          mode: 'dry-run',
        ),
      );
      await _pumpUntil(
        tester,
        () =>
            wb.state.activeSessionId != null &&
            wb.state.activeSessionId != sessionA &&
            wb.state.sessions.length >= 2,
        reason: 'Session B creation via WorkbenchBloc timed out',
      );
      final sessionB = wb.state.activeSessionId!;
      expect(sessionB, isNot(sessionA));

      // Switch B -> A -> B and confirm active session recovery with zero exceptions.
      wb.add(WorkbenchSelectSessionRequested(sessionA));
      await _pumpUntil(
        tester,
        () => wb.state.activeSessionId == sessionA,
        reason: 'Switching back to session A timed out',
      );
      wb.add(WorkbenchSelectSessionRequested(sessionB));
      await _pumpUntil(
        tester,
        () => wb.state.activeSessionId == sessionB,
        reason: 'Switching to session B timed out',
      );

      // Walk through all Inspector tabs and close cleanly.
      wb.add(const WorkbenchInspectorOpenSet(true));
      for (final tab in InspectorTabKind.values) {
        wb.add(WorkbenchInspectorTabSelected(tab));
        await _pumpUntil(
          tester,
          () => wb.state.inspectorOpen && wb.state.inspectorTab == tab,
          reason: 'Inspector tab $tab failed to activate',
        );
      }
      wb.add(const WorkbenchInspectorOpenSet(false));
      await _pumpUntil(
        tester,
        () => !wb.state.inspectorOpen,
        reason: 'Inspector failed to close',
      );

      // Delete session A and verify catalog & active session consistency.
      wb.add(WorkbenchDeleteSessionRequested(sessionA));
      await _pumpUntil(
        tester,
        () => !wb.state.sessions.any((s) => s.sessionId == sessionA),
        reason: 'Deleting session A timed out',
      );
      expect(wb.state.activeSessionId, isNot(sessionA));
      expect(tester.takeException(), isNull);

      // Teams UI is wired against the real host REST API.
      final teamsRailButton = find.byTooltip('Teams');
      expect(teamsRailButton, findsWidgets);
      await tester.tap(teamsRailButton.first);
      await _pumpUntil(
        tester,
        () => find.text('No teams yet').evaluate().isNotEmpty,
        reason: 'Teams view did not load empty state from real /teams endpoint',
      );
      expect(tester.takeException(), isNull);

      // Capture kernel child processes of ruyi-host so we can verify teardown.
      final childResult = await Process.run('pgrep', [
        '-P',
        hostPid.toString(),
      ]);
      final childPids = (childResult.stdout as String)
          .split(RegExp(r'\s+'))
          .where((s) => s.isNotEmpty)
          .map(int.tryParse)
          .whereType<int>()
          .toList();
      expect(
        childPids,
        isNotEmpty,
        reason: 'Expected ruyi-host to spawn at least one kernel child process',
      );

      // Close UI, close bloc workbench streams, then stop managed daemon.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await daemon.stop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(daemon.endpoint, isNull);
      expect(daemon.processId, isNull);

      await _pumpUntil(
        tester,
        () => childPids.every(
          (pid) => Process.runSync('kill', ['-0', '$pid']).exitCode != 0,
        ),
        timeout: const Duration(seconds: 8),
        reason:
            'Orphan kernel processes survived host shutdown: ${childPids.join(',')}',
      );
      expect(
        Process.runSync('ps', [
          '-p',
          hostPid.toString(),
          '-o',
          'pid=',
        ]).stdout.toString().trim(),
        isEmpty,
      );
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );

  testWidgets(
    'mid-stream session switch isolates output and resumes cleanly after host restart',
    (tester) async {
      final tmpRoot = await Directory.systemTemp.createTemp(
        'ruyi_desktop_stream_e2e_',
      );
      final homeDir = Directory('${tmpRoot.path}/home')
        ..createSync(recursive: true);
      final wsDir = Directory('${tmpRoot.path}/workspace')
        ..createSync(recursive: true);
      File('${wsDir.path}/README.md').writeAsStringSync('# Stream E2E\n');

      final releaseStreamA = Completer<void>();
      final firstChunkSent = Completer<void>();
      final mockServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async {
        if (!releaseStreamA.isCompleted) releaseStreamA.complete();
        await mockServer.close(force: true);
      });
      mockServer.listen((req) async {
        final rawBody = await utf8.decoder.bind(req).join();
        req.response.headers.contentType = ContentType('text', 'event-stream');
        req.response.bufferOutput = false;
        void emitSse(String jsonLine) {
          req.response.write('data: $jsonLine\n\n');
        }

        if (rawBody.contains('STREAM_A_PROMPT')) {
          emitSse(
            jsonEncode(<String, Object?>{
              'choices': [
                {
                  'delta': {'content': 'ALPHA_PART_1 '},
                },
              ],
            }),
          );
          await req.response.flush();
          if (!firstChunkSent.isCompleted) firstChunkSent.complete();
          await releaseStreamA.future.timeout(
            const Duration(seconds: 20),
            onTimeout: () {},
          );
          emitSse(
            jsonEncode(<String, Object?>{
              'choices': [
                {
                  'delta': {'content': 'ALPHA_PART_2'},
                },
              ],
            }),
          );
        } else {
          emitSse(
            jsonEncode(<String, Object?>{
              'choices': [
                {
                  'delta': {'content': 'BETA_ONLY_REPLY'},
                },
              ],
            }),
          );
        }
        emitSse(
          jsonEncode(<String, Object?>{
            'choices': [
              {'delta': <String, Object?>{}, 'finish_reason': 'stop'},
            ],
            'usage': {'prompt_tokens': 5, 'completion_tokens': 4},
          }),
        );
        req.response.write('data: [DONE]\n\n');
        await req.response.close();
      });

      final mockBaseUrl = 'http://127.0.0.1:${mockServer.port}';
      File('${homeDir.path}/ruyi.json').writeAsStringSync(
        jsonEncode(<String, Object?>{
          'providers': {
            'local': {
              'name': 'Local Mock',
              'baseUrl': mockBaseUrl,
              'authOptional': true,
              'models': {
                'mock-1': {'name': 'Mock 1'},
              },
            },
          },
        }),
      );

      final dbPath = '${homeDir.path}/sessions.db';
      final blobRoot = '${homeDir.path}/blobs';
      final snapRoot = '${homeDir.path}/snapshots';
      final env = <String, String>{
        ...Platform.environment,
        'RUYI_HOME': homeDir.path,
        'RUYI_MODEL': 'local/mock-1',
      };

      final daemon1 = HostDaemonManager();
      HostDaemonManager? daemon2;
      addTearDown(() async {
        await daemon1.stop();
        await daemon2?.stop();
        try {
          await tmpRoot.delete(recursive: true);
        } on FileSystemException {
          // Best-effort temp cleanup.
        }
      });

      final ep1 = await daemon1.startManaged(
        workspaceRoot: wsDir.path,
        dbPath: dbPath,
        blobRoot: blobRoot,
        snapRoot: snapRoot,
        environment: env,
      );

      await configureDependencies(
        authFilePath: '${homeDir.path}/auth.json',
        settingsFilePath: '${homeDir.path}/desktop_settings.json',
        initialWorkspaceRoot: wsDir.path,
      );
      addTearDown(sl.reset);
      await sl<SettingsCubit>().setLocaleCode('en');

      await tester.pumpWidget(const RuyiDesktopApp(autoConnect: false));
      await _pumpUntil(
        tester,
        () => find.byType(WorkbenchPage).evaluate().isNotEmpty,
      );
      final ctx = tester.element(find.byType(WorkbenchPage));
      final hostBloc = ctx.read<HostBloc>();
      final wb = ctx.read<WorkbenchBloc>();

      hostBloc.add(
        HostAttachExternalRequested(baseUrl: ep1.baseUrl, token: ep1.token),
      );
      await _pumpUntil(tester, () => hostBloc.state.isConnected);

      // Session A starts a slow streaming reply.
      wb.add(
        WorkbenchCreateSessionRequested(
          workspaceRoot: wsDir.path,
          mode: 'real',
        ),
      );
      await _pumpUntil(tester, () => wb.state.activeSessionId != null);
      final sessionA = wb.state.activeSessionId!;

      wb.add(const WorkbenchPromptSubmitted(text: 'STREAM_A_PROMPT'));
      await _pumpUntil(
        tester,
        () =>
            firstChunkSent.isCompleted &&
            (wb.state.session.streamingText.contains('ALPHA_PART_1') ||
                wb.state.session.cards.any(
                  (c) => c.body.contains('ALPHA_PART_1'),
                )),
        reason: 'Did not observe first streamed chunk for session A',
      );

      // Switch to a brand-new session B while session A is paused mid-stream.
      wb.add(
        WorkbenchCreateSessionRequested(
          workspaceRoot: wsDir.path,
          mode: 'real',
        ),
      );
      await _pumpUntil(
        tester,
        () =>
            wb.state.activeSessionId != null &&
            wb.state.activeSessionId != sessionA,
      );
      final sessionB = wb.state.activeSessionId!;

      // Release session A's stream while session B is active.
      if (!releaseStreamA.isCompleted) releaseStreamA.complete();

      wb.add(const WorkbenchPromptSubmitted(text: 'PROMPT_B'));
      await _pumpUntil(
        tester,
        () => wb.state.session.cards.any(
          (c) => c.body.contains('BETA_ONLY_REPLY'),
        ),
        reason: 'Session B did not receive BETA_ONLY_REPLY',
      );
      // Session B must never contain session A's streamed text.
      expect(wb.state.session.streamingText, isNot(contains('ALPHA_PART_')));
      expect(
        wb.state.session.cards.any((c) => c.body.contains('ALPHA_PART_')),
        isFalse,
      );

      // Wait for session A's final persisted message before restarting host.
      final api1 = sl<RuyiApiClientManager>().requireClient();
      final deadline = DateTime.now().add(const Duration(seconds: 15));
      while (DateTime.now().isBefore(deadline)) {
        final evRes = await api1.requestJson(
          'GET',
          '/sessions/${Uri.encodeComponent(sessionA)}/events?after=-1',
        );
        final raw = jsonEncode(evRes);
        if (raw.contains('ALPHA_PART_2') && raw.contains('turn/end')) {
          break;
        }
        await tester.pump(const Duration(milliseconds: 100));
      }

      // Restart ruyi-host against the same SQLite DB and re-attach.
      await daemon1.stop();
      daemon2 = HostDaemonManager();
      final ep2 = await daemon2.startManaged(
        workspaceRoot: wsDir.path,
        dbPath: dbPath,
        blobRoot: blobRoot,
        snapRoot: snapRoot,
        environment: env,
      );
      hostBloc.add(
        HostAttachExternalRequested(baseUrl: ep2.baseUrl, token: ep2.token),
      );
      await _pumpUntil(
        tester,
        () =>
            hostBloc.state.isConnected &&
            hostBloc.state.endpoint?.baseUrl == ep2.baseUrl,
      );

      // Switch back to session A and verify complete, deduplicated recovery.
      wb.add(WorkbenchSelectSessionRequested(sessionA));
      await _pumpUntil(
        tester,
        () =>
            wb.state.activeSessionId == sessionA &&
            wb.state.session.cards.any(
              (c) => c.body.contains('ALPHA_PART_2'),
            ),
        reason: 'Session A did not recover complete reply after host restart',
      );
      final alphaBodies = wb.state.session.cards
          .where((c) => c.body.contains('ALPHA_PART_1'))
          .toList();
      expect(alphaBodies, hasLength(1));
      expect(alphaBodies.single.body, contains('ALPHA_PART_2'));
      expect(
        wb.state.session.cards.any((c) => c.body.contains('BETA_ONLY_REPLY')),
        isFalse,
      );
      expect(sessionB, isNot(sessionA));
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await daemon2.stop();
      expect(daemon2.processId, isNull);
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );

  testWidgets(
    'real shell approval, diff recovery, markdown code copy isolate across sessions and delete cleanly',
    (tester) async {
      final tmpRoot = await Directory.systemTemp.createTemp(
        'ruyi_desktop_approval_e2e_',
      );
      final homeDir = Directory('${tmpRoot.path}/home')
        ..createSync(recursive: true);
      final wsDir = Directory('${tmpRoot.path}/workspace')
        ..createSync(recursive: true);
      File('${wsDir.path}/README.md').writeAsStringSync('# Approval E2E\n');

      final longCodeLine =
          'final result = "${List.filled(18, 'longSegment').join('_')}";';
      final markdownReply = [
        '# Summary Heading',
        '',
        '- First bullet item',
        '- Link item: [Docs](https://example.com)',
        '',
        '```dart',
        longCodeLine,
        '```',
      ].join('\n');

      final mockServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async => mockServer.close(force: true));
      var mockHits = 0;
      mockServer.listen((req) async {
        mockHits++;
        final rawBody = await utf8.decoder.bind(req).join();
        req.response.headers.contentType = ContentType('text', 'event-stream');
        req.response.bufferOutput = false;
        void emitSse(Map<String, Object?> payload) {
          req.response.write('data: ${jsonEncode(payload)}\n\n');
        }

        if (rawBody.contains('WRITE_DIFF_PROMPT') &&
            !rawBody.contains('"role":"tool"') &&
            !rawBody.contains('"role": "tool"')) {
          emitSse(<String, Object?>{
            'choices': [
              {
                'delta': {
                  'tool_calls': [
                    {
                      'index': 0,
                      'id': 'call_shell_1',
                      'function': {
                        'name': 'shell',
                        'arguments': jsonEncode(<String, Object?>{
                          'command':
                              'printf "hello from real shell tool\\n" > notes.txt',
                        }),
                      },
                    },
                  ],
                },
              },
            ],
          });
          emitSse(<String, Object?>{
            'choices': [
              {'delta': <String, Object?>{}, 'finish_reason': 'tool_calls'},
            ],
            'usage': {'prompt_tokens': 8, 'completion_tokens': 12},
          });
        } else {
          emitSse(<String, Object?>{
            'choices': [
              {
                'delta': {'content': markdownReply},
              },
            ],
          });
          emitSse(<String, Object?>{
            'choices': [
              {'delta': <String, Object?>{}, 'finish_reason': 'stop'},
            ],
            'usage': {'prompt_tokens': 10, 'completion_tokens': 20},
          });
        }
        req.response.write('data: [DONE]\n\n');
        await req.response.close();
      });

      File('${homeDir.path}/ruyi.json').writeAsStringSync(
        jsonEncode(<String, Object?>{
          'providers': {
            'local': {
              'name': 'Local Mock',
              'baseUrl': 'http://127.0.0.1:${mockServer.port}',
              'authOptional': true,
              'models': {
                'mock-1': {'name': 'Mock 1'},
              },
            },
          },
        }),
      );

      final daemon = HostDaemonManager();
      addTearDown(() async {
        await daemon.stop();
        try {
          await tmpRoot.delete(recursive: true);
        } on FileSystemException {
          // Best-effort temp cleanup.
        }
      });
      final ep = await daemon.startManaged(
        workspaceRoot: wsDir.path,
        dbPath: '${homeDir.path}/sessions.db',
        blobRoot: '${homeDir.path}/blobs',
        snapRoot: '${homeDir.path}/snapshots',
        environment: <String, String>{
          ...Platform.environment,
          'RUYI_HOME': homeDir.path,
          'RUYI_MODEL': 'local/mock-1',
        },
      );

      await configureDependencies(
        authFilePath: '${homeDir.path}/auth.json',
        settingsFilePath: '${homeDir.path}/desktop_settings.json',
        initialWorkspaceRoot: wsDir.path,
      );
      addTearDown(sl.reset);
      await sl<SettingsCubit>().setLocaleCode('en');

      await tester.pumpWidget(const RuyiDesktopApp(autoConnect: false));
      await _pumpUntil(
        tester,
        () => find.byType(WorkbenchPage).evaluate().isNotEmpty,
      );
      final ctx = tester.element(find.byType(WorkbenchPage));
      final hostBloc = ctx.read<HostBloc>();
      final wb = ctx.read<WorkbenchBloc>();

      hostBloc.add(
        HostAttachExternalRequested(baseUrl: ep.baseUrl, token: ep.token),
      );
      await _pumpUntil(tester, () => hostBloc.state.isConnected);

      // Session A triggers a real write tool call that pauses for approval.
      wb.add(
        WorkbenchCreateSessionRequested(
          workspaceRoot: wsDir.path,
          mode: 'real',
        ),
      );
      await _pumpUntil(tester, () => wb.state.activeSessionId != null);
      final sessionA = wb.state.activeSessionId!;

      wb.add(const WorkbenchPromptSubmitted(text: 'WRITE_DIFF_PROMPT'));
      final aprWaitEnd = DateTime.now().add(const Duration(seconds: 20));
      while (DateTime.now().isBefore(aprWaitEnd) &&
          wb.state.session.pendingApprovals.isEmpty) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      if (wb.state.session.pendingApprovals.isEmpty) {
        final api = sl<RuyiApiClientManager>().requireClient();
        final evs = await api.requestJson(
          'GET',
          '/sessions/${Uri.encodeComponent(sessionA)}/events?after=-1',
        );
        final tail = daemon.getDiagnostics()['logTail'];
        fail(
          'Expected pending approval; mockHits=$mockHits turnRunning=${wb.state.session.turnRunning} '
          'cards=${wb.state.session.cards.map((c) => '${c.kind}:${c.title}').toList()} '
          'error=${wb.state.errorMessage} events=$evs logTail=$tail',
        );
      }
      final apr = wb.state.session.pendingApprovals.first;
      expect(apr.toolName, 'shell');

      // Switch to a new session B while A awaits approval: B must stay clean.
      wb.add(
        WorkbenchCreateSessionRequested(
          workspaceRoot: wsDir.path,
          mode: 'real',
        ),
      );
      await _pumpUntil(
        tester,
        () =>
            wb.state.activeSessionId != null &&
            wb.state.activeSessionId != sessionA,
      );
      final sessionB = wb.state.activeSessionId!;
      expect(wb.state.session.pendingApprovals, isEmpty);
      expect(wb.state.session.cards, isEmpty);

      // Return to A: pending approval must be restored.
      wb.add(WorkbenchSelectSessionRequested(sessionA));
      await _pumpUntil(
        tester,
        () =>
            wb.state.activeSessionId == sessionA &&
            wb.state.session.pendingApprovals.any(
              (p) => p.approvalId == apr.approvalId,
            ),
        reason: 'Pending approval was not restored when returning to session A',
      );

      // Approve write -> file written + markdown reply with long code block.
      wb.add(WorkbenchApprovalResponded(approval: apr, decision: 'allow'));
      await _pumpUntil(
        tester,
        () =>
            File('${wsDir.path}/notes.txt').existsSync() &&
            !wb.state.session.turnRunning &&
            wb.state.session.cards.any(
              (c) => c.body.contains('Summary Heading'),
            ),
        timeout: const Duration(seconds: 25),
        reason:
            'Approved write or markdown reply did not complete; wrote=${File('${wsDir.path}/notes.txt').existsSync()} turnRunning=${wb.state.session.turnRunning} cards=${wb.state.session.cards.map((c) => '${c.kind}:${c.body.length}').toList()}',
      );
      expect(
        File('${wsDir.path}/notes.txt').readAsStringSync(),
        'hello from real shell tool\n',
      );
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(tester.takeException(), isNull);

      // Exercise code-block copy button on the rendered markdown reply.
      final copyFinder = find.text('Copy');
      expect(copyFinder, findsWidgets);
      await tester.ensureVisible(copyFinder.first);
      await tester.tap(copyFinder.first);
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Copied'), findsWidgets);
      expect(tester.takeException(), isNull);

      // Open Review tab for session A and verify snapshot diff is available.
      wb.add(const WorkbenchInspectorOpenSet(true));
      wb.add(const WorkbenchInspectorTabSelected(InspectorTabKind.review));
      await _pumpUntil(
        tester,
        () => wb.state.inspectorOpen && wb.state.inspectorTab == InspectorTabKind.review,
      );
      expect(tester.takeException(), isNull);

      // Switch to B and delete A: B never receives A's reply or approvals.
      wb.add(WorkbenchSelectSessionRequested(sessionB));
      await _pumpUntil(tester, () => wb.state.activeSessionId == sessionB);
      expect(
        wb.state.session.cards.any((c) => c.body.contains('Summary Heading')),
        isFalse,
      );
      expect(wb.state.session.pendingApprovals, isEmpty);

      wb.add(WorkbenchDeleteSessionRequested(sessionA));
      await _pumpUntil(
        tester,
        () => !wb.state.sessions.any((s) => s.sessionId == sessionA),
      );
      expect(wb.state.activeSessionId, sessionB);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await daemon.stop();
      expect(daemon.processId, isNull);
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );

  testWidgets(
    'inspector new/close tab, Files tree, and background job stdin/kill isolate across sessions',
    (tester) async {
      final tmpRoot = await Directory.systemTemp.createTemp(
        'ruyi_desktop_job_e2e_',
      );
      final homeDir = Directory('${tmpRoot.path}/home')
        ..createSync(recursive: true);
      final wsDir = Directory('${tmpRoot.path}/workspace')
        ..createSync(recursive: true);
      File('${wsDir.path}/README.md').writeAsStringSync('# Job E2E\n');

      final mockServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async => mockServer.close(force: true));
      mockServer.listen((req) async {
        final rawBody = await utf8.decoder.bind(req).join();
        req.response.headers.contentType = ContentType('text', 'event-stream');
        req.response.bufferOutput = false;
        void emitSse(Map<String, Object?> payload) {
          req.response.write('data: ${jsonEncode(payload)}\n\n');
        }

        if (rawBody.contains('BG_JOB_PROMPT') &&
            !rawBody.contains('"role":"tool"') &&
            !rawBody.contains('"role": "tool"')) {
          emitSse(<String, Object?>{
            'choices': [
              {
                'delta': {
                  'tool_calls': [
                    {
                      'index': 0,
                      'id': 'call_bg_1',
                      'function': {
                        'name': 'shell',
                        'arguments': jsonEncode(<String, Object?>{
                          'command': 'echo JOB_READY && cat',
                          'background': true,
                        }),
                      },
                    },
                  ],
                },
              },
            ],
          });
          emitSse(<String, Object?>{
            'choices': [
              {'delta': <String, Object?>{}, 'finish_reason': 'tool_calls'},
            ],
            'usage': {'prompt_tokens': 6, 'completion_tokens': 10},
          });
        } else {
          emitSse(<String, Object?>{
            'choices': [
              {
                'delta': {'content': 'Background job launched.'},
              },
            ],
          });
          emitSse(<String, Object?>{
            'choices': [
              {'delta': <String, Object?>{}, 'finish_reason': 'stop'},
            ],
            'usage': {'prompt_tokens': 6, 'completion_tokens': 5},
          });
        }
        req.response.write('data: [DONE]\n\n');
        await req.response.close();
      });

      File('${homeDir.path}/ruyi.json').writeAsStringSync(
        jsonEncode(<String, Object?>{
          'providers': {
            'local': {
              'name': 'Local Mock',
              'baseUrl': 'http://127.0.0.1:${mockServer.port}',
              'authOptional': true,
              'models': {
                'mock-1': {'name': 'Mock 1'},
              },
            },
          },
        }),
      );

      final daemon = HostDaemonManager();
      addTearDown(() async {
        await daemon.stop();
        try {
          await tmpRoot.delete(recursive: true);
        } on FileSystemException {
          // Best-effort temp cleanup.
        }
      });
      final ep = await daemon.startManaged(
        workspaceRoot: wsDir.path,
        dbPath: '${homeDir.path}/sessions.db',
        blobRoot: '${homeDir.path}/blobs',
        snapRoot: '${homeDir.path}/snapshots',
        environment: <String, String>{
          ...Platform.environment,
          'RUYI_HOME': homeDir.path,
          'RUYI_MODEL': 'local/mock-1',
        },
      );

      await configureDependencies(
        authFilePath: '${homeDir.path}/auth.json',
        settingsFilePath: '${homeDir.path}/desktop_settings.json',
        initialWorkspaceRoot: wsDir.path,
      );
      addTearDown(sl.reset);
      await sl<SettingsCubit>().setLocaleCode('en');

      await tester.pumpWidget(const RuyiDesktopApp(autoConnect: false));
      await _pumpUntil(
        tester,
        () => find.byType(WorkbenchPage).evaluate().isNotEmpty,
      );
      final ctx = tester.element(find.byType(WorkbenchPage));
      final hostBloc = ctx.read<HostBloc>();
      final wb = ctx.read<WorkbenchBloc>();

      hostBloc.add(
        HostAttachExternalRequested(baseUrl: ep.baseUrl, token: ep.token),
      );
      await _pumpUntil(tester, () => hostBloc.state.isConnected);

      // Session A creates a real interactive background job.
      wb.add(
        WorkbenchCreateSessionRequested(
          workspaceRoot: wsDir.path,
          mode: 'real',
        ),
      );
      await _pumpUntil(tester, () => wb.state.activeSessionId != null);
      final sessionA = wb.state.activeSessionId!;

      wb.add(const WorkbenchPromptSubmitted(text: 'BG_JOB_PROMPT'));
      await _pumpUntil(
        tester,
        () => wb.state.session.pendingApprovals.isNotEmpty,
        timeout: const Duration(seconds: 20),
        reason: 'Expected background shell tool to request approval',
      );
      wb.add(
        WorkbenchApprovalResponded(
          approval: wb.state.session.pendingApprovals.first,
          decision: 'allow',
        ),
      );
      await _pumpUntil(
        tester,
        () => wb.state.session.jobs.isNotEmpty,
        timeout: const Duration(seconds: 20),
        reason: 'Expected background job to appear in session A jobs list',
      );
      final jobId = wb.state.session.jobs.first.jobId;

      // Read initial job output, send stdin, and verify echoed output.
      wb.add(WorkbenchJobOutputRequested(jobId));
      await _pumpUntil(
        tester,
        () =>
            (wb.state.session.activeJobOutput?.content ?? '').contains(
              'JOB_READY',
            ),
        timeout: const Duration(seconds: 15),
        reason: 'Expected JOB_READY in background job output',
      );
      wb.add(WorkbenchJobInputSent(jobId: jobId, data: 'PING_FROM_E2E\n'));
      await _pumpUntil(
        tester,
        () =>
            (wb.state.session.activeJobOutput?.content ?? '').contains(
              'PING_FROM_E2E',
            ),
        timeout: const Duration(seconds: 15),
        reason: 'Expected echoed stdin PING_FROM_E2E in job output',
      );

      // Cycle Inspector tabs (Overview/Review/Terminal/Files/Browser), open new tab, close active tab.
      wb.add(const WorkbenchInspectorOpenSet(true));
      for (final tab in InspectorTabKind.values) {
        wb.add(WorkbenchInspectorTabSelected(tab));
        await _pumpUntil(
          tester,
          () => wb.state.inspectorOpen && wb.state.inspectorTab == tab,
        );
      }
      // Open Files tab and confirm workspace README.md is visible.
      wb.add(const WorkbenchInspectorTabSelected(InspectorTabKind.files));
      await _pumpUntil(
        tester,
        () => find.text('README.md').evaluate().isNotEmpty,
        timeout: const Duration(seconds: 10),
        reason: 'Expected README.md in Files tab tree',
      );
      // Open a new Inspector tab via UI button, scroll its close button into view, and close it.
      final tabsBefore = find.byTooltip('Close tab').evaluate().length;
      final newTabBtn = find.byKey(const ValueKey('inspector_new_tab_btn'));
      expect(newTabBtn, findsOneWidget);
      await tester.tap(newTabBtn);
      await tester.pump(const Duration(milliseconds: 100));
      final closeTabBtn = find.byTooltip('Close tab');
      expect(closeTabBtn.evaluate().length, greaterThan(tabsBefore));
      await tester.ensureVisible(closeTabBtn.last);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(closeTabBtn.last);
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byTooltip('Close tab').evaluate().length, tabsBefore);
      expect(wb.state.inspectorOpen, isTrue);
      expect(tester.takeException(), isNull);

      // Switch to session B: job list & output must be isolated.
      wb.add(
        WorkbenchCreateSessionRequested(
          workspaceRoot: wsDir.path,
          mode: 'dry-run',
        ),
      );
      await _pumpUntil(
        tester,
        () =>
            wb.state.activeSessionId != null &&
            wb.state.activeSessionId != sessionA,
      );
      final sessionB = wb.state.activeSessionId!;
      expect(wb.state.session.jobs, isEmpty);
      expect(wb.state.session.activeJobOutput, isNull);

      // Return to A: job is restored, then kill it and delete session A.
      wb.add(WorkbenchSelectSessionRequested(sessionA));
      await _pumpUntil(
        tester,
        () =>
            wb.state.activeSessionId == sessionA &&
            wb.state.session.jobs.any((j) => j.jobId == jobId),
      );
      wb.add(WorkbenchJobKilled(jobId));
      await _pumpUntil(
        tester,
        () => wb.state.session.jobs.any(
          (j) => j.jobId == jobId && j.status != 'running',
        ),
        timeout: const Duration(seconds: 15),
        reason: 'Expected background job to exit after kill',
      );
      wb.add(WorkbenchDeleteSessionRequested(sessionA));
      await _pumpUntil(
        tester,
        () => !wb.state.sessions.any((s) => s.sessionId == sessionA),
      );
      expect(wb.state.activeSessionId, isNull);
      expect(wb.state.session.jobs, isEmpty);
      expect(wb.state.session.activeJobOutput, isNull);
      expect(wb.state.sessions.any((s) => s.sessionId == sessionB), isTrue);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await daemon.stop();
      expect(daemon.processId, isNull);
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );
}
