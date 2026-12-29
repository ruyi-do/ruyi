import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/di/injection.dart';
import '../../../../core/theme/ruyi_theme.dart';
import '../../../updater/presentation/cubit/update_cubit.dart';
import '../../../updater/presentation/cubit/update_state.dart';
import '../cubit/settings_cubit.dart';
import '../cubit/settings_state.dart';

class SettingsDialog extends StatelessWidget {
  const SettingsDialog({
    super.key,
    this.onOpenProviderKeys,
  });

  final VoidCallback? onOpenProviderKeys;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;

    return BlocBuilder<SettingsCubit, SettingsState>(
      builder: (context, state) {
        final cubit = context.read<SettingsCubit>();
        final langKey = state.localeCode ?? 'system';
        return AlertDialog(
          title: Text(l10n.settingsTitle),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.themeSection,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: palette.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<ThemeMode>(
                      segments: [
                        ButtonSegment(
                          value: ThemeMode.system,
                          icon: const Icon(Icons.brightness_auto_outlined, size: 15),
                          label: Text(l10n.themeSystem),
                        ),
                        ButtonSegment(
                          value: ThemeMode.light,
                          icon: const Icon(Icons.light_mode_outlined, size: 15),
                          label: Text(l10n.themeLight),
                        ),
                        ButtonSegment(
                          value: ThemeMode.dark,
                          icon: const Icon(Icons.dark_mode_outlined, size: 15),
                          label: Text(l10n.themeDark),
                        ),
                      ],
                      selected: <ThemeMode>{state.themeMode},
                      onSelectionChanged: (sel) {
                        if (sel.isNotEmpty) {
                          cubit.setThemeMode(sel.first);
                        }
                      },
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    l10n.languageSection,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: palette.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<String>(
                      segments: [
                        ButtonSegment(
                          value: 'system',
                          label: Text(l10n.languageSystem),
                        ),
                        ButtonSegment(
                          value: 'en',
                          label: Text(l10n.languageEnglish),
                        ),
                        ButtonSegment(
                          value: 'zh',
                          label: Text(l10n.languageChinese),
                        ),
                      ],
                      selected: <String>{langKey},
                      onSelectionChanged: (sel) {
                        if (sel.isNotEmpty) {
                          final v = sel.first;
                          cubit.setLocaleCode(v == 'system' ? null : v);
                        }
                      },
                    ),
                  ),
                  if (onOpenProviderKeys != null) ...[
                    const SizedBox(height: 18),
                    _ProviderKeysSection(
                      palette: palette,
                      onConfigure: onOpenProviderKeys!,
                    ),
                  ],
                  const SizedBox(height: 18),
                  _UpdatesSection(palette: palette),
                ],
              ),
            ),
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(l10n.done),
            ),
          ],
        );
      },
    );
  }
}

class _ProviderKeysSection extends StatelessWidget {
  const _ProviderKeysSection({
    required this.palette,
    required this.onConfigure,
  });

  final RuyiPalette palette;
  final VoidCallback onConfigure;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n.providerApiKeys,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: palette.textSecondary,
          ),
        ),
        const SizedBox(height: 8),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: palette.bgSubtle,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: palette.borderHairline),
          ),
          child: Row(
            children: [
              Icon(Icons.key_outlined, size: 16, color: palette.textSecondary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  l10n.providerKeysTitle,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: palette.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: onConfigure,
                child: Text(
                  l10n.configureKey,
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _UpdatesSection extends StatelessWidget {
  const _UpdatesSection({required this.palette});

  final RuyiPalette palette;

  UpdateCubit? _tryGetCubit(BuildContext context) {
    try {
      return context.read<UpdateCubit>();
    } on Object {
      return sl.isRegistered<UpdateCubit>() ? sl<UpdateCubit>() : null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final cubit = _tryGetCubit(context);
    if (cubit == null) {
      return const SizedBox.shrink();
    }

    return BlocBuilder<UpdateCubit, UpdateState>(
      bloc: cubit,
      builder: (context, state) {
        final versionText = state.currentVersion.tag;
        final percent = (state.downloadProgress * 100).round().clamp(0, 100);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.updatesSection,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: palette.textSecondary,
              ),
            ),
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: palette.bgSubtle,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: palette.borderHairline),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          l10n.currentVersionLabel(versionText),
                          style: TextStyle(
                            fontSize: 12.5,
                            fontFamily: 'Menlo',
                            color: palette.textPrimary,
                          ),
                        ),
                      ),
                      if (state.status == UpdateStatus.idle ||
                          state.status == UpdateStatus.upToDate ||
                          state.status == UpdateStatus.error)
                        OutlinedButton.icon(
                          onPressed: () => cubit.checkForUpdates(),
                          icon: const Icon(Icons.refresh, size: 14),
                          label: Text(
                            state.status == UpdateStatus.error
                                ? l10n.retryCheck
                                : l10n.checkForUpdates,
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                    ],
                  ),
                  if (state.status == UpdateStatus.checking) ...[
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          l10n.checkingForUpdates,
                          style: TextStyle(
                            fontSize: 12,
                            color: palette.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ] else if (state.status == UpdateStatus.upToDate) ...[
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Icon(
                          Icons.check_circle_outline,
                          size: 15,
                          color: palette.success,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          l10n.upToDate,
                          style: TextStyle(
                            fontSize: 12,
                            color: palette.success,
                          ),
                        ),
                      ],
                    ),
                  ] else if (state.status == UpdateStatus.available &&
                      state.availableUpdate != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      l10n.updateAvailable(
                        state.availableUpdate!.latestVersion.tag,
                      ),
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: palette.accent,
                      ),
                    ),
                    if (state.availableUpdate!.releaseNotes.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 96),
                        child: SingleChildScrollView(
                          child: Text(
                            state.availableUpdate!.releaseNotes,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: palette.textSecondary,
                            ),
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        FilledButton.icon(
                          onPressed: state.availableUpdate!.hasDmgAsset
                              ? cubit.downloadUpdate
                              : cubit.openReleasePage,
                          icon: const Icon(Icons.download_outlined, size: 15),
                          label: Text(
                            state.availableUpdate!.hasDmgAsset
                                ? l10n.downloadAndUpdate
                                : l10n.openReleasePage,
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (state.availableUpdate!.hasDmgAsset)
                          TextButton(
                            onPressed: cubit.openReleasePage,
                            child: Text(
                              l10n.openReleasePage,
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                      ],
                    ),
                  ] else if (state.status == UpdateStatus.downloading) ...[
                    const SizedBox(height: 10),
                    LinearProgressIndicator(
                      value: state.downloadProgress > 0
                          ? state.downloadProgress
                          : null,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      l10n.downloadingUpdate(percent),
                      style: TextStyle(
                        fontSize: 12,
                        color: palette.textSecondary,
                      ),
                    ),
                  ] else if (state.status == UpdateStatus.verifying) ...[
                    const SizedBox(height: 10),
                    const LinearProgressIndicator(),
                    const SizedBox(height: 6),
                    Text(
                      l10n.verifyingUpdate,
                      style: TextStyle(
                        fontSize: 12,
                        color: palette.textSecondary,
                      ),
                    ),
                  ] else if (state.status == UpdateStatus.readyToInstall) ...[
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        FilledButton.icon(
                          onPressed: cubit.installDownloadedUpdate,
                          icon: const Icon(Icons.restart_alt, size: 15),
                          label: Text(
                            l10n.restartAndInstall,
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                        const SizedBox(width: 8),
                        TextButton(
                          onPressed: cubit.openReleasePage,
                          child: Text(
                            l10n.openReleasePage,
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                      ],
                    ),
                  ] else if (state.status == UpdateStatus.installing) ...[
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          l10n.installingUpdate,
                          style: TextStyle(
                            fontSize: 12,
                            color: palette.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ] else if (state.status == UpdateStatus.error &&
                      state.errorMessage != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      l10n.updateFailed(state.errorMessage!),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: palette.error,
                      ),
                    ),
                    const SizedBox(height: 4),
                    TextButton(
                      onPressed: cubit.openReleasePage,
                      style: TextButton.styleFrom(
                        padding: EdgeInsets.zero,
                        minimumSize: const Size(0, 28),
                      ),
                      child: Text(
                        l10n.openReleasePage,
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}
