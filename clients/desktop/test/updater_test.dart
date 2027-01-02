import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ruyi_desktop/features/updater/data/services/app_update_service.dart';
import 'package:ruyi_desktop/features/updater/domain/entities/app_update_info.dart';
import 'package:ruyi_desktop/features/updater/presentation/cubit/update_cubit.dart';
import 'package:ruyi_desktop/features/updater/presentation/cubit/update_state.dart';

void main() {
  group('AppVersion', () {
    test('parses valid semver strings with optional v, prerelease, and build', () {
      expect(AppVersion.tryParse('0.3.1'), const AppVersion(major: 0, minor: 3, patch: 1));
      expect(AppVersion.tryParse('v1.2.3'), const AppVersion(major: 1, minor: 2, patch: 3));
      expect(
        AppVersion.tryParse('v1.2.3-beta.1+42'),
        const AppVersion(major: 1, minor: 2, patch: 3, preRelease: 'beta.1', build: '42'),
      );
      expect(AppVersion.tryParse('invalid'), isNull);
    });

    test('compares versions accurately including prereleases', () {
      final v031 = AppVersion.tryParse('0.3.1')!;
      final v032 = AppVersion.tryParse('0.3.2')!;
      final v040Beta = AppVersion.tryParse('0.4.0-beta.1')!;
      final v040 = AppVersion.tryParse('0.4.0')!;

      expect(v032 > v031, isTrue);
      expect(v040Beta > v032, isTrue);
      expect(v040 > v040Beta, isTrue);
      expect(v031 >= v031, isTrue);
      expect(v031 < v032, isTrue);
    });
  });

  group('AppUpdateService', () {
    test('parseReleasePayload extracts arm64 DMG and sha256 assets', () {
      final info = AppUpdateService.parseReleasePayload(
        {
          'tag_name': 'v0.4.0',
          'html_url': 'https://github.com/ruyi-do/ruyi/releases/tag/v0.4.0',
          'body': 'Bug fixes and improvements',
          'published_at': '2026-12-29T10:00:00Z',
          'assets': [
            {
              'name': 'Ruyi-0.4.0-darwin-arm64.dmg',
              'browser_download_url':
                  'https://example.com/Ruyi-0.4.0-darwin-arm64.dmg',
              'size': 123456,
            },
            {
              'name': 'Ruyi-0.4.0-darwin-arm64.dmg.sha256',
              'browser_download_url':
                  'https://example.com/Ruyi-0.4.0-darwin-arm64.dmg.sha256',
            },
          ],
        },
        fallbackPageUrl: 'https://github.com/ruyi-do/ruyi/releases/latest',
      );

      expect(info, isNotNull);
      expect(info!.latestVersion, const AppVersion(major: 0, minor: 4, patch: 0));
      expect(info.dmgAssetName, 'Ruyi-0.4.0-darwin-arm64.dmg');
      expect(info.dmgDownloadUrl, 'https://example.com/Ruyi-0.4.0-darwin-arm64.dmg');
      expect(info.dmgSizeBytes, 123456);
      expect(
        info.sha256DownloadUrl,
        'https://example.com/Ruyi-0.4.0-darwin-arm64.dmg.sha256',
      );
      expect(info.releaseNotes, 'Bug fixes and improvements');
    });

    test('downloads DMG and verifies matching SHA-256 checksum against local server',
        () async {
      final tmpDir = await Directory.systemTemp.createTemp('ruyi_updater_test_');
      addTearDown(() async {
        if (tmpDir.existsSync()) await tmpDir.delete(recursive: true);
      });

      final dmgBytes = utf8.encode('fake-dmg-content-12345');
      const fakeSha = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((req) {
        if (req.uri.path == '/Ruyi-0.4.0-darwin-arm64.dmg') {
          req.response.contentLength = dmgBytes.length;
          req.response.add(dmgBytes);
        } else if (req.uri.path == '/Ruyi-0.4.0-darwin-arm64.dmg.sha256') {
          req.response.write('$fakeSha  Ruyi-0.4.0-darwin-arm64.dmg\n');
        } else {
          req.response.statusCode = 404;
        }
        req.response.close();
      });

      final base = 'http://127.0.0.1:${server.port}';
      final service = AppUpdateService(
        tempDirectory: tmpDir,
        sha256Calculator: (_) async => fakeSha,
      );
      final info = AppUpdateInfo(
        latestVersion: const AppVersion(major: 0, minor: 4, patch: 0),
        releasePageUrl: '$base/release',
        dmgDownloadUrl: '$base/Ruyi-0.4.0-darwin-arm64.dmg',
        dmgAssetName: 'Ruyi-0.4.0-darwin-arm64.dmg',
        dmgSizeBytes: dmgBytes.length,
        sha256DownloadUrl: '$base/Ruyi-0.4.0-darwin-arm64.dmg.sha256',
      );

      final progressEvents = <double>[];
      final path = await service.downloadDmg(
        info,
        onProgress: progressEvents.add,
      );
      expect(File(path).existsSync(), isTrue);
      expect(await File(path).readAsBytes(), dmgBytes);
      expect(progressEvents.last, 1.0);

      final verified = await service.verifyChecksum(info, path);
      expect(verified, isTrue);
    });

    test('verifyChecksum deletes file and throws on mismatch', () async {
      final tmpDir = await Directory.systemTemp.createTemp('ruyi_updater_bad_');
      addTearDown(() async {
        if (tmpDir.existsSync()) await tmpDir.delete(recursive: true);
      });

      final dmgFile = File('${tmpDir.path}/bad.dmg');
      await dmgFile.writeAsString('corrupt');

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((req) {
        req.response.write(
          'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb  bad.dmg\n',
        );
        req.response.close();
      });

      final service = AppUpdateService(
        tempDirectory: tmpDir,
        sha256Calculator: (_) async =>
            'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc',
      );
      final info = AppUpdateInfo(
        latestVersion: const AppVersion(major: 0, minor: 4, patch: 0),
        releasePageUrl: 'https://example.com',
        sha256DownloadUrl: 'http://127.0.0.1:${server.port}/bad.dmg.sha256',
      );

      await expectLater(
        () => service.verifyChecksum(info, dmgFile.path),
        throwsA(isA<UpdateException>()),
      );
      expect(dmgFile.existsSync(), isFalse);
    });
  });

  group('UpdateCubit', () {
    test('transitions through check -> available -> download -> readyToInstall',
        () async {
      final fakeService = _FakeUpdateService(
        installed: const InstalledAppInfo(
          version: AppVersion(major: 0, minor: 3, patch: 1),
          build: '1',
          bundlePath: '/Applications/Ruyi.app',
        ),
        available: const AppUpdateInfo(
          latestVersion: AppVersion(major: 0, minor: 3, patch: 2),
          releasePageUrl: 'https://example.com/releases/v0.3.2',
          releaseNotes: 'Fixes',
          dmgDownloadUrl: 'https://example.com/Ruyi-0.3.2-darwin-arm64.dmg',
          dmgAssetName: 'Ruyi-0.3.2-darwin-arm64.dmg',
        ),
      );
      final cubit = UpdateCubit(service: fakeService);
      addTearDown(cubit.close);

      await cubit.loadCurrentVersion();
      expect(cubit.state.currentVersion, const AppVersion(major: 0, minor: 3, patch: 1));

      await cubit.checkForUpdates();
      expect(cubit.state.status, UpdateStatus.available);
      expect(cubit.state.hasUpdate, isTrue);
      expect(
        cubit.state.availableUpdate!.latestVersion,
        const AppVersion(major: 0, minor: 3, patch: 2),
      );

      await cubit.downloadUpdate();
      expect(cubit.state.status, UpdateStatus.readyToInstall);
      expect(cubit.state.downloadedDmgPath, '/tmp/Ruyi-0.3.2-darwin-arm64.dmg');

      await cubit.installDownloadedUpdate();
      expect(cubit.state.status, UpdateStatus.installing);
      expect(fakeService.installedTargetPath, '/Applications/Ruyi.app');
    });

    test('silent check ignores network errors without entering error state', () async {
      final fakeService = _FakeUpdateService(
        installed: const InstalledAppInfo(
          version: AppVersion(major: 0, minor: 3, patch: 1),
        ),
        throwOnCheck: true,
      );
      final cubit = UpdateCubit(service: fakeService);
      addTearDown(cubit.close);

      await cubit.checkForUpdates(silent: true);
      expect(cubit.state.status, UpdateStatus.idle);
      expect(cubit.state.errorMessage, isNull);

      await cubit.checkForUpdates(silent: false);
      expect(cubit.state.status, UpdateStatus.error);
      expect(cubit.state.errorMessage, isNotNull);
    });

    test('maps updater signature rejection to an explicit error', () async {
      final fakeService = _FakeUpdateService(
        installed: const InstalledAppInfo(
          version: AppVersion(major: 0, minor: 3, patch: 1),
          build: '1',
          bundlePath: '/Applications/Ruyi.app',
        ),
        available: const AppUpdateInfo(
          latestVersion: AppVersion(major: 0, minor: 3, patch: 2),
          releasePageUrl: 'https://example.com/releases/v0.3.2',
          releaseNotes: 'Fixes',
          dmgDownloadUrl: 'https://example.com/Ruyi-0.3.2-darwin-arm64.dmg',
          dmgAssetName: 'Ruyi-0.3.2-darwin-arm64.dmg',
        ),
        installResult: 'team_mismatch',
      );
      final cubit = UpdateCubit(service: fakeService);
      addTearDown(cubit.close);

      await cubit.loadCurrentVersion();
      await cubit.checkForUpdates();
      await cubit.downloadUpdate();
      await cubit.installDownloadedUpdate();

      expect(cubit.state.status, UpdateStatus.error);
      expect(cubit.state.errorMessage, contains('different developer team'));
    });

    test('unsigned app install error directs user to signed release', () async {
      final fakeService = _FakeUpdateService(
        installed: const InstalledAppInfo(
          version: AppVersion(major: 0, minor: 3, patch: 1),
          build: '1',
          bundlePath: '/Applications/Ruyi.app',
        ),
        available: const AppUpdateInfo(
          latestVersion: AppVersion(major: 0, minor: 3, patch: 2),
          releasePageUrl: 'https://example.com/releases/v0.3.2',
          releaseNotes: 'Fixes',
          dmgDownloadUrl: 'https://example.com/Ruyi-0.3.2-darwin-arm64.dmg',
          dmgAssetName: 'Ruyi-0.3.2-darwin-arm64.dmg',
        ),
        installResult: 'current_app_unsigned',
      );
      final cubit = UpdateCubit(service: fakeService);
      addTearDown(cubit.close);

      await cubit.loadCurrentVersion();
      await cubit.checkForUpdates();
      await cubit.downloadUpdate();
      await cubit.installDownloadedUpdate();

      expect(cubit.state.status, UpdateStatus.error);
      expect(
        cubit.state.errorMessage,
        'Automatic update is disabled because the current app is not signed with a valid Developer ID. Please download an officially signed release.',
      );
    });
  });
}

class _FakeUpdateService extends AppUpdateService {
  _FakeUpdateService({
    required this.installed,
    this.available,
    this.throwOnCheck = false,
    this.installResult = 'started',
  });

  final InstalledAppInfo installed;
  final AppUpdateInfo? available;
  final bool throwOnCheck;
  final String installResult;
  String? installedTargetPath;

  @override
  Future<InstalledAppInfo> getInstalledAppInfo() async => installed;

  @override
  Future<AppUpdateInfo?> checkForUpdate({
    required AppVersion currentVersion,
    bool includePrerelease = false,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    if (throwOnCheck) {
      throw const UpdateException('offline');
    }
    return available;
  }

  @override
  Future<String> downloadDmg(
    AppUpdateInfo info, {
    void Function(double progress)? onProgress,
    Duration timeout = const Duration(minutes: 5),
  }) async {
    onProgress?.call(0.5);
    onProgress?.call(1.0);
    return '/tmp/${info.dmgAssetName}';
  }

  @override
  Future<bool> verifyChecksum(
    AppUpdateInfo info,
    String dmgPath, {
    Duration timeout = const Duration(seconds: 20),
  }) async =>
      true;

  @override
  Future<String> installDmg({
    required String dmgPath,
    required String targetAppPath,
  }) async {
    installedTargetPath = targetAppPath;
    return installResult;
  }
}
