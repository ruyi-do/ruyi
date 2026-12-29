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

  test('AnsiParser converts SGR colors and strips cursor escape codes', () {
    final span = AnsiParser.toTextSpan(
      '\x1B[2J\x1B[1;32mPASS\x1B[0m done',
      baseStyle: const TextStyle(color: Color(0xFF111111)),
    );
    final plain = span.toPlainText();
    expect(plain, 'PASS done');
    final children = span.children!.cast<TextSpan>();
    expect(children.first.style?.fontWeight, FontWeight.w700);
    expect(children.first.style?.color, const Color(0xFF16A34A));
  });
}
