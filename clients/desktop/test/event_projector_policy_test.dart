import 'package:flutter_test/flutter_test.dart';

import 'package:ruyi_desktop/features/workbench/domain/entities/workbench_entities.dart';
import 'package:ruyi_desktop/features/workbench/domain/usecases/event_projector.dart';

void main() {
  test('policy notices project as system cards and approval action fills the tool label', () {
    const projector = EventProjector();
    final out = projector.applyBatch(
      events: const [
        EventEntity(seq: 1, time: 1, type: 'turn/start', data: {'turn': 1}),
        EventEntity(
          seq: 2,
          time: 2,
          type: 'user/message',
          data: {
            'content': [
              {'type': 'text', 'text': '[policy] Approval policy is never.'},
            ],
            'source': {'kind': 'policy-notice'},
          },
        ),
        EventEntity(
          seq: 3,
          time: 3,
          type: 'approval/asked',
          data: {
            'approvalId': 'apr_1',
            'action': 'shell',
            'resource': 'git status --short',
            'reason': 'shell command requires approval',
          },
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

    final notice = out.newCards.firstWhere(
      (card) =>
          card.kind == TimelineCardKind.system && card.title == 'policy-notice',
    );
    expect(notice.body, contains('Approval policy is never'));
    expect(
      out.newCards.where((card) => card.kind == TimelineCardKind.user),
      isEmpty,
    );

    final approval = out.newCards.firstWhere(
      (card) => card.kind == TimelineCardKind.approval,
    );
    expect(approval.body, 'shell · git status --short');
  });

  test('compaction timeline card surfaces context usage and fallback reason', () {
    const projector = EventProjector();
    final out = projector.applyBatch(
      events: const [
        EventEntity(
          seq: 10,
          time: 10,
          type: 'compaction/summary',
          data: {
            'strategy': 'model',
            'replacedSeqs': [2, 3, 4, 5],
            'beforeTokens': 97000,
            'thresholdTokens': 96000,
            'contextWindow': 128000,
            'durationMs': 420,
            'usedModel': 'routed/mock-1',
            'summary': 'Goal: finish the migration.\nFiles: a.go, b.go.\nNext: run tests.',
          },
        ),
        EventEntity(
          seq: 11,
          time: 11,
          type: 'compaction/summary',
          data: {
            'strategy': 'mechanical',
            'replacedSeqs': [7, 8],
            'fallbackReason': 'PROVIDER_UNAVAILABLE: all candidates failed',
          },
        ),
      ],
      lastSeq: -1,
      turnRunning: false,
      turn: 1,
      step: 0,
      preset: 'build',
      approvalPolicy: 'ask',
      activeModel: 'routed/mock-1',
      lastPreSnapId: null,
      lastPreSnapSeq: null,
      stagedRevertSeq: null,
    );

    final modelCard = out.newCards.firstWhere((card) => card.seq == 10);
    expect(modelCard.body, contains('context compacted (model)'));
    expect(modelCard.body, contains('97k/128k tok'));
    expect(modelCard.body, contains('4 entries'));
    expect(modelCard.body, contains('routed/mock-1'));
    expect(modelCard.body, contains('420ms'));
    expect(
      modelCard.compactionSummary,
      'Goal: finish the migration.\nFiles: a.go, b.go.\nNext: run tests.',
    );

    final mechanicalCard = out.newCards.firstWhere((card) => card.seq == 11);
    expect(mechanicalCard.body, contains('context compacted (mechanical)'));
    expect(mechanicalCard.body, contains('2 entries'));
    expect(
      mechanicalCard.body,
      contains('fallback PROVIDER_UNAVAILABLE: all candidates failed'),
    );
    expect(mechanicalCard.compactionSummary, isNull);
  });
}
