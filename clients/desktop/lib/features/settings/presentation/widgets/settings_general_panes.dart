part of 'settings_dialog.dart';

class _GeneralPane extends StatelessWidget {
  const _GeneralPane({
    required this.palette,
    required this.state,
    required this.cubit,
    this.diagnosticsClient,
  });

  final RuyiPalette palette;
  final SettingsState state;
  final SettingsCubit cubit;
  final RuyiApiClient? diagnosticsClient;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final langKey = state.localeCode ?? 'system';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SettingsCard(
          palette: palette,
          children: [
            _SettingsRow(
              palette: palette,
              title: l10n.languageSection,
              trailing: _CompactSegments<String>(
                palette: palette,
                value: langKey,
                items: [
                  ('system', null, l10n.languageSystem),
                  ('en', null, l10n.languageEnglish),
                  ('zh', null, l10n.languageChinese),
                ],
                onChanged: (v) => cubit.setLocaleCode(v == 'system' ? null : v),
              ),
            ),
            _SettingsRow(
              palette: palette,
              title: l10n.updateChannel,
              trailing: _CompactSegments<String>(
                palette: palette,
                value: state.updateChannel,
                items: [
                  ('stable', RuyiIcons.verified, context.l10n.settingsdlgStable),
                  ('preview', RuyiIcons.test, context.l10n.settingsdlgPreview),
                ],
                onChanged: cubit.setUpdateChannel,
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        _DataDiagnosticsCard(palette: palette, client: diagnosticsClient),
      ],
    );
  }
}


class _CompactSegments<T> extends RuyiCompactSegments<T> {
  const _CompactSegments({
    super.key,
    required super.palette,
    required super.value,
    required super.items,
    required super.onChanged,
  });
}

class _KeysPane extends StatelessWidget {
  const _KeysPane({
    required this.palette,
    required this.providers,
    this.models = const [],
    required this.onConfigure,
    this.onCatalogChanged,
  });

  final RuyiPalette palette;
  final List<ProviderEntity> providers;
  final List<ModelEntity> models;
  final VoidCallback onConfigure;
  final VoidCallback? onCatalogChanged;

  ProviderEntity? _find(String id) {
    for (final p in providers) {
      if (p.id == id) return p;
    }
    return null;
  }

  Future<void> _openCustomDialog(
    BuildContext context, {
    ProviderEntity? existing,
  }) async {
    final existingModels = existing == null
        ? const <ModelEntity>[]
        : models
            .where((m) => m.providerId == existing.id)
            .toList(growable: false);
    final changed = await CustomProviderDialog.show(
      context,
      existing: existing,
      existingModels: existingModels,
    );
    if (changed == true) {
      onCatalogChanged?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final deepseek = _find('deepseek');
    final magpie = _find('magpie');
    final extraProviders = providers
        .where((p) => p.id != 'deepseek' && p.id != 'magpie')
        .toList(growable: false);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SettingsCard(
          palette: palette,
          children: [
            _ProviderSummaryRow(
              palette: palette,
              icon: RuyiIcons.sparkles,
              color: palette.accent,
              title: l10n.providerDeepSeekTitle,
              subtitle: deepseek?.baseUrl.isNotEmpty == true
                  ? deepseek!.baseUrl
                  : 'https://api.deepseek.com',
              statusText: deepseek?.configured == true
                  ? '${l10n.providerStatusConfigured} · ${l10n.providerModelsCount(deepseek!.modelCount)}'
                  : l10n.providerStatusUnconfigured,
              ok: deepseek?.configured == true,
            ),
            _ProviderSummaryRow(
              palette: palette,
              icon: RuyiIcons.plugin,
              color: palette.success,
              title: l10n.providerMagpieTitle,
              subtitle: magpie?.baseUrl.isNotEmpty == true
                  ? magpie!.baseUrl
                  : 'http://127.0.0.1:3425/v1',
              statusText: (magpie?.modelCount ?? 0) > 0
                  ? '${l10n.providerStatusLocalOptional} · ${l10n.providerModelsCount(magpie!.modelCount)}'
                  : l10n.providerStatusLocalOptional,
              ok: (magpie?.modelCount ?? 0) > 0,
            ),
            for (final p in extraProviders)
              _ProviderSummaryRow(
                palette: palette,
                icon: RuyiIcons.plugin,
                color: p.isCustom ? palette.accent : palette.textSecondary,
                title: p.name.isNotEmpty ? p.name : p.id,
                subtitle: p.baseUrl,
                statusText: p.configured
                    ? '${l10n.providerStatusConfigured} · ${l10n.providerModelsCount(p.modelCount)}'
                    : l10n.providerStatusUnconfigured,
                ok: p.configured,
                onEdit: p.isCustom
                    ? () => _openCustomDialog(context, existing: p)
                    : null,
              ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            OutlinedButton.icon(
              onPressed: () => _openCustomDialog(context),
              icon: HugeIcon(
                icon: RuyiIcons.add,
                size: 15,
                color: palette.textPrimary,
              ),
              label: Text(
                context.l10n.settingsdlgAddProvider,
                style: RuyiTextStyles.label,
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              onPressed: onConfigure,
              icon: HugeIcon(
                icon: RuyiIcons.apiKey,
                size: 15,
                color: Theme.of(context).colorScheme.onPrimary,
              ),
              label: Text(
                l10n.configureKey,
                style: RuyiTextStyles.label,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _ProviderSummaryRow extends StatelessWidget {
  const _ProviderSummaryRow({
    required this.palette,
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.statusText,
    required this.ok,
    this.onEdit,
  });

  final RuyiPalette palette;
  final List<List<dynamic>> icon;
  final Color color;
  final String title;
  final String subtitle;
  final String statusText;
  final bool ok;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final badgeColor = ok ? palette.success : palette.textMuted;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(RuyiRadius.md),
            ),
            child: Center(
              child: HugeIcon(icon: icon, size: 15, color: color),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: RuyiTextStyles.body.copyWith(
                    
                    fontWeight: FontWeight.w500,
                    color: palette.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: RuyiTextStyles.caption.copyWith(
                    
                    fontFamily: RuyiTextStyles.monoFamily, fontFamilyFallback: RuyiTextStyles.monoFallback,
                    color: palette.textMuted,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  color: badgeColor,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                statusText,
                style: RuyiTextStyles.caption.copyWith(
                  
                  color: ok ? palette.success : palette.textSecondary,
                ),
              ),
            ],
          ),
          if (onEdit != null) ...[
            const SizedBox(width: 6),
            IconButton(
              onPressed: onEdit,
              tooltip: context.l10n.settingsdlgEditProvider,
              icon: HugeIcon(
                icon: RuyiIcons.edit,
                size: 14,
                color: palette.textSecondary,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _UpdatesPane extends StatelessWidget {
  const _UpdatesPane({
    required this.palette,
    required this.cubit,
  });

  final RuyiPalette palette;
  final UpdateCubit cubit;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return BlocBuilder<UpdateCubit, UpdateState>(
      bloc: cubit,
      builder: (context, state) {
        final versionText = state.currentVersion.tag;
        final percent = (state.downloadProgress * 100).round().clamp(0, 100);
        return _SettingsCard(
          palette: palette,
          children: [
            _SettingsRow(
              palette: palette,
              title: l10n.updatesSection,
              subtitle: l10n.currentVersionLabel(versionText),
              trailing: (state.status == UpdateStatus.idle ||
                      state.status == UpdateStatus.upToDate ||
                      state.status == UpdateStatus.error)
                  ? OutlinedButton.icon(
                      onPressed: () => cubit.checkForUpdates(
                        includePrerelease:
                            context.read<SettingsCubit>().state.updateChannel == 'preview',
                      ),
                      icon: HugeIcon(
                        icon: RuyiIcons.refresh,
                        size: 14,
                        color: palette.textSecondary,
                      ),
                      label: Text(
                        state.status == UpdateStatus.error
                            ? l10n.retryCheck
                            : l10n.checkForUpdates,
                        style: RuyiTextStyles.label,
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            if (state.status != UpdateStatus.idle)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (state.status == UpdateStatus.checking)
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
                            style: RuyiTextStyles.label.copyWith(
                              
                              color: palette.textSecondary,
                            ),
                          ),
                        ],
                      )
                    else if (state.status == UpdateStatus.upToDate)
                      Row(
                        children: [
                          HugeIcon(
                            icon: RuyiIcons.statusSuccess,
                            size: 15,
                            color: palette.success,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            l10n.upToDate,
                            style: RuyiTextStyles.label.copyWith(
                              
                              color: palette.success,
                            ),
                          ),
                        ],
                      )
                    else if (state.status == UpdateStatus.available &&
                        state.availableUpdate != null) ...[
                      Text(
                        l10n.updateAvailable(
                          state.availableUpdate!.latestVersion.tag,
                        ),
                        style: RuyiTextStyles.bodySmall.copyWith(
                          
                          fontWeight: FontWeight.w600,
                          color: palette.accent,
                        ),
                      ),
                      if (state.availableUpdate!.releaseNotes.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 120),
                          child: SingleChildScrollView(
                            child: Text(
                              state.availableUpdate!.releaseNotes,
                              style: RuyiTextStyles.caption.copyWith(
                                
                                color: palette.textSecondary,
                              ),
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          FilledButton.icon(
                            onPressed: state.availableUpdate!.hasDmgAsset
                                ? cubit.downloadUpdate
                                : cubit.openReleasePage,
                            icon: HugeIcon(
                              icon: RuyiIcons.download,
                              size: 15,
                              color: Theme.of(context).colorScheme.onPrimary,
                            ),
                            label: Text(
                              state.availableUpdate!.hasDmgAsset
                                  ? l10n.downloadAndUpdate
                                  : l10n.openReleasePage,
                              style: RuyiTextStyles.label,
                            ),
                          ),
                          const SizedBox(width: 8),
                          if (state.availableUpdate!.hasDmgAsset)
                            TextButton(
                              onPressed: cubit.openReleasePage,
                              child: Text(
                                l10n.openReleasePage,
                                style: RuyiTextStyles.label,
                              ),
                            ),
                        ],
                      ),
                    ] else if (state.status == UpdateStatus.downloading) ...[
                      ClipRRect(
                        borderRadius: BorderRadius.circular(RuyiRadius.pill),
                        child: LinearProgressIndicator(
                          minHeight: 5,
                          value: state.downloadProgress > 0
                              ? state.downloadProgress
                              : null,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        l10n.downloadingUpdate(percent),
                        style: RuyiTextStyles.label.copyWith(
                          
                          color: palette.textSecondary,
                        ),
                      ),
                    ] else if (state.status == UpdateStatus.verifying) ...[
                      ClipRRect(
                        borderRadius: BorderRadius.circular(RuyiRadius.pill),
                        child: const LinearProgressIndicator(minHeight: 5),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        l10n.verifyingUpdate,
                        style: RuyiTextStyles.label.copyWith(
                          
                          color: palette.textSecondary,
                        ),
                      ),
                    ] else if (state.status == UpdateStatus.readyToInstall)
                      Row(
                        children: [
                          FilledButton.icon(
                            onPressed: cubit.installDownloadedUpdate,
                            icon: HugeIcon(
                              icon: RuyiIcons.reset,
                              size: 15,
                              color: Theme.of(context).colorScheme.onPrimary,
                            ),
                            label: Text(
                              l10n.restartAndInstall,
                              style: RuyiTextStyles.label,
                            ),
                          ),
                          const SizedBox(width: 8),
                          TextButton(
                            onPressed: cubit.openReleasePage,
                            child: Text(
                              l10n.openReleasePage,
                              style: RuyiTextStyles.label,
                            ),
                          ),
                        ],
                      )
                    else if (state.status == UpdateStatus.installing)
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
                            style: RuyiTextStyles.label.copyWith(
                              
                              color: palette.textSecondary,
                            ),
                          ),
                        ],
                      )
                    else if (state.status == UpdateStatus.error &&
                        state.errorMessage != null) ...[
                      Text(
                        l10n.updateFailed(state.errorMessage!),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: RuyiTextStyles.caption.copyWith(
                          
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
                          style: RuyiTextStyles.label,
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

