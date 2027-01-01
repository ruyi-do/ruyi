import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../../core/platform/macos_bridge.dart';
import '../../../../core/theme/ruyi_theme.dart';
import '../../../../core/utils/app_strings.dart';
import '../../../../core/widgets/ruyi_dialog_controls.dart';
import '../../../host_connection/presentation/bloc/host_bloc.dart';
import '../../domain/entities/workbench_entities.dart';
import 'worktree_branch_badge.dart';
import '../bloc/workbench_bloc.dart';
import '../bloc/workbench_event.dart';
import '../bloc/workbench_state.dart';

class TopToolbar extends StatelessWidget {
  const TopToolbar({
    super.key,
    required this.sidebarOpen,
    required this.canGoBack,
    required this.canGoForward,
    required this.onToggleSidebar,
    required this.onGoBack,
    required this.onGoForward,
    required this.onOpenAuth,
    this.onToggleInspector,
    this.sidebarWidth = 288,
    this.pluginsOpen = false,
  });

  final bool sidebarOpen;
  final double sidebarWidth;
  final bool pluginsOpen;
  final bool canGoBack;
  final bool canGoForward;
  final VoidCallback onToggleSidebar;
  final VoidCallback onGoBack;
  final VoidCallback onGoForward;
  final VoidCallback onOpenAuth;
  final VoidCallback? onToggleInspector;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = context.l10n;
    final showHistoryNav = canGoBack || canGoForward;
    // Keep the collapsed header wide enough for the traffic-light inset,
    // sidebar toggle, and history buttons instead of clipping into a fixed 128px.
    final collapsedWidth =
        96.0 + 28.0 + (showHistoryNav ? 6.0 + 28.0 + 28.0 : 0.0);
    return Container(
      height: 52,
      color: palette.bgSidebar,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          AnimatedContainer(
            duration: RuyiMotion.effective(context, RuyiMotion.panel),
            curve: RuyiMotion.curve,
            width: pluginsOpen ? sidebarWidth : (sidebarOpen ? sidebarWidth : collapsedWidth),
            height: double.infinity,
            padding: const EdgeInsets.only(left: 88, right: 8),
            color: palette.bgSidebar,
            child: pluginsOpen
                ? const SizedBox.shrink()
                : Row(
              children: [
                _HeaderIconBtn(
                  tooltip: sidebarOpen ? l10n.hideSidebar : l10n.showSidebar,
                  icon: RuyiIcons.sidebar,
                  onPressed: onToggleSidebar,
                ),
                if (showHistoryNav) ...[
                  const SizedBox(width: 6),
                  _HeaderIconBtn(
                    tooltip: l10n.previousSession,
                    icon: RuyiIcons.chevronLeft,
                    onPressed: canGoBack ? onGoBack : null,
                  ),
                  _HeaderIconBtn(
                    tooltip: l10n.nextSession,
                    icon: RuyiIcons.chevronRight,
                    onPressed: canGoForward ? onGoForward : null,
                  ),
                ],
              ],
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(left: 8, right: 12),
              child: Row(
                children: [
                  Expanded(
                    child: pluginsOpen
                        ? Text(
                            l10n.pluginsTitle,
                            overflow: TextOverflow.ellipsis,
                            style: RuyiTextStyles.body.copyWith(
                              
                              letterSpacing: -0.1,
                              fontWeight: FontWeight.w600,
                              color: palette.textPrimary,
                            ),
                          )
                        : BlocBuilder<WorkbenchBloc, WorkbenchState>(
                      buildWhen: (prev, next) =>
                          prev.activeSessionId != next.activeSessionId ||
                          prev.sessions != next.sessions ||
                          prev.worktrees != next.worktrees ||
                          prev.session.turnRunning != next.session.turnRunning ||
                          prev.showAuditCards != next.showAuditCards,
                      builder: (context, wbState) {
                        SessionEntity? activeSession;
                        if (wbState.activeSessionId != null) {
                          for (final s in wbState.sessions) {
                            if (s.sessionId == wbState.activeSessionId) {
                              activeSession = s;
                              break;
                            }
                          }
                        }
                        final hostWorkspace = context.select(
                          (HostBloc b) => b.state.workspaceRoot,
                        );
                        final wsPath = activeSession != null &&
                                activeSession.workspaceRoots.isNotEmpty
                            ? activeSession.workspaceRoots.first
                            : hostWorkspace;
                        final wsName = p.basename(wsPath).isEmpty
                            ? wsPath
                            : p.basename(wsPath);
                        final isArchived = activeSession?.archivedAt != null;

                        return Row(
                          children: [
                            Flexible(
                              child: activeSession == null
                                  ? Text(
                                      wsName.isNotEmpty ? wsName : l10n.appTitle,
                                      overflow: TextOverflow.ellipsis,
                                      style: RuyiTextStyles.section.copyWith(
                                        
                                        letterSpacing: -0.2,
                                        fontWeight: FontWeight.w600,
                                        color: palette.textPrimary,
                                      ),
                                    )
                                  : Text(
                                      activeSession.title.isNotEmpty
                                          ? activeSession.title
                                          : activeSession.sessionId,
                                      overflow: TextOverflow.ellipsis,
                                      style: RuyiTextStyles.section.copyWith(
                                        
                                        letterSpacing: -0.2,
                                        fontWeight: FontWeight.w600,
                                        color: palette.textPrimary,
                                      ),
                                    ),
                            ),
                            if (activeSession != null && activeSession.mode != 'real') ...[
                              const SizedBox(width: 6),
                              Container(
                                key: const ValueKey('topbar_mode_badge'),
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: palette.bgSubtle,
                                  borderRadius: BorderRadius.circular(RuyiRadius.sm),
                                  border: Border.all(color: palette.borderHairline),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    HugeIcon(
                                      icon: activeSession.mode == 'replay'
                                          ? RuyiIcons.retry
                                          : RuyiIcons.test,
                                      size: 12,
                                      color: palette.textSecondary,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      activeSession.mode == 'replay'
                                          ? tr(context, en: 'Replay', zh: '回放')
                                          : tr(context, en: 'Dry-run', zh: '预演'),
                                      style: RuyiTextStyles.micro.copyWith(
                                        fontWeight: FontWeight.w600,
                                        color: palette.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                            if (activeSession != null &&
                                (wbState.worktrees[activeSession.sessionId]?.exists ?? false)) ...[
                              const SizedBox(width: 6),
                              WorktreeBranchBadge(
                                worktree: wbState.worktrees[activeSession.sessionId]!,
                              ),
                            ],
                            if (wbState.session.turnRunning) ...[
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                decoration: BoxDecoration(
                                  color: palette.accentSoft,
                                  borderRadius: RuyiRadius.radiusPill,
                                  border: Border.all(
                                    color: palette.accent.withValues(alpha: 0.22),
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    SizedBox(
                                      width: 10,
                                      height: 10,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 1.6,
                                        color: palette.accent,
                                      ),
                                    ),
                                    const SizedBox(width: 5),
                                    Text(
                                      tr(context, en: 'Running', zh: '运行中'),
                                      style: RuyiTextStyles.micro.copyWith(
                                        fontWeight: FontWeight.w600,
                                        color: palette.accent,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                            if (activeSession != null)
                              PopupMenuButton<String>(
                                tooltip: l10n.sessionActions,
                                icon: HugeIcon(
                                  icon: RuyiIcons.more,
                                  size: 16,
                                  color: palette.textMuted,
                                ),
                                iconSize: 16,
                                constraints: const BoxConstraints(
                                  minWidth: 28,
                                  minHeight: 28,
                                ),
                                padding: EdgeInsets.zero,
                                onSelected: (act) async {
                                  final wb = context.read<WorkbenchBloc>();
                                  switch (act) {
                                    case 'resume':
                                      wb.add(const WorkbenchResumeRequested());
                                    case 'compact':
                                      wb.add(const WorkbenchCompactRequested());
                                    case 'rename':
                                      final title =
                                          await showRuyiTextPromptDialog(
                                        context: context,
                                        title: l10n.rename,
                                        initialValue:
                                            activeSession!.title.isNotEmpty
                                                ? activeSession.title
                                                : activeSession.sessionId,
                                        width: 360,
                                        cancelLabel: l10n.cancel,
                                        confirmLabel: l10n.save,
                                      );
                                      if (title != null && title.isNotEmpty) {
                                        wb.add(WorkbenchRenameSession(
                                          activeSession!.sessionId,
                                          title,
                                        ));
                                      }
                                    case 'fork':
                                      wb.add(const WorkbenchForkRequested());
                                    case 'archive':
                                      wb.add(
                                        WorkbenchArchiveSessionRequested(
                                          activeSession!.sessionId,
                                          archived: !isArchived,
                                        ),
                                      );
                                    case 'audit':
                                      wb.add(
                                        WorkbenchAuditVisibilityChanged(
                                          !wbState.showAuditCards,
                                        ),
                                      );
                                    case 'reveal':
                                      await MacosBridge.revealInFinder(wsPath);
                                    case 'export':
                                      final outPath = await MacosBridge.saveFile(
                                        suggestedName: '${activeSession!.sessionId}.jsonl',
                                      );
                                      if (outPath != null && outPath.isNotEmpty) {
                                        wb.add(
                                          WorkbenchExportSessionRequested(
                                            sessionId: activeSession!.sessionId,
                                            outputPath: outPath,
                                          ),
                                        );
                                      }
                                    case 'export_otel':
                                      final outPath = await MacosBridge.saveFile(
                                        suggestedName: '${activeSession!.sessionId}.otlp.json',
                                      );
                                      if (outPath != null && outPath.isNotEmpty) {
                                        wb.add(
                                          WorkbenchExportSessionRequested(
                                            sessionId: activeSession!.sessionId,
                                            outputPath: outPath,
                                            format: 'otel',
                                          ),
                                        );
                                      }
                                  }
                                },
                                itemBuilder: (_) => [
                                  PopupMenuItem(value: 'resume', child: Text(l10n.resume)),
                                  PopupMenuItem(value: 'rename', child: Text(l10n.rename)),
                                  PopupMenuItem(value: 'compact', child: Text(l10n.compactContext)),
                                  PopupMenuItem(value: 'fork', child: Text(l10n.forkSession)),
                                  PopupMenuItem(
                                    value: 'archive',
                                    child: Text(isArchived ? l10n.unarchive : l10n.archive),
                                  ),
                                  const PopupMenuDivider(),
                                  PopupMenuItem(value: 'export', child: Text(l10n.exportJsonl)),
                                  PopupMenuItem(
                                    value: 'export_otel',
                                    child: Text(l10n.exportOtlp),
                                  ),
                                  PopupMenuItem(
                                    value: 'audit',
                                    child: Text(
                                      wbState.showAuditCards
                                          ? tr(context, en: 'Hide audit trail', zh: '隐藏审计轨迹')
                                          : tr(context, en: 'Show audit trail', zh: '显示审计轨迹'),
                                    ),
                                  ),
                                  PopupMenuItem(value: 'reveal', child: Text(l10n.revealInFinder)),
                                ],
                              ),
                          ],
                        );
                      },
                    ),
                  ),
                  const SizedBox(width: 6),
                  if (!pluginsOpen)
                    BlocSelector<WorkbenchBloc, WorkbenchState, bool>(
                      selector: (s) => s.inspectorOpen,
                      builder: (context, inspectorOpen) {
                        final bloc = context.read<WorkbenchBloc>();
                        return _HeaderIconBtn(
                          key: const ValueKey('toggle_inspector_btn'),
                          tooltip: l10n.toggleInspector,
                          icon: RuyiIcons.inspector,
                          active: inspectorOpen,
                          onPressed: onToggleInspector ??
                              () => bloc.add(const WorkbenchInspectorToggled()),
                        );
                      },
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _HeaderIconBtn extends StatelessWidget {
  const _HeaderIconBtn({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.active = false,
  });

  final String tooltip;
  final List<List<dynamic>> icon;
  final VoidCallback? onPressed;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(RuyiRadius.sm),
          hoverColor: palette.bgHover,
          child: AnimatedContainer(
            duration: RuyiMotion.effective(context, RuyiMotion.instant),
            curve: RuyiMotion.curve,
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: active ? palette.bgSubtle : Colors.transparent,
              borderRadius: BorderRadius.circular(RuyiRadius.sm),
            ),
            child: Center(
              child: HugeIcon(
                icon: icon,
                size: 16,
                color: onPressed == null
                    ? palette.textMuted.withValues(alpha: 0.5)
                    : active
                        ? palette.textPrimary
                        : palette.textSecondary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
