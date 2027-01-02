import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/di/injection.dart';
import '../../../../core/network/ruyi_api_client.dart';
import '../../../../core/network/ruyi_api_client_manager.dart';
import '../../../../core/host/daemon_manager.dart';
import '../../../../core/platform/macos_bridge.dart';
import '../../../../core/theme/ruyi_theme.dart';
import '../../../../core/utils/app_logger.dart';
import '../../../../core/utils/ui_feedback.dart';
import '../../../../core/widgets/ruyi_dialog_controls.dart';
import '../../../updater/presentation/cubit/update_cubit.dart';
import '../../../updater/presentation/cubit/update_state.dart';
import '../../../workbench/domain/entities/workbench_entities.dart';
import '../../../workbench/presentation/bloc/workbench_bloc.dart';
import '../../../workbench/presentation/bloc/workbench_event.dart';
import '../../../workbench/presentation/bloc/workbench_state.dart';
import '../cubit/settings_cubit.dart';
import '../cubit/settings_state.dart';
import 'custom_provider_dialog.dart';
import 'extensions_settings_pane.dart';
import 'hooks_settings_pane.dart';
import 'schedules_settings_pane.dart';

part 'settings_general_panes.dart';
part 'settings_diagnostics_card.dart';
part 'settings_appearance_pane.dart';

enum _SettingsSection {
  general,
  appearance,
  extensions,
  hooks,
  schedules,
  keys,
  updates,
}

class SettingsDialog extends StatefulWidget {
  const SettingsDialog({
    super.key,
    this.onOpenProviderKeys,
    this.providers = const [],
    this.diagnosticsClient,
    this.hooksClient,
  });

  final VoidCallback? onOpenProviderKeys;
  final List<ProviderEntity> providers;
  final RuyiApiClient? diagnosticsClient;
  final RuyiApiClient? hooksClient;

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
    final defaultWorkspaceRoot = wbBloc?.state.activeWorkspaceRoot() ?? '';

    final sections = <_SettingsSection>[
      _SettingsSection.general,
      _SettingsSection.appearance,
      _SettingsSection.extensions,
      _SettingsSection.hooks,
      _SettingsSection.schedules,
      if (widget.onOpenProviderKeys != null) _SettingsSection.keys,
      if (updateCubit != null) _SettingsSection.updates,
    ];

    if (!sections.contains(_active)) {
      _active = _SettingsSection.general;
    }

    return BlocBuilder<SettingsCubit, SettingsState>(
      builder: (context, state) {
        final cubit = context.read<SettingsCubit>();
        return Focus(
          autofocus: true,
          onKeyEvent: (_, event) {
            if (event is KeyDownEvent &&
                event.logicalKey == LogicalKeyboardKey.escape) {
              Navigator.of(context).maybePop();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: Dialog(
            elevation: 0,
            backgroundColor: palette.bgCanvas,
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 28,
              vertical: 24,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(RuyiRadius.lg),
              side: BorderSide(color: palette.borderHairline),
            ),
            clipBehavior: Clip.antiAlias,
            child: SizedBox(
              width: 720,
              height: 540,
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
                          key: const ValueKey('settings_header'),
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
                                diagnosticsClient: widget.diagnosticsClient,
                              ),
                              _SettingsSection.appearance => _AppearancePane(
                                palette: palette,
                                state: state,
                                cubit: cubit,
                              ),
                              _SettingsSection.extensions =>
                                const ExtensionsSettingsPane(),
                              _SettingsSection.hooks => HooksSettingsPane(
                                client: widget.hooksClient,
                                onOpenExtensions: () => setState(
                                  () => _active = _SettingsSection.extensions,
                                ),
                              ),
                              _SettingsSection.schedules =>
                                SchedulesSettingsPane(
                                  defaultWorkspaceRoot: defaultWorkspaceRoot,
                                ),
                              _SettingsSection.keys =>
                                wbBloc != null
                                    ? BlocBuilder<
                                        WorkbenchBloc,
                                        WorkbenchState
                                      >(
                                        bloc: wbBloc,
                                        buildWhen: (p, n) =>
                                            p.providers != n.providers ||
                                            p.models != n.models,
                                        builder: (_, wbState) => _KeysPane(
                                          palette: palette,
                                          providers: wbState.providers,
                                          models: wbState.models,
                                          onConfigure:
                                              widget.onOpenProviderKeys!,
                                          onCatalogChanged: () => wbBloc.add(
                                            const WorkbenchCatalogRefreshRequested(),
                                          ),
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
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  String _sectionTitle(BuildContext context, _SettingsSection section) {
    final l10n = context.l10n;
    return switch (section) {
      _SettingsSection.general => context.l10n.settingsdlgGeneral,
      _SettingsSection.appearance => context.l10n.settingsdlgAppearance,
      _SettingsSection.extensions => context.l10n.settingsdlgExtensions,
      _SettingsSection.hooks => context.l10n.settingsdlgHook,
      _SettingsSection.schedules => context.l10n.settingsdlgSchedules,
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
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: RuyiTextStyles.sectionHeader.copyWith(
                fontWeight: FontWeight.w600,
                color: palette.textMuted,
                letterSpacing: 0.2,
              ),
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              children: [
                for (final section in sections)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: _NavItem(
                      palette: palette,
                      icon: switch (section) {
                        _SettingsSection.general => RuyiIcons.filters,
                        _SettingsSection.appearance => RuyiIcons.magic,
                        _SettingsSection.extensions => RuyiIcons.extension,
                        _SettingsSection.hooks => RuyiIcons.shell,
                        _SettingsSection.schedules => RuyiIcons.timer,
                        _SettingsSection.keys => RuyiIcons.plugin,
                        _SettingsSection.updates => RuyiIcons.update,
                      },
                      label: switch (section) {
                        _SettingsSection.general =>
                          context.l10n.settingsdlgGeneral,
                        _SettingsSection.appearance =>
                          context.l10n.settingsdlgAppearance,
                        _SettingsSection.extensions =>
                          context.l10n.settingsdlgExtensions,
                        _SettingsSection.hooks => context.l10n.settingsdlgHook,
                        _SettingsSection.schedules =>
                          context.l10n.settingsdlgSchedules,
                        _SettingsSection.keys => l10n.providersSection,
                        _SettingsSection.updates => l10n.updatesSection,
                      },
                      selected: section == active,
                      dotColor:
                          section == _SettingsSection.updates &&
                              updateCubit != null
                          ? palette.accent
                          : null,
                      updateCubit: section == _SettingsSection.updates
                          ? updateCubit
                          : null,
                      onTap: () => onSelect(section),
                    ),
                  ),
              ],
            ),
          ),
          if (updateCubit != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: BlocBuilder<UpdateCubit, UpdateState>(
                bloc: updateCubit,
                buildWhen: (p, n) => p.currentVersion != n.currentVersion,
                builder: (_, state) => Text(
                  '${l10n.appTitle} ${state.currentVersion.tag}',
                  style: RuyiTextStyles.caption.copyWith(
                    fontFamily: RuyiTextStyles.monoFamily,
                    fontFamilyFallback: RuyiTextStyles.monoFallback,
                    color: palette.textMuted,
                  ),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
            child: Text(
              context.l10n.settingsdlgChangesAreSavedAutomatically,
              style: RuyiTextStyles.caption.copyWith(color: palette.textMuted),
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
  final List<List<dynamic>> icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Color? dotColor;
  final UpdateCubit? updateCubit;

  Widget _buildRow(bool showDot) {
    return Material(
      color: selected ? palette.bgSubtle : Colors.transparent,
      borderRadius: BorderRadius.circular(RuyiRadius.md),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(RuyiRadius.md),
        hoverColor: palette.bgHover,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: Row(
            children: [
              HugeIcon(
                icon: icon,
                size: 16,
                color: selected ? palette.textPrimary : palette.textSecondary,
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: RuyiTextStyles.bodySmall.copyWith(
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: selected
                        ? palette.textPrimary
                        : palette.textSecondary,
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

class _SettingsHeader extends RuyiDialogHeader {
  const _SettingsHeader({
    super.key,
    required super.palette,
    required super.title,
    required super.onClose,
  });
}

class _SettingsCard extends RuyiSettingsCard {
  const _SettingsCard({required super.palette, required super.children});
}

class _SettingsRow extends RuyiSettingsRow {
  const _SettingsRow({
    required super.palette,
    required super.title,
    super.subtitle,
    required super.trailing,
  });
}
