import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/di/injection.dart';
import '../../../../core/theme/ruyi_theme.dart';
import '../../../updater/presentation/cubit/update_cubit.dart';
import '../../../updater/presentation/cubit/update_state.dart';
import '../bloc/inspector_tab.dart';
import '../bloc/workbench_bloc.dart';
import '../bloc/workbench_state.dart';

/// Computes the effective left padding for centered content inside a canvas
/// card when an [IconRail] floats transparently over the left edge.
double floatingLeftRailPadding({
  required double availableWidth,
  required double baseLeft,
  required double baseRight,
  required double floatingLeftRailInset,
  double contentMaxWidth = 820.0,
}) {
  if (floatingLeftRailInset <= 0) return baseLeft;
  final innerWidth =
      (availableWidth - baseLeft - baseRight).clamp(0.0, double.infinity);
  final naturalGap =
      ((innerWidth - contentMaxWidth) / 2).clamp(0.0, double.infinity);
  return baseLeft +
      (floatingLeftRailInset - (baseLeft + naturalGap))
          .clamp(0.0, double.infinity);
}

class IconRail extends StatelessWidget {
  const IconRail({
    super.key,
    required this.sidebarOpen,
    required this.onToggleSidebar,
    required this.onSelectInspectorTab,
    this.onFocusPending,
    this.pluginsActive = false,
    this.teamsActive = false,
    this.transparentBackground = false,
    this.onOpenPlugins,
    this.onOpenTeams,
    this.onOpenSettings,
  });

  final bool sidebarOpen;
  final VoidCallback onToggleSidebar;
  final ValueChanged<InspectorTabKind> onSelectInspectorTab;
  final VoidCallback? onFocusPending;
  final bool pluginsActive;
  final bool teamsActive;
  final bool transparentBackground;
  final VoidCallback? onOpenPlugins;
  final VoidCallback? onOpenTeams;
  final VoidCallback? onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = context.l10n;
    return BlocBuilder<WorkbenchBloc, WorkbenchState>(
      buildWhen: (p, n) =>
          p.session.pendingApprovals != n.session.pendingApprovals ||
          p.session.pendingQuestions != n.session.pendingQuestions ||
          p.sessionSummaries != n.sessionSummaries ||
          p.activeSessionId != n.activeSessionId ||
          p.providers != n.providers ||
          p.session.activeModel != n.session.activeModel,
      builder: (context, state) {
        final activePending =
            state.session.pendingApprovals.length + state.session.pendingQuestions.length;
        var backgroundPending = 0;
        for (final entry in state.sessionSummaries.entries) {
          if (entry.key != state.activeSessionId) {
            backgroundPending += entry.value.pendingCount;
          }
        }
        final pendingCount = activePending + backgroundPending;
        final hasUnconfiguredProvider = state.blockingUnconfiguredProvider != null;

        final surfaceColor =
            transparentBackground ? palette.bgCanvas : palette.bgSidebar;
        return Container(
          color: transparentBackground ? Colors.transparent : palette.bgSidebar,
          child: Column(
            children: [
              const SizedBox(height: 8),
              Container(
                width: 40,
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: palette.bgCanvas,
                  borderRadius: RuyiRadius.radiusPill,
                  border: Border.all(color: palette.borderHairline),
                  boxShadow: context.tokens.elevationLow,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _RailButton(
                      tooltip: l10n.sessionsAndWorkspaces,
                      icon: RuyiIcons.chat,
                      active: !pluginsActive && !teamsActive && sidebarOpen,
                      onTap: onToggleSidebar,
                      verticalPadding: 0,
                    ),
                    if (onOpenTeams != null) ...[
                      const SizedBox(height: 4),
                      _RailButton(
                        tooltip: l10n.teamsTitle,
                        icon: RuyiIcons.checklist,
                        active: teamsActive,
                        onTap: onOpenTeams!,
                        verticalPadding: 0,
                      ),
                    ],
                    if (onOpenPlugins != null) ...[
                      const SizedBox(height: 4),
                      _RailButton(
                        tooltip: l10n.pluginsTitle,
                        icon: RuyiIcons.extension,
                        active: pluginsActive,
                        onTap: onOpenPlugins!,
                        verticalPadding: 0,
                      ),
                    ],
                  ],
                ),
              ),
              const Spacer(),
              if (pendingCount > 0)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Semantics(
                    button: true,
                    label: l10n.pendingInteractionsTooltip(pendingCount),
                    child: Tooltip(
                      message: l10n.pendingInteractionsTooltip(pendingCount),
                    child: InkWell(
                      onTap: onFocusPending ??
                          () => onSelectInspectorTab(InspectorTabKind.overview),
                      borderRadius: BorderRadius.circular(RuyiRadius.lg),
                      child: Container(
                        width: 26,
                        height: 26,
                        decoration: BoxDecoration(
                          color: palette.warningBg,
                          shape: BoxShape.circle,
                          border: Border.all(color: palette.warningBorder),
                          boxShadow: context.tokens.elevationLow,
                        ),
                        child: Center(
                          child: Text(
                            '$pendingCount',
                            style: RuyiTextStyles.caption.copyWith(
                              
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
              ),
              if (onOpenSettings != null)
                _SettingsRailButton(
                  tooltip: l10n.settingsTitle,
                  onTap: onOpenSettings!,
                  dotColor: hasUnconfiguredProvider
                      ? palette.warning
                      : palette.accent,
                  dotBorderColor: surfaceColor,
                  showWarningDot: hasUnconfiguredProvider,
                  verticalPadding: transparentBackground ? 0 : 3,
                ),
              SizedBox(height: transparentBackground ? 0 : 12),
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
    required this.dotBorderColor,
    this.showWarningDot = false,
    this.verticalPadding = 3,
  });

  final String tooltip;
  final VoidCallback onTap;
  final Color dotColor;
  final Color dotBorderColor;
  final bool showWarningDot;
  final double verticalPadding;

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
        icon: RuyiIcons.settings,
        showDot: showWarningDot,
        dotColor: dotColor,
        dotBorderColor: dotBorderColor,
        verticalPadding: verticalPadding,
        onTap: onTap,
      );
    }
    return BlocBuilder<UpdateCubit, UpdateState>(
      bloc: updateCubit,
      buildWhen: (p, n) => p.hasUpdate != n.hasUpdate,
      builder: (context, state) {
        return _RailButton(
          tooltip: tooltip,
          icon: RuyiIcons.settings,
          showDot: showWarningDot || state.hasUpdate,
          dotColor: dotColor,
          dotBorderColor: dotBorderColor,
          verticalPadding: verticalPadding,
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
    this.dotBorderColor,
    this.verticalPadding = 3,
  });

  final String tooltip;
  final List<List<dynamic>> icon;
  final VoidCallback onTap;
  final bool active;
  final bool showDot;
  final Color dotColor;
  final Color? dotBorderColor;
  final double verticalPadding;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Padding(
      padding: EdgeInsets.symmetric(vertical: verticalPadding),
      child: Semantics(
        button: true,
        selected: active,
        label: tooltip,
        child: Tooltip(
          message: tooltip,
        preferBelow: false,
        verticalOffset: 22,
        waitDuration: const Duration(milliseconds: 350),
        child: SizedBox(
          width: 32,
          height: 32,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(RuyiRadius.xl),
              hoverColor: palette.bgHover,
              child: Stack(
                alignment: Alignment.center,
                clipBehavior: Clip.none,
                children: [
                  AnimatedContainer(
                    duration: RuyiMotion.effective(context, RuyiMotion.instant),
                    curve: RuyiMotion.curve,
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: active ? palette.accentSoft : Colors.transparent,
                      shape: BoxShape.circle,
                      border: active
                          ? Border.all(color: palette.accent.withValues(alpha: 0.22))
                          : null,
                    ),
                    child: Center(
                      child: HugeIcon(
                        icon: icon,
                        size: 17,
                        color: active ? palette.accent : palette.textSecondary,
                      ),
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
                          border: Border.all(
                            color: dotBorderColor ?? palette.bgRail,
                            width: 1,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
      ),
    );
  }
}
