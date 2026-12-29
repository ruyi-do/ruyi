import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/ruyi_theme.dart';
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
  });

  final bool sidebarOpen;
  final int inspectorTab;
  final VoidCallback onToggleSidebar;
  final ValueChanged<int> onSelectInspectorTab;
  final VoidCallback onOpenAuth;
  final VoidCallback onOpenHost;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<WorkbenchBloc, WorkbenchState>(
      buildWhen: (p, n) =>
          p.inspectorOpen != n.inspectorOpen ||
          p.jobs != n.jobs ||
          p.pendingApprovals != n.pendingApprovals ||
          p.pendingQuestions != n.pendingQuestions ||
          p.providers != n.providers ||
          p.activeModel != n.activeModel,
      builder: (context, state) {
        final runningJobs = state.jobs.where((j) => j.status == 'running').length;
        final pendingCount = state.pendingApprovals.length + state.pendingQuestions.length;
        final activeProvider = state.activeModel.contains('/')
            ? state.activeModel.split('/').first
            : 'deepseek';
        final hasUnconfiguredProvider = state.providers
            .any((p) => p.id == activeProvider && !p.configured);

        return Container(
          width: 48,
          decoration: const BoxDecoration(
            color: RuyiColors.bgRail,
            border: Border(right: BorderSide(color: RuyiColors.borderHairline)),
          ),
          child: Column(
            children: [
              const SizedBox(height: 10),
              Tooltip(
                message: 'ruyi',
                child: Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: RuyiColors.accentSoft,
                    borderRadius: BorderRadius.circular(15),
                    border: Border.all(color: RuyiColors.accent.withValues(alpha: 0.25)),
                  ),
                  child: const Center(
                    child: Icon(
                      Icons.auto_awesome,
                      size: 16,
                      color: RuyiColors.accent,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              _RailButton(
                tooltip: 'Sessions & Workspaces',
                icon: Icons.chat_bubble_outline,
                active: sidebarOpen,
                onTap: onToggleSidebar,
              ),
              _RailButton(
                tooltip: 'Overview & Environment',
                icon: Icons.space_dashboard_outlined,
                active: state.inspectorOpen && inspectorTab == 0,
                onTap: () => onSelectInspectorTab(0),
              ),
              _RailButton(
                tooltip: 'Diff & Snapshots',
                icon: Icons.difference_outlined,
                active: state.inspectorOpen && inspectorTab == 1,
                onTap: () => onSelectInspectorTab(1),
              ),
              _RailButton(
                tooltip: 'Background Jobs',
                icon: Icons.terminal_outlined,
                active: state.inspectorOpen && inspectorTab == 2,
                badgeCount: runningJobs,
                badgeColor: RuyiColors.accent,
                onTap: () => onSelectInspectorTab(2),
              ),
              _RailButton(
                tooltip: 'Policy & Rules',
                icon: Icons.verified_user_outlined,
                active: state.inspectorOpen && inspectorTab == 3,
                onTap: () => onSelectInspectorTab(3),
              ),
              const Spacer(),
              if (pendingCount > 0)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Tooltip(
                    message: '$pendingCount pending approval/question',
                    child: Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: RuyiColors.warningBg,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: RuyiColors.warningBorder),
                      ),
                      child: Center(
                        child: Text(
                          '$pendingCount',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: RuyiColors.warning,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              _RailButton(
                tooltip: 'Provider API Keys',
                icon: Icons.key_outlined,
                showDot: hasUnconfiguredProvider,
                dotColor: RuyiColors.warning,
                onTap: onOpenAuth,
              ),
              _RailButton(
                tooltip: 'Host Connection',
                icon: Icons.dns_outlined,
                onTap: onOpenHost,
              ),
              const SizedBox(height: 10),
            ],
          ),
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
    this.badgeCount = 0,
    this.badgeColor = RuyiColors.accent,
    this.showDot = false,
    this.dotColor = RuyiColors.warning,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onTap;
  final bool active;
  final int badgeCount;
  final Color badgeColor;
  final bool showDot;
  final Color dotColor;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Tooltip(
        message: tooltip,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: active ? RuyiColors.bgCanvas : Colors.transparent,
                  borderRadius: BorderRadius.circular(8),
                  border: active
                      ? Border.all(color: RuyiColors.borderHairline)
                      : null,
                ),
                child: Icon(
                  icon,
                  size: 18,
                  color: active ? RuyiColors.textPrimary : RuyiColors.textSecondary,
                ),
              ),
              if (badgeCount > 0)
                Positioned(
                  right: -2,
                  top: -2,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                    decoration: BoxDecoration(
                      color: badgeColor,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '$badgeCount',
                      style: const TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ),
                )
              else if (showDot)
                Positioned(
                  right: 3,
                  top: 3,
                  child: Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: dotColor,
                      shape: BoxShape.circle,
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
