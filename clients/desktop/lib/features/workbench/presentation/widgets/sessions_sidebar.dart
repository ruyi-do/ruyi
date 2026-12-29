import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../../core/platform/macos_bridge.dart';
import '../../../../core/theme/ruyi_theme.dart';
import '../../../host_connection/presentation/bloc/host_bloc.dart';
import '../../../host_connection/presentation/bloc/host_event.dart';
import '../../domain/entities/workbench_entities.dart';
import '../bloc/workbench_bloc.dart';
import '../bloc/workbench_event.dart';
import '../bloc/workbench_state.dart';

class SessionsSidebar extends StatefulWidget {
  const SessionsSidebar({super.key});

  @override
  State<SessionsSidebar> createState() => _SessionsSidebarState();
}

class _SessionsSidebarState extends State<SessionsSidebar> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _query = '';
  bool _searching = false;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _confirmDelete(BuildContext context, String sessionId) async {
    final wbBloc = context.read<WorkbenchBloc>();
    final l10n = context.l10n;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.deleteSessionTitle),
        content: Text(l10n.deleteSessionBody(sessionId)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l10n.deleteAction),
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
    final palette = context.palette;
    final l10n = context.l10n;
    return BlocBuilder<WorkbenchBloc, WorkbenchState>(
      buildWhen: (pState, nState) =>
          pState.connected != nState.connected ||
          pState.sessions != nState.sessions ||
          pState.activeSessionId != nState.activeSessionId ||
          pState.turnRunning != nState.turnRunning ||
          pState.showArchived != nState.showArchived,
      builder: (context, state) {
        final workspaceRoot = context.select((HostBloc b) => b.state.workspaceRoot);
        final query = _query.trim().toLowerCase();
        final visibleSessions = state.sessions.where((s) {
          if (!state.showArchived && s.archivedAt != null) return false;
          if (query.isEmpty) return true;
          final ws = s.workspaceRoots.isNotEmpty ? s.workspaceRoots.first : '';
          return s.sessionId.toLowerCase().contains(query) ||
              s.title.toLowerCase().contains(query) ||
              ws.toLowerCase().contains(query);
        }).toList(growable: false);

        // Group sessions by workspace root while preserving order and always showing current workspace.
        final grouped = <String, List<SessionEntity>>{};
        if (workspaceRoot.isNotEmpty && query.isEmpty) {
          grouped[workspaceRoot] = <SessionEntity>[];
        }
        for (final s in visibleSessions) {
          final root = s.workspaceRoots.isNotEmpty ? s.workspaceRoots.first : workspaceRoot;
          grouped.putIfAbsent(root, () => <SessionEntity>[]).add(s);
        }

        return SizedBox(
          width: 240,
          child: Material(
            color: palette.bgSidebar,
            child: Container(
              decoration: BoxDecoration(
                border: Border(right: BorderSide(color: palette.borderHairline)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
                    child: Column(
                      children: [
                        _SidebarActionRow(
                          icon: Icons.add,
                          label: l10n.newSession,
                          enabled: state.connected,
                          onTap: () => context.read<WorkbenchBloc>().add(
                                WorkbenchCreateSessionRequested(workspaceRoot: workspaceRoot),
                              ),
                          trailing: PopupMenuButton<String>(
                            enabled: state.connected,
                            tooltip: l10n.newSession,
                            icon: Icon(
                              Icons.more_horiz,
                              size: 15,
                              color: state.connected ? palette.textSecondary : palette.textMuted,
                            ),
                            padding: EdgeInsets.zero,
                            onSelected: (mode) => context.read<WorkbenchBloc>().add(
                                  WorkbenchCreateSessionRequested(
                                    workspaceRoot: workspaceRoot,
                                    mode: mode,
                                  ),
                                ),
                            itemBuilder: (_) => [
                              PopupMenuItem(value: 'real', child: Text(l10n.newRealSession)),
                              PopupMenuItem(value: 'dry-run', child: Text(l10n.newDryRunSession)),
                            ],
                          ),
                        ),
                        _SidebarActionRow(
                          icon: Icons.create_new_folder_outlined,
                          label: l10n.openWorkspace,
                          onTap: () async {
                            final picked = await MacosBridge.pickDirectory(
                              initialPath: workspaceRoot,
                            );
                            if (picked != null && picked.isNotEmpty && context.mounted) {
                              context.read<HostBloc>().add(HostWorkspacePicked(picked));
                            }
                          },
                        ),
                        _SidebarActionRow(
                          icon: Icons.search,
                          label: _searching ? l10n.hideSearch : l10n.search,
                          onTap: () => setState(() {
                            _searching = !_searching;
                            if (!_searching) {
                              _searchCtrl.clear();
                              _query = '';
                            }
                          }),
                        ),
                      ],
                    ),
                  ),
                  if (_searching)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(10, 2, 10, 6),
                      child: TextField(
                        controller: _searchCtrl,
                        autofocus: true,
                        onChanged: (v) => setState(() => _query = v),
                        style: TextStyle(fontSize: 12, color: palette.textPrimary),
                        decoration: InputDecoration(
                          hintText: l10n.filterSessionsHint,
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 7,
                          ),
                          suffixIcon: _query.isNotEmpty
                              ? IconButton(
                                  icon: const Icon(Icons.close, size: 14),
                                  onPressed: () {
                                    _searchCtrl.clear();
                                    setState(() => _query = '');
                                  },
                                )
                              : null,
                        ),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 8, 4),
                    child: Row(
                      children: [
                        Text(
                          l10n.workspaces,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: palette.textMuted,
                          ),
                        ),
                        const Spacer(),
                        InkWell(
                          onTap: () => context
                              .read<WorkbenchBloc>()
                              .add(const WorkbenchArchivedFilterToggled()),
                          borderRadius: BorderRadius.circular(6),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: state.showArchived
                                  ? palette.bgSubtle
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              state.showArchived ? l10n.archivedOn : l10n.archived,
                              style: TextStyle(
                                fontSize: 10,
                                color: state.showArchived
                                    ? palette.textPrimary
                                    : palette.textMuted,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(8, 2, 8, 8),
                      children: [
                        for (final entry in grouped.entries)
                          _WorkspaceGroup(
                            workspacePath: entry.key,
                            sessions: entry.value,
                            activeSessionId: state.activeSessionId,
                            turnRunning: state.turnRunning,
                            connected: state.connected,
                            onCreateInWorkspace: () => context.read<WorkbenchBloc>().add(
                                  WorkbenchCreateSessionRequested(workspaceRoot: entry.key),
                                ),
                            onSelectSession: (sid) => context
                                .read<WorkbenchBloc>()
                                .add(WorkbenchSelectSessionRequested(sid)),
                            onArchiveSession: (sid, archived) => context
                                .read<WorkbenchBloc>()
                                .add(WorkbenchArchiveSessionRequested(sid, archived: archived)),
                            onExportSession: (sid) async {
                              final wb = context.read<WorkbenchBloc>();
                              final outPath = await MacosBridge.saveFile(
                                suggestedName: '$sid.jsonl',
                              );
                              if (outPath != null && outPath.isNotEmpty) {
                                wb.add(
                                  WorkbenchExportSessionRequested(
                                    sessionId: sid,
                                    outputPath: outPath,
                                  ),
                                );
                              }
                            },
                            onDeleteSession: (sid) => _confirmDelete(context, sid),
                          ),
                      ],
                    ),
                  ),
                  if (state.activeSessionId != null) ...[
                    const Divider(height: 1),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      child: Row(
                        children: [
                          Expanded(
                            child: TextButton(
                              onPressed: () => context
                                  .read<WorkbenchBloc>()
                                  .add(const WorkbenchResumeRequested()),
                              child: Text(l10n.resume, style: const TextStyle(fontSize: 12)),
                            ),
                          ),
                          const SizedBox(width: 4),
                          Expanded(
                            child: TextButton(
                              onPressed: () => context
                                  .read<WorkbenchBloc>()
                                  .add(const WorkbenchForkRequested()),
                              child: Text(l10n.fork, style: const TextStyle(fontSize: 12)),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _SidebarActionRow extends StatelessWidget {
  const _SidebarActionRow({
    required this.icon,
    required this.label,
    required this.onTap,
    this.enabled = true,
    this.trailing,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool enabled;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return InkWell(
      onTap: enabled ? onTap : null,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          children: [
            Icon(
              icon,
              size: 16,
              color: enabled ? palette.textPrimary : palette.textMuted,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: enabled ? palette.textPrimary : palette.textMuted,
                ),
              ),
            ),
            ?trailing,
          ],
        ),
      ),
    );
  }
}

class _WorkspaceGroup extends StatelessWidget {
  const _WorkspaceGroup({
    required this.workspacePath,
    required this.sessions,
    required this.activeSessionId,
    required this.turnRunning,
    required this.connected,
    required this.onCreateInWorkspace,
    required this.onSelectSession,
    required this.onArchiveSession,
    required this.onExportSession,
    required this.onDeleteSession,
  });

  final String workspacePath;
  final List<SessionEntity> sessions;
  final String? activeSessionId;
  final bool turnRunning;
  final bool connected;
  final VoidCallback onCreateInWorkspace;
  final ValueChanged<String> onSelectSession;
  final void Function(String sessionId, bool archived) onArchiveSession;
  final ValueChanged<String> onExportSession;
  final ValueChanged<String> onDeleteSession;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = context.l10n;
    final folderName = p.basename(workspacePath).isEmpty
        ? workspacePath
        : p.basename(workspacePath);

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Tooltip(
            message: workspacePath,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Row(
                children: [
                  Icon(
                    Icons.folder_outlined,
                    size: 14,
                    color: palette.textSecondary,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      folderName,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: palette.textSecondary,
                      ),
                    ),
                  ),
                  if (connected)
                    InkWell(
                      onTap: onCreateInWorkspace,
                      borderRadius: BorderRadius.circular(4),
                      child: Padding(
                        padding: const EdgeInsets.all(2),
                        child: Icon(
                          Icons.add,
                          size: 14,
                          color: palette.textMuted,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (sessions.isEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 24, top: 2, bottom: 4),
              child: Text(
                l10n.noSessionsYet,
                style: TextStyle(fontSize: 11, color: palette.textMuted),
              ),
            )
          else
            for (final s in sessions)
              _SessionRow(
                key: ValueKey(s.sessionId),
                session: s,
                active: s.sessionId == activeSessionId,
                running: s.sessionId == activeSessionId && turnRunning,
                onTap: () => onSelectSession(s.sessionId),
                onArchive: () => onArchiveSession(s.sessionId, s.archivedAt == null),
                onExport: () => onExportSession(s.sessionId),
                onDelete: () => onDeleteSession(s.sessionId),
              ),
        ],
      ),
    );
  }
}

class _SessionRow extends StatelessWidget {
  const _SessionRow({
    super.key,
    required this.session,
    required this.active,
    required this.running,
    required this.onTap,
    required this.onArchive,
    required this.onExport,
    required this.onDelete,
  });

  final SessionEntity session;
  final bool active;
  final bool running;
  final VoidCallback onTap;
  final VoidCallback onArchive;
  final VoidCallback onExport;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = context.l10n;
    final isArchived = session.archivedAt != null;
    return Padding(
      padding: const EdgeInsets.only(left: 8, bottom: 2),
      child: Material(
        color: active ? palette.bgSubtle : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          hoverColor: palette.bgHover,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Row(
              children: [
                if (running)
                  const Padding(
                    padding: EdgeInsets.only(right: 6),
                    child: SizedBox(
                      width: 11,
                      height: 11,
                      child: CircularProgressIndicator(strokeWidth: 1.8),
                    ),
                  )
                else if (isArchived)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: Icon(
                      Icons.archive_outlined,
                      size: 13,
                      color: palette.textMuted,
                    ),
                  ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        session.title.isNotEmpty ? session.title : session.sessionId,
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                          color: isArchived
                              ? palette.textMuted
                              : palette.textPrimary,
                        ),
                      ),
                      if (session.title.isNotEmpty || session.mode != 'real')
                        Padding(
                          padding: const EdgeInsets.only(top: 1),
                          child: Row(
                            children: [
                              Flexible(
                                child: Text(
                                  session.sessionId,
                                  overflow: TextOverflow.ellipsis,
                                  maxLines: 1,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontFamily: 'Menlo',
                                    color: palette.textMuted,
                                  ),
                                ),
                              ),
                              if (session.mode != 'real') ...[
                                const SizedBox(width: 4),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 0.5),
                                  decoration: BoxDecoration(
                                    color: palette.warningBg,
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(color: palette.warningBorder),
                                  ),
                                  child: Text(
                                    session.mode.toUpperCase(),
                                    style: TextStyle(
                                      fontSize: 8.5,
                                      fontWeight: FontWeight.w600,
                                      color: palette.warning,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                PopupMenuButton<String>(
                  tooltip: l10n.sessionActions,
                  icon: Icon(
                    Icons.more_horiz,
                    size: 14,
                    color: palette.textMuted,
                  ),
                  iconSize: 14,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 20, minHeight: 20),
                  onSelected: (act) {
                    switch (act) {
                      case 'archive':
                        onArchive();
                      case 'export':
                        onExport();
                      case 'delete':
                        onDelete();
                    }
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: 'archive',
                      child: Text(isArchived ? l10n.unarchive : l10n.archive),
                    ),
                    PopupMenuItem(value: 'export', child: Text(l10n.exportJsonl)),
                    PopupMenuItem(value: 'delete', child: Text(l10n.deleteAction)),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
