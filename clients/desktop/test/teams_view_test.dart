import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ruyi_desktop/core/network/ruyi_api_client.dart';
import 'package:ruyi_desktop/core/theme/ruyi_theme.dart';
import 'package:ruyi_desktop/features/teams/presentation/widgets/teams_view.dart';
import 'package:ruyi_desktop/features/workbench/domain/entities/workbench_entities.dart';
import 'package:ruyi_desktop/l10n/app_localizations.dart';

typedef _Call = ({String method, String path, Map<String, dynamic>? body});

class _FakeTeamsApiClient extends RuyiApiClient {
  _FakeTeamsApiClient({List<String>? initialTeamIds})
    : super(baseUrl: 'http://127.0.0.1:1') {
    for (final id in initialTeamIds ?? const ['t1']) {
      _addTeam(id, id == 't1' ? 'Alpha Squad' : 'Beta Squad', 'ses_1');
    }
  }

  final List<_Call> calls = <_Call>[];
  final List<Map<String, dynamic>> teams = <Map<String, dynamic>>[];
  final Map<String, Map<String, dynamic>> details =
      <String, Map<String, dynamic>>{};
  bool failNextList = false;
  int _seq = 100;

  Map<String, dynamic> _addTeam(String id, String name, String owner) {
    final now = DateTime(2027, 1, 2, 10).millisecondsSinceEpoch;
    final team = <String, dynamic>{
      'teamId': id,
      'name': name,
      'description': 'Team $id description',
      'ownerSessionId': owner,
      'createdAt': now,
    };
    teams.add(team);
    details[id] = <String, dynamic>{
      'team': team,
      'members': <Map<String, dynamic>>[
        <String, dynamic>{'sessionId': owner, 'role': 'owner', 'joinedAt': now},
        <String, dynamic>{
          'sessionId': 'ses_2',
          'role': 'member',
          'joinedAt': now,
        },
      ],
      'messages': <Map<String, dynamic>>[],
      'tasks': <Map<String, dynamic>>[],
    };
    return team;
  }

  void seedTask(
    String teamId,
    String taskId,
    String title,
    String status, {
    String owner = '',
  }) {
    final now = DateTime(2027, 1, 2, 10, 5).millisecondsSinceEpoch;
    (details[teamId]!['tasks'] as List).add(<String, dynamic>{
      'taskId': taskId,
      'teamId': teamId,
      'title': title,
      'status': status,
      'creatorSessionId': 'ses_1',
      if (owner.isNotEmpty) 'ownerSessionId': owner,
      'createdAt': now,
      'updatedAt': now,
    });
  }

  List<Map<String, dynamic>> _listOf(Map<String, dynamic> d, String key) =>
      (d[key] as List).cast<Map<String, dynamic>>();

  Map<String, dynamic> _snapshot(Map<String, dynamic> m) =>
      Map<String, dynamic>.from(jsonDecode(jsonEncode(m)) as Map);

  @override
  Future<Map<String, dynamic>> requestJson(
    String method,
    String path, {
    Object? body,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    calls.add((
      method: method,
      path: path,
      body: body is Map ? Map<String, dynamic>.from(body) : null,
    ));
    final bodyMap = body is Map
        ? Map<String, dynamic>.from(body)
        : <String, dynamic>{};
    final segs = path
        .split('/')
        .where((s) => s.isNotEmpty)
        .map(Uri.decodeComponent)
        .toList();

    if (method == 'GET' && path == '/teams') {
      if (failNextList) {
        failNextList = false;
        throw const RuyiApiException(500, '/teams', 'simulated list failure');
      }
      return <String, dynamic>{
        'teams': [for (final t in teams) _snapshot(t)],
      };
    }
    if (method == 'POST' && path == '/teams') {
      final id = (bodyMap['teamId'] as String?)?.isNotEmpty == true
          ? bodyMap['teamId'] as String
          : 't_gen_${teams.length + 1}';
      final owner = bodyMap['ownerSessionId'] as String? ?? 'ses_1';
      _addTeam(id, bodyMap['name'] as String? ?? 'Team', owner);
      return _snapshot(details[id]!);
    }
    if (segs.length >= 2 && segs[0] == 'teams') {
      final tid = segs[1];
      final detail = details[tid];
      if (detail == null) {
        throw const RuyiApiException(404, 'not found', '{}');
      }
      if (segs.length == 2 && method == 'GET') {
        return _snapshot(detail);
      }
      if (segs.length == 3 && method == 'POST') {
        switch (segs[2]) {
          case 'tasks':
            _seq++;
            final task = <String, dynamic>{
              'taskId': 'task_$_seq',
              'teamId': tid,
              'title': bodyMap['title'],
              'description': bodyMap['description'] ?? '',
              'status': 'open',
              'creatorSessionId': bodyMap['creatorSessionId'],
              'createdAt': _seq,
              'updatedAt': _seq,
            };
            (detail['tasks'] as List).add(task);
            return _snapshot(task);
          case 'messages':
            _seq++;
            final msgs = detail['messages'] as List;
            final msg = <String, dynamic>{
              'seq': msgs.length + 1,
              'messageId': 'msg_$_seq',
              'teamId': tid,
              'fromSessionId': bodyMap['fromSessionId'],
              'toSessionId': bodyMap['toSessionId'] ?? '*',
              'body': bodyMap['body'],
              'createdAt': _seq,
            };
            msgs.add(msg);
            return _snapshot(msg);
          case 'members':
            final mem = <String, dynamic>{
              'sessionId': bodyMap['sessionId'],
              'role': bodyMap['role'] ?? 'member',
              'joinedAt': ++_seq,
            };
            (detail['members'] as List).add(mem);
            return _snapshot(mem);
        }
      }
      if (segs.length == 5 && segs[2] == 'tasks' && method == 'POST') {
        final tasks = _listOf(detail, 'tasks');
        final task = tasks.firstWhere((t) => t['taskId'] == segs[3]);
        final action = segs[4];
        if (action == 'claim') {
          task['status'] = 'claimed';
          task['ownerSessionId'] = bodyMap['sessionId'];
        } else if (action == 'complete') {
          task['status'] = 'completed';
          task['summary'] = bodyMap['summary'] ?? '';
        } else if (action == 'fail') {
          task['status'] = 'failed';
          task['summary'] = bodyMap['summary'] ?? '';
        }
        task['updatedAt'] = ++_seq;
        return _snapshot(task);
      }
    }
    throw StateError('Unhandled fake request: $method $path');
  }
}

const _sessions = <SessionEntity>[
  SessionEntity(
    sessionId: 'ses_1',
    workspaceRoots: [],
    createdAt: 1,
    updatedAt: 1,
  ),
  SessionEntity(
    sessionId: 'ses_2',
    workspaceRoots: [],
    createdAt: 1,
    updatedAt: 1,
  ),
  SessionEntity(
    sessionId: 'ses_3',
    workspaceRoots: [],
    createdAt: 1,
    updatedAt: 1,
  ),
  SessionEntity(
    sessionId: 'team_internal',
    workspaceRoots: [],
    createdAt: 1,
    updatedAt: 1,
  ),
];

Future<void> _pumpTeams(
  WidgetTester tester,
  _FakeTeamsApiClient client, {
  bool active = true,
  Duration pollingInterval = Duration.zero,
}) async {
  tester.view.physicalSize = const Size(1280, 860);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  await tester.pumpWidget(
    MaterialApp(
      theme: buildRuyiLightTheme(),
      locale: const Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: TeamsView(
          client: client,
          sessions: _sessions,
          activeSessionId: 'ses_1',
          active: active,
          pollingInterval: pollingInterval,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('loads team list, auto-selects first team and switches tabs', (
    tester,
  ) async {
    final client = _FakeTeamsApiClient(initialTeamIds: ['t1', 't2']);
    client.seedTask('t1', 'task_open', 'Design board', 'open');
    client.seedTask('t2', 'task_t2', 'Only in Beta', 'open');
    client.details['t1']!['messages'] = [
      <String, dynamic>{
        'seq': 1,
        'messageId': 'm1',
        'teamId': 't1',
        'fromSessionId': 'ses_1',
        'toSessionId': '*',
        'body': 'hello everyone',
        'createdAt': 1000,
      },
    ];

    await _pumpTeams(tester, client);

    expect(find.text('Alpha Squad'), findsWidgets);
    expect(find.text('Beta Squad'), findsOneWidget);
    expect(find.text('Design board'), findsOneWidget);
    expect(find.text('Only in Beta'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('teams_list_item_t2')));
    await tester.pumpAndSettle();
    expect(find.text('Only in Beta'), findsOneWidget);
    expect(
      client.calls.any((c) => c.method == 'GET' && c.path == '/teams/t2'),
      isTrue,
    );

    await tester.tap(find.byKey(const ValueKey('teams_list_item_t1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('teams_tab_messages')));
    await tester.pumpAndSettle();
    expect(find.text('hello everyone'), findsOneWidget);
    expect(find.textContaining('ses_1'), findsWidgets);

    await tester.tap(find.byKey(const ValueKey('teams_tab_members')));
    await tester.pumpAndSettle();
    expect(find.text('ses_2'), findsOneWidget);
    expect(find.text('owner'), findsOneWidget);
  });

  testWidgets('renders empty state and creates a team via POST /teams', (
    tester,
  ) async {
    final client = _FakeTeamsApiClient(initialTeamIds: const []);
    await _pumpTeams(tester, client);

    expect(
      find.byKey(const ValueKey('teams_empty_new_team_button')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('teams_new_team_button')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('teams_dialog_name_input')),
      'New Squad',
    );
    await tester.tap(find.byKey(const ValueKey('teams_dialog_confirm_button')));
    await tester.pumpAndSettle();

    final postCalls = client.calls
        .where((c) => c.method == 'POST' && c.path == '/teams')
        .toList();
    expect(postCalls, hasLength(1));
    expect(postCalls.single.body!['name'], 'New Squad');
    expect(postCalls.single.body!['ownerSessionId'], 'ses_1');
    expect(find.text('New Squad'), findsWidgets);
  });

  testWidgets(
    'creates, claims and completes/fails tasks with correct paths and bodies',
    (tester) async {
      final client = _FakeTeamsApiClient();
      client.seedTask(
        't1',
        'task_owned',
        'Already claimed',
        'claimed',
        owner: 'ses_2',
      );
      await _pumpTeams(tester, client);

      // Create task.
      await tester.tap(find.byKey(const ValueKey('teams_new_task_button')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('teams_dialog_title_input')),
        'Ship release',
      );
      await tester.tap(
        find.byKey(const ValueKey('teams_dialog_confirm_button')),
      );
      await tester.pumpAndSettle();

      final createTaskCalls = client.calls
          .where((c) => c.method == 'POST' && c.path == '/teams/t1/tasks')
          .toList();
      expect(createTaskCalls, hasLength(1));
      expect(createTaskCalls.single.body, <String, dynamic>{
        'creatorSessionId': 'ses_1',
        'title': 'Ship release',
        'description': '',
      });
      expect(find.text('Ship release'), findsOneWidget);

      // Claim the new open task using default session (active ses_1).
      final tasks = (client.details['t1']!['tasks'] as List)
          .cast<Map<String, dynamic>>();
      final createdId =
          tasks.firstWhere((t) => t['title'] == 'Ship release')['taskId']
              as String;
      final claimFinder = find.byKey(ValueKey('teams_claim_button_$createdId'));
      await tester.ensureVisible(claimFinder);
      await tester.tap(claimFinder);
      await tester.pumpAndSettle();

      final claimCalls = client.calls
          .where((c) => c.method == 'POST' && c.path.endsWith('/claim'))
          .toList();
      expect(claimCalls, hasLength(1));
      expect(claimCalls.single.path, '/teams/t1/tasks/$createdId/claim');
      expect(claimCalls.single.body, <String, dynamic>{'sessionId': 'ses_1'});

      // Complete the claimed task with summary.
      final completeFinder = find.byKey(
        ValueKey('teams_complete_button_$createdId'),
      );
      await tester.ensureVisible(completeFinder);
      await tester.tap(completeFinder);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('teams_dialog_summary_input')),
        'Done and verified',
      );
      await tester.tap(
        find.byKey(const ValueKey('teams_dialog_confirm_button')),
      );
      await tester.pumpAndSettle();

      final completeCalls = client.calls
          .where((c) => c.method == 'POST' && c.path.endsWith('/complete'))
          .toList();
      expect(completeCalls, hasLength(1));
      expect(completeCalls.single.path, '/teams/t1/tasks/$createdId/complete');
      expect(completeCalls.single.body, <String, dynamic>{
        'sessionId': 'ses_1',
        'summary': 'Done and verified',
      });
      expect(find.text('Done and verified'), findsOneWidget);

      // Fail task claimed by ses_2 must pass sessionId ses_2 (owner rule).
      final failFinder = find.byKey(
        const ValueKey('teams_fail_button_task_owned'),
      );
      await tester.ensureVisible(failFinder);
      await tester.tap(failFinder);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('teams_dialog_summary_input')),
        'Blocked by CI',
      );
      await tester.tap(
        find.byKey(const ValueKey('teams_dialog_confirm_button')),
      );
      await tester.pumpAndSettle();

      final failCalls = client.calls
          .where((c) => c.method == 'POST' && c.path.endsWith('/fail'))
          .toList();
      expect(failCalls.single.path, '/teams/t1/tasks/task_owned/fail');
      expect(failCalls.single.body, <String, dynamic>{
        'sessionId': 'ses_2',
        'summary': 'Blocked by CI',
      });
    },
  );

  testWidgets(
    'sends team message with correct body and validates non-empty input',
    (tester) async {
      final client = _FakeTeamsApiClient();
      await _pumpTeams(tester, client);

      await tester.tap(find.byKey(const ValueKey('teams_tab_messages')));
      await tester.pumpAndSettle();

      FilledButton sendButton() => tester.widget<FilledButton>(
        find.byKey(const ValueKey('teams_send_message_button')),
      );
      expect(sendButton().onPressed, isNull);

      await tester.enterText(
        find.byKey(const ValueKey('teams_message_input')),
        'Hello from desktop',
      );
      await tester.pump();
      expect(sendButton().onPressed, isNotNull);
      await tester.tap(find.byKey(const ValueKey('teams_send_message_button')));
      await tester.pumpAndSettle();

      final sent = client.calls
          .where((c) => c.method == 'POST' && c.path == '/teams/t1/messages')
          .toList();
      expect(sent, hasLength(1));
      expect(sent.single.body, <String, dynamic>{
        'fromSessionId': 'ses_1',
        'toSessionId': '*',
        'body': 'Hello from desktop',
      });
      expect(find.text('Hello from desktop'), findsOneWidget);
      expect(sendButton().onPressed, isNull);
    },
  );

  testWidgets('renders error state and recovers after retry', (tester) async {
    final client = _FakeTeamsApiClient()..failNextList = true;
    await _pumpTeams(tester, client);

    expect(
      find.byKey(const ValueKey('teams_retry_list_button')),
      findsOneWidget,
    );
    expect(find.textContaining('simulated list failure'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('teams_retry_list_button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('teams_retry_list_button')), findsNothing);
    expect(find.text('Alpha Squad'), findsWidgets);
  });

  testWidgets('add member validates duplicate and posts member', (
    tester,
  ) async {
    final client = _FakeTeamsApiClient();
    await _pumpTeams(tester, client);

    await tester.tap(find.byKey(const ValueKey('teams_tab_members')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('teams_add_member_button')));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('teams_dialog_session_input')),
      'ses_1',
    );
    await tester.tap(find.byKey(const ValueKey('teams_dialog_confirm_button')));
    await tester.pumpAndSettle();
    expect(client.calls.any((c) => c.path == '/teams/t1/members'), isFalse);
    expect(
      find.byKey(const ValueKey('teams_dialog_confirm_button')),
      findsOneWidget,
    );

    await tester.enterText(
      find.byKey(const ValueKey('teams_dialog_session_input')),
      'ses_3',
    );
    await tester.tap(find.byKey(const ValueKey('teams_dialog_confirm_button')));
    await tester.pumpAndSettle();

    final addCalls = client.calls
        .where((c) => c.method == 'POST' && c.path == '/teams/t1/members')
        .toList();
    expect(addCalls, hasLength(1));
    expect(addCalls.single.body, <String, dynamic>{
      'sessionId': 'ses_3',
      'role': 'member',
    });
  });

  testWidgets('polling runs only when active and stops on dispose', (
    tester,
  ) async {
    final client = _FakeTeamsApiClient();
    await _pumpTeams(
      tester,
      client,
      active: true,
      pollingInterval: const Duration(seconds: 6),
    );
    int detailGets() => client.calls
        .where((c) => c.method == 'GET' && c.path == '/teams/t1')
        .length;
    final initialGets = detailGets();

    await tester.pump(const Duration(seconds: 6));
    await tester.pump();
    expect(detailGets(), initialGets + 1);

    // Switch to inactive: timer must stop.
    await tester.pumpWidget(
      MaterialApp(
        theme: buildRuyiLightTheme(),
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: TeamsView(
            client: client,
            activeSessionId: 'ses_1',
            active: false,
            pollingInterval: const Duration(seconds: 6),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 18));
    expect(detailGets(), initialGets + 1);

    // Dispose cancels timer cleanly.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 18));
    expect(detailGets(), initialGets + 1);
  });
}
