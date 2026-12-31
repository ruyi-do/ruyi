import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ruyi_desktop/core/network/ruyi_api_client_manager.dart';
import 'package:ruyi_desktop/features/workbench/data/repositories/workbench_repository_impl.dart';
import 'package:ruyi_desktop/features/workbench/domain/entities/workbench_entities.dart';
import 'package:ruyi_desktop/features/workbench/presentation/bloc/session_view_state.dart';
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

  test('package-macos-desktop.sh signs, notarizes, staples, and verifies the DMG', () {
    final script = File('../../scripts/package-macos-desktop.sh').readAsStringSync();
    expect(script, contains('notarytool submit'));
    expect(script, contains('--output-format json'));
    expect(script, contains('stapler staple'));
    expect(script, contains('stapler validate'));
    expect(script, contains('spctl --assess'));
    expect(script, contains('--options runtime --timestamp'));
    expect(script, contains('APPLE_API_KEY_ID'));
    expect(script, contains('REQUIRE_NOTARIZATION'));
    expect(script, contains('incomplete Apple ID notarization credentials'));
  });

  test('release workflow provisions the API key and requires notarization', () {
    final workflow = File('../../.github/workflows/release.yml').readAsStringSync();
    expect(workflow, contains('Require signing and notarization for release tags'));
    expect(workflow, contains('MACOS_CERT_P12'));
    expect(workflow, contains('MACOS_CERT_PASSWORD'));
    expect(workflow, contains('CODESIGN_IDENTITY'));
    expect(workflow, contains('APPLE_TEAM_ID'));
    expect(workflow, contains('APPLE_API_KEY'));
    expect(workflow, contains('APPLE_API_KEY_ID'));
    expect(workflow, contains('APPLE_API_ISSUER'));
    expect(workflow, contains('appstoreconnect_api_key.p8'));
    expect(
      workflow,
      contains(
        "REQUIRE_NOTARIZATION: \${{ startsWith(github.ref, 'refs/tags/v') && '1' || '0' }}",
      ),
    );
  });

  test('desktop updater verifies code signature and Team ID before quarantine cleanup', () {
    final swift = File(
      '../../clients/desktop/macos/Runner/MainFlutterWindow.swift',
    ).readAsStringSync();
    final scriptMarker = 'let script = """';
    final scriptStart = swift.indexOf(scriptMarker);
    expect(scriptStart, greaterThanOrEqualTo(0));
    final scriptBodyStart = scriptStart + scriptMarker.length;
    final scriptEnd = swift.indexOf('"""', scriptBodyStart);
    expect(scriptEnd, greaterThan(scriptBodyStart));
    final updaterScript = swift.substring(scriptBodyStart, scriptEnd);

    final verifyIndex = updaterScript.indexOf(
      '/usr/bin/codesign --verify --deep --strict',
    );
    final xattrIndex = updaterScript.indexOf('/usr/bin/xattr -cr');
    expect(verifyIndex, greaterThanOrEqualTo(0));
    expect(xattrIndex, greaterThan(verifyIndex));
    expect(updaterScript, contains('TeamIdentifier='));
    expect(updaterScript, contains('CURRENT_TEAM'));
    expect(updaterScript, contains('NEW_TEAM'));
    expect(swift, contains('codeSignTeamIdentifier(at: sourceAppPath)'));
    expect(swift, contains('current_app_unsigned'));
    expect(swift, contains('signature_invalid'));
    expect(swift, contains('team_mismatch'));
  });

  test('user-facing docs do not ask users to clear quarantine with xattr', () {
    for (final path in [
      '../../README.md',
      '../../README.zh-CN.md',
      '../../docs/user-guide.md',
      '../../docs/user/guide/installation.zh.md',
      '../../docs/user/guide/troubleshooting.zh.md',
      'lib/core/host/daemon_manager.dart',
    ]) {
      expect(File(path).readAsStringSync(), isNot(contains('xattr -cr')), reason: path);
    }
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
      session: SessionViewState(activeModel: 'deepseek/deepseek-chat'),
      providers: [deepseek, magpieConnected],
    );
    expect(withMagpie.blockingUnconfiguredProvider, isNull);

    const withoutUsableMagpie = WorkbenchState(
      session: SessionViewState(activeModel: 'deepseek/deepseek-chat'),
      providers: [deepseek, magpieEmpty],
    );
    expect(withoutUsableMagpie.blockingUnconfiguredProvider?.id, 'deepseek');
  });
}
