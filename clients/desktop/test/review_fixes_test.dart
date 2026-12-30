import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ruyi_desktop/core/network/ruyi_api_client_manager.dart';
import 'package:ruyi_desktop/features/workbench/data/repositories/workbench_repository_impl.dart';
import 'package:ruyi_desktop/features/workbench/domain/entities/workbench_entities.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/workbench_state.dart';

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

  test('revertHunk posts path and patch to diff/revert-hunk', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));

    String? capturedPath;
    Map<String, dynamic>? capturedBody;
    server.listen((req) async {
      capturedPath = req.uri.path;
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

    await repo.revertHunk('ses_1', path: 'lib/a.dart', patch: '@@ -1 +1 @@\n-a\n+b\n');

    expect(capturedPath, '/sessions/ses_1/diff/revert-hunk');
    expect(capturedBody, isNotNull);
    expect(capturedBody!['path'], 'lib/a.dart');
    expect(capturedBody!['patch'], contains('@@ -1 +1 @@'));
  });

  test('package-macos-desktop.sh does not pass @env: to notarytool', () {
    final script = File('../../scripts/package-macos-desktop.sh').readAsStringSync();
    expect(script, isNot(contains('@env:APPLE_APP_PASSWORD')));
    expect(script, contains('notarytool store-credentials'));
    expect(script, contains('--keychain-profile'));
  });

  test('blockingUnconfiguredProvider ignores unconfigured deepseek when magpie is usable', () {
    const deepseek = ProviderEntity(
      id: 'deepseek',
      name: 'DeepSeek',
      baseUrl: 'https://api.deepseek.com',
      configured: false,
      authSource: 'none',
      authOptional: false,
      modelCount: 2,
    );
    const magpieConnected = ProviderEntity(
      id: 'magpie',
      name: 'Magpie',
      baseUrl: 'http://127.0.0.1:3425/v1',
      configured: true,
      authSource: 'optional',
      authOptional: true,
      modelCount: 3,
    );
    const magpieEmpty = ProviderEntity(
      id: 'magpie',
      name: 'Magpie',
      baseUrl: 'http://127.0.0.1:3425/v1',
      configured: true,
      authSource: 'optional',
      authOptional: true,
      modelCount: 0,
    );

    const withMagpie = WorkbenchState(
      activeModel: 'deepseek/deepseek-chat',
      providers: [deepseek, magpieConnected],
    );
    expect(withMagpie.blockingUnconfiguredProvider, isNull);

    const withoutUsableMagpie = WorkbenchState(
      activeModel: 'deepseek/deepseek-chat',
      providers: [deepseek, magpieEmpty],
    );
    expect(withoutUsableMagpie.blockingUnconfiguredProvider?.id, 'deepseek');
  });
}
