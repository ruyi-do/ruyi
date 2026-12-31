import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ruyi_desktop/features/workbench/domain/entities/workbench_entities.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/session_event_connection.dart';

void main() {
  testWidgets('connection batches deltas before events in one window', (tester) async {
    final controller = StreamController<EventEntity>();
    final events = <List<EventEntity>>[];
    final deltas = <(String, String)>[];
    final connection = SessionEventConnection(
      subscribe: (_, _) => controller.stream,
      latestSeq: (_) => -1,
      canReconnect: (_) => false,
      onEvents: (_, batch) => events.add(batch),
      onDeltas: (_, text, reasoning) => deltas.add((text, reasoning)),
      onError: (_, _) {},
    );

    connection.connect('ses_a', afterSeq: -1);
    controller.add(const EventEntity(
      seq: 1,
      time: 1,
      type: 'stream.delta',
      data: {'type': 'text-delta', 'text': 'hel'},
    ));
    controller.add(const EventEntity(
      seq: 1,
      time: 1,
      type: 'stream.delta',
      data: {'type': 'text-delta', 'text': 'lo'},
    ));
    controller.add(const EventEntity(
      seq: 1,
      time: 2,
      type: 'user/message',
      data: {'text': 'hello'},
    ));
    await tester.pump();
    expect(events, isEmpty);
    expect(deltas, isEmpty);

    await tester.pump(const Duration(milliseconds: 24));
    expect(deltas, [('hello', '')]);
    expect(events, hasLength(1));
    expect(events.single.single.type, 'user/message');

    unawaited(connection.disconnect());
    unawaited(controller.close());
    await tester.pump();
  });

  testWidgets('superseded connection drops old session events', (tester) async {
    final controllers = <String, StreamController<EventEntity>>{};
    final events = <String, List<EventEntity>>{};
    final connection = SessionEventConnection(
      subscribe: (sessionId, _) {
        final controller = StreamController<EventEntity>();
        controllers[sessionId] = controller;
        return controller.stream;
      },
      latestSeq: (_) => -1,
      canReconnect: (_) => true,
      onEvents: (sessionId, batch) => events[sessionId] = batch,
      onDeltas: (_, _, _) {},
      onError: (_, _) {},
    );

    connection.connect('ses_a', afterSeq: -1);
    controllers['ses_a']!.add(const EventEntity(
      seq: 0,
      time: 1,
      type: 'user/message',
      data: {'text': 'from A'},
    ));
    await tester.pump();

    connection.connect('ses_b', afterSeq: -1);
    controllers['ses_a']!.add(const EventEntity(
      seq: 1,
      time: 2,
      type: 'user/message',
      data: {'text': 'stale A'},
    ));
    controllers['ses_b']!.add(const EventEntity(
      seq: 0,
      time: 3,
      type: 'user/message',
      data: {'text': 'from B'},
    ));
    await tester.pump(const Duration(milliseconds: 24));

    expect(events.keys, ['ses_b']);
    expect(events['ses_b']!.single.data['text'], 'from B');

    unawaited(connection.disconnect());
    unawaited(controllers['ses_a']?.close());
    unawaited(controllers['ses_b']?.close());
    await tester.pump();
  });

  testWidgets('reconnect uses last sequence and exponential backoff', (tester) async {
    final controllers = <StreamController<EventEntity>>[];
    final requestedAfter = <int>[];
    var latestSeq = -1;
    final connection = SessionEventConnection(
      subscribe: (_, afterSeq) {
        requestedAfter.add(afterSeq);
        final controller = StreamController<EventEntity>();
        controllers.add(controller);
        return controller.stream;
      },
      latestSeq: (_) => latestSeq,
      canReconnect: (_) => true,
      onEvents: (_, _) {},
      onDeltas: (_, _, _) {},
      onError: (_, _) {},
    );

    connection.connect('ses_a', afterSeq: -1);
    expect(requestedAfter, [-1]);
    latestSeq = 5;
    controllers[0].close();
    await tester.pump();

    await tester.pump(const Duration(milliseconds: 999));
    expect(requestedAfter, [-1]);
    await tester.pump(const Duration(milliseconds: 1));
    expect(requestedAfter, [-1, 5]);

    controllers[1].close();
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(requestedAfter, [-1, 5, 5]);

    unawaited(connection.disconnect());
    unawaited(controllers[2].close());
    await tester.pump();
  });

  testWidgets('disconnect cancels pending batches and reconnect timers', (tester) async {
    var subscribeCount = 0;
    final controllers = <StreamController<EventEntity>>[];
    final events = <List<EventEntity>>[];
    final connection = SessionEventConnection(
      subscribe: (_, _) {
        subscribeCount++;
        final controller = StreamController<EventEntity>();
        controllers.add(controller);
        return controller.stream;
      },
      latestSeq: (_) => 1,
      canReconnect: (_) => true,
      onEvents: (_, batch) => events.add(batch),
      onDeltas: (_, _, _) {},
      onError: (_, _) {},
    );

    connection.connect('ses_a', afterSeq: -1);
    controllers[0].add(const EventEntity(
      seq: 1,
      time: 1,
      type: 'user/message',
      data: {'text': 'pending'},
    ));
    await tester.pump();
    unawaited(connection.disconnect());
    await tester.pump(const Duration(milliseconds: 30));
    expect(events, isEmpty);
    expect(subscribeCount, 1);

    controllers[0].close();
    unawaited(connection.disconnect());
    await tester.pump(const Duration(seconds: 10));
    expect(subscribeCount, 1);
  });
}
