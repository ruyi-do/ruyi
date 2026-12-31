import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../../core/platform/macos_bridge.dart';
import '../../../../core/theme/ruyi_theme.dart';
import '../../../../core/utils/app_strings.dart';
import '../../../../core/utils/ui_feedback.dart';
import '../../../../core/widgets/ruyi_dialog_controls.dart';
import '../../../host_connection/presentation/bloc/host_bloc.dart';
import '../../../host_connection/presentation/bloc/host_event.dart';
import '../../../host_connection/presentation/bloc/host_state.dart';
import '../../domain/entities/workbench_entities.dart';
import 'session_overview_panel.dart';
import 'worktree_branch_badge.dart';
import '../bloc/inspector_tab.dart';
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
    required this.onOpenHost,
    this.onToggleInspector,
    this.onSelectInspectorTab,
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
  final VoidCallback onOpenHost;
  final VoidCallback? onToggleInspector;
  final ValueChanged<InspectorTabKind>? onSelectInspectorTab;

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
            duration: RuyiMotion.effective(
              context,
              const Duration(milliseconds: 220),
            ),
            curve: Curves.easeOutCubic,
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
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: palette.warningBg,
                                  borderRadius: BorderRadius.circular(RuyiRadius.sm),
                                  border: Border.all(
                                    color: palette.warningBorder.withValues(alpha: 0.8),
                                  ),
                                ),
                                child: Text(
                                  activeSession.mode.toUpperCase(),
                                  style: RuyiTextStyles.micro.copyWith(
                                    letterSpacing: 0.35,
                                    fontWeight: FontWeight.w700,
                                    color: palette.warning,
                                  ),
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
                  BlocBuilder<HostBloc, HostState>(
                    builder: (context, hostState) {
                      final sseError = context.select(
                        (WorkbenchBloc b) {
                          final msg = b.state.errorMessage;
                          return (msg != null && msg.startsWith('SSE stream error:'))
                              ? msg
                              : null;
                        },
                      );
                      final hostError = hostState.errorMessage;
                      final hasBothErrors = sseError != null && hostError != null;
                      final connError = hasBothErrors
                          ? '$sseError\n\n$hostError'
                          : (sseError ?? hostError);
                      final ep = hostState.endpoint;
                      final statusColor = connError != null
                          ? palette.error
                          : hostState.isConnected
                              ? palette.success
                              : hostState.isConnecting
                                  ? palette.warning
                                  : palette.error;
                      final isTimeout = sseError != null &&
                          sseError.toLowerCase().contains('timeout');
                      final baseShortLabel = sseError != null
                          ? (isTimeout
                              ? tr(context, en: 'Stream timeout', zh: '流超时')
                              : tr(context, en: 'Stream error', zh: '流异常'))
                          : tr(context, en: 'Host error', zh: '连接异常');
                      final connShortLabel =
                          hasBothErrors ? '$baseShortLabel (2)' : baseShortLabel;
                      final chipColor = isTimeout ? palette.warning : palette.error;
                      final chipBg = isTimeout ? palette.warningBg : palette.errorBg;
                      final chipBorder = isTimeout
                          ? palette.warningBorder.withValues(alpha: 0.85)
                          : palette.errorBorder.withValues(alpha: 0.8);
                      return Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (connError != null) ...[
                            Tooltip(
                              message: connError,
                              child: Container(
                                padding: const EdgeInsets.fromLTRB(8, 4, 4, 4),
                                decoration: BoxDecoration(
                                  color: chipBg,
                                  border: Border.all(
                                    color: chipBorder,
                                  ),
                                  borderRadius: BorderRadius.circular(RuyiRadius.pill),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    InkWell(
                                      onTap: () => showDialog<void>(
                                        context: context,
                                        builder: (ctx) => AlertDialog(
                                          backgroundColor: palette.bgCanvas,
                                          surfaceTintColor: Colors.transparent,
                                          title: Text(
                                            connShortLabel,
                                            style: RuyiTextStyles.title.copyWith(
                                              
                                              fontWeight: FontWeight.w600,
                                              color: palette.textPrimary,
                                            ),
                                          ),
                                          content: SizedBox(
                                            width: 440,
                                            child: SelectableText(
                                              connError,
                                              style: RuyiTextStyles.mono.copyWith(
                                                
                                                fontFamily: RuyiTextStyles.monoFamily, fontFamilyFallback: RuyiTextStyles.monoFallback,
                                                color: palette.error,
                                              ),
                                            ),
                                          ),
                                          actions: [
                                            TextButton(
                                              onPressed: () {
                                                Clipboard.setData(
                                                  ClipboardData(text: connError),
                                                );
                                                RuyiToast.show(
                                                  ctx,
                                                  ctx.l10n.copied,
                                                  kind: RuyiToastKind.success,
                                                );
                                              },
                                              child: Text(ctx.l10n.copy),
                                            ),
                                            TextButton(
                                              onPressed: () {
                                                Navigator.of(ctx).pop();
                                                context
                                                    .read<WorkbenchBloc>()
                                                    .add(const WorkbenchKernelHealthRequested());
                                              },
                                              child: Text(ctx.l10n.retry),
                                            ),
                                            TextButton(
                                              onPressed: () {
                                                Navigator.of(ctx).pop();
                                                onOpenHost();
                                              },
                                              child: Text(ctx.l10n.hostConnection),
                                            ),
                                            FilledButton(
                                              onPressed: () => Navigator.of(ctx).pop(),
                                              child: Text(ctx.l10n.close),
                                            ),
                                          ],
                                        ),
                                      ),
                                      borderRadius: BorderRadius.circular(RuyiRadius.pill),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          HugeIcon(
                                            icon: isTimeout
                                                ? RuyiIcons.timer
                                                : RuyiIcons.error,
                                            size: 12,
                                            color: chipColor,
                                          ),
                                          const SizedBox(width: 4),
                                          ConstrainedBox(
                                            constraints: const BoxConstraints(maxWidth: 110),
                                            child: Text(
                                              connShortLabel,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: RuyiTextStyles.caption.copyWith(
                                                
                                                fontWeight: FontWeight.w500,
                                                color: chipColor,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 2),
                                    InkWell(
                                      onTap: () {
                                        if (sseError != null) {
                                          context
                                              .read<WorkbenchBloc>()
                                              .add(const WorkbenchErrorCleared());
                                        }
                                        if (hostError != null) {
                                          context
                                              .read<HostBloc>()
                                              .add(const HostErrorCleared());
                                        }
                                      },
                                      borderRadius: BorderRadius.circular(RuyiRadius.pill),
                                      child: Padding(
                                        padding: const EdgeInsets.all(2),
                                        child: HugeIcon(
                                          icon: RuyiIcons.close,
                                          size: 12,
                                          color: chipColor,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                          ],
                          _HostStatusPill(
                            statusColor: statusColor,
                            label: hostState.isConnecting
                                ? l10n.startingHost
                                : ep == null
                                    ? l10n.disconnected
                                    : (ep.managed ? l10n.localLabel : l10n.remoteLabel),
                            onTap: onOpenHost,
                          ),
                        ],
                      );
                    },
                  ),
                  const SizedBox(width: 6),
                  if (!pluginsOpen)
                    BlocSelector<WorkbenchBloc, WorkbenchState, bool>(
                    selector: (s) => s.inspectorOpen,
                    builder: (context, inspectorOpen) {
                      final bloc = context.read<WorkbenchBloc>();
                      return Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _SessionPanelButton(
                            onSelectTab: onSelectInspectorTab ??
                                (tab) => bloc.add(
                                      WorkbenchInspectorTabSelected(tab),
                                    ),
                          ),
                          const SizedBox(width: 4),
                          _HeaderIconBtn(
                            tooltip: l10n.toggleInspector,
                            icon: RuyiIcons.inspector,
                            active: inspectorOpen,
                            onPressed: onToggleInspector ??
                                () => bloc.add(const WorkbenchInspectorToggled()),
                          ),
                        ],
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

class _SessionPanelButton extends StatelessWidget {
  const _SessionPanelButton({required this.onSelectTab});

  final ValueChanged<InspectorTabKind> onSelectTab;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return MenuAnchor(
      alignmentOffset: const Offset(-240, 6),
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(palette.bgCanvas),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        elevation: const WidgetStatePropertyAll(8),
        shadowColor: WidgetStatePropertyAll(
          context.tokens.overlayColor.withValues(alpha: 0.16),
        ),
        padding: const WidgetStatePropertyAll(EdgeInsets.zero),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: RuyiRadius.radiusLg,
            side: BorderSide(color: palette.borderHairline),
          ),
        ),
      ),
      menuChildren: [
        Container(
          width: 268,
          constraints: const BoxConstraints(maxHeight: 520),
          decoration: BoxDecoration(
            color: palette.bgCanvas,
            borderRadius: RuyiRadius.radiusLg,
          ),
          clipBehavior: Clip.antiAlias,
          child: SingleChildScrollView(
            primary: false,
            child: _PopoverWrapper(
              onSelectTab: onSelectTab,
            ),
          ),
        ),
      ],
      builder: (context, controller, child) {
        return _HeaderIconBtn(
          key: const ValueKey('show_session_panel_btn'),
          tooltip: tr(context, en: 'Show session panel', zh: '显示会话面板'),
          icon: RuyiIcons.codeFile,
          active: controller.isOpen,
          onPressed: () {
            if (controller.isOpen) {
              controller.close();
            } else {
              controller.open();
            }
          },
        );
      },
    );
  }
}

class _PopoverWrapper extends StatelessWidget {
  const _PopoverWrapper({required this.onSelectTab});

  final ValueChanged<InspectorTabKind> onSelectTab;

  @override
  Widget build(BuildContext context) {
    return SessionOverviewContent(
      compact: true,
      showHeader: true,
      onSelectTab: (tab) {
        MenuController.maybeOf(context)?.close();
        onSelectTab(tab);
      },
    );
  }
}

class _HostStatusPill extends StatefulWidget {
  const _HostStatusPill({
    required this.statusColor,
    required this.label,
    required this.onTap,
  });

  final Color statusColor;
  final String label;
  final VoidCallback onTap;

  @override
  State<_HostStatusPill> createState() => _HostStatusPillState();
}

class _HostStatusPillState extends State<_HostStatusPill> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: RuyiMotion.effective(context, RuyiMotion.instant),
          curve: RuyiMotion.curve,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: _hovered ? palette.bgHover : palette.bgSidebar,
            border: Border.all(
              color: _hovered ? palette.borderStrong : palette.borderHairline,
            ),
            borderRadius: RuyiRadius.radiusPill,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: widget.statusColor,
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: widget.statusColor.withValues(alpha: 0.35),
                      blurRadius: 4,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 190),
                child: Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: RuyiTextStyles.caption.copyWith(
                    color: _hovered ? palette.textPrimary : palette.textSecondary,
                    fontWeight: FontWeight.w500,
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
