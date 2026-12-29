import 'package:equatable/equatable.dart';

import '../../domain/entities/app_update_info.dart';

enum UpdateStatus {
  idle,
  checking,
  upToDate,
  available,
  downloading,
  verifying,
  readyToInstall,
  installing,
  error,
}

class UpdateState extends Equatable {
  const UpdateState({
    this.status = UpdateStatus.idle,
    this.currentVersion = const AppVersion(major: 0, minor: 0, patch: 0),
    this.buildNumber = '1',
    this.bundlePath = '',
    this.availableUpdate,
    this.downloadProgress = 0.0,
    this.downloadedDmgPath,
    this.errorMessage,
    this.hasChecked = false,
  });

  final UpdateStatus status;
  final AppVersion currentVersion;
  final String buildNumber;
  final String bundlePath;
  final AppUpdateInfo? availableUpdate;
  final double downloadProgress;
  final String? downloadedDmgPath;
  final String? errorMessage;
  final bool hasChecked;

  bool get hasUpdate =>
      availableUpdate != null &&
      (status == UpdateStatus.available ||
          status == UpdateStatus.downloading ||
          status == UpdateStatus.verifying ||
          status == UpdateStatus.readyToInstall ||
          status == UpdateStatus.installing);

  bool get isBusy =>
      status == UpdateStatus.checking ||
      status == UpdateStatus.downloading ||
      status == UpdateStatus.verifying ||
      status == UpdateStatus.installing;

  UpdateState copyWith({
    UpdateStatus? status,
    AppVersion? currentVersion,
    String? buildNumber,
    String? bundlePath,
    AppUpdateInfo? availableUpdate,
    bool clearAvailableUpdate = false,
    double? downloadProgress,
    String? downloadedDmgPath,
    bool clearDownloadedDmgPath = false,
    String? errorMessage,
    bool clearError = false,
    bool? hasChecked,
  }) {
    return UpdateState(
      status: status ?? this.status,
      currentVersion: currentVersion ?? this.currentVersion,
      buildNumber: buildNumber ?? this.buildNumber,
      bundlePath: bundlePath ?? this.bundlePath,
      availableUpdate: clearAvailableUpdate
          ? null
          : (availableUpdate ?? this.availableUpdate),
      downloadProgress: downloadProgress ?? this.downloadProgress,
      downloadedDmgPath: clearDownloadedDmgPath
          ? null
          : (downloadedDmgPath ?? this.downloadedDmgPath),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      hasChecked: hasChecked ?? this.hasChecked,
    );
  }

  @override
  List<Object?> get props => [
        status,
        currentVersion,
        buildNumber,
        bundlePath,
        availableUpdate,
        downloadProgress,
        downloadedDmgPath,
        errorMessage,
        hasChecked,
      ];
}
