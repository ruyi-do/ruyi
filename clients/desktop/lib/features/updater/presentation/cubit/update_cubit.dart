import 'package:flutter_bloc/flutter_bloc.dart';

import '../../data/services/app_update_service.dart';
import 'update_state.dart';

class UpdateCubit extends Cubit<UpdateState> {
  UpdateCubit({required this._service})
      : super(const UpdateState());

  final AppUpdateService _service;
  bool _versionLoaded = false;

  Future<void> loadCurrentVersion() async {
    final info = await _service.getInstalledAppInfo();
    _versionLoaded = true;
    emit(
      state.copyWith(
        currentVersion: info.version,
        buildNumber: info.build,
        bundlePath: info.bundlePath,
      ),
    );
  }

  Future<void> checkForUpdates({
    bool silent = false,
    bool includePrerelease = false,
  }) async {
    if (state.isBusy) return;
    if (!_versionLoaded) {
      await loadCurrentVersion();
    }
    if (!silent) {
      emit(
        state.copyWith(
          status: UpdateStatus.checking,
          clearError: true,
        ),
      );
    }
    try {
      final update = await _service.checkForUpdate(
        currentVersion: state.currentVersion,
        includePrerelease: includePrerelease,
      );
      if (isClosed) return;
      if (update != null) {
        emit(
          state.copyWith(
            status: UpdateStatus.available,
            availableUpdate: update,
            downloadProgress: 0.0,
            clearDownloadedDmgPath: true,
            clearError: true,
            hasChecked: true,
          ),
        );
      } else {
        emit(
          state.copyWith(
            status: UpdateStatus.upToDate,
            clearAvailableUpdate: true,
            clearDownloadedDmgPath: true,
            clearError: true,
            hasChecked: true,
          ),
        );
      }
    } on Object catch (e) {
      if (isClosed) return;
      if (silent) {
        // Silent background checks should not alarm the user while offline.
        return;
      }
      emit(
        state.copyWith(
          status: UpdateStatus.error,
          errorMessage: e.toString(),
          hasChecked: true,
        ),
      );
    }
  }

  Future<void> downloadUpdate() async {
    final update = state.availableUpdate;
    if (update == null || state.isBusy) return;
    if (!update.hasDmgAsset) {
      await openReleasePage();
      return;
    }

    emit(
      state.copyWith(
        status: UpdateStatus.downloading,
        downloadProgress: 0.0,
        clearError: true,
      ),
    );
    try {
      var lastEmitted = -1.0;
      final dmgPath = await _service.downloadDmg(
        update,
        onProgress: (progress) {
          if (isClosed) return;
          if ((progress - lastEmitted).abs() >= 0.01 || progress >= 1.0) {
            lastEmitted = progress;
            emit(state.copyWith(downloadProgress: progress));
          }
        },
      );
      if (isClosed) return;
      emit(
        state.copyWith(
          status: UpdateStatus.verifying,
          downloadProgress: 1.0,
        ),
      );
      await _service.verifyChecksum(update, dmgPath);
      if (isClosed) return;
      emit(
        state.copyWith(
          status: UpdateStatus.readyToInstall,
          downloadedDmgPath: dmgPath,
          clearError: true,
        ),
      );
    } on Object catch (e) {
      if (isClosed) return;
      emit(
        state.copyWith(
          status: UpdateStatus.error,
          errorMessage: e.toString(),
        ),
      );
    }
  }

  Future<void> installDownloadedUpdate() async {
    final dmgPath = state.downloadedDmgPath;
    if (dmgPath == null || dmgPath.isEmpty) return;

    emit(
      state.copyWith(
        status: UpdateStatus.installing,
        clearError: true,
      ),
    );

    final result = await _service.installDmg(
      dmgPath: dmgPath,
      targetAppPath: state.bundlePath,
    );
    if (isClosed) return;
    if (result == 'started') {
      return;
    }

    final msg = switch (result) {
      'invalid_bundle' =>
        'Auto-install requires running from an installed .app bundle.',
      'not_writable' =>
        'App folder is not writable. The installer DMG has been opened.',
      'mount_failed' => 'Unable to mount the downloaded update DMG.',
      'app_not_found' => 'Ruyi.app was not found inside the update DMG.',
      'current_app_unsigned' =>
        'Automatic update is disabled because the current app is not signed with a valid Developer ID. Please download an officially signed release.',
      'signature_invalid' =>
        'The downloaded update failed code-signature verification.',
      'team_mismatch' =>
        'The downloaded update was signed by a different developer team.',
      'unsupported' => 'Automatic install is not supported in this environment.',
      _ => 'Failed to start the updater ($result).',
    };
    emit(
      state.copyWith(
        status: UpdateStatus.error,
        errorMessage: msg,
      ),
    );
  }

  Future<void> openReleasePage() async {
    final url = state.availableUpdate?.releasePageUrl ?? _service.releasesPageUrl;
    await _service.openReleasePage(url);
  }
}
