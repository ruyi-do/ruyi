import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../../core/platform/macos_bridge.dart';
import '../../domain/entities/app_update_info.dart';

class UpdateException implements Exception {
  const UpdateException(this.message);
  final String message;

  @override
  String toString() => message;
}

class AppUpdateService {
  AppUpdateService({
    HttpClient? httpClient,
    this.repository = 'ruyi-do/ruyi',
    this.apiBaseUrl = 'https://api.github.com',
    Future<Map<String, String>> Function()? appVersionLoader,
    Future<bool> Function(String url)? urlOpener,
    Future<String> Function({
      required String dmgPath,
      required String targetAppPath,
    })? installer,
    Future<String?> Function(String filePath)? sha256Calculator,
    this._tempDirectory,
  })  : _http = httpClient,
        _appVersionLoader = appVersionLoader ?? MacosBridge.getAppVersion,
        _urlOpener = urlOpener ?? MacosBridge.openUrl,
        _installer = installer ?? MacosBridge.installUpdate,
        _sha256Calculator = sha256Calculator ?? _defaultSha256;

  final HttpClient? _http;
  final String repository;
  final String apiBaseUrl;
  final Future<Map<String, String>> Function() _appVersionLoader;
  final Future<bool> Function(String url) _urlOpener;
  final Future<String> Function({
    required String dmgPath,
    required String targetAppPath,
  }) _installer;
  final Future<String?> Function(String filePath) _sha256Calculator;
  final Directory? _tempDirectory;

  String get latestReleaseApiUrl =>
      '$apiBaseUrl/repos/$repository/releases/latest';

  String get releasesListApiUrl =>
      '$apiBaseUrl/repos/$repository/releases?per_page=20';

  String get releasesPageUrl => 'https://github.com/$repository/releases/latest';

  Future<InstalledAppInfo> getInstalledAppInfo() async {
    final map = await _appVersionLoader();
    final versionStr = map['version'] ?? '';
    final parsed = AppVersion.tryParse(versionStr) ??
        const AppVersion(major: 0, minor: 0, patch: 0);
    return InstalledAppInfo(
      version: parsed,
      build: map['build']?.isNotEmpty == true ? map['build']! : '1',
      bundlePath: map['bundlePath'] ?? '',
    );
  }

  /// Fetches the latest GitHub release metadata.
  /// Returns `AppUpdateInfo` if a newer version exists, or `null` if up to date.
  Future<AppUpdateInfo?> checkForUpdate({
    required AppVersion currentVersion,
    bool includePrerelease = false,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final client = _http ?? HttpClient();
    final ownsClient = _http == null;
    try {
      if (includePrerelease) {
        final uri = Uri.parse(releasesListApiUrl);
        final req = await client.getUrl(uri).timeout(timeout);
        req.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
        req.headers.set(
          HttpHeaders.userAgentHeader,
          'ruyi-desktop/${currentVersion.display}',
        );
        final res = await req.close().timeout(timeout);
        final body = await utf8.decodeStream(res).timeout(timeout);
        if (res.statusCode == 404) return null;
        if (res.statusCode < 200 || res.statusCode >= 300) {
          throw UpdateException('GitHub API returned HTTP ${res.statusCode}');
        }
        final decoded = jsonDecode(body);
        if (decoded is! List) {
          throw const UpdateException('Invalid releases payload');
        }
        return pickBestFromReleases(
          decoded,
          currentVersion: currentVersion,
          fallbackPageUrl: releasesPageUrl,
        );
      }
      final uri = Uri.parse(latestReleaseApiUrl);
      final req = await client.getUrl(uri).timeout(timeout);
      req.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
      req.headers.set(
        HttpHeaders.userAgentHeader,
        'ruyi-desktop/${currentVersion.display}',
      );
      final res = await req.close().timeout(timeout);
      final body = await utf8.decodeStream(res).timeout(timeout);
      if (res.statusCode == 404) {
        return null;
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw UpdateException('GitHub API returned HTTP ${res.statusCode}');
      }
      final decoded = jsonDecode(body);
      if (decoded is! Map) {
        throw const UpdateException('Invalid release payload');
      }
      final json = Map<String, dynamic>.from(decoded);
      final info = parseReleasePayload(json, fallbackPageUrl: releasesPageUrl);
      if (info == null) return null;
      return info.latestVersion > currentVersion ? info : null;
    } finally {
      if (ownsClient) {
        client.close(force: true);
      }
    }
  }

  /// Selects the highest non-draft release newer than [currentVersion] from a
  /// GitHub Releases list payload (used by the preview/insiders channel).
  static AppUpdateInfo? pickBestFromReleases(
    List<dynamic> releases, {
    required AppVersion currentVersion,
    required String fallbackPageUrl,
  }) {
    AppUpdateInfo? best;
    for (final raw in releases) {
      if (raw is! Map) continue;
      if (raw['draft'] == true) continue;
      final info = parseReleasePayload(
        Map<String, dynamic>.from(raw),
        fallbackPageUrl: fallbackPageUrl,
      );
      if (info == null) continue;
      if (info.latestVersion <= currentVersion) continue;
      if (best == null || info.latestVersion > best.latestVersion) {
        best = info;
      }
    }
    return best;
  }

  /// Parses a GitHub Releases API JSON object into [AppUpdateInfo].
  static AppUpdateInfo? parseReleasePayload(
    Map<String, dynamic> json, {
    required String fallbackPageUrl,
  }) {
    final tagName = '${json['tag_name'] ?? ''}'.trim();
    final latestVersion = AppVersion.tryParse(tagName);
    if (latestVersion == null) return null;

    final htmlUrl = '${json['html_url'] ?? ''}'.trim();
    final notes = '${json['body'] ?? ''}'.trim();
    final publishedRaw = '${json['published_at'] ?? ''}'.trim();
    final publishedAt =
        publishedRaw.isEmpty ? null : DateTime.tryParse(publishedRaw);

    String? dmgUrl;
    String? dmgName;
    int? dmgSize;
    String? sha256Url;

    final assets = json['assets'];
    if (assets is List) {
      for (final raw in assets) {
        if (raw is! Map) continue;
        final name = '${raw['name'] ?? ''}';
        final url = '${raw['browser_download_url'] ?? ''}';
        if (url.isEmpty) continue;
        final lower = name.toLowerCase();
        if (lower.endsWith('darwin-arm64.dmg')) {
          dmgUrl = url;
          dmgName = name;
          dmgSize = (raw['size'] as num?)?.toInt();
        } else if (lower.endsWith('darwin-arm64.dmg.sha256')) {
          sha256Url = url;
        }
      }
      // Fallback to any .dmg if no arm64-specific asset matched.
      if (dmgUrl == null) {
        for (final raw in assets) {
          if (raw is! Map) continue;
          final name = '${raw['name'] ?? ''}';
          final url = '${raw['browser_download_url'] ?? ''}';
          if (url.isEmpty) continue;
          final lower = name.toLowerCase();
          if (lower.endsWith('.dmg')) {
            dmgUrl = url;
            dmgName = name;
            dmgSize = (raw['size'] as num?)?.toInt();
          } else if (lower.endsWith('.dmg.sha256') && sha256Url == null) {
            sha256Url = url;
          }
        }
      }
    }

    return AppUpdateInfo(
      latestVersion: latestVersion,
      releasePageUrl: htmlUrl.isNotEmpty ? htmlUrl : fallbackPageUrl,
      releaseNotes: notes,
      dmgDownloadUrl: dmgUrl,
      dmgAssetName: dmgName,
      dmgSizeBytes: dmgSize,
      sha256DownloadUrl: sha256Url,
      publishedAt: publishedAt,
    );
  }

  /// Downloads the DMG asset to a temporary directory and reports progress (0..1).
  Future<String> downloadDmg(
    AppUpdateInfo info, {
    void Function(double progress)? onProgress,
    Duration timeout = const Duration(minutes: 5),
  }) async {
    final downloadUrl = info.dmgDownloadUrl;
    if (downloadUrl == null || downloadUrl.isEmpty) {
      throw const UpdateException('No DMG asset found for this release');
    }

    final baseDir = _tempDirectory ?? Directory.systemTemp;
    final updateDir = Directory(p.join(baseDir.path, 'ruyi_desktop_updates'));
    if (!updateDir.existsSync()) {
      await updateDir.create(recursive: true);
    }

    final fileName = (info.dmgAssetName?.isNotEmpty == true)
        ? p.basename(info.dmgAssetName!)
        : 'Ruyi-${info.latestVersion.display}-darwin-arm64.dmg';
    final targetPath = p.join(updateDir.path, fileName);
    final partPath = '$targetPath.part';
    final partFile = File(partPath);
    if (partFile.existsSync()) {
      await partFile.delete();
    }

    final client = _http ?? HttpClient();
    final ownsClient = _http == null;
    try {
      final req = await client.getUrl(Uri.parse(downloadUrl)).timeout(timeout);
      req.followRedirects = true;
      req.headers.set(HttpHeaders.userAgentHeader, 'ruyi-desktop-updater');
      final res = await req.close().timeout(timeout);
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw UpdateException('Download failed with HTTP ${res.statusCode}');
      }

      final totalBytes = res.contentLength > 0
          ? res.contentLength
          : (info.dmgSizeBytes ?? 0);
      var received = 0;
      final sink = partFile.openWrite();
      try {
        await for (final chunk in res.timeout(timeout)) {
          sink.add(chunk);
          received += chunk.length;
          if (totalBytes > 0 && onProgress != null) {
            onProgress((received / totalBytes).clamp(0.0, 1.0));
          }
        }
        await sink.flush();
      } finally {
        await sink.close();
      }

      final targetFile = File(targetPath);
      if (targetFile.existsSync()) {
        await targetFile.delete();
      }
      await partFile.rename(targetPath);
      onProgress?.call(1.0);
      return targetPath;
    } catch (_) {
      if (partFile.existsSync()) {
        await partFile.delete();
      }
      rethrow;
    } finally {
      if (ownsClient) {
        client.close(force: true);
      }
    }
  }

  /// Verifies the downloaded DMG against the release's `.sha256` sidecar file.
  /// Fails closed when no checksum URL is published, and throws
  /// [UpdateException] if the checksum mismatches.
  Future<bool> verifyChecksum(
    AppUpdateInfo info,
    String dmgPath, {
    Duration timeout = const Duration(seconds: 20),
  }) async {
    final shaUrl = info.sha256DownloadUrl;
    if (shaUrl == null || shaUrl.isEmpty) {
      throw const UpdateException(
        'Release checksum (.sha256) is missing; refusing to install an unverified update',
      );
    }

    final client = _http ?? HttpClient();
    final ownsClient = _http == null;
    String expected;
    try {
      final req = await client.getUrl(Uri.parse(shaUrl)).timeout(timeout);
      req.followRedirects = true;
      req.headers.set(HttpHeaders.userAgentHeader, 'ruyi-desktop-updater');
      final res = await req.close().timeout(timeout);
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw UpdateException(
          'Checksum download failed with HTTP ${res.statusCode}',
        );
      }
      final content = await utf8.decodeStream(res).timeout(timeout);
      final match = RegExp(r'\b([0-9a-fA-F]{64})\b').firstMatch(content);
      if (match == null) {
        throw const UpdateException('Invalid SHA-256 checksum format');
      }
      expected = match.group(1)!.toLowerCase();
    } finally {
      if (ownsClient) {
        client.close(force: true);
      }
    }

    final actual = (await _sha256Calculator(dmgPath))?.toLowerCase();
    if (actual == null || actual.isEmpty) {
      throw const UpdateException('Unable to compute SHA-256 checksum');
    }
    if (actual != expected) {
      final file = File(dmgPath);
      if (file.existsSync()) {
        await file.delete();
      }
      throw const UpdateException('Downloaded update checksum mismatch');
    }
    return true;
  }

  Future<String> installDmg({
    required String dmgPath,
    required String targetAppPath,
  }) {
    return _installer(dmgPath: dmgPath, targetAppPath: targetAppPath);
  }

  Future<bool> openReleasePage(String url) => _urlOpener(url);

  static Future<String?> _defaultSha256(String filePath) async {
    try {
      final result = await Process.run('shasum', ['-a', '256', filePath]);
      if (result.exitCode != 0) return null;
      final out = '${result.stdout}'.trim();
      final match = RegExp(r'^([0-9a-fA-F]{64})\b').firstMatch(out);
      return match?.group(1)?.toLowerCase();
    } on ProcessException {
      return null;
    }
  }
}
