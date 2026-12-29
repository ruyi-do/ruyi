import 'package:equatable/equatable.dart';

/// Parsed semantic version (supports optional leading `v`, pre-release, and `+build`).
class AppVersion extends Equatable implements Comparable<AppVersion> {
  const AppVersion({
    required this.major,
    required this.minor,
    required this.patch,
    this.preRelease = '',
    this.build = '',
  });

  final int major;
  final int minor;
  final int patch;
  final String preRelease;
  final String build;

  /// Parses strings such as `0.3.1`, `v0.3.1`, `0.3.1+1`, or `v1.2.0-beta.1`.
  /// Returns `null` if the string does not start with a valid semver core.
  static AppVersion? tryParse(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final match = RegExp(
      r'^v?(\d+)\.(\d+)(?:\.(\d+))?(?:-([0-9A-Za-z.-]+))?(?:\+([0-9A-Za-z.-]+))?$',
    ).firstMatch(trimmed);
    if (match == null) return null;
    return AppVersion(
      major: int.parse(match.group(1)!),
      minor: int.parse(match.group(2)!),
      patch: match.group(3) != null ? int.parse(match.group(3)!) : 0,
      preRelease: match.group(4) ?? '',
      build: match.group(5) ?? '',
    );
  }

  String get display => preRelease.isEmpty
      ? '$major.$minor.$patch'
      : '$major.$minor.$patch-$preRelease';

  String get tag => 'v$display';

  @override
  int compareTo(AppVersion other) {
    if (major != other.major) return major.compareTo(other.major);
    if (minor != other.minor) return minor.compareTo(other.minor);
    if (patch != other.patch) return patch.compareTo(other.patch);
    if (preRelease == other.preRelease) return 0;
    if (preRelease.isEmpty) return 1;
    if (other.preRelease.isEmpty) return -1;

    final aParts = preRelease.split('.');
    final bParts = other.preRelease.split('.');
    final minLen = aParts.length < bParts.length ? aParts.length : bParts.length;
    for (var i = 0; i < minLen; i++) {
      final aNum = int.tryParse(aParts[i]);
      final bNum = int.tryParse(bParts[i]);
      if (aNum != null && bNum != null) {
        if (aNum != bNum) return aNum.compareTo(bNum);
      } else {
        final cmp = aParts[i].compareTo(bParts[i]);
        if (cmp != 0) return cmp;
      }
    }
    return aParts.length.compareTo(bParts.length);
  }

  bool operator >(AppVersion other) => compareTo(other) > 0;
  bool operator <(AppVersion other) => compareTo(other) < 0;
  bool operator >=(AppVersion other) => compareTo(other) >= 0;
  bool operator <=(AppVersion other) => compareTo(other) <= 0;

  @override
  List<Object?> get props => [major, minor, patch, preRelease, build];
}

/// Metadata describing an available desktop release from GitHub Releases.
class AppUpdateInfo extends Equatable {
  const AppUpdateInfo({
    required this.latestVersion,
    required this.releasePageUrl,
    this.releaseNotes = '',
    this.dmgDownloadUrl,
    this.dmgAssetName,
    this.dmgSizeBytes,
    this.sha256DownloadUrl,
    this.publishedAt,
  });

  final AppVersion latestVersion;
  final String releasePageUrl;
  final String releaseNotes;
  final String? dmgDownloadUrl;
  final String? dmgAssetName;
  final int? dmgSizeBytes;
  final String? sha256DownloadUrl;
  final DateTime? publishedAt;

  bool get hasDmgAsset => dmgDownloadUrl != null && dmgDownloadUrl!.isNotEmpty;

  @override
  List<Object?> get props => [
        latestVersion,
        releasePageUrl,
        releaseNotes,
        dmgDownloadUrl,
        dmgAssetName,
        dmgSizeBytes,
        sha256DownloadUrl,
        publishedAt,
      ];
}

class InstalledAppInfo extends Equatable {
  const InstalledAppInfo({
    required this.version,
    this.build = '1',
    this.bundlePath = '',
  });

  final AppVersion version;
  final String build;
  final String bundlePath;

  @override
  List<Object?> get props => [version, build, bundlePath];
}
