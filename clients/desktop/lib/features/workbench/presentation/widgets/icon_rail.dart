import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/di/injection.dart';
import '../../../../core/theme/ruyi_theme.dart';
import '../../../updater/presentation/cubit/update_cubit.dart';
import '../../../updater/presentation/cubit/update_state.dart';
import '../bloc/workbench_bloc.dart';
import '../bloc/workbench_state.dart';

class IconRail extends StatelessWidget {
  const IconRail({
    super.key,
    required this.sidebarOpen,
    required this.inspectorTab,
    required this.onToggleSidebar,
    required this.onSelectInspectorTab,
    required this.onOpenAuth,
    required this.onOpenHost,
    this.pluginsActive = false,
    this.onOpenPlugins,
    this.onOpenSettings,
  });

  final bool sidebarOpen;
  final int inspectorTab;
  final VoidCallback onToggleSidebar;
  final ValueChanged<int> onSelectInspectorTab;
  final VoidCallback onOpenAuth;
  final VoidCallback onOpenHost;
  final bool pluginsActive;
  final VoidCallback? onOpenPlugins;
  final VoidCallback? onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = context.l10n;
    return BlocBuilder<WorkbenchBloc, WorkbenchState>(
      buildWhen: (p, n) =>
          p.pendingApprovals != n.pendingApprovals ||
          p.pendingQuestions != n.pendingQuestions ||
          p.providers != n.providers ||
          p.activeModel != n.activeModel,
      builder: (context, state) {
        final pendingCount = state.pendingApprovals.length + state.pendingQuestions.length;
        final activeProvider = state.activeModel.contains('/')
            ? state.activeModel.split('/').first
            : 'deepseek';
        final hasUnconfiguredProvider = state.providers
            .any((p) => p.id == activeProvider && !p.configured);

        return Container(
          width: 48,
          decoration: BoxDecoration(
            color: palette.bgRail,
            border: Border(right: BorderSide(color: palette.borderHairline)),
          ),
          child: Column(
            children: [
              const SizedBox(height: 10),
              Tooltip(
                message: l10n.appTitle,
                child: Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        palette.accentSoft,
                        Color.lerp(palette.accentSoft, palette.accent, 0.14)!,
                      ],
                    ),
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(color: palette.accent.withValues(alpha: 0.22)),
                    boxShadow: context.tokens.elevationLow,
                  ),
                  child: Center(
                    child: Icon(
                      Icons.auto_awesome,
                      size: 15,
                      color: palette.accent,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              _RailButton(
                tooltip: l10n.sessionsAndWorkspaces,
                icon: Icons.chat_bubble_outline,
                active: !pluginsActive && sidebarOpen,
                onTap: onToggleSidebar,
              ),
              if (onOpenPlugins != null)
                _RailButton(
                  tooltip: l10n.pluginsTitle,
                  icon: Icons.extension_outlined,
                  active: pluginsActive,
                  onTap: onOpenPlugins!,
                ),
              const Spacer(),
              if (pendingCount > 0)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Tooltip(
                    message: l10n.pendingInteractionsTooltip(pendingCount),
                    child: InkWell(
                      onTap: () => onSelectInspectorTab(0),
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          color: palette.warningBg,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: palette.warningBorder),
                        ),
                        child: Center(
                          child: Text(
                            '$pendingCount',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              fontFeatures: const [FontFeature.tabularFigures()],
                              color: palette.warning,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              if (onOpenSettings != null)
                _SettingsRailButton(
                  tooltip: l10n.settingsTitle,
                  onTap: onOpenSettings!,
                  dotColor: hasUnconfiguredProvider
                      ? palette.warning
                      : palette.accent,
                  showWarningDot: hasUnconfiguredProvider,
                ),
              const SizedBox(height: 10),
            ],
          ),
        );
      },
    );
  }
}

class _SettingsRailButton extends StatelessWidget {
  const _SettingsRailButton({
    required this.tooltip,
    required this.onTap,
    required this.dotColor,
    this.showWarningDot = false,
  });

  final String tooltip;
  final VoidCallback onTap;
  final Color dotColor;
  final bool showWarningDot;

  @override
  Widget build(BuildContext context) {
    UpdateCubit? updateCubit;
    try {
      updateCubit = context.read<UpdateCubit>();
    } on Object {
      if (sl.isRegistered<UpdateCubit>()) {
        updateCubit = sl<UpdateCubit>();
      }
    }
    if (updateCubit == null) {
      return _RailButton(
        tooltip: tooltip,
        icon: Icons.tune_outlined,
        showDot: showWarningDot,
        dotColor: dotColor,
        onTap: onTap,
      );
    }
    return BlocBuilder<UpdateCubit, UpdateState>(
      bloc: updateCubit,
      buildWhen: (p, n) => p.hasUpdate != n.hasUpdate,
      builder: (context, state) {
        return _RailButton(
          tooltip: tooltip,
          icon: Icons.tune_outlined,
          showDot: showWarningDot || state.hasUpdate,
          dotColor: dotColor,
          onTap: onTap,
        );
      },
    );
  }
}

class _RailButton extends StatelessWidget {
  const _RailButton({
    required this.tooltip,
    required this.icon,
    required this.onTap,
    this.active = false,
    this.showDot = false,
    this.dotColor = RuyiColors.warning,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onTap;
  final bool active;
  final bool showDot;
  final Color dotColor;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Tooltip(
        message: tooltip,
        child: SizedBox(
          width: 48,
          child: Stack(
            alignment: Alignment.center,
            clipBehavior: Clip.none,
            children: [
              Positioned(
                left: 0,
                child: AnimatedContainer(
                  duration: RuyiMotion.effective(context, RuyiMotion.instant),
                  curve: RuyiMotion.curve,
                  width: active ? 2.5 : 0,
                  height: active ? 18 : 6,
                  decoration: BoxDecoration(
                    color: active ? palette.accent : Colors.transparent,
                    borderRadius: const BorderRadius.only(
                      topRight: Radius.circular(2),
                      bottomRight: Radius.circular(2),
                    ),
                  ),
                ),
              ),
              Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: onTap,
                  borderRadius: BorderRadius.circular(8),
                  hoverColor: palette.bgHover,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      AnimatedContainer(
                        duration: RuyiMotion.effective(context, RuyiMotion.instant),
                        curve: RuyiMotion.curve,
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: active ? palette.bgCanvas : Colors.transparent,
                          borderRadius: BorderRadius.circular(8),
                          border: active
                              ? Border.all(color: palette.borderHairline)
                              : null,
                          boxShadow: active ? context.tokens.elevationLow : null,
                        ),
                        child: Icon(
                          icon,
                          size: 18,
                          color: active ? palette.textPrimary : palette.textSecondary,
                        ),
                      ),
                      if (showDot)
                        Positioned(
                          right: 3,
                          top: 3,
                          child: Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(
                              color: dotColor,
                              shape: BoxShape.circle,
                              border: Border.all(color: palette.bgRail, width: 1),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
