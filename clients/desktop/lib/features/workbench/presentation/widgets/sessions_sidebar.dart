import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/platform/macos_bridge.dart';
import '../../../host_connection/presentation/bloc/host_bloc.dart';
import '../bloc/workbench_bloc.dart';
import '../bloc/workbench_event.dart';
import '../bloc/workbench_state.dart';

class SessionsSidebar extends StatelessWidget {
  const SessionsSidebar({super.key});

  Future<void> _confirmDelete(BuildContext context, String sessionId) async {
    final wbBloc = context.read<WorkbenchBloc>();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Session?'),
        content: Text('Delete $sessionId and its SQLite event log permanently?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      wbBloc.add(WorkbenchDeleteSessionRequested(sessionId));
    }
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<WorkbenchBloc, WorkbenchState>(
      buildWhen: (p, n) =>
          p.connected != n.connected ||
          p.sessions != n.sessions ||
          p.activeSessionId != n.activeSessionId ||
          p.turnRunning != n.turnRunning ||
          p.showArchived != n.showArchived,
      builder: (context, state) {
        final workspaceRoot = context.select((HostBloc b) => b.state.workspaceRoot);
        final visibleSessions = state.showArchived
            ? state.sessions
            : state.sessions.where((s) => s.archivedAt == null).toList(growable: false);

        return SizedBox(
          width: 250,
          child: Material(
            color: const Color(0xFF12161D),
            child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(10),
                child: Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: state.connected
                            ? () => context.read<WorkbenchBloc>().add(
                                  WorkbenchCreateSessionRequested(
                                    workspaceRoot: workspaceRoot,
                                  ),
                                )
                            : null,
                        icon: const Icon(Icons.add, size: 16),
                        label: const Text('New Session'),
                      ),
                    ),
                    const SizedBox(width: 6),
                    PopupMenuButton<String>(
                      tooltip: 'Session options',
                      icon: const Icon(Icons.more_horiz, size: 18),
                      onSelected: (action) {
                        if (action == 'toggle_archived') {
                          context
                              .read<WorkbenchBloc>()
                              .add(const WorkbenchArchivedFilterToggled());
                        } else {
                          context.read<WorkbenchBloc>().add(
                                WorkbenchCreateSessionRequested(
                                  workspaceRoot: workspaceRoot,
                                  mode: action,
                                ),
                              );
                        }
                      },
                      itemBuilder: (_) => [
                        const PopupMenuItem(value: 'real', child: Text('New Real Session')),
                        const PopupMenuItem(value: 'dry-run', child: Text('New Dry-Run Session')),
                        const PopupMenuDivider(),
                        PopupMenuItem(
                          value: 'toggle_archived',
                          child: Text(
                            state.showArchived ? 'Hide Archived' : 'Show Archived',
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: ListView.builder(
                  itemCount: visibleSessions.length,
                  itemBuilder: (context, index) {
                    final s = visibleSessions[index];
                    final active = s.sessionId == state.activeSessionId;
                    final isArchived = s.archivedAt != null;
                    return ListTile(
                      key: ValueKey(s.sessionId),
                      dense: true,
                      selected: active,
                      selectedTileColor: const Color(0xFF1D2636),
                      leading: active && state.turnRunning
                          ? const SizedBox(
                              width: 12,
                              height: 12,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Icon(
                              isArchived ? Icons.archive_outlined : Icons.chat_bubble_outline,
                              size: 14,
                              color: const Color(0xFF8B95A7),
                            ),
                      title: Text(
                        s.sessionId,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, fontFamily: 'Menlo'),
                      ),
                      subtitle: Text(
                        s.workspaceRoots.isNotEmpty ? s.workspaceRoots.first : '-',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11, color: Color(0xFF8B95A7)),
                      ),
                      trailing: PopupMenuButton<String>(
                        iconSize: 15,
                        padding: EdgeInsets.zero,
                        onSelected: (act) async {
                          if (act == 'archive') {
                            context.read<WorkbenchBloc>().add(
                                  WorkbenchArchiveSessionRequested(
                                    s.sessionId,
                                    archived: !isArchived,
                                  ),
                                );
                          } else if (act == 'export') {
                            final wb = context.read<WorkbenchBloc>();
                            final outPath = await MacosBridge.saveFile(
                              suggestedName: '${s.sessionId}.jsonl',
                            );
                            if (outPath != null && outPath.isNotEmpty) {
                              wb.add(
                                WorkbenchExportSessionRequested(
                                  sessionId: s.sessionId,
                                  outputPath: outPath,
                                ),
                              );
                            }
                          } else if (act == 'delete') {
                            _confirmDelete(context, s.sessionId);
                          }
                        },
                        itemBuilder: (_) => [
                          PopupMenuItem(
                            value: 'archive',
                            child: Text(isArchived ? 'Unarchive' : 'Archive'),
                          ),
                          const PopupMenuItem(value: 'export', child: Text('Export JSONL…')),
                          const PopupMenuItem(value: 'delete', child: Text('Delete')),
                        ],
                      ),
                      onTap: () => context
                          .read<WorkbenchBloc>()
                          .add(WorkbenchSelectSessionRequested(s.sessionId)),
                    );
                  },
                ),
              ),
              if (state.activeSessionId != null) ...[
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      TextButton(
                        onPressed: () => context
                            .read<WorkbenchBloc>()
                            .add(const WorkbenchResumeRequested()),
                        child: const Text('Resume', style: TextStyle(fontSize: 12)),
                      ),
                      TextButton(
                        onPressed: () => context
                            .read<WorkbenchBloc>()
                            .add(const WorkbenchForkRequested()),
                        child: const Text('Fork', style: TextStyle(fontSize: 12)),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        );
      },
    );
  }
}
