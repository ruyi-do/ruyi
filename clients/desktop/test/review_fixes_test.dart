import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ruyi_desktop/core/network/ruyi_api_client_manager.dart';
import 'package:ruyi_desktop/features/workbench/data/repositories/workbench_repository_impl.dart';

void main() {
  test('stageRevert sends paths in POST request body when provided', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));

    Map<String, dynamic>? capturedBody;
    server.listen((req) async {
      final raw = await utf8.decoder.bind(req).join();
      capturedBody = jsonDecode(raw) as Map<String, dynamic>;
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode({'ok': true}));
      await req.response.close();
    });

    final manager = RuyiApiClientManager();
    manager.configure(
      baseUrl: 'http://${server.address.address}:${server.port}',
      token: 'tok',
    );
    final repo = WorkbenchRepositoryImpl(apiManager: manager);

    await repo.stageRevert(
      'ses_1',
      snapshotId: 'snap_1',
      paths: ['lib/a.dart', 'lib/b.dart'],
    );

    expect(capturedBody, isNotNull);
    expect(capturedBody!['snapshotId'], 'snap_1');
    expect(capturedBody!['paths'], ['lib/a.dart', 'lib/b.dart']);
  });

  test('package-macos-desktop.sh does not pass @env: to notarytool', () {
    final script = File('../../scripts/package-macos-desktop.sh').readAsStringSync();
    expect(script, isNot(contains('@env:APPLE_APP_PASSWORD')));
    expect(script, contains('notarytool store-credentials'));
    expect(script, contains('--keychain-profile'));
  });
}
