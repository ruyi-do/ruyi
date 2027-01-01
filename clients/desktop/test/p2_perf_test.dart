import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ruyi_desktop/features/workbench/domain/entities/workbench_entities.dart';
import 'package:ruyi_desktop/features/workbench/domain/usecases/event_projector.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/session_event_connection.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_bloc.dart';

void main() {
  group('P2 EventProjector incremental index', () {
    const projector = EventProjector();

    List<EventEntity> buildHistoricalEvents(int turns) {
      final events = <EventEntity>[];
      var seq = 0;
      for (var t = 1; t <= turns; t++) {
        events.add(EventEntity(
          seq: seq++,
          time: 1000 + seq,
          type: 'turn/start',
          data: {'turn': t},
        ));
        events.add(EventEntity(
          seq: seq++,
          time: 1000 + seq,
          type: 'user/message',
          data: {'turn': t, 'text': 'prompt-$t'},
        ));
        events.add(EventEntity(
          seq: seq++,
          time: 1000 + seq,
          type: 'assistant/message',
          data: {
            'turn': t,
            'message': {'content': 'reply-$t'},
            'usage': {'inputTokens': 100, 'outputTokens': 20},
          },
        ));
        events.add(EventEntity(
          seq: seq++,
          time: 1000 + seq,
          type: 'turn/end',
          data: {'turn': t, 'reason': 'completed'},
        ));
      }
      return events;
    }

    test('matches stateless projection on 1200+ historical cards without rescanning', () {
      // 300 turns * 4 cards/turn = 1,200 historical cards.
      final history = buildHistoricalEvents(300);
      final index = EventProjectorIndex();

      final initialIndexed = projector.applyBatch(
        events: history,
        lastSeq: -1,
        turnRunning: false,
        turn: 0,
        step: 0,
        preset: 'build',
        approvalPolicy: 'ask',
        activeModel: 'deepseek-chat',
        lastPreSnapId: null,
        lastPreSnapSeq: null,
        stagedRevertSeq: null,
        index: index,
      );
      final initialStateless = projector.applyBatch(
        events: history,
        lastSeq: -1,
        turnRunning: false,
        turn: 0,
        step: 0,
        preset: 'build',
        approvalPolicy: 'ask',
        activeModel: 'deepseek-chat',
        lastPreSnapId: null,
        lastPreSnapSeq: null,
        stagedRevertSeq: null,
      );

      expect(initialIndexed.updatedCards.length, 1200);
      expect(initialIndexed.updatedCards.length, initialStateless.updatedCards.length);
      expect(index.rebuildCount, 1);

      var seq = history.last.seq + 1;
      final batch1 = <EventEntity>[
        EventEntity(seq: seq++, time: 9000, type: 'turn/start', data: {'turn': 301}),
        EventEntity(seq: seq++, time: 9001, type: 'user/message', data: {'turn': 301, 'text': 'run checks'}),
        EventEntity(
          seq: seq++,
          time: 9002,
          type: 'request/header',
          data: {'turn': 301, 'startsSeries': true, 'reason': 'route'},
        ),
        EventEntity(
          seq: seq++,
          time: 9003,
          type: 'tool/call',
          data: {'turn': 301, 'callId': 'call_1', 'name': 'shell', 'argumentsRaw': '{"cmd":"ls"}'},
        ),
        EventEntity(
          seq: seq++,
          time: 9004,
          type: 'approval/asked',
          data: {'turn': 301, 'approvalId': 'ap_1', 'toolName': 'shell'},
        ),
        EventEntity(
          seq: seq++,
          time: 9005,
          type: 'approval/asked',
          data: {'turn': 301, 'approvalId': 'ap_2', 'toolName': 'shell'},
        ),
        EventEntity(
          seq: seq++,
          time: 9006,
          type: 'fs/observed',
          data: {'turn': 301, 'path': 'lib/main.dart'},
        ),
        EventEntity(
          seq: seq++,
          time: 9007,
          type: 'plan/updated',
          data: {
            'turn': 301,
            'steps': [
              {'title': 'Step 1', 'status': 'in_progress'},
            ],
          },
        ),
      ];

      final out1Indexed = projector.applyBatch(
        events: batch1,
        lastSeq: history.last.seq,
        turnRunning: initialIndexed.turnRunning,
        turn: initialIndexed.turn,
        step: initialIndexed.step,
        preset: initialIndexed.preset,
        approvalPolicy: initialIndexed.approvalPolicy,
        activeModel: initialIndexed.activeModel,
        lastPreSnapId: initialIndexed.lastPreSnapId,
        lastPreSnapSeq: initialIndexed.lastPreSnapSeq,
        stagedRevertSeq: initialIndexed.stagedRevertSeq,
        existingCards: initialIndexed.updatedCards,
        existingTrustByTurn: initialIndexed.trustByTurn,
        existingPlanSteps: initialIndexed.planSteps,
        existingGoal: initialIndexed.goal,
        index: index,
      );
      final out1Stateless = projector.applyBatch(
        events: batch1,
        lastSeq: history.last.seq,
        turnRunning: initialStateless.turnRunning,
        turn: initialStateless.turn,
        step: initialStateless.step,
        preset: initialStateless.preset,
        approvalPolicy: initialStateless.approvalPolicy,
        activeModel: initialStateless.activeModel,
        lastPreSnapId: initialStateless.lastPreSnapId,
        lastPreSnapSeq: initialStateless.lastPreSnapSeq,
        stagedRevertSeq: initialStateless.stagedRevertSeq,
        existingCards: initialStateless.updatedCards,
        existingTrustByTurn: initialStateless.trustByTurn,
        existingPlanSteps: initialStateless.planSteps,
        existingGoal: initialStateless.goal,
      );

      // Zero full-list rebuilds on synced incremental batch.
      expect(index.rebuildCount, 1);

      final batch2 = <EventEntity>[
        EventEntity(
          seq: seq++,
          time: 9010,
          type: 'tool/result',
          data: {
            'turn': 301,
            'callId': 'call_1',
            'message': {'content': 'ok'},
          },
        ),
        EventEntity(
          seq: seq++,
          time: 9011,
          type: 'approval/decided',
          data: {'turn': 301, 'approvalId': 'ap_1', 'outcome': 'rejected'},
        ),
        EventEntity(
          seq: seq++,
          time: 9012,
          type: 'approval/decided',
          data: {'turn': 301, 'approvalId': 'ap_2', 'outcome': 'rejected'},
        ),
        EventEntity(
          seq: seq++,
          time: 9013,
          type: 'fs/observed',
          data: {'turn': 301, 'path': 'lib/app.dart'},
        ),
        EventEntity(
          seq: seq++,
          time: 9014,
          type: 'plan/updated',
          data: {
            'turn': 301,
            'steps': [
              {'title': 'Step 1', 'status': 'completed'},
            ],
          },
        ),
        EventEntity(
          seq: seq++,
          time: 9015,
          type: 'assistant/message',
          data: {
            'turn': 301,
            'message': {'content': 'Done'},
            'usage': {'inputTokens': 250, 'outputTokens': 40, 'cacheReadTokens': 100},
          },
        ),
        EventEntity(
          seq: seq++,
          time: 9016,
          type: 'turn/end',
          data: {'turn': 301, 'reason': 'completed'},
        ),
      ];

      final out2Indexed = projector.applyBatch(
        events: batch2,
        lastSeq: batch1.last.seq,
        turnRunning: out1Indexed.turnRunning,
        turn: out1Indexed.turn,
        step: out1Indexed.step,
        preset: out1Indexed.preset,
        approvalPolicy: out1Indexed.approvalPolicy,
        activeModel: out1Indexed.activeModel,
        lastPreSnapId: out1Indexed.lastPreSnapId,
        lastPreSnapSeq: out1Indexed.lastPreSnapSeq,
        stagedRevertSeq: out1Indexed.stagedRevertSeq,
        existingCards: out1Indexed.updatedCards,
        existingTrustByTurn: out1Indexed.trustByTurn,
        existingPlanSteps: out1Indexed.planSteps,
        existingGoal: out1Indexed.goal,
        index: index,
      );
      final out2Stateless = projector.applyBatch(
        events: batch2,
        lastSeq: batch1.last.seq,
        turnRunning: out1Stateless.turnRunning,
        turn: out1Stateless.turn,
        step: out1Stateless.step,
        preset: out1Stateless.preset,
        approvalPolicy: out1Stateless.approvalPolicy,
        activeModel: out1Stateless.activeModel,
        lastPreSnapId: out1Stateless.lastPreSnapId,
        lastPreSnapSeq: out1Stateless.lastPreSnapSeq,
        stagedRevertSeq: out1Stateless.stagedRevertSeq,
        existingCards: out1Stateless.updatedCards,
        existingTrustByTurn: out1Stateless.trustByTurn,
        existingPlanSteps: out1Stateless.planSteps,
        existingGoal: out1Stateless.goal,
      );

      expect(index.rebuildCount, 1);
      expect(out2Indexed.updatedCards.length, out2Stateless.updatedCards.length);
      for (var i = 0; i < out2Indexed.updatedCards.length; i++) {
        final a = out2Indexed.updatedCards[i];
        final b = out2Stateless.updatedCards[i];
        expect(a.seq, b.seq);
        expect(a.kind, b.kind);
        expect(a.title, b.title);
        expect(a.body, b.body);
        expect(a.toolStatus, b.toolStatus);
        expect(a.errorCode, b.errorCode);
        expect(a.inputTokens, b.inputTokens);
        expect(a.rawPrompt, b.rawPrompt);
      }
      // Two rejected approvals must produce an APPROVAL_BLOCKED error card with rawPrompt.
      final blocked = out2Indexed.updatedCards
          .where((c) => c.errorCode == 'APPROVAL_BLOCKED')
          .toList();
      expect(blocked, hasLength(1));
      expect(blocked.single.rawPrompt, 'run checks');

      // Passing a reset/different card list (e.g. session switch or revert)
      // must auto-rebuild the index cleanly with zero ghost cards.
      final resetOut = projector.applyBatch(
        events: const [
          EventEntity(seq: 1, time: 10, type: 'user/message', data: {'text': 'fresh session'}),
        ],
        lastSeq: 0,
        turnRunning: false,
        turn: 0,
        step: 0,
        preset: 'build',
        approvalPolicy: 'ask',
        activeModel: 'deepseek-chat',
        lastPreSnapId: null,
        lastPreSnapSeq: null,
        stagedRevertSeq: null,
        existingCards: const [],
        index: index,
      );
      expect(index.rebuildCount, 2);
      expect(resetOut.updatedCards, hasLength(1));
      expect(resetOut.updatedCards.single.body, 'fresh session');
    });
  });

  group('P2 mergeEventWindow fast-path and dedup', () {
    EventEntity ev(int seq, String tag) => EventEntity(
          seq: seq,
          time: seq * 10,
          type: 'user/message',
          data: {'text': tag},
        );

    test('strictly increasing non-overlapping append preserves order', () {
      final older = List<EventEntity>.generate(1200, (i) => ev(i, 'old-$i'));
      final newer = List<EventEntity>.generate(5, (i) => ev(1200 + i, 'new-$i'));
      final merged = mergeEventWindow(older, newer);
      expect(merged.length, 1205);
      expect(merged.first.seq, 0);
      expect(merged[1199].seq, 1199);
      expect(merged[1200].seq, 1200);
      expect(merged.last.seq, 1204);
      expect(merged.last.data['text'], 'new-4');
    });

    test('out-of-order and duplicate seqs deduplicate with newer winning', () {
      final older = <EventEntity>[ev(5, 'old-5'), ev(2, 'old-2'), ev(8, 'old-8')];
      final newer = <EventEntity>[ev(8, 'new-8'), ev(3, 'new-3'), ev(2, 'new-2')];
      final merged = mergeEventWindow(older, newer);
      expect(merged.map((e) => e.seq).toList(), [2, 3, 5, 8]);
      expect(merged.first.data['text'], 'new-2');
      expect(merged.last.data['text'], 'new-8');
    });

    test('handles empty older or empty newer lists', () {
      final list = <EventEntity>[ev(10, 'a'), ev(11, 'b')];
      expect(mergeEventWindow(const [], list).map((e) => e.seq).toList(), [10, 11]);
      expect(mergeEventWindow(list, const []).map((e) => e.seq).toList(), [10, 11]);
    });
  });

  group('P2 SessionEventConnection VSync & cleanup', () {
    testWidgets('coalesces deltas and flushes aligned to frame callback', (tester) async {
      final controller = StreamController<EventEntity>();
      final deltas = <(String, String)>[];
      final events = <List<EventEntity>>[];
      final connection = SessionEventConnection(
        subscribe: (_, _) => controller.stream,
        latestSeq: (_) => -1,
        canReconnect: (_) => false,
        onEvents: (_, batch) => events.add(batch),
        onDeltas: (_, text, reasoning) => deltas.add((text, reasoning)),
        onError: (_, _) {},
      );

      connection.connect('ses_vsync', afterSeq: -1);
      controller.add(const EventEntity(
        seq: 1,
        time: 1,
        type: 'stream.delta',
        data: {'type': 'reasoning-delta', 'text': 'think '},
      ));
      controller.add(const EventEntity(
        seq: 1,
        time: 2,
        type: 'stream.delta',
        data: {'type': 'text-delta', 'text': 'ans'},
      ));
      controller.add(const EventEntity(
        seq: 2,
        time: 3,
        type: 'turn/end',
        data: {'turn': 1},
      ));

      await tester.pump();
      expect(deltas, isEmpty);
      expect(events, isEmpty);

      await tester.pump(const Duration(milliseconds: 16));
      expect(deltas, [('ans', 'think ')]);
      expect(events, hasLength(1));
      expect(events.single.single.type, 'turn/end');

      unawaited(connection.disconnect());
      unawaited(controller.close());
      await tester.pump();
    });

    testWidgets('disconnect cancels pending scheduled frame callback cleanly', (tester) async {
      final controller = StreamController<EventEntity>();
      final deltas = <(String, String)>[];
      final connection = SessionEventConnection(
        subscribe: (_, _) => controller.stream,
        latestSeq: (_) => -1,
        canReconnect: (_) => false,
        onEvents: (_, _) {},
        onDeltas: (_, text, reasoning) => deltas.add((text, reasoning)),
        onError: (_, _) {},
      );

      connection.connect('ses_cancel', afterSeq: -1);
      controller.add(const EventEntity(
        seq: 1,
        time: 1,
        type: 'stream.delta',
        data: {'type': 'text-delta', 'text': 'dropped'},
      ));
      await tester.pump();
      unawaited(connection.disconnect());
      await tester.pump(const Duration(milliseconds: 24));
      expect(deltas, isEmpty);

      unawaited(controller.close());
      await tester.pump();
    });

    testWidgets('timer fallback mode batches and flushes without SchedulerBinding', (tester) async {
      final controller = StreamController<EventEntity>();
      final deltas = <(String, String)>[];
      final connection = SessionEventConnection(
        subscribe: (_, _) => controller.stream,
        latestSeq: (_) => -1,
        canReconnect: (_) => false,
        onEvents: (_, _) {},
        onDeltas: (_, text, reasoning) => deltas.add((text, reasoning)),
        onError: (_, _) {},
        frameAligned: false,
      );

      connection.connect('ses_fallback', afterSeq: -1);
      controller.add(const EventEntity(
        seq: 1,
        time: 1,
        type: 'stream.delta',
        data: {'type': 'text-delta', 'text': 'hi'},
      ));
      await tester.pump();
      expect(deltas, isEmpty);

      await tester.pump(const Duration(milliseconds: 16));
      expect(deltas, [('hi', '')]);

      unawaited(connection.disconnect());
      unawaited(controller.close());
      await tester.pump();
    });
  });
}
