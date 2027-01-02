import 'dart:async';
import 'dart:io';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ruyi_desktop/core/network/ruyi_api_client.dart';
import 'package:ruyi_desktop/core/theme/ruyi_theme.dart';
import 'package:ruyi_desktop/features/settings/data/datasources/settings_local_datasource.dart';
import 'package:ruyi_desktop/features/updater/data/services/app_update_service.dart';
import 'package:ruyi_desktop/features/updater/domain/entities/app_update_info.dart';
import 'package:ruyi_desktop/features/workbench/data/services/review_comments_store.dart';
import 'package:ruyi_desktop/features/workbench/presentation/widgets/mermaid_preview.dart';
import 'package:ruyi_desktop/features/workbench/domain/entities/workbench_entities.dart';
import 'package:ruyi_desktop/features/workbench/domain/repositories/workbench_repository.dart';
import 'package:ruyi_desktop/features/workbench/domain/usecases/event_projector.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_bloc.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_event.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_state.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/session_view_state.dart';

class _FakeRepo implements WorkbenchRepository {
  _FakeRepo({List<SessionEntity>? sessions, this.promptError, this.kernelAvailable = true})
      : sessions = sessions ??
            [
              const SessionEntity(
                sessionId: 'ses_demo',
                workspaceRoots: ['/tmp/ws'],
                createdAt: 1000,
                updatedAt: 2000,
                mode: 'dry-run',
                title: 'Demo title',
              ),
            ];

  List<SessionEntity> sessions;
  Object? promptError;
  bool kernelAvailable;
  final List<String> promptCalls = <String>[];
  final List<String> renameCalls = <String>[];
  final List<int?> forkCalls = <int?>[];
  final List<({String? snapshotId, int? targetSeq, List<String>? paths})> stageRevertCalls =
      <({String? snapshotId, int? targetSeq, List<String>? paths})>[];
  Stream<({String event, Map<String, dynamic> data})> jobStream = const Stream.empty();
  List<JobEntity> jobs = const <JobEntity>[];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<({String defaultModel, List<ProviderEntity> providers})> listProviders() async =>
      (defaultModel: 'deepseek/deepseek-chat', providers: const <ProviderEntity>[]);

  @override
  Future<({String defaultModel, List<ModelEntity> models})> listModels({String? provider}) async =>
      (defaultModel: 'deepseek/deepseek-chat', models: const <ModelEntity>[]);

  @override
  Future<List<SessionEntity>> listSessions() async => List<SessionEntity>.from(sessions);

  @override
  Future<List<SkillEntity>> listSkills({String? root}) async => const <SkillEntity>[];

  @override
  Future<Map<String, dynamic>> checkHealth() async => <String, dynamic>{
        'ok': true,
        'kernelAvailable': kernelAvailable,
      };

  @override
  Stream<List<SessionSummaryEntity>> subscribeSummaries() => const Stream.empty();

  @override
  Stream<EventEntity> subscribe(String sessionId, {int afterSeq = -1}) => const Stream.empty();

  @override
  Future<void> resumeSession(String sessionId) async {}

  @override
  Future<void> deleteSession(String sessionId, {bool cleanupWorktree = false}) async {
    sessions.removeWhere((session) => session.sessionId == sessionId);
  }

  @override
  Future<void> archiveSession(
    String sessionId, {
    bool archived = true,
    bool cleanupWorktree = false,
  }) async {}

  @override
  Future<PolicyEntity> getPolicy(String sessionId) async => const PolicyEntity(
        policyDigest: 'digest',
        preset: 'build',
        approval: 'ask',
        route: '',
        savedRules: <RuleEntity>[],
      );

  @override
  Future<List<ApprovalEntity>> listApprovals(String sessionId) async => const <ApprovalEntity>[];

  @override
  Future<List<QuestionEntity>> listQuestions(String sessionId) async => const <QuestionEntity>[];

  @override
  Future<List<SnapshotEntity>> listSnapshots(String sessionId) async => const <SnapshotEntity>[];

  @override
  Future<List<RevertEntity>> listReverts(String sessionId) async => const <RevertEntity>[];

  @override
  Future<List<JobEntity>> listJobs(String sessionId) async => jobs;

  @override
  Future<MetricsEntity> getMetrics(String sessionId) async => const MetricsEntity(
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
  Future<void> stageRevert(
    String sessionId, {
    int? targetSeq,
    String? snapshotId,
    List<String>? paths,
  }) async {
    stageRevertCalls.add((snapshotId: snapshotId, targetSeq: targetSeq, paths: paths));
  }

  final List<({String path, String patch})> revertHunkCalls = <({String path, String patch})>[];

  @override
  Future<void> revertHunk(String sessionId, {required String path, required String patch}) async {
    revertHunkCalls.add((path: path, patch: patch));
  }

  @override
  Future<JobOutputEntity> getJobOutput(
    String sessionId,
    String jobId, {
    int offset = 0,
    int limit = 65536,
  }) async =>
      const JobOutputEntity(
        content: 'hello ',
        offset: 0,
        nextOffset: 6,
        totalBytes: 6,
        truncated: false,
        eof: false,
      );

  @override
  Stream<({String event, Map<String, dynamic> data})> subscribeJobOutputStream(
    String sessionId,
    String jobId, {
    int offset = 0,
  }) =>
      jobStream;

  @override
  Future<SnapshotDiffEntity> getSnapshotDiff(
    String sessionId, {
    String? fromSnapshotId,
    String? toSnapshotId,
    String? scope,
  }) async =>
      const SnapshotDiffEntity(
        fromSnapshotId: '',
        toSnapshotId: '',
        paths: <String>[],
        diff: '',
        truncated: false,
      );

  @override
  Future<void> prompt(
    String sessionId, {
    required String text,
    String delivery = 'steer',
    List<WorkbenchAttachment> attachments = const <WorkbenchAttachment>[],
  }) async {
    promptCalls.add(text);
    if (promptError != null) throw promptError!;
  }

  @override
  Future<void> setMode(
    String sessionId, {
    String? preset,
    String? approval,
    String? route,
    String? thinking,
  }) async {}

  @override
  Future<void> renameSession(String sessionId, String title) async {
    renameCalls.add('$sessionId:$title');
    sessions = sessions
        .map((s) => s.sessionId == sessionId ? s.copyWith(title: title) : s)
        .toList(growable: false);
  }

  @override
  Future<({String childId, int copiedEvents})> forkSession(
    String sessionId, {
    int? upToSeq,
  }) async {
    forkCalls.add(upToSeq);
    return (childId: 'child', copiedEvents: 1);
  }
}

Future<void> _settle() async {
  for (var i = 0; i < 8; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  group('EventProjector Wave 1', () {
    const projector = EventProjector();

    test('turn/end marks unfinished running tools as interrupted instead of ok', () {
      final outcome = projector.applyBatch(
        events: const [
          EventEntity(seq: 0, time: 1, type: 'turn/start', data: {'turn': 1}),
          EventEntity(seq: 1, time: 2, type: 'tool/call', data: {
            'callId': 'call_1',
            'toolName': 'shell',
            'name': 'shell',
            'args': {'command': 'sleep 99'},
            'arguments': '{"command":"sleep 99"}',
          }),
          EventEntity(seq: 2, time: 3, type: 'turn/end', data: {'turn': 1, 'reason': 'stop'}),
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
      final tools = outcome.updatedCards.where((c) => c.kind == TimelineCardKind.tool).toList();
      expect(tools, isNotEmpty);
      expect(tools.first.toolStatus, 'interrupted');
      expect(outcome.updatedCards.any((c) => c.kind == TimelineCardKind.tool && c.toolStatus == 'ok'), isFalse);
    });

    test('user/message prefers displayText for UI while keeping rawPrompt', () {
      final outcome = projector.applyBatch(
        events: const [
          EventEntity(seq: 0, time: 1, type: 'user/message', data: {
            'text': '<skill name="hello">long expanded instructions</skill> to Bob',
            'displayText': '/hello to Bob',
          }),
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
      final user = outcome.updatedCards.singleWhere((c) => c.kind == TimelineCardKind.user);
      expect(user.body, '/hello to Bob');
      expect(user.rawPrompt, '/hello to Bob');
    });

    test('assistant usage builds per-turn trust stats with cache and duration', () {
      final outcome = projector.applyBatch(
        events: const [
          EventEntity(seq: 0, time: 100, type: 'turn/start', data: {'turn': 1}),
          EventEntity(seq: 1, time: 200, type: 'assistant/message', data: {
            'turn': 1,
            'message': {
              'model': 'deepseek/deepseek-chat',
              'content': [
                {'type': 'text', 'text': 'hello there'},
              ],
            },
            'usage': {
              'inputTokens': 100,
              'outputTokens': 20,
              'cacheReadTokens': 80,
              'durationMs': 1500,
            },
            'costUsd': 0.0012,
          }),
          EventEntity(seq: 2, time: 1600, type: 'turn/end', data: {'turn': 1, 'reason': 'stop'}),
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
      final trust = outcome.trustByTurn[1];
      expect(trust, isNotNull);
      expect(trust!.model, 'deepseek/deepseek-chat');
      expect(trust.inputTokens, 100);
      expect(trust.outputTokens, 20);
      expect(trust.cacheReadTokens, 80);
      expect(trust.durationMs, 1500);
      expect(trust.endSeq, 2);
      expect(trust.startedOrEqual(), isTrue);
    });

    test('projector attaches cold-start metrics to the causing header and marks unreported cache unknown', () {
      final outcome = projector.applyBatch(
        events: const [
          EventEntity(seq: 0, time: 100, type: 'turn/start', data: {'turn': 1}),
          EventEntity(
            seq: 1,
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
            seq: 2,
            time: 102,
            type: 'assistant/message',
            data: {
              'turn': 1,
              'message': {
                'model': 'magpie/opencode-go/deepseek-v4.1-flash',
                'content': [
                  {'type': 'text', 'text': 'working'},
                ],
              },
              'usage': {
                'inputTokens': 90972,
                'cacheReadTokens': 0,
                'outputTokens': 911,
              },
            },
          ),
          EventEntity(
            seq: 3,
            time: 103,
            type: 'assistant/message',
            data: {
              'turn': 1,
              'message': {
                'model': 'magpie/opencode-go/deepseek-v4.1-flash',
                'content': [
                  {'type': 'text', 'text': 'second'},
                ],
              },
              'usage': {'inputTokens': 1000, 'outputTokens': 10},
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

      final headerCard = outcome.updatedCards.firstWhere(
        (c) => c.title == 'request/header',
      );
      expect(headerCard.body, contains('cache series s4 (route)'));
      expect(headerCard.inputTokens, 90972);
      expect(headerCard.cacheReadTokens, 0);
      expect(headerCard.cacheHitPercent, 0);
      expect(outcome.trustByTurn[1]!.seriesReason, 'route');
      expect(
        outcome.updatedCards
            .where((c) => c.kind == TimelineCardKind.assistant)
            .length,
        2,
      );
    });

    test('projector leaves cache hit unknown when the provider never reports cache fields', () {
      final outcome = projector.applyBatch(
        events: const [
          EventEntity(seq: 0, time: 100, type: 'turn/start', data: {'turn': 1}),
          EventEntity(
            seq: 1,
            time: 101,
            type: 'assistant/message',
            data: {
              'turn': 1,
              'message': {
                'content': [
                  {'type': 'text', 'text': 'hello'},
                ],
              },
              'usage': {'inputTokens': 1000, 'outputTokens': 10},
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
      expect(outcome.trustByTurn[1]!.cacheHitPercent, isNull);
      expect(outcome.trustByTurn[1]!.cacheReadTokens, isNull);
    });

    test('projector turns budget stop and repeated approval denial into actionable cards', () {
      final outcome = projector.applyBatch(
        events: const [
          EventEntity(
            seq: 0,
            time: 100,
            type: 'policy/set',
            data: {'key': 'approval', 'value': 'never'},
          ),
          EventEntity(seq: 1, time: 101, type: 'turn/start', data: {'turn': 1}),
          EventEntity(
            seq: 2,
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
            seq: 3,
            time: 103,
            type: 'approval/decided',
            data: {'approvalId': 'a1', 'outcome': 'rejected', 'turn': 1},
          ),
          EventEntity(
            seq: 4,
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
            seq: 5,
            time: 105,
            type: 'approval/decided',
            data: {'approvalId': 'a2', 'outcome': 'rejected', 'turn': 1},
          ),
          EventEntity(
            seq: 6,
            time: 106,
            type: 'loop/tripped',
            data: {
              'rule': 'token_budget',
              'detail': 'turn token budget exhausted (230808/200000)',
              'action': 'L3',
            },
          ),
          EventEntity(
            seq: 7,
            time: 107,
            type: 'turn/end',
            data: {'turn': 1, 'reason': 'budget'},
          ),
        ],
        lastSeq: -1,
        turnRunning: true,
        turn: 0,
        step: 0,
        preset: 'build',
        approvalPolicy: 'never',
        activeModel: '',
        lastPreSnapId: null,
        lastPreSnapSeq: null,
        stagedRevertSeq: null,
      );

      final tripped = outcome.updatedCards.firstWhere(
        (c) => c.title == 'loop/tripped',
      );
      expect(tripped.errorCode, 'token_budget');
      expect(tripped.body, contains('230808/200000'));

      final blocked = outcome.updatedCards.firstWhere(
        (c) => c.title == 'approval_blocked',
      );
      expect(blocked.errorCode, 'APPROVAL_BLOCKED');
      expect(blocked.body, 'approval_blocked:never:2');
      expect(blocked.kind, TimelineCardKind.error);
    });

    test('turn/end verify_failed emits an explicit error card', () {
      final outcome = projector.applyBatch(
        events: const [
          EventEntity(
            seq: 1,
            time: 1000,
            type: 'turn/start',
            data: {'turn': 1},
          ),
          EventEntity(
            seq: 2,
            time: 1050,
            type: 'user/message',
            data: {
              'source': {'kind': 'user'},
              'content': [
                {'type': 'text', 'text': 'fix tests'},
              ],
            },
          ),
          EventEntity(
            seq: 3,
            time: 2000,
            type: 'turn/end',
            data: {'turn': 1, 'reason': 'verify_failed'},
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

      final failed = outcome.updatedCards.firstWhere(
        (c) => c.title == 'verify_failed',
      );
      expect(failed.kind, TimelineCardKind.error);
      expect(failed.errorCode, 'VERIFY_FAILED');
      expect(failed.body, contains('not marked completed'));
      expect(failed.rawPrompt, 'fix tests');
      final turnEnd = outcome.updatedCards.firstWhere(
        (c) => c.title == 'turn/end',
      );
      expect(turnEnd.body, 'verify_failed');
      expect(outcome.trustByTurn[1]?.verifyStatus, 'failed');
    });

    test('verify status becomes passed then stale after subsequent write', () {
      final passed = projector.applyBatch(
        events: const [
          EventEntity(seq: 1, time: 1000, type: 'turn/start', data: {'turn': 1}),
          EventEntity(
            seq: 2,
            time: 1100,
            type: 'effect/intent',
            data: {'effectId': 'eff_verify_1', 'kind': 'ShellExec'},
          ),
          EventEntity(
            seq: 3,
            time: 1200,
            type: 'effect/outcome',
            data: {'effectId': 'eff_verify_1', 'status': 'ok', 'turn': 1},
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
      expect(passed.trustByTurn[1]?.verifyStatus, 'passed');

      final stale = projector.applyBatch(
        events: const [
          EventEntity(seq: 1, time: 1000, type: 'turn/start', data: {'turn': 1}),
          EventEntity(
            seq: 2,
            time: 1100,
            type: 'effect/intent',
            data: {'effectId': 'eff_verify_1', 'kind': 'ShellExec'},
          ),
          EventEntity(
            seq: 3,
            time: 1200,
            type: 'effect/outcome',
            data: {'effectId': 'eff_verify_1', 'status': 'ok', 'turn': 1},
          ),
          EventEntity(
            seq: 4,
            time: 1300,
            type: 'effect/intent',
            data: {'effectId': 'eff_write_1', 'kind': 'FsWrite'},
          ),
          EventEntity(
            seq: 5,
            time: 1400,
            type: 'effect/outcome',
            data: {'effectId': 'eff_write_1', 'status': 'ok', 'turn': 1},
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
      expect(stale.trustByTurn[1]?.verifyStatus, 'stale');
    });
  });

  group('WorkbenchBloc trust fixes', () {
    test('session views are isolated and restored from the active-session cache', () async {
      final repo = _FakeRepo(
        sessions: const [
          SessionEntity(
            sessionId: 'ses_a',
            workspaceRoots: ['/tmp/ws'],
            createdAt: 1000,
            updatedAt: 2000,
            mode: 'real',
            title: 'Session A',
          ),
          SessionEntity(
            sessionId: 'ses_b',
            workspaceRoots: ['/tmp/ws'],
            createdAt: 1001,
            updatedAt: 2001,
            mode: 'real',
            title: 'Session B',
          ),
        ],
      );
      final bloc = WorkbenchBloc(repository: repo);
      addTearDown(bloc.close);

      bloc.add(const WorkbenchHostConnected());
      await _settle();
      expect(bloc.state.activeSessionId, 'ses_a');

      bloc.add(const WorkbenchEventsReceived('ses_a', [
        EventEntity(seq: 0, time: 1, type: 'user/message', data: {'text': 'from A'}),
      ]));
      await _settle();
      expect(bloc.state.session.cards.single.body, 'from A');

      bloc.add(const WorkbenchSelectSessionRequested('ses_b'));
      await _settle();
      expect(bloc.state.activeSessionId, 'ses_b');
      expect(bloc.state.session.cards, isEmpty);

      bloc.add(const WorkbenchEventsReceived('ses_b', [
        EventEntity(seq: 0, time: 2, type: 'user/message', data: {'text': 'from B'}),
      ]));
      await _settle();
      expect(bloc.state.session.cards.single.body, 'from B');

      bloc.add(const WorkbenchSelectSessionRequested('ses_a'));
      await _settle();
      expect(bloc.state.activeSessionId, 'ses_a');
      expect(bloc.state.session.cards.single.body, 'from A');
    });

    test('event batches ignore duplicates and events for another session', () async {
      final repo = _FakeRepo(
        sessions: const [
          SessionEntity(
            sessionId: 'ses_a',
            workspaceRoots: ['/tmp/ws'],
            createdAt: 1000,
            updatedAt: 2000,
            mode: 'real',
            title: 'Session A',
          ),
          SessionEntity(
            sessionId: 'ses_b',
            workspaceRoots: ['/tmp/ws'],
            createdAt: 1001,
            updatedAt: 2001,
            mode: 'real',
            title: 'Session B',
          ),
        ],
      );
      final bloc = WorkbenchBloc(repository: repo);
      addTearDown(bloc.close);

      bloc.add(const WorkbenchHostConnected());
      await _settle();
      bloc.add(const WorkbenchEventsReceived('ses_a', [
        EventEntity(seq: 0, time: 1, type: 'user/message', data: {'text': 'first'}),
      ]));
      await _settle();
      bloc.add(const WorkbenchEventsReceived('ses_a', [
        EventEntity(seq: 0, time: 2, type: 'user/message', data: {'text': 'duplicate'}),
      ]));
      await _settle();
      bloc.add(const WorkbenchEventsReceived('ses_b', [
        EventEntity(seq: 1, time: 3, type: 'user/message', data: {'text': 'wrong session'}),
      ]));
      await _settle();

      expect(bloc.state.session.lastSeq, 0);
      expect(bloc.state.session.cards, hasLength(1));
      expect(bloc.state.session.cards.single.body, 'first');
    });

    blocTest<WorkbenchBloc, WorkbenchState>(
      'deleting the active session clears its scoped view',
      build: () => WorkbenchBloc(repository: _FakeRepo()),
      seed: () => const WorkbenchState(
        connected: true,
        activeSessionId: 'ses_demo',
        session: SessionViewState(
          cards: [
            TimelineCard(
              seq: 1,
              kind: TimelineCardKind.assistant,
              title: 'Assistant',
              body: 'hello',
            ),
          ],
          snapshots: [
            SnapshotEntity(
              snapshotId: 'snap_1',
              sessionId: 'ses_demo',
              turn: 1,
              step: 1,
              phase: 'pre',
              repoOid: 'oid_1',
            ),
          ],
          activeDiff: SnapshotDiffEntity(
            fromSnapshotId: 'snap_1',
            toSnapshotId: 'snap_2',
            paths: ['a.txt'],
            diff: 'diff',
            truncated: false,
          ),
          stagedRevertSeq: 1,
          lastPreSnapId: 'snap_1',
          lastPreSnapSeq: 1,
          streamingText: 'partial',
        ),
      ),
      act: (bloc) async {
        bloc.add(const WorkbenchDeleteSessionRequested('ses_demo'));
        await Future<void>.delayed(const Duration(milliseconds: 10));
      },
      verify: (bloc) {
        expect(bloc.state.activeSessionId, isNull);
        expect(bloc.state.session.cards, isEmpty);
        expect(bloc.state.session.snapshots, isEmpty);
        expect(bloc.state.session.activeDiff, isNull);
        expect(bloc.state.session.stagedRevertSeq, isNull);
        expect(bloc.state.session.lastPreSnapId, isNull);
        expect(bloc.state.session.lastPreSnapSeq, isNull);
        expect(bloc.state.session.streamingText, isEmpty);
      },
    );

    test('prompt failure keeps draft text and maps 503 to kernel unavailable', () async {
      final repo = _FakeRepo(
        promptError: const RuyiApiException(
          503,
          '/sessions/ses_demo/prompt',
          '{"error":{"code":"KERNEL_UNAVAILABLE","message":"kernel missing"}}',
        ),
      );
      final bloc = WorkbenchBloc(repository: repo);
      bloc.add(const WorkbenchHostConnected());
      await _settle();
      expect(bloc.state.activeSessionId, 'ses_demo');
      bloc.add(const WorkbenchPromptSubmitted(text: 'please run tests'));
      await _settle();
      expect(bloc.state.lastFailedPrompt, 'please run tests');
      expect(bloc.state.failedPromptNonce, 1);
      expect(bloc.state.errorCode, 'KERNEL_UNAVAILABLE');
      expect(bloc.state.kernelAvailable, isFalse);
      expect(bloc.state.session.cards, isEmpty);

      // Retry succeeds and records history.
      repo.promptError = null;
      bloc.add(const WorkbenchRetryPrompt('please run tests'));
      await _settle();
      expect(bloc.state.lastFailedPrompt, isNull);
      expect(bloc.state.inputHistory['ses_demo'], ['please run tests']);
      expect(bloc.state.kernelAvailable, isFalse);
      await bloc.close();
    });

    test('rename, fork upToSeq, draft append and health refresh work', () async {
      final repo = _FakeRepo(kernelAvailable: false);
      final bloc = WorkbenchBloc(repository: repo);
      bloc.add(const WorkbenchHostConnected());
      await _settle();

      bloc.add(const WorkbenchRenameSession('ses_demo', 'Renamed session'));
      await _settle();
      expect(repo.renameCalls, ['ses_demo:Renamed session']);
      expect(bloc.state.sessions.first.title, 'Renamed session');

      bloc.add(const WorkbenchDraftAppended('@lib/main.dart '));
      await _settle();
      expect(bloc.state.drafts['ses_demo'], '@lib/main.dart ');
      bloc.add(const WorkbenchDraftAppended('line'));
      await _settle();
      expect(bloc.state.drafts['ses_demo'], contains('line'));

      bloc.add(const WorkbenchForkAtSeq(5));
      await _settle();
      expect(repo.forkCalls, [5]);

      bloc.add(const WorkbenchKernelHealthRequested());
      await _settle();
      expect(bloc.state.kernelAvailable, isFalse);
      await bloc.close();
    });
  });

  group('Wave 2 review, revert and terminal streaming', () {
    test('ReviewCommentsStore persists, lists and deletes comments per session', () async {
      final dir = await Directory.systemTemp.createTemp('ruyi_review_test_');
      addTearDown(() async {
        if (dir.existsSync()) await dir.delete(recursive: true);
      });
      final store = ReviewCommentsStore(filePath: '${dir.path}/review_comments.json');
      final added = await store.add(
        'ses_1',
        path: 'lib/main.dart',
        line: 12,
        body: 'Check null safety here',
      );
      expect(added.id, isNotEmpty);
      await store.add('ses_2', path: 'a.txt', body: 'other session');
      final list1 = await store.list('ses_1');
      expect(list1, hasLength(1));
      expect(list1.first.path, 'lib/main.dart');
      expect(list1.first.line, 12);
      expect((await store.list('ses_2')), hasLength(1));
      await store.remove('ses_1', added.id);
      expect(await store.list('ses_1'), isEmpty);
      expect(await store.list('ses_2'), hasLength(1));
    });

    test('partial stageRevert forwards paths and job SSE chunks append output', () async {
      final controller = StreamController<({String event, Map<String, dynamic> data})>.broadcast();
      addTearDown(controller.close);
      final repo = _FakeRepo();
      repo.jobStream = controller.stream;
      repo.jobs = const [
        JobEntity(
          jobId: 'job_1',
          sessionId: 'ses_demo',
          command: 'bash',
          status: 'running',
        ),
      ];
      final bloc = WorkbenchBloc(repository: repo);
      bloc.add(const WorkbenchHostConnected());
      await _settle();

      bloc.add(const WorkbenchStageRevertRequested(snapshotId: 'snap_1', paths: ['a.txt']));
      await _settle();
      expect(repo.stageRevertCalls, hasLength(1));
      expect(repo.stageRevertCalls.first.snapshotId, 'snap_1');
      expect(repo.stageRevertCalls.first.paths, ['a.txt']);

      bloc.add(const WorkbenchJobOutputRequested('job_1'));
      await _settle();
      expect(bloc.state.session.activeJobId, 'job_1');
      expect(bloc.state.session.activeJobOutput?.content, 'hello ');

      controller.add((
        event: 'output',
        data: <String, dynamic>{
          'content': 'world',
          'offset': 6,
          'nextOffset': 11,
          'totalBytes': 11,
          'truncated': false,
          'eof': true,
        },
      ));
      await _settle();
      expect(bloc.state.session.activeJobOutput?.content, 'hello world');
      expect(bloc.state.session.activeJobOutput?.eof, isTrue);
      expect(bloc.state.session.jobs.first.status, 'exited');
      await bloc.close();
    });

    test('revertHunk forwards path and patch through the repository', () async {
      final repo = _FakeRepo();
      final bloc = WorkbenchBloc(repository: repo);
      bloc.add(const WorkbenchHostConnected());
      await _settle();

      bloc.add(const WorkbenchRevertHunkRequested(path: 'lib/a.dart', patch: 'diff body'));
      await _settle();
      expect(repo.revertHunkCalls, hasLength(1));
      expect(repo.revertHunkCalls.first.path, 'lib/a.dart');
      expect(repo.revertHunkCalls.first.patch, 'diff body');
      await bloc.close();
    });

    test('preview update channel selects prereleases from releases list', () {
      const current = AppVersion(major: 1, minor: 0, patch: 0);
      final releases = [
        <String, dynamic>{
          'tag_name': 'v2.0.0',
          'draft': true,
          'html_url': 'https://example.com/draft',
          'assets': <dynamic>[],
        },
        <String, dynamic>{
          'tag_name': 'v1.2.0-rc.1',
          'draft': false,
          'prerelease': true,
          'html_url': 'https://example.com/rc',
          'assets': [
            {
              'name': 'Ruyi-1.2.0-rc.1-darwin-arm64.dmg',
              'browser_download_url': 'https://example.com/rc.dmg',
              'size': 100,
            },
          ],
        },
        <String, dynamic>{
          'tag_name': 'v1.1.0',
          'draft': false,
          'html_url': 'https://example.com/stable',
          'assets': <dynamic>[],
        },
      ];
      final preview = AppUpdateService.pickBestFromReleases(
        releases,
        currentVersion: current,
        fallbackPageUrl: 'https://example.com/releases',
      );
      expect(preview, isNotNull);
      expect(preview!.latestVersion.display, '1.2.0-rc.1');
      expect(preview.releasePageUrl, 'https://example.com/rc');
      expect(preview.sha256DownloadUrl, isNull);
      final none = AppUpdateService.pickBestFromReleases(
        releases,
        currentVersion: const AppVersion(major: 9, minor: 0, patch: 0),
        fallbackPageUrl: 'https://example.com/releases',
      );
      expect(none, isNull);
    });
  });

  group('Mermaid preview', () {
    test('parses TD flowchart nodes, shapes, labels and chained edges', () {
      final graph = parseMermaidFlowchart(
        'flowchart TD\n'
        'A[Start] --> B{Check}\n'
        'B -->|yes| C(Run test)\n'
        'B -- no --> D[Fix]\n'
        'D --> C\n',
      );
      expect(graph.direction, 'TD');
      expect(graph.nodes['A']?.label, 'Start');
      expect(graph.nodes['B']?.label, 'Check');
      expect(graph.nodes['C']?.label, 'Run test');
      expect(graph.edges.any((e) => e.from == 'B' && e.to == 'C' && e.label == 'yes'), isTrue);
      expect(graph.edges.any((e) => e.from == 'B' && e.to == 'D' && e.label == 'no'), isTrue);
      expect(graph.ranks.length, greaterThanOrEqualTo(3));
    });

    testWidgets('MermaidPreview renders flowchart nodes without overflow', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              child: MermaidPreview(
                source: 'flowchart LR\nA[Start] --> B{OK?}\nB --> C[Done]',
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Start'), findsOneWidget);
      expect(find.text('OK?'), findsOneWidget);
      expect(find.text('Done'), findsOneWidget);
    });
  });

  group('Design token guard', () {
    test('themes override Material purple containers and use dense readable type scale', () {
      final light = buildRuyiLightTheme();
      final dark = buildRuyiDarkTheme();
      final defaultLight = ThemeData.light(useMaterial3: true).colorScheme;
      final defaultDark = ThemeData.dark(useMaterial3: true).colorScheme;
      expect(light.colorScheme.primaryContainer, isNot(defaultLight.primaryContainer));
      expect(light.colorScheme.secondaryContainer, isNot(defaultLight.secondaryContainer));
      expect(light.colorScheme.tertiary, isNot(defaultLight.tertiary));
      expect(dark.colorScheme.secondaryContainer, isNot(defaultDark.secondaryContainer));
      expect(light.colorScheme.surfaceTint, const Color(0x00000000));
      expect(RuyiTextStyles.body.fontSize, 13.5);
      expect(RuyiTextStyles.bodySmall.fontSize, 12.5);
      expect(RuyiTextStyles.caption.fontSize, lessThanOrEqualTo(12));
      expect(RuyiMotion.instant, const Duration(milliseconds: 90));
      expect(RuyiMotion.micro, const Duration(milliseconds: 140));
      expect(RuyiMotion.panel, const Duration(milliseconds: 180));
    });
  });

  group('Settings and updater security', () {
    test('default settings path lives under ~/.ruyi', () {
      final path = SettingsLocalDataSource.defaultSettingsFilePath(
        env: const {'HOME': '/Users/alice'},
      );
      expect(path, '/Users/alice/.ruyi/desktop_settings.json');
      final custom = SettingsLocalDataSource.defaultSettingsFilePath(
        env: const {'HOME': '/Users/alice', 'RUYI_HOME': '/tmp/ruyi-home'},
      );
      expect(custom, '/tmp/ruyi-home/desktop_settings.json');
    });

    test('update checksum verification fails closed when sidecar is missing', () async {
      final service = AppUpdateService();
      const info = AppUpdateInfo(
        latestVersion: AppVersion(major: 1, minor: 0, patch: 0),
        releasePageUrl: 'https://example.com/releases',
      );
      await expectLater(
        () => service.verifyChecksum(info, '/tmp/does-not-exist.dmg'),
        throwsA(isA<UpdateException>()),
      );
      expect(File('/tmp/does-not-exist.dmg').existsSync(), isFalse);
    });
  });
}

extension on TurnTrustStats {
  bool startedOrEqual() => (startSeq ?? 0) >= 0 && endSeq != null;
}
