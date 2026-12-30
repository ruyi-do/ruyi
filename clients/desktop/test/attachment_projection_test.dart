import 'package:flutter_test/flutter_test.dart';
import 'package:ruyi_desktop/features/workbench/domain/entities/workbench_entities.dart';
import 'package:ruyi_desktop/features/workbench/domain/usecases/event_projector.dart';

void main() {
  test('EventProjector surfaces attachment blob hashes on user message cards', () {
    const projector = EventProjector();
    final blobHash = 'a' * 64;
    final batch = projector.applyBatch(
      events: [
        EventEntity(
          seq: 1,
          time: 1,
          type: 'user/message',
          data: {
            'content': [
              {'type': 'text', 'text': 'what is this?'},
              {'type': 'image_url', 'blobHash': blobHash, 'mimeType': 'image/png', 'name': 'shot.png'},
            ],
            'source': {'kind': 'user'},
          },
        ),
      ],
      lastSeq: -1,
      turnRunning: false,
      turn: 1,
      step: 1,
      preset: 'build',
      approvalPolicy: 'ask',
      activeModel: 'deepseek/deepseek-flash',
      lastPreSnapId: null,
      lastPreSnapSeq: null,
      stagedRevertSeq: null,
    );
    expect(batch.updatedCards.length, 1);
    final card = batch.updatedCards.first;
    expect(card.kind, TimelineCardKind.user);
    expect(card.body, contains('what is this?'));
    expect(card.attachmentBlobs, isNotNull);
    expect(card.attachmentBlobs!.length, 1);
    expect(card.attachmentBlobs!.first.length, 64);
  });

  test('WorkbenchAttachment.toJson carries exactly one of dataBase64 or path', () {
    // Host requires exactly one source; the local preview path must never be
    // sent alongside inline bytes or the prompt is rejected with 400.
    const att = WorkbenchAttachment(
      name: 'shot.png',
      mimeType: 'image/png',
      sizeBytes: 12,
      dataBase64: 'aGVsbG8=',
      path: '/tmp/shot.png',
    );
    final json = att.toJson();
    expect(json['name'], 'shot.png');
    expect(json['mimeType'], 'image/png');
    expect(json['sizeBytes'], 12);
    expect(json['dataBase64'], 'aGVsbG8=');
    expect(json.containsKey('path'), isFalse,
        reason: 'path is UI-only when inline bytes are present');

    const pathOnly = WorkbenchAttachment(
      name: 'notes.txt',
      mimeType: 'text/plain',
      sizeBytes: 5,
      path: '/workspace/notes.txt',
    );
    final pj = pathOnly.toJson();
    expect(pj['path'], '/workspace/notes.txt');
    expect(pj.containsKey('dataBase64'), isFalse);
  });
}
