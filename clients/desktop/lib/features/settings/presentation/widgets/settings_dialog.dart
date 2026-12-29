import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/di/injection.dart';
import '../../../../core/theme/ruyi_theme.dart';
import '../../../updater/presentation/cubit/update_cubit.dart';
import '../../../updater/presentation/cubit/update_state.dart';
import '../../../workbench/domain/entities/workbench_entities.dart';
import '../../../workbench/presentation/bloc/workbench_bloc.dart';
import '../../../workbench/presentation/bloc/workbench_state.dart';
import '../cubit/settings_cubit.dart';
import '../cubit/settings_state.dart';

enum _SettingsSection {
  general,
  keys,
  updates,
}

class SettingsDialog extends StatefulWidget {
  const SettingsDialog({
    super.key,
    this.onOpenProviderKeys,
    this.providers = const [],
  });

  final VoidCallback? onOpenProviderKeys;
  final List<ProviderEntity> providers;

  @override
  State<SettingsDialog> createState() => _SettingsDialogState();
}

class _SettingsDialogState extends State<SettingsDialog> {
  _SettingsSection _active = _SettingsSection.general;

  UpdateCubit? _tryGetUpdateCubit(BuildContext context) {
    try {
      return context.read<UpdateCubit>();
    } on Object {
      return sl.isRegistered<UpdateCubit>() ? sl<UpdateCubit>() : null;
    }
  }

  WorkbenchBloc? _tryGetWorkbenchBloc(BuildContext context) {
    try {
      return context.read<WorkbenchBloc>();
    } on Object {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final updateCubit = _tryGetUpdateCubit(context);
    final wbBloc = _tryGetWorkbenchBloc(context);

    final sections = <_SettingsSection>[
      _SettingsSection.general,
      if (widget.onOpenProviderKeys != null) _SettingsSection.keys,
      if (updateCubit != null) _SettingsSection.updates,
    ];

    if (!sections.contains(_active)) {
      _active = _SettingsSection.general;
    }

    return BlocBuilder<SettingsCubit, SettingsState>(
      builder: (context, state) {
        final cubit = context.read<SettingsCubit>();
        return Dialog(
          elevation: 0,
          backgroundColor: palette.bgCanvas,
          insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: palette.borderHairline),
          ),
          clipBehavior: Clip.antiAlias,
          child: SizedBox(
            width: 720,
            height: 460,
            child: Row(
              children: [
                _SettingsSidebar(
                  palette: palette,
                  title: l10n.settingsTitle,
                  sections: sections,
                  active: _active,
                  updateCubit: updateCubit,
                  onSelect: (s) => setState(() => _active = s),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _SettingsHeader(
                        palette: palette,
                        title: _sectionTitle(context, _active),
                        onClose: () => Navigator.of(context).pop(),
                      ),
                      Divider(height: 1, color: palette.borderHairline),
                      Expanded(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
                          child: switch (_active) {
                            _SettingsSection.general => _GeneralPane(
                                palette: palette,
                                state: state,
                                cubit: cubit,
                              ),
                            _SettingsSection.keys => wbBloc != null
                                ? BlocBuilder<WorkbenchBloc, WorkbenchState>(
                                    bloc: wbBloc,
                                    buildWhen: (p, n) => p.providers != n.providers,
                                    builder: (_, wbState) => _KeysPane(
                                      palette: palette,
                                      providers: wbState.providers,
                                      onConfigure: widget.onOpenProviderKeys!,
                                    ),
                                  )
                                : _KeysPane(
                                    palette: palette,
                                    providers: widget.providers,
                                    onConfigure: widget.onOpenProviderKeys!,
                                  ),
                            _SettingsSection.updates => _UpdatesPane(
                                palette: palette,
                                cubit: updateCubit!,
                              ),
                          },
                        ),
                      ),
                      Divider(height: 1, color: palette.borderHairline),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 12,
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            FilledButton(
                              onPressed: () => Navigator.of(context).pop(),
                              child: Text(l10n.done),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  String _sectionTitle(BuildContext context, _SettingsSection section) {
    final l10n = context.l10n;
    return switch (section) {
      _SettingsSection.general => l10n.settingsTitle,
      _SettingsSection.keys => l10n.providersSection,
      _SettingsSection.updates => l10n.updatesSection,
    };
  }
}

class _SettingsSidebar extends StatelessWidget {
  const _SettingsSidebar({
    required this.palette,
    required this.title,
    required this.sections,
    required this.active,
    required this.updateCubit,
    required this.onSelect,
  });

  final RuyiPalette palette;
  final String title;
  final List<_SettingsSection> sections;
  final _SettingsSection active;
  final UpdateCubit? updateCubit;
  final ValueChanged<_SettingsSection> onSelect;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Container(
      width: 200,
      decoration: BoxDecoration(
        color: palette.bgSidebar,
        border: Border(right: BorderSide(color: palette.borderHairline)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 18, 16, 12),
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: palette.textMuted,
                letterSpacing: 0.2,
              ),
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              children: [
                for (final section in sections)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: _NavItem(
                      palette: palette,
                      icon: switch (section) {
                        _SettingsSection.general => Icons.tune_outlined,
                        _SettingsSection.keys => Icons.hub_outlined,
                        _SettingsSection.updates => Icons.system_update_outlined,
                      },
                      label: switch (section) {
                        _SettingsSection.general => l10n.settingsTitle,
                        _SettingsSection.keys => l10n.providersSection,
                        _SettingsSection.updates => l10n.updatesSection,
                      },
                      selected: section == active,
                      dotColor: section == _SettingsSection.updates && updateCubit != null
                          ? palette.accent
                          : null,
                      updateCubit:
                          section == _SettingsSection.updates ? updateCubit : null,
                      onTap: () => onSelect(section),
                    ),
                  ),
              ],
            ),
          ),
          if (updateCubit != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 8, 16, 14),
              child: BlocBuilder<UpdateCubit, UpdateState>(
                bloc: updateCubit,
                buildWhen: (p, n) => p.currentVersion != n.currentVersion,
                builder: (_, state) => Text(
                  '${l10n.appTitle} ${state.currentVersion.tag}',
                  style: TextStyle(
                    fontSize: 11,
                    fontFamily: 'Menlo',
                    color: palette.textMuted,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.palette,
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.dotColor,
    this.updateCubit,
  });

  final RuyiPalette palette;
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Color? dotColor;
  final UpdateCubit? updateCubit;

  Widget _buildRow(bool showDot) {
    return Material(
      color: selected ? palette.bgSubtle : Colors.transparent,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        hoverColor: palette.bgHover,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Row(
            children: [
              Icon(
                icon,
                size: 16,
                color: selected ? palette.textPrimary : palette.textSecondary,
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: selected ? palette.textPrimary : palette.textSecondary,
                  ),
                ),
              ),
              if (showDot && dotColor != null)
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: dotColor,
                    shape: BoxShape.circle,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (updateCubit == null) {
      return _buildRow(false);
    }
    return BlocBuilder<UpdateCubit, UpdateState>(
      bloc: updateCubit,
      buildWhen: (p, n) => p.hasUpdate != n.hasUpdate,
      builder: (_, state) => _buildRow(state.hasUpdate),
    );
  }
}

class _SettingsHeader extends StatelessWidget {
  const _SettingsHeader({
    required this.palette,
    required this.title,
    required this.onClose,
  });

  final RuyiPalette palette;
  final String title;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 14, 14, 12),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w600,
                color: palette.textPrimary,
              ),
            ),
          ),
          IconButton(
            onPressed: onClose,
            icon: Icon(Icons.close, size: 18, color: palette.textSecondary),
            visualDensity: VisualDensity.compact,
            splashRadius: 16,
          ),
        ],
      ),
    );
  }
}

class _SettingsCard extends StatelessWidget {
  const _SettingsCard({
    required this.palette,
    required this.children,
  });

  final RuyiPalette palette;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: palette.bgCanvas,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: palette.borderHairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            children[i],
            if (i < children.length - 1)
              Divider(height: 1, color: palette.borderHairline),
          ],
        ],
      ),
    );
  }
}

class _SettingsRow extends StatelessWidget {
  const _SettingsRow({
    required this.palette,
    required this.title,
    this.subtitle,
    required this.trailing,
  });

  final RuyiPalette palette;
  final String title;
  final String? subtitle;
  final Widget trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: palette.textPrimary,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle!,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: palette.textMuted,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 16),
          trailing,
        ],
      ),
    );
  }
}

class _GeneralPane extends StatelessWidget {
  const _GeneralPane({
    required this.palette,
    required this.state,
    required this.cubit,
  });

  final RuyiPalette palette;
  final SettingsState state;
  final SettingsCubit cubit;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final langKey = state.localeCode ?? 'system';
    return _SettingsCard(
      palette: palette,
      children: [
        _SettingsRow(
          palette: palette,
          title: l10n.themeSection,
          trailing: _CompactSegments<ThemeMode>(
            palette: palette,
            value: state.themeMode,
            items: [
              (ThemeMode.system, Icons.brightness_auto_outlined, l10n.themeSystem),
              (ThemeMode.light, Icons.light_mode_outlined, l10n.themeLight),
              (ThemeMode.dark, Icons.dark_mode_outlined, l10n.themeDark),
            ],
            onChanged: cubit.setThemeMode,
          ),
        ),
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
      ],
    );
  }
}

class _CompactSegments<T> extends StatelessWidget {
  const _CompactSegments({
    required this.palette,
    required this.value,
    required this.items,
    required this.onChanged,
  });

  final RuyiPalette palette;
  final T value;
  final List<(T, IconData?, String)> items;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: palette.bgSubtle,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: palette.borderHairline),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final item in items)
            _SegmentButton(
              palette: palette,
              icon: item.$2,
              label: item.$3,
              selected: item.$1 == value,
              onTap: () => onChanged(item.$1),
            ),
        ],
      ),
    );
  }
}

class _SegmentButton extends StatelessWidget {
  const _SegmentButton({
    required this.palette,
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final RuyiPalette palette;
  final IconData? icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? palette.bgCanvas : Colors.transparent,
      borderRadius: BorderRadius.circular(6),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: selected
              ? BoxDecoration(
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: palette.borderHairline),
                )
              : null,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(
                  icon,
                  size: 13.5,
                  color: selected ? palette.textPrimary : palette.textSecondary,
                ),
                const SizedBox(width: 5),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected ? palette.textPrimary : palette.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _KeysPane extends StatelessWidget {
  const _KeysPane({
    required this.palette,
    required this.providers,
    required this.onConfigure,
  });

  final RuyiPalette palette;
  final List<ProviderEntity> providers;
  final VoidCallback onConfigure;

  ProviderEntity? _find(String id) {
    for (final p in providers) {
      if (p.id == id) return p;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final deepseek = _find('deepseek');
    final magpie = _find('magpie');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SettingsCard(
          palette: palette,
          children: [
            _ProviderSummaryRow(
              palette: palette,
              icon: Icons.auto_awesome_outlined,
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
              icon: Icons.hub_outlined,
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
          ],
        ),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerRight,
          child: FilledButton.icon(
            onPressed: onConfigure,
            icon: const Icon(Icons.key_outlined, size: 15),
            label: Text(
              l10n.configureKey,
              style: const TextStyle(fontSize: 12),
            ),
          ),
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
  });

  final RuyiPalette palette;
  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final String statusText;
  final bool ok;

  @override
  Widget build(BuildContext context) {
    final badgeColor = ok ? palette.success : palette.textMuted;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
      child: Row(
        children: [
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(7),
            ),
            child: Icon(icon, size: 15, color: color),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: palette.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 11,
                    fontFamily: 'Menlo',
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
                style: TextStyle(
                  fontSize: 11.5,
                  color: ok ? palette.success : palette.textSecondary,
                ),
              ),
            ],
          ),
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
                      onPressed: () => cubit.checkForUpdates(),
                      icon: const Icon(Icons.refresh, size: 14),
                      label: Text(
                        state.status == UpdateStatus.error
                            ? l10n.retryCheck
                            : l10n.checkForUpdates,
                        style: const TextStyle(fontSize: 12),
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
                            style: TextStyle(
                              fontSize: 12,
                              color: palette.textSecondary,
                            ),
                          ),
                        ],
                      )
                    else if (state.status == UpdateStatus.upToDate)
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
                      )
                    else if (state.status == UpdateStatus.available &&
                        state.availableUpdate != null) ...[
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
                          constraints: const BoxConstraints(maxHeight: 120),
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
                      const SizedBox(height: 12),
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
                      const LinearProgressIndicator(),
                      const SizedBox(height: 6),
                      Text(
                        l10n.verifyingUpdate,
                        style: TextStyle(
                          fontSize: 12,
                          color: palette.textSecondary,
                        ),
                      ),
                    ] else if (state.status == UpdateStatus.readyToInstall)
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
                            style: TextStyle(
                              fontSize: 12,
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
