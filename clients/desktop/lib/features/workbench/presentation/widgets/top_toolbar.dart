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
  });

  final bool sidebarOpen;
  final bool canGoBack;
  final bool canGoForward;
  final VoidCallback onToggleSidebar;
  final VoidCallback onGoBack;
  final VoidCallback onGoForward;
  final VoidCallback onOpenAuth;
  final VoidCallback onOpenHost;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 44,
      decoration: const BoxDecoration(
        color: RuyiColors.bgCanvas,
        border: Border(bottom: BorderSide(color: RuyiColors.borderHairline)),
      ),
      child: Row(
        children: [
          Container(
            width: sidebarOpen ? 288 : 176,
            height: double.infinity,
            padding: const EdgeInsets.only(left: 74, right: 8),
            decoration: BoxDecoration(
              color: sidebarOpen ? RuyiColors.bgSidebar : RuyiColors.bgRail,
              border: const Border(
                right: BorderSide(color: RuyiColors.borderHairline),
              ),
            ),
            child: Row(
              children: [
                _HeaderIconBtn(
                  tooltip: sidebarOpen ? 'Hide Sidebar' : 'Show Sidebar',
                  icon: Icons.view_sidebar_outlined,
                  onPressed: onToggleSidebar,
                ),
                const Spacer(),
                _HeaderIconBtn(
                  tooltip: 'Previous Session',
                  icon: Icons.arrow_back,
                  onPressed: canGoBack ? onGoBack : null,
                ),
                _HeaderIconBtn(
                  tooltip: 'Next Session',
                  icon: Icons.arrow_forward,
                  onPressed: canGoForward ? onGoForward : null,
                ),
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
                          prev.turnRunning != next.turnRunning,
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
                            const Icon(
                              Icons.folder_outlined,
                              size: 15,
                              color: RuyiColors.textSecondary,
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                activeSession == null
                                    ? 'ruyi'
                                    : '$wsName · ${activeSession.sessionId}',
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: RuyiColors.textPrimary,
                                ),
                              ),
                            ),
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
                                tooltip: 'Session actions',
                                icon: const Icon(
                                  Icons.more_horiz,
                                  size: 17,
                                  color: RuyiColors.textSecondary,
                                ),
                                padding: EdgeInsets.zero,
                                onSelected: (act) async {
                                  final wb = context.read<WorkbenchBloc>();
                                  switch (act) {
                                    case 'resume':
                                      wb.add(const WorkbenchResumeRequested());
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
                                  }
                                },
                                itemBuilder: (_) => [
                                  const PopupMenuItem(value: 'resume', child: Text('Resume')),
                                  const PopupMenuItem(value: 'fork', child: Text('Fork Session')),
                                  PopupMenuItem(
                                    value: 'archive',
                                    child: Text(isArchived ? 'Unarchive' : 'Archive'),
                                  ),
                                  const PopupMenuItem(value: 'export', child: Text('Export JSONL…')),
                                  const PopupMenuItem(value: 'reveal', child: Text('Reveal in Finder')),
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
                          ? RuyiColors.success
                          : hostState.isConnecting
                              ? RuyiColors.warning
                              : RuyiColors.error;
                      return InkWell(
                        onTap: onOpenHost,
                        borderRadius: BorderRadius.circular(6),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: RuyiColors.bgSidebar,
                            border: Border.all(color: RuyiColors.borderHairline),
                            borderRadius: BorderRadius.circular(6),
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
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                hostState.isConnecting
                                    ? 'Starting…'
                                    : ep == null
                                        ? 'Disconnected'
                                        : '${ep.managed ? "Local" : "Remote"} · ${ep.baseUrl.replaceFirst("http://", "")}',
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: RuyiColors.textSecondary,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                  const SizedBox(width: 6),
                  _HeaderIconBtn(
                    tooltip: 'Provider API Keys',
                    icon: Icons.key_outlined,
                    onPressed: onOpenAuth,
                  ),
                  BlocSelector<WorkbenchBloc, WorkbenchState, bool>(
                    selector: (s) => s.inspectorOpen,
                    builder: (context, open) {
                      return _HeaderIconBtn(
                        tooltip: 'Toggle Inspector',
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
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: active ? RuyiColors.bgSubtle : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Icon(
            icon,
            size: 16,
            color: onPressed == null
                ? RuyiColors.textMuted
                : active
                    ? RuyiColors.textPrimary
                    : RuyiColors.textSecondary,
          ),
        ),
      ),
    );
  }
}
