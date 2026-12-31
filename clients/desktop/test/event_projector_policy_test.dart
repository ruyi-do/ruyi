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
}
