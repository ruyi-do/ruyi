import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/platform/macos_bridge.dart';
import '../../../../core/theme/ruyi_theme.dart';
import '../../../../core/utils/app_strings.dart';
import '../../../../core/utils/ui_feedback.dart';
import '../../../../core/widgets/ruyi_dialog_controls.dart';
import '../../../host_connection/presentation/bloc/host_bloc.dart';
import '../../../host_connection/presentation/bloc/host_event.dart';
import '../../domain/entities/workbench_entities.dart';
import 'worktree_branch_badge.dart';
import '../bloc/workbench_bloc.dart';
import '../bloc/workbench_event.dart';
import '../bloc/workbench_state.dart';

part 'sessions_sidebar_widgets.dart';

enum _SessionListFilter { all, running, unread }

class SessionsSidebar extends StatefulWidget {
  const SessionsSidebar({
    super.key,
    this.width = 240,
    this.onNewSession,
    this.onNewWorktreeSession,
  });

  final double width;
  final VoidCallback? onNewSession;
  final VoidCallback? onNewWorktreeSession;

  @override
  State<SessionsSidebar> createState() => _SessionsSidebarState();
}

class _SessionsSidebarState extends State<SessionsSidebar> {
  static const String _collapsedRootsPrefKey =
      'ruyi.workbench.collapsed_workspace_roots';

  final TextEditingController _searchCtrl = TextEditingController();
  final Set<String> _collapsedRoots = <String>{};
  String _query = '';
  bool _searching = false;
  _SessionListFilter _filter = _SessionListFilter.all;

  @override
  void initState() {
    super.initState();
    unawaited(_loadCollapsedRoots());
  }

  Future<void> _loadCollapsedRoots() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getStringList(_collapsedRootsPrefKey) ?? const <String>[];
      if (!mounted || stored.isEmpty) return;
      setState(() => _collapsedRoots.addAll(stored));
    } catch (_) {
      // Best-effort persistence; collapse state still works in memory.
    }
  }

  Future<void> _persistCollapsedRoots() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(
        _collapsedRootsPrefKey,
        _collapsedRoots.toList(growable: false)..sort(),
      );
    } catch (_) {
      // Best-effort persistence; ignore storage failures.
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _closeSearch() {
    setState(() {
      _searching = false;
      _searchCtrl.clear();
      _query = '';
    });
  }

  void _toggleCollapse(String root) {
    setState(() {
      if (_collapsedRoots.contains(root)) {
        _collapsedRoots.remove(root);
      } else {
        _collapsedRoots.add(root);
      }
    });
    unawaited(_persistCollapsedRoots());
  }

  Future<void> _copySessionId(BuildContext context, String sessionId) async {
    final l10n = context.l10n;
    await Clipboard.setData(ClipboardData(text: sessionId));
    if (!context.mounted) return;
    RuyiToast.show(context, l10n.sessionIdCopied, kind: RuyiToastKind.success);
  }

  Future<void> _confirmDelete(BuildContext context, String sessionId) async {
    final wbBloc = context.read<WorkbenchBloc>();
    final l10n = context.l10n;
    final hasWorktree = wbBloc.state.worktrees[sessionId]?.exists ?? false;
    var cleanupWorktree = hasWorktree;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(l10n.deleteSessionTitle),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l10n.deleteSessionBody(sessionId)),
              if (hasWorktree) ...[
                const SizedBox(height: 8),
                CheckboxListTile(
                  value: cleanupWorktree,
                  onChanged: (v) => setDialogState(() => cleanupWorktree = v ?? false),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(
                    tr(context, en: 'Also remove worktree', zh: '同时移除 worktree'),
                    style: RuyiTextStyles.body,
                  ),
                  subtitle: Text(
                    tr(context, en: 'Refused while it has uncommitted changes', zh: '有未提交更改时会拒绝清理'),
                    style: RuyiTextStyles.caption,
                  ),
                ),
              ],
            ],
          ),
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
      ),
    );
    if (confirmed == true) {
      wbBloc.add(WorkbenchDeleteSessionRequested(
        sessionId,
        cleanupWorktree: cleanupWorktree && hasWorktree,
      ));
    }
  }

  Future<void> _renameSession(BuildContext context, SessionEntity session) async {
    final wbBloc = context.read<WorkbenchBloc>();
    final l10n = context.l10n;
    final title = await showRuyiTextPromptDialog(
      context: context,
      title: l10n.rename,
      initialValue:
          session.title.isNotEmpty ? session.title : session.sessionId,
      hintText: tr(context, en: 'Session title', zh: '会话标题'),
      cancelLabel: l10n.cancel,
      confirmLabel: l10n.save,
    );
    if (title != null && title.isNotEmpty) {
      wbBloc.add(WorkbenchRenameSession(session.sessionId, title));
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
          pState.session.turnRunning != nState.session.turnRunning ||
          pState.showArchived != nState.showArchived ||
          pState.sessionSummaries != nState.sessionSummaries ||
          pState.worktrees != nState.worktrees ||
          pState.pinnedSessionIds != nState.pinnedSessionIds ||
          pState.unreadSessionIds != nState.unreadSessionIds,
      builder: (context, state) {
        final workspaceRoot = context.select((HostBloc b) => b.state.workspaceRoot);
        final query = _query.trim().toLowerCase();
        final archivedCount = state.sessions.where((s) => s.archivedAt != null).length;
        final baseSessions = state.sessions.where((s) {
          if (!state.showArchived && s.archivedAt != null) return false;
          if (query.isEmpty) return true;
          final ws = s.workspaceRoots.isNotEmpty ? s.workspaceRoots.first : '';
          return s.sessionId.toLowerCase().contains(query) ||
              s.title.toLowerCase().contains(query) ||
              ws.toLowerCase().contains(query);
        }).toList(growable: false);
        final allCount = baseSessions.length;
        final runningCount = baseSessions.where((s) {
          return (s.sessionId == state.activeSessionId && state.session.turnRunning) ||
              (state.sessionSummaries[s.sessionId]?.turnRunning == true);
        }).length;
        final unreadCount = baseSessions
            .where((s) => state.unreadSessionIds.contains(s.sessionId))
            .length;

        final visibleSessions = baseSessions.where((s) {
          final running = (s.sessionId == state.activeSessionId && state.session.turnRunning) ||
              (state.sessionSummaries[s.sessionId]?.turnRunning == true);
          if (_filter == _SessionListFilter.running && !running) return false;
          if (_filter == _SessionListFilter.unread &&
              !state.unreadSessionIds.contains(s.sessionId)) {
            return false;
          }
          return true;
        }).toList(growable: false);

        // Group sessions by workspace root while preserving active workspace.
        final grouped = <String, List<SessionEntity>>{};
        for (final s in visibleSessions) {
          final root = s.workspaceRoots.isNotEmpty ? s.workspaceRoots.first : workspaceRoot;
          grouped.putIfAbsent(root, () => <SessionEntity>[]).add(s);
        }
        if (workspaceRoot.isNotEmpty && query.isEmpty && grouped.isEmpty) {
          grouped[workspaceRoot] = <SessionEntity>[];
        }
        // Pinned sessions first, then most recently updated.
        for (final list in grouped.values) {
          list.sort((a, b) {
            final ap = state.pinnedSessionIds.contains(a.sessionId);
            final bp = state.pinnedSessionIds.contains(b.sessionId);
            if (ap != bp) return ap ? -1 : 1;
            return b.updatedAt.compareTo(a.updatedAt);
          });
        }

        final archivedLabel = state.showArchived
            ? l10n.archivedOn
            : archivedCount > 0
                ? '${l10n.archived} ($archivedCount)'
                : l10n.archived;

        return SizedBox(
          width: widget.width,
          child: Material(
            color: palette.bgSidebar,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
                    child: Column(
                      children: [
                        _SidebarActionRow(
                          icon: RuyiIcons.add,
                          label: l10n.newSession,
                          enabled: state.connected,
                          primary: true,
                          shortcut: '⌘N',
                          onTap: () {
                            if (widget.onNewSession != null) {
                              widget.onNewSession!();
                            } else {
                              context.read<WorkbenchBloc>().add(
                                    WorkbenchCreateSessionRequested(workspaceRoot: workspaceRoot),
                                  );
                            }
                          },
                          trailing: SizedBox(
                            width: 28,
                            height: 28,
                            child: PopupMenuButton<String>(
                              key: const ValueKey('new_session_menu_button'),
                              enabled: state.connected,
                              tooltip: l10n.newSession,
                              icon: HugeIcon(
                                icon: RuyiIcons.more,
                                size: 14,
                                color: state.connected ? palette.textMuted : palette.textMuted,
                              ),
                              iconSize: 14,
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(
                                minWidth: 28,
                                minHeight: 28,
                              ),
                              onSelected: (mode) {
                                if (mode == 'worktree') {
                                  if (widget.onNewWorktreeSession != null) {
                                    widget.onNewWorktreeSession!();
                                  }
                                  return;
                                }
                                context.read<WorkbenchBloc>().add(
                                      WorkbenchCreateSessionRequested(
                                        workspaceRoot: workspaceRoot,
                                        mode: mode,
                                      ),
                                    );
                              },
                              itemBuilder: (_) => [
                                PopupMenuItem(value: 'real', child: Text(l10n.newRealSession)),
                                PopupMenuItem(value: 'dry-run', child: Text(l10n.newDryRunSession)),
                                PopupMenuItem(
                                  value: 'replay',
                                  child: Text(tr(context, en: 'New replay session', zh: '新建回放会话')),
                                ),
                                PopupMenuItem(
                                  value: 'worktree',
                                  child: Text(tr(context, en: 'New Worktree session…', zh: '新建 Worktree 会话…')),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 2),
                        _SidebarActionRow(
                          icon: RuyiIcons.folderAdd,
                          label: l10n.openWorkspace,
                          shortcut: '⌘O',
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
                          icon: RuyiIcons.search,
                          label: _searching ? l10n.hideSearch : l10n.search,
                          shortcut: _searching ? 'esc' : null,
                          tooltip: tr(
                            context,
                            en: 'Filters the session list only; press ⌘K for global search',
                            zh: '仅筛选左侧会话列表；全局搜索用 ⌘K',
                          ),
                          onTap: () {
                            if (_searching) {
                              _closeSearch();
                            } else {
                              setState(() => _searching = true);
                            }
                          },
                        ),
                      ],
                    ),
                  ),
                  if (_searching)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 2, 8, 6),
                      child: CallbackShortcuts(
                        bindings: <ShortcutActivator, VoidCallback>{
                          const SingleActivator(LogicalKeyboardKey.escape): _closeSearch,
                        },
                        child: TextField(
                          controller: _searchCtrl,
                          autofocus: true,
                          onChanged: (v) => setState(() => _query = v),
                          style: RuyiTextStyles.label.copyWith( color: palette.textPrimary),
                          decoration: InputDecoration(
                            hintText: l10n.filterSessionsHint,
                            prefixIcon: Padding(
                              padding: const EdgeInsets.all(8),
                              child: HugeIcon(
                                icon: RuyiIcons.search,
                                size: 14,
                                color: palette.textMuted,
                              ),
                            ),
                            prefixIconConstraints: const BoxConstraints(
                              minWidth: 28,
                              minHeight: 28,
                            ),
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 8,
                            ),
                            suffixIcon: _query.isNotEmpty
                                ? IconButton(
                                    tooltip: l10n.clearAction,
                                    icon: HugeIcon(icon: RuyiIcons.close, size: 14, color: palette.textMuted),
                                    onPressed: () {
                                      _searchCtrl.clear();
                                      setState(() => _query = '');
                                    },
                                  )
                                : null,
                          ),
                        ),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 6, 8, 2),
                    child: Container(
                      padding: const EdgeInsets.all(2),
                      decoration: BoxDecoration(
                        color: palette.bgHover.withValues(alpha: 0.45),
                        borderRadius: BorderRadius.circular(RuyiRadius.md),
                      ),
                      child: Row(
                        children: [
                          for (final opt in [
                            (
                              _SessionListFilter.all,
                              tr(context, en: 'All', zh: '全部'),
                              allCount,
                            ),
                            (
                              _SessionListFilter.running,
                              tr(context, en: 'Running', zh: '运行中'),
                              runningCount,
                            ),
                            (
                              _SessionListFilter.unread,
                              tr(context, en: 'Unread', zh: '未读'),
                              unreadCount,
                            ),
                          ])
                            Expanded(
                              child: InkWell(
                                borderRadius: BorderRadius.circular(RuyiRadius.sm),
                                onTap: () => setState(() => _filter = opt.$1),
                                child: AnimatedContainer(
                                  duration: RuyiMotion.effective(context, RuyiMotion.micro),
                                  curve: RuyiMotion.curve,
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 4,
                                    horizontal: 4,
                                  ),
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: _filter == opt.$1
                                        ? palette.bgCanvas
                                        : Colors.transparent,
                                    borderRadius: BorderRadius.circular(RuyiRadius.sm),
                                    boxShadow: _filter == opt.$1
                                        ? context.tokens.elevationLow
                                        : null,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Flexible(
                                        child: Text(
                                          opt.$2,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: RuyiTextStyles.caption.copyWith(
                                            
                                            fontWeight: _filter == opt.$1
                                                ? FontWeight.w600
                                                : FontWeight.w400,
                                            color: _filter == opt.$1
                                                ? palette.textPrimary
                                                : palette.textSecondary,
                                          ),
                                        ),
                                      ),
                                      if (opt.$3 > 0) ...[
                                        const SizedBox(width: 3),
                                        Text(
                                          '${opt.$3}',
                                          style: RuyiTextStyles.micro.copyWith(
                                            
                                            fontFeatures: const [
                                              FontFeature.tabularFigures(),
                                            ],
                                            color: _filter == opt.$1
                                                ? palette.accent
                                                : palette.textMuted,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 8, 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            l10n.workspaces,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: RuyiTextStyles.caption.copyWith(
                            
                              letterSpacing: 0.35,
                              fontWeight: FontWeight.w600,
                              color: palette.textMuted,
                            ),
                          ),
                        ),
                        InkWell(
                          key: const ValueKey('sidebar_archived_toggle_hit'),
                          onTap: () => context
                              .read<WorkbenchBloc>()
                              .add(const WorkbenchArchivedFilterToggled()),
                          borderRadius: BorderRadius.circular(RuyiRadius.sm),
                          hoverColor: palette.bgHover.withValues(alpha: 0.55),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 28),
                            child: Center(
                              child: AnimatedContainer(
                                key: const ValueKey('sidebar_archived_toggle'),
                                duration: RuyiMotion.effective(
                                  context,
                                  RuyiMotion.instant,
                                ),
                                curve: RuyiMotion.curve,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: state.showArchived
                                      ? palette.accentSoft
                                      : Colors.transparent,
                                  borderRadius:
                                      BorderRadius.circular(RuyiRadius.sm),
                                  border: state.showArchived
                                      ? Border.all(color: palette.borderHairline)
                                      : null,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    HugeIcon(
                                      key: const ValueKey('sidebar_archived_icon'),
                                      icon: RuyiIcons.archive,
                                      size: 12,
                                      color: state.showArchived
                                          ? palette.accent
                                          : palette.textSecondary,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      archivedLabel,
                                      style: RuyiTextStyles.label.copyWith(
                                        fontFeatures: const [
                                          FontFeature.tabularFigures()
                                        ],
                                        color: state.showArchived
                                            ? palette.accent
                                            : palette.textSecondary,
                                        fontWeight: state.showArchived
                                            ? FontWeight.w600
                                            : FontWeight.w500,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: (query.isNotEmpty || _filter != _SessionListFilter.all) &&
                            visibleSessions.isEmpty
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 16),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    width: 34,
                                    height: 34,
                                    decoration: BoxDecoration(
                                      color: palette.bgSubtle,
                                      borderRadius: BorderRadius.circular(RuyiRadius.md),
                                      border: Border.all(color: palette.borderHairline),
                                    ),
                                    alignment: Alignment.center,
                                    child: HugeIcon(
                                      icon: query.isNotEmpty
                                          ? RuyiIcons.search
                                          : RuyiIcons.filters,
                                      size: 16,
                                      color: palette.textMuted,
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  Text(
                                    query.isNotEmpty
                                        ? l10n.noMatchingSessions
                                        : _filter == _SessionListFilter.running
                                            ? tr(context, en: 'No running sessions', zh: '没有运行中的会话')
                                            : tr(context, en: 'No unread sessions', zh: '没有未读会话'),
                                    textAlign: TextAlign.center,
                                    style: RuyiTextStyles.caption.copyWith(
                                      color: palette.textMuted,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  TextButton(
                                    style: TextButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 4,
                                      ),
                                      backgroundColor: palette.bgSubtle,
                                    ),
                                    onPressed: () {
                                      setState(() {
                                        _filter = _SessionListFilter.all;
                                        _searchCtrl.clear();
                                        _query = '';
                                      });
                                    },
                                    child: Text(
                                      query.isNotEmpty
                                          ? tr(context, en: 'Clear filters', zh: '清除筛选')
                                          : tr(context, en: 'Show all', zh: '显示全部'),
                                      style: RuyiTextStyles.caption.copyWith(
                                        fontWeight: FontWeight.w500,
                                        color: palette.textPrimary,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          )
                        : ListView(
                            padding: const EdgeInsets.fromLTRB(8, 2, 8, 8),
                            children: [
                              for (final entry in grouped.entries)
                                _WorkspaceGroup(
                                  workspacePath: entry.key,
                                  sessions: entry.value,
                                  activeSessionId: state.activeSessionId,
                                  turnRunning: state.session.turnRunning,
                                  sessionSummaries: state.sessionSummaries,
                                  worktrees: state.worktrees,
                                  pinnedSessionIds: state.pinnedSessionIds,
                                  unreadSessionIds: state.unreadSessionIds,
                                  connected: state.connected,
                                  collapsed: query.isEmpty && _collapsedRoots.contains(entry.key),
                                  onToggleCollapse: () => _toggleCollapse(entry.key),
                                  onRevealWorkspace: () =>
                                      MacosBridge.revealInFinder(entry.key),
                                  onCreateInWorkspace: () =>
                                      context.read<WorkbenchBloc>().add(
                                            WorkbenchCreateSessionRequested(
                                              workspaceRoot: entry.key,
                                            ),
                                          ),
                                  onSelectSession: (sid) => context
                                      .read<WorkbenchBloc>()
                                      .add(WorkbenchSelectSessionRequested(sid)),
                                  onCopySessionId: (sid) => _copySessionId(context, sid),
                                  onRenameSession: (s) => _renameSession(context, s),
                                  onTogglePin: (sid) => context
                                      .read<WorkbenchBloc>()
                                      .add(WorkbenchTogglePinSession(sid)),
                                  onRevealSessionWorkspace: (wsPath) =>
                                      MacosBridge.revealInFinder(wsPath),
                                  onArchiveSession: (sid, archived) => context
                                      .read<WorkbenchBloc>()
                                      .add(
                                        WorkbenchArchiveSessionRequested(
                                          sid,
                                          archived: archived,
                                        ),
                                      ),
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
                ],
              ),
            ),
        );
      },
    );
  }
}

