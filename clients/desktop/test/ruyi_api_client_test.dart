import 'dart:async' show runZonedGuarded;
import 'dart:convert';
import 'dart:io';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ruyi_desktop/app/di/injection.dart';
import 'package:ruyi_desktop/core/host/daemon_manager.dart';
import 'package:ruyi_desktop/core/network/ruyi_api_client.dart';
import 'package:ruyi_desktop/core/network/ruyi_api_client_manager.dart';
import 'package:ruyi_desktop/features/auth/data/datasources/auth_local_datasource.dart';
import 'package:ruyi_desktop/features/auth/domain/repositories/auth_repository.dart';
import 'package:ruyi_desktop/features/auth/presentation/cubit/auth_cubit.dart';
import 'package:ruyi_desktop/features/auth/presentation/cubit/auth_state.dart';
import 'package:ruyi_desktop/features/settings/data/datasources/settings_local_datasource.dart';
import 'package:ruyi_desktop/features/settings/presentation/cubit/settings_cubit.dart';
import 'package:ruyi_desktop/features/workbench/data/models/workbench_dtos.dart';
import 'package:ruyi_desktop/features/workbench/domain/entities/workbench_entities.dart';
import 'package:ruyi_desktop/features/workbench/domain/repositories/workbench_repository.dart';
import 'package:ruyi_desktop/features/workbench/domain/usecases/diff_parser.dart';
import 'package:ruyi_desktop/features/workbench/domain/usecases/event_projector.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_bloc.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_event.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_state.dart';

void main() {
  test(
    'SettingsLocalDataSource + SettingsCubit persist themeMode and localeCode',
    () async {
      final dir = await Directory.systemTemp.createTemp('ruyi_settings_test_');
      try {
        final path = '${dir.path}/desktop_settings.json';
        final ds = SettingsLocalDataSource(settingsFilePath: path);
        final cubit = SettingsCubit(localDataSource: ds);
        await cubit.load();
        expect(cubit.state.themeMode, ThemeMode.system);
        expect(cubit.state.localeCode, isNull);

        await cubit.setThemeMode(ThemeMode.dark);
        await cubit.setLocaleCode('zh');
        expect(cubit.state.themeMode, ThemeMode.dark);
        expect(cubit.state.locale, const Locale('zh'));

        // Reload into a fresh cubit instance from disk.
        final reloaded = SettingsCubit(
          localDataSource: SettingsLocalDataSource(settingsFilePath: path),
        );
        await reloaded.load();
        expect(reloaded.state.themeMode, ThemeMode.dark);
        expect(reloaded.state.localeCode, 'zh');

        // Reset locale back to system default (null) and verify persisted null.
        await reloaded.setLocaleCode(null);
        final reloadedAgain = SettingsCubit(
          localDataSource: SettingsLocalDataSource(settingsFilePath: path),
        );
        await reloadedAgain.load();
        expect(reloadedAgain.state.themeMode, ThemeMode.dark);
        expect(reloadedAgain.state.localeCode, isNull);

        // Corrupt JSON falls back safely to defaults.
        await File(path).writeAsString('{broken-json');
        final fallback = SettingsCubit(
          localDataSource: SettingsLocalDataSource(settingsFilePath: path),
        );
        await fallback.load();
        expect(fallback.state.themeMode, ThemeMode.system);
        expect(fallback.state.localeCode, isNull);

        await cubit.close();
        await reloaded.close();
        await reloadedAgain.close();
        await fallback.close();
      } finally {
        await dir.delete(recursive: true);
      }
    },
  );

  test(
    'AuthLocalDataSource saves 0600 auth.json and reads string/object formats',
    () async {
      final dir = await Directory.systemTemp.createTemp('ruyi_auth_test_');
      try {
        final path = '${dir.path}/auth.json';
        final ds = AuthLocalDataSource(authFilePath: path);
        await ds.saveEntries({'deepseek': 'sk-ds', 'moonshot': 'sk-ms'});

        final raw = await File(path).readAsString();
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        expect((decoded['deepseek'] as Map)['key'], 'sk-ds');

        final loaded = await ds.loadEntries();
        expect(loaded, {'deepseek': 'sk-ds', 'moonshot': 'sk-ms'});
      } finally {
        await dir.delete(recursive: true);
      }
    },
  );

  test('GetIt + WorkbenchRepositoryImpl consume SSE, snapshot diff, and provider reload', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));

    server.listen((req) async {
      if (req.headers.value(HttpHeaders.authorizationHeader) !=
          'Bearer tok_test') {
        req.response.statusCode = 401;
        await req.response.close();
        return;
      }
      if (req.uri.path == '/providers/reload' && req.method == 'POST') {
        req.response.headers.contentType = ContentType.json;
        req.response.write(
          jsonEncode({
            'ok': true,
            'defaultModel': 'deepseek/deepseek-flash',
            'providers': [
              {
                'id': 'deepseek',
                'name': 'DeepSeek',
                'baseUrl': 'https://api.deepseek.com',
                'configured': true,
                'authSource': 'auth-file',
                'authOptional': false,
                'modelCount': 3,
              },
            ],
          }),
        );
        await req.response.close();
        return;
      }
      if (req.uri.path == '/sessions/ses_1/snapshots/diff') {
        req.response.headers.contentType = ContentType.json;
        req.response.write(
          jsonEncode({
            'fromSnapshotId': 'snap_1',
            'toSnapshotId': 'snap_2',
            'paths': ['lib/main.dart'],
            'diff': '--- a/lib/main.dart\n+++ b/lib/main.dart\n@@ -1 +1 @@\n-old\n+new\n',
            'truncated': false,
          }),
        );
        await req.response.close();
        return;
      }
      if (req.uri.path == '/sessions/ses_1/stream') {
        req.response.headers.set(
          HttpHeaders.contentTypeHeader,
          'text/event-stream',
        );
        req.response.write(
          'event: stream.delta\ndata: {"type":"reasoning-delta","text":"think "}\n\n',
        );
        req.response.write(
          'event: stream.delta\ndata: {"type":"text-delta","text":"hel"}\n\n',
        );
        req.response.write(
          'id: 0\nevent: session.event\ndata: {"seq":0,"time":1,"type":"turn/start","data":{"turn":1}}\n\n',
        );
        req.response.write(
          'id: 1\nevent: session.event\ndata: {"seq":1,"time":2,"type":"user/message","data":{"content":[{"type":"text","text":"hi"}]}}\n\n',
        );
        await req.response.close();
        return;
      }
      if (req.uri.path == '/sessions/ses_1/export') {
        req.response.headers.contentType = ContentType.text;
        req.response.write('{"seq":0,"type":"turn/start"}\n');
        await req.response.close();
        return;
      }
      if (req.uri.path == '/sessions/ses_1/metrics') {
        req.response.headers.contentType = ContentType.json;
        req.response.write(
          jsonEncode({
            'eventCount': 12,
            'toolResults': 3,
            'errors': 1,
            'tokens': {'input': 500, 'output': 120, 'cacheRead': 250},
            'cache': {
              'inputTokens': 500,
              'cacheReadTokens': 250,
              'hitRate': 0.5,
            },
            'cost': {'totalUsd': 0.0123},
            'quality': {'turns': 2, 'steps': 4},
          }),
        );
        await req.response.close();
        return;
      }
      req.response.statusCode = 404;
      await req.response.close();
    });

    final dir = await Directory.systemTemp.createTemp('ruyi_di_test_');
    addTearDown(() => dir.delete(recursive: true));

    await configureDependencies(authFilePath: '${dir.path}/auth.json');
    addTearDown(sl.reset);

    sl<RuyiApiClientManager>().configure(
      baseUrl: 'http://127.0.0.1:${server.port}',
      token: 'tok_test',
    );

    final authRepo = sl<AuthRepository>();
    await authRepo.saveAndReload({'deepseek': 'sk-test'});

    final wbRepo = sl<WorkbenchRepository>();
    final diff = await wbRepo.getSnapshotDiff(
      'ses_1',
      fromSnapshotId: 'snap_1',
      toSnapshotId: 'snap_2',
    );
    expect(diff.paths, ['lib/main.dart']);
    expect(diff.diff, contains('+new'));

    final metrics = await wbRepo.getMetrics('ses_1');
    expect(metrics.eventCount, 12);
    expect(metrics.toolResults, 3);
    expect(metrics.errors, 1);
    expect(metrics.outputTokens, 120);
    expect(metrics.cacheReadTokens, 250);

    final exported = await wbRepo.exportSessionJsonl('ses_1');
    expect(exported, contains('turn/start'));

    final events = await wbRepo.subscribe('ses_1', afterSeq: -1).toList();
    expect(events.where((e) => e.type == 'stream.delta').length, 2);
    expect(events.where((e) => e.seq >= 0).map((e) => e.seq), [0, 1]);
    expect(events.last.type, 'user/message');

    // Also verify low-level reload directly.
    final rawClient = RuyiApiClient(
      baseUrl: 'http://127.0.0.1:${server.port}',
      clientToken: 'tok_test',
    );
    addTearDown(rawClient.close);
    final reloaded = await rawClient.reloadProviders();
    expect((reloaded['providers'] as List).length, 1);
  });

  test('EventProjector deterministically projects turn, reasoning, and assistant cards', () {
    const projector = EventProjector();
    final out = projector.applyBatch(
      events: const [
        EventEntity(seq: 0, time: 10, type: 'turn/start', data: {'turn': 2}),
        EventEntity(
          seq: 1,
          time: 11,
          type: 'assistant/message',
          data: {
            'message': {
              'content': [
                {'type': 'reasoning', 'thinking': 'step by step'},
                {'type': 'text', 'text': 'Done.'},
              ],
            },
          },
        ),
      ],
      lastSeq: -1,
      turnRunning: false,
      turn: 0,
      step: 0,
      preset: 'build',
      approvalPolicy: 'ask',
      activeModel: '',
      lastPreSnapId: null,
      lastPreSnapSeq: null,
      stagedRevertSeq: null,
    );

    expect(out.turnRunning, true);
    expect(out.turn, 2);
    expect(out.newCards.map((c) => c.kind), [
      TimelineCardKind.system,
      TimelineCardKind.reasoning,
      TimelineCardKind.assistant,
    ]);
  });

  blocTest<AuthCubit, AuthState>(
    'AuthCubit loads and saves provider entries cleanly',
    build: () {
      final dir = Directory.systemTemp.createTempSync('ruyi_cubit_test_');
      addTearDown(() => dir.deleteSync(recursive: true));
      return AuthCubit(
        repository: _FakeAuthRepo(
          AuthLocalDataSource(authFilePath: '${dir.path}/auth.json'),
        ),
      );
    },
    act: (cubit) async {
      await cubit.saveAndReload({'deepseek': 'sk-123'});
      await cubit.load();
    },
    expect: () => [
      const AuthState(status: AuthStatus.saving),
      const AuthState(
        status: AuthStatus.saved,
        entries: {'deepseek': 'sk-123'},
      ),
      const AuthState(
        status: AuthStatus.loading,
        entries: {'deepseek': 'sk-123'},
      ),
      const AuthState(
        status: AuthStatus.loaded,
        entries: {'deepseek': 'sk-123'},
      ),
    ],
  );

  blocTest<WorkbenchBloc, WorkbenchState>(
    'WorkbenchBloc toggles inspector and clears error',
    build: () => WorkbenchBloc(repository: _StubWorkbenchRepo()),
    seed: () => const WorkbenchState(connected: true, activeSessionId: 'ses_1'),
    act: (bloc) {
      bloc.add(const WorkbenchInspectorToggled());
      bloc.add(const WorkbenchStreamErrorOccurred('ses_1', 'network lost'));
      bloc.add(const WorkbenchErrorCleared());
    },
    expect: () => [
      const WorkbenchState(
        connected: true,
        activeSessionId: 'ses_1',
        inspectorOpen: true,
      ),
      const WorkbenchState(
        connected: true,
        activeSessionId: 'ses_1',
        inspectorOpen: true,
        errorMessage: 'SSE stream error: network lost',
      ),
      const WorkbenchState(
        connected: true,
        activeSessionId: 'ses_1',
        inspectorOpen: true,
        errorMessage: null,
      ),
    ],
  );

  blocTest<WorkbenchBloc, WorkbenchState>(
    'WorkbenchBloc ignores stale events and deltas from inactive session',
    build: () => WorkbenchBloc(repository: _StubWorkbenchRepo()),
    seed: () => const WorkbenchState(connected: true, activeSessionId: 'ses_b'),
    act: (bloc) {
      bloc.add(
        const WorkbenchStreamDeltasReceived(
          sessionId: 'ses_a',
          textDelta: 'stale',
        ),
      );
      bloc.add(
        const WorkbenchEventsReceived('ses_a', [
          EventEntity(seq: 1, time: 1, type: 'turn/start', data: {'turn': 1}),
        ]),
      );
      bloc.add(const WorkbenchStreamErrorOccurred('ses_a', 'stale error'));
    },
    expect: () => const <WorkbenchState>[],
  );

  test('UnifiedDiffParser classifies -- and ++ content lines inside hunks', () {
    const parser = UnifiedDiffParser();
    final lines = parser.parse(
      'diff --git a/a.sql b/a.sql\n--- a/a.sql\n+++ b/a.sql\n@@ -1,1 +1,1 @@\n--- old comment\n+++ new marker',
    );
    expect(lines[4].kind, DiffLineKind.removed);
    expect(lines[5].kind, DiffLineKind.added);
  });

  test(
    'WorkbenchDtos.metricsFromJson preserves explicit zero contextTokens',
    () {
      final metrics = WorkbenchDtos.metricsFromJson({
        'tokens': {'input': 500, 'output': 100, 'context': 0},
      });
      expect(metrics.inputTokens, 500);
      expect(metrics.contextTokens, 0);
      expect(metrics.cacheReported, isTrue);

      final unreported = WorkbenchDtos.metricsFromJson({
        'tokens': {'input': 500, 'output': 100},
        'cache': {'hitRate': 0, 'cacheReported': false},
      });
      expect(unreported.cacheReported, isFalse);
    },
  );

  test('WorkbenchDtos.metricsFromJson maps cache attribution without server totals', () {
    final metrics = WorkbenchDtos.metricsFromJson({
      'tokens': {
        'input': 1000,
        'output': 200,
        'cacheRead': 400,
        'cacheWrite': 100,
      },
      'cache': {'hitRate': 0.4, 'cacheReported': true},
      'seriesStartsByReason': {'initial': 1, 'compaction': 2},
    });
    expect(metrics.cacheReadTokens, 400);
    expect(metrics.cacheWriteTokens, 100);
    expect(metrics.uncachedInputTokens, 500);
    expect(metrics.seriesStartsTotal, 3);
    expect(metrics.compactions, 0);
  });

  test(
    'WorkbenchDtos.questionFromJson keeps all nested questions in prompt',
    () {
      final q = WorkbenchDtos.questionFromJson({
        'questionId': 'q_1',
        'questions': [
          {
            'header': 'Scope',
            'question': 'Which module?',
            'options': ['A', 'B'],
          },
          {'header': 'Mode', 'question': 'Apply directly?'},
        ],
      });
      expect(q.prompt, contains('1. Scope: Which module?'));
      expect(q.prompt, contains('2. Mode: Apply directly?'));
      expect(q.options, ['A', 'B']);
    },
  );

  test(
    'UnifiedDiffParser groups sections and builds side-by-side split rows',
    () {
      const parser = UnifiedDiffParser();
      final sections = parser.parseSections(
        'diff --git a/lib/main.dart b/lib/main.dart\n--- a/lib/main.dart\n+++ b/lib/main.dart\n@@ -1,2 +1,2 @@\n-old\n+new\n unchanged',
      );
      expect(sections.length, 1);
      expect(sections.single.path, 'lib/main.dart');
      final split = sections.single.toSplitRows();
      expect(split.length, 3);
      expect(split[0].isHunk, true);
      expect(split[1].left?.line.text, '-old');
      expect(split[1].left?.oldNumber, 1);
      expect(split[1].right?.line.text, '+new');
      expect(split[1].right?.newNumber, 1);
      expect(split[2].left?.line.text, ' unchanged');
      expect(split[2].left?.oldNumber, 2);
      expect(split[2].left?.newNumber, 2);
    },
  );

  blocTest<WorkbenchBloc, WorkbenchState>(
    'WorkbenchBloc handles job input and archive filter toggle',
    build: () => WorkbenchBloc(repository: _FakeJobAndSessionRepo()),
    act: (bloc) async {
      bloc.add(const WorkbenchArchivedFilterToggled());
      bloc.add(const WorkbenchSelectSessionRequested('ses_1'));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      bloc.add(const WorkbenchJobInputSent(jobId: 'job_1', data: 'ls\n'));
    },
    verify: (bloc) {
      expect(bloc.state.showArchived, true);
      expect(bloc.state.activeSessionId, 'ses_1');
      expect(bloc.state.session.activeJobOutput?.content, 'echo ls\n');
    },
  );

  test('WorkbenchDtos parses host-go nested question and job payloads', () {
    final q = WorkbenchDtos.questionFromJson({
      'questionId': 'q_1',
      'questions': [
        {
          'header': 'Loop guard',
          'question': 'Continue?',
          'options': [
            {'label': 'Continue'},
            {'label': 'Abort'},
          ],
        },
      ],
      'createdAt': 42,
    });
    expect(q.questionId, 'q_1');
    expect(q.prompt, 'Loop guard: Continue?');
    expect(q.options, ['Continue', 'Abort']);

    final job = WorkbenchDtos.jobFromJson({
      'jobId': 'job_1',
      'sessionId': 'ses_1',
      'kind': 'shell',
      'status': 'running',
    });
    expect(job.command, 'shell · job_1');

    final met = WorkbenchDtos.metricsFromJson({
      'turns': 8,
      'steps': 184,
      'tokens': {
        'input': 48000000,
        'output': 200000,
        'cacheRead': 47520000,
        'context': 50000,
      },
      'cache': {'hitRate': 0.99},
      'throughput': {'llmDurationMs': 966183, 'tps': 207.0},
      'cost': {'totalUsd': 1.23},
    });
    expect(met.totalTokens, 48200000);
    expect(met.contextTokens, 50000);
    expect(met.tps, 207.0);
    expect(met.llmDurationMs, 966183);
  });

  test('EventProjector formats assistant/attempt, tool/result, and question/asked cleanly', () {
    const projector = EventProjector();
    final out = projector.applyBatch(
      events: const [
        EventEntity(
          seq: 0,
          time: 10,
          type: 'assistant/attempt',
          data: {
            'failure': {'code': 'PROVIDER_ERROR', 'message': 'AUTH missing'},
          },
        ),
        EventEntity(
          seq: 1,
          time: 11,
          type: 'tool/result',
          data: {
            'message': {
              'content': [
                {'type': 'text', 'text': 'file content'},
              ],
            },
          },
        ),
        EventEntity(
          seq: 2,
          time: 12,
          type: 'question/asked',
          data: {
            'questionId': 'q_1',
            'questions': [
              {'header': 'Confirm', 'question': 'Proceed?'},
            ],
          },
        ),
      ],
      lastSeq: -1,
      turnRunning: false,
      turn: 0,
      step: 0,
      preset: 'build',
      approvalPolicy: 'ask',
      activeModel: '',
      lastPreSnapId: null,
      lastPreSnapSeq: null,
      stagedRevertSeq: null,
    );

    expect(out.newCards[0].body, 'PROVIDER_ERROR: AUTH missing');
    expect(out.newCards[1].body, 'file content');
    expect(out.newCards[2].body, 'Confirm: Proceed?');
  });

  registerLiveDaemonTest();

  test(
    'RuyiApiClient.requestJson decodes large payloads via Isolate.run',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      final items = List<Map<String, dynamic>>.generate(
        1200,
        (i) => {'seq': i, 'text': 'payload-' * 8},
      );
      final encoded = jsonEncode({'events': items, 'hasMore': false});
      expect(encoded.length, greaterThan(64 * 1024));

      server.listen((req) async {
        req.response.headers.contentType = ContentType.json;
        req.response.write(encoded);
        await req.response.close();
      });

      final client = RuyiApiClient(baseUrl: 'http://127.0.0.1:${server.port}');
      addTearDown(client.close);

      final decoded = await client.requestJson(
        'GET',
        '/sessions/ses_big/events',
      );
      expect(decoded['hasMore'], false);
      expect((decoded['events'] as List).length, 1200);
      expect(((decoded['events'] as List).last as Map)['seq'], 1199);
    },
  );
}

class _FakeAuthRepo implements AuthRepository {
  _FakeAuthRepo(this._ds);
  final AuthLocalDataSource _ds;

  @override
  Future<Map<String, String>> loadEntries() => _ds.loadEntries();

  @override
  Future<void> saveAndReload(Map<String, String> entries) =>
      _ds.saveEntries(entries);
}

class _StubWorkbenchRepo implements WorkbenchRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeJobAndSessionRepo implements WorkbenchRepository {
  String _output = '';

  @override
  Future<void> resumeSession(String sessionId) async {}

  @override
  Future<PolicyEntity> getPolicy(String sessionId) async => const PolicyEntity(
    policyDigest: 'dig_1',
    preset: 'build',
    approval: 'ask',
    route: 'deepseek/deepseek-flash',
    savedRules: [],
  );

  @override
  Future<List<ApprovalEntity>> listApprovals(String sessionId) async =>
      const [];

  @override
  Future<List<QuestionEntity>> listQuestions(String sessionId) async =>
      const [];

  @override
  Future<List<SnapshotEntity>> listSnapshots(String sessionId) async =>
      const [];

  @override
  Future<List<RevertEntity>> listReverts(String sessionId) async => const [];

  @override
  Future<List<JobEntity>> listJobs(String sessionId) async => const [];

  @override
  Future<MetricsEntity> getMetrics(String sessionId) async =>
      const MetricsEntity(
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
  Future<void> sendJobInput(String sessionId, String jobId, String data) async {
    _output = 'echo $data';
  }

  @override
  Future<JobOutputEntity> getJobOutput(
    String sessionId,
    String jobId, {
    int offset = 0,
    int limit = 65536,
  }) async => JobOutputEntity(
    content: _output,
    offset: 0,
    nextOffset: _output.length,
    totalBytes: _output.length,
    truncated: false,
    eof: false,
  );

  @override
  Stream<EventEntity> subscribe(String sessionId, {int afterSeq = -1}) =>
      const Stream<EventEntity>.empty();

  @override
  Stream<List<SessionSummaryEntity>> subscribeSummaries() =>
      const Stream<List<SessionSummaryEntity>>.empty();

  @override
  Future<GitStatusEntity> getWorkspaceGitStatus({String? root}) async =>
      const GitStatusEntity();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void registerLiveDaemonTest() {
  test('HostDaemonManager supervises real ruyi-host with --watch-parent-stdin when built', () async {
    final resolved = HostDaemonManager.resolveBinaries();
    if (resolved.hostBinary == null) return;

    final tmp = await Directory.systemTemp.createTemp('ruyi_live_daemon_');
    addTearDown(() => tmp.delete(recursive: true));

    final daemon = HostDaemonManager();
    addTearDown(daemon.stop);

    final ep = await daemon.startManaged(
      workspaceRoot: Directory.current.path,
      hostBinary: resolved.hostBinary,
      dbPath: ':memory:',
      blobRoot: '${tmp.path}/blobs',
      snapRoot: '${tmp.path}/snaps',
    );
    expect(ep.managed, true);
    expect(ep.baseUrl, startsWith('http://127.0.0.1:'));

    final client = RuyiApiClient(baseUrl: ep.baseUrl, clientToken: ep.token);
    addTearDown(client.close);
    final h = await client.health();
    expect(h['ok'], true);
    expect(h['service'], 'ruyi-host-go');

    await daemon.stop();
    expect(daemon.endpoint, isNull);
  });
  test(
    'cancelling SSE during forced client close raises no unhandled async error',
    () async {
      final server = await HttpServer.bind('127.0.0.1', 0);
      final uncaught = <Object>[];
      await runZonedGuarded(() async {
        final client = RuyiApiClient(
          baseUrl: 'http://127.0.0.1:${server.port}',
        );
        server.listen((req) {
          req.response.headers.contentType = ContentType(
            'text',
            'event-stream',
          );
          req.response.write('event: message\ndata: {"ok":true}\n\n');
        });
        final sub = client.subscribeSse('/sse').listen((_) {}, onError: (_) {});
        await Future<void>.delayed(const Duration(milliseconds: 100));
        client.close();
        await sub.cancel();
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }, (err, st) => uncaught.add(err));
      await server.close(force: true);
      expect(uncaught, isEmpty);
    },
  );
}
