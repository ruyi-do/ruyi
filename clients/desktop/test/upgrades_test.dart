import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ruyi_desktop/core/utils/ansi_parser.dart';
import 'package:ruyi_desktop/features/workbench/domain/entities/workbench_entities.dart';
import 'package:ruyi_desktop/features/workbench/domain/usecases/event_projector.dart';

void main() {
  test('EventProjector merges tool/call and tool/result by callId and surfaces series reset', () {
    const projector = EventProjector();
    final batch1 = projector.applyBatch(
      events: const [
        EventEntity(
          seq: 1,
          time: 1,
          type: 'request/header',
          data: {'startsSeries': true, 'seriesId': 's2', 'reason': 'compaction'},
        ),
        EventEntity(
          seq: 2,
          time: 2,
          type: 'tool/call',
          data: {
            'callId': 'call_1',
            'name': 'fs.read',
            'argumentsRaw': '{"path":"lib/main.dart"}',
          },
        ),
      ],
      lastSeq: -1,
      turnRunning: true,
      turn: 1,
      step: 1,
      preset: 'build',
      approvalPolicy: 'ask',
      activeModel: 'deepseek/deepseek-flash',
      lastPreSnapId: null,
      lastPreSnapSeq: null,
      stagedRevertSeq: null,
    );

    expect(batch1.updatedCards.length, 2);
    expect(batch1.updatedCards[0].body, contains('cache series s2'));
    expect(batch1.updatedCards[1].toolStatus, 'running');
    expect(batch1.updatedCards[1].meta, 'lib/main.dart');

    final batch2 = projector.applyBatch(
      events: const [
        EventEntity(
          seq: 3,
          time: 3,
          type: 'tool/result',
          data: {
            'callId': 'call_1',
            'message': {
              'isError': false,
              'content': 'void main() {}',
            },
          },
        ),
      ],
      lastSeq: 2,
      turnRunning: true,
      turn: 1,
      step: 1,
      preset: 'build',
      approvalPolicy: 'ask',
      activeModel: 'deepseek/deepseek-flash',
      lastPreSnapId: null,
      lastPreSnapSeq: null,
      stagedRevertSeq: null,
      existingCards: batch1.updatedCards,
    );

    expect(batch2.updatedCards.length, 2);
    final mergedTool = batch2.updatedCards[1];
    expect(mergedTool.toolStatus, 'ok');
    expect(mergedTool.toolArgs, '{"path":"lib/main.dart"}');
    expect(mergedTool.toolOutput, 'void main() {}');
  });

  test('EventProjector folds subagent audit events into the parent tool trace', () {
    const projector = EventProjector();
    final batch = projector.applyBatch(
      events: const [
        EventEntity(
          seq: 1,
          time: 1,
          type: 'tool/call',
          data: {
            'callId': 'c1',
            'name': 'subagent',
            'argumentsRaw': '{"task":"find answer"}',
          },
        ),
        EventEntity(
          seq: 2,
          time: 2,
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
          seq: 3,
          time: 3,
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
          seq: 4,
          time: 4,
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
          seq: 5,
          time: 5,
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
          seq: 6,
          time: 6,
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
          seq: 7,
          time: 7,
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
      ],
      lastSeq: 0,
      turnRunning: true,
      turn: 1,
      step: 1,
      preset: 'build',
      approvalPolicy: 'ask',
      activeModel: 'local/mock-1',
      lastPreSnapId: null,
      lastPreSnapSeq: null,
      stagedRevertSeq: null,
    );

    final tool = batch.updatedCards.singleWhere((c) => c.callId == 'c1');
    expect(tool.kind, TimelineCardKind.tool);
    expect(tool.subagentTrace, contains('subagent started (read · max 4)'));
    expect(tool.subagentTrace, contains('read (secret.txt)'));
    expect(tool.subagentTrace, contains('read ok: answer is 42'));
    expect(tool.subagentTrace, contains('subagent completed · read · 2 steps'));

    final followup = projector.applyBatch(
      events: const [
        EventEntity(
          seq: 8,
          time: 8,
          type: 'tool/result',
          data: {
            'callId': 'c1',
            'message': {
              'isError': false,
              'content': 'final child summary',
            },
          },
        ),
      ],
      lastSeq: 7,
      turnRunning: true,
      turn: 1,
      step: 1,
      preset: 'build',
      approvalPolicy: 'ask',
      activeModel: 'local/mock-1',
      lastPreSnapId: null,
      lastPreSnapSeq: null,
      stagedRevertSeq: null,
      existingCards: batch.updatedCards,
    );
    final merged = followup.updatedCards.singleWhere((c) => c.callId == 'c1');
    expect(merged.toolStatus, 'ok');
    expect(merged.toolOutput, 'final child summary');
    expect(merged.subagentTrace, contains('read ok: answer is 42'));
  });

  test('EventProjector shows host subagent completion as an audit card', () {
    const projector = EventProjector();
    final out = projector.applyBatch(
      events: const [
        EventEntity(
          seq: 1,
          time: 1,
          type: 'subagent/completed',
          data: {
            'taskId': 'task-1',
            'mode': 'write',
            'ok': true,
            'code': '',
            'steps': 3,
            'wrote': true,
            'summary': 'done',
          },
        ),
      ],
      lastSeq: 0,
      turnRunning: true,
      turn: 1,
      step: 1,
      preset: 'build',
      approvalPolicy: 'ask',
      activeModel: 'local/mock-1',
      lastPreSnapId: null,
      lastPreSnapSeq: null,
      stagedRevertSeq: null,
    );
    final audit = out.updatedCards.singleWhere((c) => c.title == 'subagent');
    expect(audit.kind, TimelineCardKind.audit);
    expect(audit.toolStatus, 'ok');
    expect(audit.body, contains('subagent completed · write · 3 steps'));
  });

  test('EventProjector folds goal/updated across continuation and completion', () {
    const projector = EventProjector();
    final setGoal = projector.applyBatch(
      events: const [
        EventEntity(
          seq: 1,
          time: 1,
          type: 'goal/updated',
          data: {
            'goal': 'ship the feature',
            'active': true,
            'rounds': 0,
            'maxRounds': 5,
            'turn': 1,
          },
        ),
      ],
      lastSeq: 0,
      turnRunning: true,
      turn: 1,
      step: 1,
      preset: 'build',
      approvalPolicy: 'ask',
      activeModel: 'local/mock-1',
      lastPreSnapId: null,
      lastPreSnapSeq: null,
      stagedRevertSeq: null,
    );
    expect(setGoal.goal?.text, 'ship the feature');
    expect(setGoal.goal?.active, isTrue);
    expect(setGoal.goal?.rounds, 0);
    expect(setGoal.goal?.maxRounds, 5);

    final continued = projector.applyBatch(
      events: const [
        EventEntity(
          seq: 2,
          time: 2,
          type: 'goal/updated',
          data: {
            'goal': 'ship the feature',
            'active': true,
            'rounds': 1,
            'maxRounds': 5,
            'turn': 2,
          },
        ),
      ],
      lastSeq: 1,
      turnRunning: true,
      turn: 2,
      step: 1,
      preset: 'build',
      approvalPolicy: 'ask',
      activeModel: 'local/mock-1',
      lastPreSnapId: null,
      lastPreSnapSeq: null,
      stagedRevertSeq: null,
      existingGoal: setGoal.goal,
    );
    expect(continued.goal?.active, isTrue);
    expect(continued.goal?.rounds, 1);

    final completed = projector.applyBatch(
      events: const [
        EventEntity(
          seq: 3,
          time: 3,
          type: 'goal/updated',
          data: {
            'goal': 'ship the feature',
            'active': false,
            'rounds': 1,
            'maxRounds': 5,
            'turn': 2,
          },
        ),
      ],
      lastSeq: 2,
      turnRunning: false,
      turn: 2,
      step: 1,
      preset: 'build',
      approvalPolicy: 'ask',
      activeModel: 'local/mock-1',
      lastPreSnapId: null,
      lastPreSnapSeq: null,
      stagedRevertSeq: null,
      existingGoal: continued.goal,
    );
    expect(completed.goal?.active, isFalse);
    expect(completed.goal?.text, 'ship the feature');

    final cleared = projector.applyBatch(
      events: const [
        EventEntity(
          seq: 4,
          time: 4,
          type: 'goal/updated',
          data: {
            'goal': '',
            'active': false,
            'rounds': 1,
            'maxRounds': 5,
            'turn': 2,
          },
        ),
      ],
      lastSeq: 3,
      turnRunning: false,
      turn: 2,
      step: 1,
      preset: 'build',
      approvalPolicy: 'ask',
      activeModel: 'local/mock-1',
      lastPreSnapId: null,
      lastPreSnapSeq: null,
      stagedRevertSeq: null,
      existingGoal: completed.goal,
    );
    expect(cleared.goal, isNull);
  });

  test('EventProjector folds plan/updated statuses and explanation', () {
    const projector = EventProjector();
    final first = projector.applyBatch(
      events: const [
        EventEntity(
          seq: 1,
          time: 1,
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
      ],
      lastSeq: 0,
      turnRunning: true,
      turn: 1,
      step: 1,
      preset: 'plan',
      approvalPolicy: 'ask',
      activeModel: 'local/mock-1',
      lastPreSnapId: null,
      lastPreSnapSeq: null,
      stagedRevertSeq: null,
    );
    final card = first.updatedCards.singleWhere(
      (item) => item.kind == TimelineCardKind.plan,
    );
    expect(first.planSteps.map((step) => step.title), [
      'Inspect the code',
      'Implement the fix',
      'Verify the result',
    ]);
    expect(card.title, 'Plan (1/3)');
    expect(card.meta, 'Keep the change narrow and verifiable.');
    expect(card.body, contains('- [x] Inspect the code'));
    expect(card.body, contains('- [>] Implement the fix'));
    expect(card.body, contains('- [ ] Verify the result'));

    final revised = projector.applyBatch(
      events: const [
        EventEntity(
          seq: 2,
          time: 2,
          type: 'plan/updated',
          data: {
            'steps': [
              {'content': 'Inspect the code', 'status': 'completed'},
              {'content': 'Ship a smaller fix', 'status': 'pending'},
            ],
            'turn': 2,
          },
        ),
      ],
      lastSeq: 1,
      turnRunning: true,
      turn: 2,
      step: 1,
      preset: 'plan',
      approvalPolicy: 'ask',
      activeModel: 'local/mock-1',
      lastPreSnapId: null,
      lastPreSnapSeq: null,
      stagedRevertSeq: null,
      existingCards: first.updatedCards,
      existingPlanSteps: first.planSteps,
    );
    final revisedCard = revised.updatedCards.singleWhere(
      (item) => item.kind == TimelineCardKind.plan,
    );
    expect(revisedCard.title, 'Plan (1/2)');
    expect(revisedCard.meta, isNull);
    expect(revisedCard.body, contains('- [ ] Ship a smaller fix'));
  });

  test('AnsiParser converts SGR colors and strips cursor escape codes', () {
    final span = AnsiParser.toTextSpan(
      '\x1B[2J\x1B[1;32mPASS\x1B[0m done',
      baseStyle: const TextStyle(color: Color(0xFF111111)),
    );
    final plain = span.toPlainText();
    expect(plain, 'PASS done');
    final children = span.children!.cast<TextSpan>();
    expect(children.first.style?.fontWeight, FontWeight.w700);
    expect(children.first.style?.color, const Color(0xFF15803D));
  });
}
