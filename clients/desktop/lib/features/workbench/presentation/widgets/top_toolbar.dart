import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../../core/platform/macos_bridge.dart';
import '../../../../core/theme/ruyi_theme.dart';
import '../../../host_connection/presentation/bloc/host_bloc.dart';
import '../../../host_connection/presentation/bloc/host_state.dart';
import '../../domain/entities/workbench_entities.dart';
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
    this.sidebarWidth = 288,
  });

  final bool sidebarOpen;
  final double sidebarWidth;
  final bool canGoBack;
  final bool canGoForward;
  final VoidCallback onToggleSidebar;
  final VoidCallback onGoBack;
  final VoidCallback onGoForward;
  final VoidCallback onOpenAuth;
  final VoidCallback onOpenHost;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = context.l10n;
    return Container(
      height: 44,
      decoration: BoxDecoration(
        color: palette.bgCanvas,
        border: Border(bottom: BorderSide(color: palette.borderHairline)),
      ),
      child: Row(
        children: [
          Container(
            width: sidebarOpen ? sidebarWidth : 124,
            height: double.infinity,
            padding: const EdgeInsets.only(left: 74, right: 8),
            decoration: BoxDecoration(
              color: sidebarOpen ? palette.bgSidebar : palette.bgRail,
              border: Border(
                right: BorderSide(color: palette.borderHairline),
              ),
            ),
            child: Row(
              children: [
                _HeaderIconBtn(
                  tooltip: sidebarOpen ? l10n.hideSidebar : l10n.showSidebar,
                  icon: Icons.view_sidebar_outlined,
                  onPressed: onToggleSidebar,
                ),
                const Spacer(),
                if (canGoBack || canGoForward) ...[
                  _HeaderIconBtn(
                    tooltip: l10n.previousSession,
                    icon: Icons.arrow_back,
                    onPressed: canGoBack ? onGoBack : null,
                  ),
                  _HeaderIconBtn(
                    tooltip: l10n.nextSession,
                    icon: Icons.arrow_forward,
                    onPressed: canGoForward ? onGoForward : null,
                  ),
                ],
              ],
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(
                children: [
                  Expanded(
                    child: BlocBuilder<WorkbenchBloc, WorkbenchState>(
                      buildWhen: (prev, next) =>
                          prev.activeSessionId != next.activeSessionId ||
                          prev.sessions != next.sessions ||
                          prev.turnRunning != next.turnRunning ||
                          prev.gitStatus != next.gitStatus,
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
                            Icon(
                              Icons.folder_outlined,
                              size: 15,
                              color: palette.textSecondary,
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: activeSession == null
                                  ? Text(
                                      wsName.isNotEmpty ? wsName : l10n.appTitle,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 13,
                                        letterSpacing: -0.1,
                                        fontWeight: FontWeight.w600,
                                        color: palette.textPrimary,
                                      ),
                                    )
                                  : Text.rich(
                                      TextSpan(
                                        children: [
                                          TextSpan(
                                            text: wsName,
                                            style: TextStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w500,
                                              color: palette.textSecondary,
                                            ),
                                          ),
                                          TextSpan(
                                            text: '  /  ',
                                            style: TextStyle(
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w400,
                                              color: palette.borderStrong,
                                            ),
                                          ),
                                          TextSpan(
                                            text: activeSession.title.isNotEmpty
                                                ? activeSession.title
                                                : activeSession.sessionId,
                                            style: TextStyle(
                                              fontSize: 13,
                                              letterSpacing: -0.1,
                                              fontWeight: FontWeight.w600,
                                              color: palette.textPrimary,
                                            ),
                                          ),
                                        ],
                                      ),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                            ),
                            if (wbState.gitStatus != null &&
                                wbState.gitStatus!.isRepo &&
                                wbState.gitStatus!.branch.isNotEmpty) ...[
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: wbState.gitStatus!.dirty
                                      ? palette.warningBg
                                      : palette.bgSubtle,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(
                                    color: wbState.gitStatus!.dirty
                                        ? palette.warningBorder.withValues(alpha: 0.7)
                                        : palette.borderHairline,
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.call_split,
                                      size: 11.5,
                                      color: wbState.gitStatus!.dirty
                                          ? palette.warning
                                          : palette.textMuted,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      wbState.gitStatus!.branch,
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontFamily: 'Menlo',
                                        color: wbState.gitStatus!.dirty
                                            ? palette.warning
                                            : palette.textSecondary,
                                      ),
                                    ),
                                    if (wbState.gitStatus!.dirty) ...[
                                      const SizedBox(width: 4),
                                      Container(
                                        width: 5,
                                        height: 5,
                                        decoration: BoxDecoration(
                                          color: palette.warning,
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                      const SizedBox(width: 3),
                                      Text(
                                        '${wbState.gitStatus!.changedCount}',
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          fontFamily: 'Menlo',
                                          fontWeight: FontWeight.w600,
                                          fontFeatures: const [FontFeature.tabularFigures()],
                                          color: palette.warning,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ],
                            if (activeSession != null && activeSession.mode != 'real') ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: palette.warningBg,
                                  borderRadius: BorderRadius.circular(5),
                                  border: Border.all(
                                    color: palette.warningBorder.withValues(alpha: 0.8),
                                  ),
                                ),
                                child: Text(
                                  activeSession.mode.toUpperCase(),
                                  style: TextStyle(
                                    fontSize: 10,
                                    letterSpacing: 0.35,
                                    fontWeight: FontWeight.w700,
                                    color: palette.warning,
                                  ),
                                ),
                              ),
                            ],
                            if (wbState.turnRunning) ...[
                              const SizedBox(width: 8),
                              const SizedBox(
                                width: 12,
                                height: 12,
                                child: CircularProgressIndicator(strokeWidth: 1.8),
                              ),
                            ],
                            if (activeSession != null)
                              PopupMenuButton<String>(
                                tooltip: l10n.sessionActions,
                                icon: Icon(
                                  Icons.more_horiz,
                                  size: 17,
                                  color: palette.textSecondary,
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
                                      final ctrl = TextEditingController(
                                        text: activeSession!.title.isNotEmpty
                                            ? activeSession.title
                                            : activeSession.sessionId,
                                      );
                                      final title = await showDialog<String>(
                                        context: context,
                                        builder: (ctx) => AlertDialog(
                                          title: Text(l10n.rename),
                                          content: SizedBox(
                                            width: 360,
                                            child: TextField(
                                              controller: ctrl,
                                              autofocus: true,
                                              onSubmitted: (v) =>
                                                  Navigator.of(ctx).pop(v.trim()),
                                              decoration: InputDecoration(isDense: true),
                                            ),
                                          ),
                                          actions: [
                                            TextButton(
                                              onPressed: () => Navigator.of(ctx).pop(),
                                              child: Text(l10n.cancel),
                                            ),
                                            FilledButton(
                                              onPressed: () =>
                                                  Navigator.of(ctx).pop(ctrl.text.trim()),
                                              child: Text(l10n.save),
                                            ),
                                          ],
                                        ),
                                      );
                                      ctrl.dispose();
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
                      final ep = hostState.endpoint;
                      final statusColor = hostState.isConnected
                          ? palette.success
                          : hostState.isConnecting
                              ? palette.warning
                              : palette.error;
                      return InkWell(
                        onTap: onOpenHost,
                        borderRadius: BorderRadius.circular(999),
                        hoverColor: palette.bgHover,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                          decoration: BoxDecoration(
                            color: palette.bgSidebar,
                            border: Border.all(color: palette.borderHairline),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 7,
                                height: 7,
                                decoration: BoxDecoration(
                                  color: statusColor,
                                  shape: BoxShape.circle,
                                  boxShadow: [
                                    BoxShadow(
                                      color: statusColor.withValues(alpha: 0.35),
                                      blurRadius: 4,
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 6),
                              ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 190),
                                child: Text(
                                  hostState.isConnecting
                                      ? l10n.startingHost
                                      : ep == null
                                          ? l10n.disconnected
                                          : (ep.managed ? l10n.localLabel : l10n.remoteLabel),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: palette.textSecondary,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                  const SizedBox(width: 6),
                  BlocSelector<WorkbenchBloc, WorkbenchState, bool>(
                    selector: (s) => s.inspectorOpen,
                    builder: (context, open) {
                      return _HeaderIconBtn(
                        tooltip: l10n.toggleInspector,
                        icon: open ? Icons.view_sidebar : Icons.view_sidebar_outlined,
                        active: open,
                        onPressed: () => context
                            .read<WorkbenchBloc>()
                            .add(const WorkbenchInspectorToggled()),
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
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.active = false,
  });

  final String tooltip;
  final IconData icon;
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
          borderRadius: BorderRadius.circular(6),
          hoverColor: palette.bgHover,
          child: AnimatedContainer(
            duration: RuyiMotion.effective(context, RuyiMotion.instant),
            curve: RuyiMotion.curve,
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: active ? palette.bgSubtle : Colors.transparent,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Icon(
              icon,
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
    );
  }
}
