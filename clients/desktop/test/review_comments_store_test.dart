import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ruyi_desktop/features/workbench/data/services/review_comments_store.dart';

void main() {
  test('ReviewCommentsStore handles corrupt JSON, round-trips, and rejects empty body',
      () async {
    final tmpDir = Directory.systemTemp.createTempSync('ruyi_review_comments_');
    addTearDown(() => tmpDir.deleteSync(recursive: true));
    final filePath = '${tmpDir.path}/review_comments.json';
    File(filePath).writeAsStringSync('{corrupt-json');

    final store = ReviewCommentsStore(filePath: filePath);
    expect(await store.list('ses_1'), isEmpty);
    expect(await store.list(''), isEmpty);

    await expectLater(
      () => store.add('ses_1', path: 'a.dart', body: '   '),
      throwsA(isA<ArgumentError>()),
    );

    final c1 = await store.add('ses_1', path: 'a.dart', line: 12, body: '  check null  ');
    final c2 = await store.add('ses_1', path: 'b.dart', body: 'rename var');
    expect(c1.body, 'check null');

    final loaded = await store.list('ses_1');
    expect(loaded.map((c) => c.id), [c1.id, c2.id]);
    expect(loaded.first.line, 12);

    await store.remove('ses_1', c1.id);
    final afterRemove = await store.list('ses_1');
    expect(afterRemove.map((c) => c.id), [c2.id]);

    await store.remove('ses_1', c2.id);
    expect(await store.list('ses_1'), isEmpty);

    final leftoverTmps = tmpDir
        .listSync()
        .where((e) => e.path.contains('.tmp-'))
        .toList();
    expect(leftoverTmps, isEmpty);
  });
}
