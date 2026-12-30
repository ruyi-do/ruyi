import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../../app/di/injection.dart';
import '../../../../core/platform/macos_bridge.dart';
import '../../../../core/theme/ruyi_theme.dart';
import '../../../../core/utils/ansi_parser.dart';
import '../../../../core/utils/app_strings.dart';
import '../../../../core/utils/code_highlighter.dart';
import '../../../../core/utils/ui_feedback.dart';
import '../../../host_connection/presentation/bloc/host_bloc.dart';
import '../../data/services/review_comments_store.dart';
import '../../domain/entities/workbench_entities.dart';
import '../../domain/repositories/workbench_repository.dart';
import '../../domain/usecases/diff_parser.dart';
import '../bloc/workbench_bloc.dart';
import '../bloc/workbench_event.dart';
import '../bloc/workbench_state.dart';
import 'file_preview_dialog.dart';
import 'inspector_file_viewer.dart';
import 'inspector_preview_tab.dart';
import 'inspector_terminal_tab.dart';
import 'session_overview_panel.dart';


class _InspectorOpenTab {
  const _InspectorOpenTab({required this.id, required this.kind});

  final int id;
  final int kind; // 0 = New Tab, 1 = Review, 2 = Terminal, 3 = Files, 4 = Browser
}

class InspectorPane extends StatefulWidget {
  const InspectorPane({
    super.key,
    required this.selectedTab,
    required this.onSelectTab,
    this.onClose,
    this.width = 330,
  });

  final int selectedTab;
  final ValueChanged<int> onSelectTab;
  final VoidCallback? onClose;
  final double width;

  @override
  State<InspectorPane> createState() => _InspectorPaneState();
}

class _InspectorPaneState extends State<InspectorPane> {
  int _nextId = 2;
  late List<_InspectorOpenTab> _tabs;
  late int _activeTabId;
  final Set<int> _mountedKinds = <int>{};

  @override
  void initState() {
    super.initState();
    final initialKind = widget.selectedTab.clamp(0, 4);
    _tabs = [_InspectorOpenTab(id: 1, kind: initialKind)];
    _activeTabId = 1;
    _mountedKinds.add(initialKind);
  }

  @override
  void didUpdateWidget(covariant InspectorPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedTab != widget.selectedTab) {
      _activateOrOpenKind(widget.selectedTab.clamp(0, 4));
    }
  }

  void _activateOrOpenKind(int kind) {
    final existingIdx = _tabs.indexWhere((t) => t.kind == kind);
    if (existingIdx != -1) {
      setState(() => _activeTabId = _tabs[existingIdx].id);
      return;
    }
    final activeIdx = _tabs.indexWhere((t) => t.id == _activeTabId);
    if (activeIdx != -1 && _tabs[activeIdx].kind == 0) {
      final replaced = _InspectorOpenTab(id: _tabs[activeIdx].id, kind: kind);
      setState(() {
        _tabs[activeIdx] = replaced;
      });
      return;
    }
    final added = _InspectorOpenTab(id: _nextId++, kind: kind);
    setState(() {
      _tabs.add(added);
      _activeTabId = added.id;
    });
  }

  void _addNewTab() {
    final added = _InspectorOpenTab(id: _nextId++, kind: 0);
    setState(() {
      _tabs.add(added);
      _activeTabId = added.id;
    });
    widget.onSelectTab(0);
  }

  void _selectOpenTab(_InspectorOpenTab tab) {
    setState(() => _activeTabId = tab.id);
    if (widget.selectedTab != tab.kind) {
      widget.onSelectTab(tab.kind);
    }
  }

  void _closeTab(_InspectorOpenTab tab) {
    if (_tabs.length <= 1) {
      if (widget.onClose != null) {
        widget.onClose!();
      } else {
        context.read<WorkbenchBloc>().add(const WorkbenchInspectorToggled());
      }
      return;
    }
    final idx = _tabs.indexWhere((t) => t.id == tab.id);
    if (idx == -1) return;
    setState(() {
      _tabs.removeAt(idx);
      if (_activeTabId == tab.id) {
        final nextIdx = idx >= _tabs.length ? _tabs.length - 1 : idx;
        final next = _tabs[nextIdx];
        _activeTabId = next.id;
        widget.onSelectTab(next.kind);
      }
    });
  }

  void _openFromLauncher(int kind) {
    final activeIdx = _tabs.indexWhere((t) => t.id == _activeTabId);
    if (activeIdx != -1 && _tabs[activeIdx].kind == 0) {
      final existingIdx = _tabs.indexWhere((t) => t.kind == kind);
      if (existingIdx != -1) {
        setState(() {
          _tabs.removeAt(activeIdx);
          _activeTabId = _tabs.firstWhere((t) => t.kind == kind).id;
        });
      } else {
        setState(() {
          _tabs[activeIdx] = _InspectorOpenTab(id: _tabs[activeIdx].id, kind: kind);
        });
      }
      widget.onSelectTab(kind);
      return;
    }
    widget.onSelectTab(kind);
    _activateOrOpenKind(kind);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final titles = <String>[
      tr(context, en: 'New Tab', zh: '新标签页'),
      tr(context, en: 'Review', zh: '审查'),
      tr(context, en: 'Terminal', zh: '终端'),
      tr(context, en: 'Files', zh: '文件'),
      tr(context, en: 'Browser', zh: '浏览器'),
    ];
    final icons = <List<List<dynamic>>>[
      HugeIcons.strokeRoundedDocumentCode,
      HugeIcons.strokeRoundedFileDiff,
      HugeIcons.strokeRoundedCommandLine,
      HugeIcons.strokeRoundedFile02,
      HugeIcons.strokeRoundedGlobe02,
    ];
    final activeTab = _tabs.firstWhere(
      (t) => t.id == _activeTabId,
      orElse: () => _tabs.first,
    );
    final activeKind = activeTab.kind.clamp(0, 4);

    return SizedBox(
      width: widget.width,
      child: Material(
        color: palette.bgCanvas,
        child: Container(
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(
                color: palette.borderHairline.withValues(alpha: 0.75),
              ),
            ),
          ),
          child: Column(
            children: [
              // Multi-tab strip with "+" button matching Alma-style secondary pane.
              Container(
                height: 40,
                padding: const EdgeInsets.fromLTRB(6, 0, 6, 0),
                color: palette.bgSidebar.withValues(alpha: 0.75),
                child: Row(
                  children: [
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final tab in _tabs) ...[
                              _InspectorTabPill(
                                key: ValueKey('inspector_open_tab_${tab.id}'),
                                icon: icons[tab.kind.clamp(0, 4)],
                                label: titles[tab.kind.clamp(0, 4)],
                                selected: tab.id == activeTab.id,
                                onTap: () => _selectOpenTab(tab),
                                onClose: () => _closeTab(tab),
                              ),
                              const SizedBox(width: 4),
                            ],
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    _NewTabButton(
                      key: const ValueKey('inspector_new_tab_btn'),
                      tooltip: tr(context, en: 'New tab', zh: '新建标签页'),
                      onTap: _addNewTab,
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: palette.borderHairline.withValues(alpha: 0.7)),
              Expanded(
                child: Builder(
                  builder: (_) {
                    _mountedKinds.add(activeKind);
                    return IndexedStack(
                      index: activeKind,
                      children: [
                        SingleChildScrollView(
                          padding: const EdgeInsets.symmetric(vertical: RuyiSpace.sm),
                          child: SessionOverviewContent(
                            showHeader: false,
                            onSelectTab: _openFromLauncher,
                          ),
                        ),
                        const _DiffInspector(),
                        if (_mountedKinds.contains(2))
                          InspectorTerminalTab(
                            jobsBuilder: (_) => const _JobsInspector(),
                          )
                        else
                          const SizedBox.shrink(),
                        const _FilesInspector(),
                        if (_mountedKinds.contains(4))
                          const InspectorPreviewTab()
                        else
                          const SizedBox.shrink(),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _InspectorTabPill extends StatefulWidget {
  const _InspectorTabPill({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    required this.onClose,
  });

  final List<List<dynamic>> icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onClose;

  @override
  State<_InspectorTabPill> createState() => _InspectorTabPillState();
}

class _InspectorTabPillState extends State<_InspectorTabPill> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final bg = widget.selected
        ? palette.bgCanvas
        : (_hovered ? palette.bgHover.withValues(alpha: 0.55) : Colors.transparent);

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: RuyiMotion.effective(context, RuyiMotion.instant),
          height: 28,
          constraints: const BoxConstraints(minWidth: 96, maxWidth: 156),
          padding: const EdgeInsets.fromLTRB(9, 0, 5, 0),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: RuyiRadius.radiusMd,
            border: widget.selected
                ? Border.all(color: palette.borderHairline.withValues(alpha: 0.9))
                : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              HugeIcon(
                icon: widget.icon,
                size: 13,
                color: widget.selected ? palette.textPrimary : palette.textMuted,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: RuyiTextStyles.caption.copyWith(
                    color: widget.selected ? palette.textPrimary : palette.textSecondary,
                    fontWeight: widget.selected ? FontWeight.w500 : FontWeight.w400,
                  ),
                ),
              ),
              const SizedBox(width: 5),
              InkWell(
                borderRadius: RuyiRadius.radiusXs,
                onTap: widget.onClose,
                child: Padding(
                  padding: const EdgeInsets.all(2),
                  child: HugeIcon(
                    icon: HugeIcons.strokeRoundedCancel01,
                    size: 11.5,
                    color: (widget.selected || _hovered)
                        ? palette.textMuted
                        : Colors.transparent,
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

class _NewTabButton extends StatefulWidget {
  const _NewTabButton({
    super.key,
    required this.tooltip,
    required this.onTap,
  });

  final String tooltip;
  final VoidCallback onTap;

  @override
  State<_NewTabButton> createState() => _NewTabButtonState();
}

class _NewTabButtonState extends State<_NewTabButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: RuyiMotion.effective(context, RuyiMotion.instant),
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: _hovered
                  ? palette.bgHover.withValues(alpha: 0.7)
                  : palette.bgSubtle.withValues(alpha: 0.65),
              borderRadius: RuyiRadius.radiusMd,
              border: Border.all(
                color: palette.borderHairline.withValues(alpha: 0.75),
              ),
            ),
            alignment: Alignment.center,
            child: HugeIcon(
              icon: HugeIcons.strokeRoundedPlusSign,
              size: 13.5,
              color: _hovered ? palette.textPrimary : palette.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

class _InspectorSectionCard extends StatelessWidget {
  const _InspectorSectionCard({
    required this.child,
    this.padding = const EdgeInsets.all(RuyiSpace.md),
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(
        color: palette.bgSubtle.withValues(alpha: 0.45),
        borderRadius: RuyiRadius.radiusLg,
        border: Border.all(
          color: palette.borderHairline.withValues(alpha: 0.8),
        ),
      ),
      child: child,
    );
  }
}

class _DiffInspector extends StatefulWidget {
  const _DiffInspector();

  @override
  State<_DiffInspector> createState() => _DiffInspectorState();
}

class _DiffInspectorState extends State<_DiffInspector> {
  static const _parser = UnifiedDiffParser();
  static const _commentsStore = ReviewCommentsStore();
  String? _selectedFile;
  bool _splitMode = false;
  bool _snapshotsExpanded = false;
  List<ReviewComment> _comments = const <ReviewComment>[];
  String? _commentsSessionId;
  bool _commentsLoading = false;

  void _scheduleCommentsLoad(String sessionId) {
    if (sessionId.isEmpty || sessionId == _commentsSessionId || _commentsLoading) return;
    _commentsSessionId = sessionId;
    _commentsLoading = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        final list = await _commentsStore.list(sessionId);
        if (!mounted || _commentsSessionId != sessionId) return;
        setState(() {
          _comments = list;
          _commentsLoading = false;
        });
      } catch (_) {
        if (!mounted) return;
        setState(() => _commentsLoading = false);
      }
    });
  }

  Future<void> _reloadComments() async {
    final sid = _commentsSessionId;
    if (sid == null || sid.isEmpty) return;
    try {
      final list = await _commentsStore.list(sid);
      if (!mounted) return;
      setState(() => _comments = list);
    } catch (_) {}
  }

  Future<void> _addReviewComment(String path, int? lineNo) async {
    final sid = _commentsSessionId;
    if (sid == null || sid.isEmpty) return;
    final ctrl = TextEditingController();
    final at = lineNo != null ? '$path:$lineNo' : path;
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          tr(context, en: 'Review comment', zh: '评审评论'),
          style: RuyiTextStyles.title,
        ),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                at,
                style: RuyiTextStyles.mono.copyWith(
                  color: context.palette.textMuted,
                ),
              ),
              const SizedBox(height: RuyiSpace.sm),
              TextField(
                controller: ctrl,
                autofocus: true,
                minLines: 2,
                maxLines: 5,
                decoration: InputDecoration(
                  hintText: tr(
                    context,
                    en: 'Describe the issue or follow-up…',
                    zh: '描述问题或后续动作…',
                  ),
                  isDense: true,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(context.l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
            child: Text(context.l10n.save),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (text == null || text.isEmpty || !mounted) return;
    await _commentsStore.add(sid, path: path, line: lineNo, body: text);
    await _reloadComments();
    if (mounted) {
      RuyiToast.show(
        context,
        tr(context, en: 'Review comment saved', zh: '评审评论已保存'),
        kind: RuyiToastKind.success,
      );
    }
  }

  Future<void> _deleteReviewComment(ReviewComment comment) async {
    final sid = _commentsSessionId;
    if (sid == null || sid.isEmpty) return;
    await _commentsStore.remove(sid, comment.id);
    await _reloadComments();
  }

  void _sendCommentToChat(ReviewComment comment) {
    final at = comment.line != null ? '${comment.path}:${comment.line}' : comment.path;
    context.read<WorkbenchBloc>().add(
          WorkbenchDraftAppended('@$at — ${comment.body}\n'),
        );
    RuyiToast.show(
      context,
      tr(context, en: 'Comment added to composer', zh: '评论已添加到输入框'),
      kind: RuyiToastKind.success,
    );
  }

  Future<void> _confirmRevertFile(String path, String snapshotId) async {
    final ok = await showRuyiConfirmDialog(
      context,
      title: tr(context, en: 'Revert this file?', zh: '回滚该文件？'),
      message: tr(
        context,
        en: 'Stages a revert of "$path" to snapshot ${snapshotId.substring(0, snapshotId.length.clamp(0, 12))}. Other files stay unchanged; you can cancel before committing.',
        zh: '将把“$path”暂存回滚到快照 ${snapshotId.substring(0, snapshotId.length.clamp(0, 12))}，其他文件保持不变；提交前可以取消。',
      ),
      confirmLabel: tr(context, en: 'Stage file revert', zh: '暂存回滚'),
      danger: true,
    );
    if (!ok || !mounted) return;
    context.read<WorkbenchBloc>().add(
          WorkbenchStageRevertRequested(snapshotId: snapshotId, paths: [path]),
        );
  }

  Future<void> _openCommitDialog(BuildContext context) async {
    final message = await showDialog<String>(
      context: context,
      builder: (ctx) => const _CommitMessageDialog(),
    );
    if (message == null || message.isEmpty || !context.mounted) return;
    context.read<WorkbenchBloc>().add(WorkbenchCommitWorkspaceRequested(message: message));
  }

  Future<void> _confirmMergeWorktree(BuildContext context, WorktreeStatusEntity wt) async {
    final base = wt.baseBranch.isEmpty ? 'base' : wt.baseBranch;
    final ok = await showRuyiConfirmDialog(
      context,
      title: tr(context, en: 'Merge worktree back?', zh: '合并 Worktree 回基线？'),
      message: tr(
        context,
        en: 'Merge ${wt.branch} into $base in ${wt.repoRoot}. The main repository must be clean and checked out on $base; conflicts are rejected before touching it.',
        zh: '将分支 ${wt.branch} 合并回 $base（主仓库：${wt.repoRoot}）。主仓库需干净且位于 $base；有冲突会在改动前被拒绝。',
      ),
      confirmLabel: tr(context, en: 'Merge', zh: '合并'),
    );
    if (!ok || !context.mounted) return;
    context.read<WorkbenchBloc>().add(const WorkbenchWorktreeMergeRequested());
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = context.l10n;
    return BlocBuilder<WorkbenchBloc, WorkbenchState>(
      buildWhen: (pState, nState) =>
          pState.stagedRevertSeq != nState.stagedRevertSeq ||
          pState.lastPreSnapId != nState.lastPreSnapId ||
          pState.lastPreSnapSeq != nState.lastPreSnapSeq ||
          pState.snapshots != nState.snapshots ||
          pState.activeDiff != nState.activeDiff ||
          pState.diffScope != nState.diffScope ||
          pState.worktrees != nState.worktrees ||
          pState.gitStatus != nState.gitStatus ||
          pState.activeSessionId != nState.activeSessionId ||
          pState.sessions != nState.sessions ||
          pState.gitRefreshNonce != nState.gitRefreshNonce,
      builder: (context, state) {
        if (state.activeSessionId != null) {
          _scheduleCommentsLoad(state.activeSessionId!);
        }
        final hostWorkspaceRoot = context.select((HostBloc b) => b.state.workspaceRoot);
        final workspaceRoot = state.activeWorkspaceRoot(hostWorkspaceRoot);
        final activeWorktree = state.activeSessionId == null
            ? null
            : state.worktrees[state.activeSessionId];
        SessionEntity? activeSession;
        if (state.activeSessionId != null) {
          for (final s in state.sessions) {
            if (s.sessionId == state.activeSessionId) {
              activeSession = s;
              break;
            }
          }
        }
        final isRealSession = activeSession == null || activeSession.mode.isEmpty || activeSession.mode == 'real';
        final bool? knownDirty = activeWorktree != null && activeWorktree.exists
            ? activeWorktree.dirty
            : (state.gitStatus != null && state.gitStatus!.isRepo ? state.gitStatus!.dirty : null);
        final canCommit = state.activeSessionId != null && isRealSession && (knownDirty == null || knownDirty);
        final diff = state.activeDiff;
        final sections = diff == null
            ? const <DiffFileSection>[]
            : _parser.parseSections(diff.diff);
        final sectionPaths = sections.map((s) => s.path).toSet();
        final untrackedPaths = diff == null
            ? const <String>[]
            : (diff.paths
                .where((path) => path.isNotEmpty && !sectionPaths.contains(path))
                .toList()
              ..sort());
        final visibleSections = (_selectedFile == null ||
                !sections.any((s) => s.path == _selectedFile))
            ? sections
            : sections.where((s) => s.path == _selectedFile).toList(growable: false);

        final showRevertRow = state.lastPreSnapId != null || state.stagedRevertSeq != null;

        return Column(
          children: [
            Container(
              width: double.infinity,
              color: palette.bgSidebar.withValues(alpha: 0.5),
              padding: const EdgeInsets.fromLTRB(RuyiSpace.md, RuyiSpace.sm, RuyiSpace.md, RuyiSpace.sm),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      Tooltip(
                        message: canCommit
                            ? tr(context, en: 'Commit workspace changes', zh: '提交工作区更改')
                            : tr(context, en: 'No uncommitted changes to commit', zh: '没有可提交的未提交改动'),
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 28),
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            side: BorderSide(color: palette.borderHairline),
                            foregroundColor: palette.textPrimary,
                            backgroundColor: palette.bgCanvas,
                            textStyle: RuyiTextStyles.caption.copyWith(fontWeight: FontWeight.w500),
                            shape: RoundedRectangleBorder(borderRadius: RuyiRadius.radiusMd),
                          ),
                          onPressed: canCommit ? () => _openCommitDialog(context) : null,
                          child: Text(tr(context, en: 'Commit changes', zh: '提交更改')),
                        ),
                      ),
                      if (isRealSession &&
                          activeWorktree != null &&
                          activeWorktree.exists &&
                          activeWorktree.ahead > 0)
                        OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 28),
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            side: BorderSide(color: palette.borderHairline),
                            foregroundColor: palette.textPrimary,
                            backgroundColor: palette.bgCanvas,
                            textStyle: RuyiTextStyles.caption.copyWith(fontWeight: FontWeight.w500),
                            shape: RoundedRectangleBorder(borderRadius: RuyiRadius.radiusMd),
                          ),
                          onPressed: activeWorktree.dirty
                              ? null
                              : () => _confirmMergeWorktree(context, activeWorktree),
                          child: Text(
                            tr(
                              context,
                              en: 'Merge into ${activeWorktree.baseBranch.isEmpty ? 'base' : activeWorktree.baseBranch}',
                              zh: '合并回 ${activeWorktree.baseBranch.isEmpty ? '基线' : activeWorktree.baseBranch}',
                            ),
                          ),
                        ),
                      if (showRevertRow &&
                          state.stagedRevertSeq == null &&
                          state.lastPreSnapId != null)
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 28),
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            side: BorderSide(color: palette.borderHairline),
                            foregroundColor: palette.textPrimary,
                            backgroundColor: palette.bgCanvas,
                            textStyle: RuyiTextStyles.caption.copyWith(fontWeight: FontWeight.w500),
                            shape: RoundedRectangleBorder(borderRadius: RuyiRadius.radiusMd),
                          ),
                          onPressed: () => context.read<WorkbenchBloc>().add(
                                WorkbenchStageRevertRequested(
                                  snapshotId: state.lastPreSnapId,
                                  targetSeq: state.lastPreSnapSeq,
                                ),
                              ),
                          icon: HugeIcon(
                            icon: HugeIcons.strokeRoundedUndo,
                            size: 13,
                            color: palette.textSecondary,
                          ),
                          label: Text(l10n.stageUndo),
                        ),
                      if (state.stagedRevertSeq != null) ...[
                        FilledButton(
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(0, 28),
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            textStyle: RuyiTextStyles.caption.copyWith(fontWeight: FontWeight.w600),
                            shape: RoundedRectangleBorder(borderRadius: RuyiRadius.radiusMd),
                          ),
                          onPressed: () => context
                              .read<WorkbenchBloc>()
                              .add(const WorkbenchCommitRevertRequested()),
                          child: Text(l10n.commitRevert),
                        ),
                        OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 28),
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            side: BorderSide(color: palette.borderHairline),
                            backgroundColor: palette.bgCanvas,
                            textStyle: RuyiTextStyles.caption.copyWith(fontWeight: FontWeight.w500),
                            shape: RoundedRectangleBorder(borderRadius: RuyiRadius.radiusMd),
                          ),
                          onPressed: () => context
                              .read<WorkbenchBloc>()
                              .add(const WorkbenchCancelRevertRequested()),
                          child: Text(l10n.redoCancel),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: RuyiSpace.sm),
                  Container(
                    padding: const EdgeInsets.all(2.5),
                    decoration: BoxDecoration(
                      color: palette.bgSubtle,
                      borderRadius: RuyiRadius.radiusMd,
                      border: Border.all(
                        color: palette.borderHairline.withValues(alpha: 0.75),
                      ),
                    ),
                    child: Row(
                      children: [
                        for (final opt in [
                          ('turn', tr(context, en: 'This turn', zh: '本轮')),
                          ('session', tr(context, en: 'Session', zh: '本会话')),
                          ('worktree', tr(context, en: 'Uncommitted', zh: '未提交')),
                        ])
                          Expanded(
                            child: InkWell(
                              onTap: () {
                                setState(() => _selectedFile = null);
                                context
                                    .read<WorkbenchBloc>()
                                    .add(WorkbenchDiffScopeChanged(scope: opt.$1));
                              },
                              borderRadius: RuyiRadius.radiusSm,
                              child: AnimatedContainer(
                                duration: RuyiMotion.effective(context, RuyiMotion.micro),
                                curve: RuyiMotion.curve,
                                padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 4),
                                decoration: BoxDecoration(
                                  color: state.diffScope == opt.$1
                                      ? palette.bgCanvas
                                      : Colors.transparent,
                                  borderRadius: RuyiRadius.radiusSm,
                                  boxShadow: state.diffScope == opt.$1
                                      ? context.tokens.elevationLow
                                      : null,
                                ),
                                child: Text(
                                  opt.$2,
                                  textAlign: TextAlign.center,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: RuyiTextStyles.caption.copyWith(
                                    fontWeight: state.diffScope == opt.$1
                                        ? FontWeight.w600
                                        : FontWeight.w400,
                                    color: state.diffScope == opt.$1
                                        ? palette.textPrimary
                                        : palette.textSecondary,
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: palette.borderHairline.withValues(alpha: 0.75)),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(RuyiSpace.md),
                children: [
                  _InspectorSectionCard(
                    padding: EdgeInsets.zero,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        InkWell(
                          onTap: () => setState(() => _snapshotsExpanded = !_snapshotsExpanded),
                          borderRadius: RuyiRadius.radiusLg,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: RuyiSpace.md,
                              vertical: 9,
                            ),
                            child: Row(
                              children: [
                                HugeIcon(
                                  icon: _snapshotsExpanded
                                      ? HugeIcons.strokeRoundedArrowDown01
                                      : HugeIcons.strokeRoundedArrowRight01,
                                  size: 13.5,
                                  color: palette.textMuted,
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    tr(context, en: 'Snapshot history', zh: '快照历史'),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: RuyiTextStyles.sectionHeader.copyWith(
                                      color: palette.textPrimary,
                                    ),
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                  decoration: BoxDecoration(
                                    color: palette.bgCanvas,
                                    borderRadius: BorderRadius.circular(99),
                                  ),
                                  child: Text(
                                    '${state.snapshots.length}',
                                    style: RuyiTextStyles.caption.copyWith(
                                      color: palette.textMuted,
                                      fontFeatures: const [FontFeature.tabularFigures()],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (_snapshotsExpanded) ...[
                          Divider(height: 1, color: palette.borderHairline.withValues(alpha: 0.7)),
                          if (state.snapshots.isEmpty)
                            Padding(
                              padding: const EdgeInsets.all(RuyiSpace.md),
                              child: Text(
                                l10n.noSnapshotsRecorded,
                                style: RuyiTextStyles.caption.copyWith(color: palette.textMuted),
                              ),
                            )
                          else
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: RuyiSpace.sm,
                                vertical: 6,
                              ),
                              child: Column(
                                children: [
                                  for (final snap in state.snapshots.reversed.take(12))
                                    Container(
                                      key: ValueKey(snap.snapshotId),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 5,
                                      ),
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  't${snap.turn} · s${snap.step} (${snap.phase})',
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: RuyiTextStyles.caption.copyWith(
                                                    fontWeight: FontWeight.w500,
                                                    color: palette.textPrimary,
                                                  ),
                                                ),
                                                Text(
                                                  snap.snapshotId.length > 12
                                                      ? snap.snapshotId.substring(0, 12)
                                                      : snap.snapshotId,
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: RuyiTextStyles.mono.copyWith(
                                                    color: palette.textMuted,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          TextButton(
                                            style: TextButton.styleFrom(
                                              minimumSize: Size.zero,
                                              padding: const EdgeInsets.symmetric(
                                                horizontal: 8,
                                                vertical: 4,
                                              ),
                                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                            ),
                                            onPressed: () => context.read<WorkbenchBloc>().add(
                                                  WorkbenchSnapshotDiffRequested(
                                                    fromSnapshotId: snap.snapshotId,
                                                  ),
                                                ),
                                            child: Text(
                                              l10n.diffTab,
                                              style: RuyiTextStyles.caption.copyWith(
                                                color: palette.accent,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                ],
                              ),
                            ),
                        ],
                      ],
                    ),
                  ),
                  if (diff != null) ...[
                    const SizedBox(height: RuyiSpace.md),
                    Row(
                      children: [
                        Expanded(
                          child: Tooltip(
                            message: '${diff.fromSnapshotId} -> ${diff.toSnapshotId}',
                            child: Text(
                              '${diff.fromSnapshotId} → ${diff.toSnapshotId}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: RuyiTextStyles.mono.copyWith(
                                color: palette.textSecondary,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: RuyiSpace.sm),
                        Container(
                          padding: const EdgeInsets.all(2),
                          decoration: BoxDecoration(
                            color: palette.bgSubtle,
                            borderRadius: RuyiRadius.radiusSm,
                            border: Border.all(
                              color: palette.borderHairline.withValues(alpha: 0.75),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _CompactSegment(
                                label: l10n.unifiedMode,
                                selected: !_splitMode,
                                onTap: () => setState(() => _splitMode = false),
                              ),
                              _CompactSegment(
                                label: l10n.splitMode,
                                selected: _splitMode,
                                onTap: () => setState(() => _splitMode = true),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (diff.truncated)
                      Container(
                        margin: const EdgeInsets.only(top: RuyiSpace.sm),
                        padding: const EdgeInsets.symmetric(
                          horizontal: RuyiSpace.sm,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: palette.warningBg,
                          borderRadius: RuyiRadius.radiusMd,
                          border: Border.all(
                            color: palette.warningBorder.withValues(alpha: 0.65),
                          ),
                        ),
                        child: Row(
                          children: [
                            HugeIcon(
                              icon: HugeIcons.strokeRoundedAlert02,
                              size: 13.5,
                              color: palette.warning,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                tr(
                                  context,
                                  en: 'Diff output was truncated (1 MB limit). Review the rest in your editor or narrow the scope.',
                                  zh: 'Diff 输出已截断（上限 1 MB）。请在编辑器中查看其余内容或缩小范围。',
                                ),
                                style: RuyiTextStyles.caption.copyWith(color: palette.textPrimary),
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (sections.isNotEmpty || untrackedPaths.isNotEmpty) ...[
                      const SizedBox(height: RuyiSpace.sm),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          _DiffFilterPill(
                            label: l10n.allFilesCount(sections.length + untrackedPaths.length),
                            selected: _selectedFile == null,
                            onTap: () => setState(() => _selectedFile = null),
                          ),
                          for (final sec in sections)
                            _DiffFilterPill(
                              label: p.basename(sec.path),
                              tooltip: sec.path,
                              added: sec.addedCount,
                              removed: sec.removedCount,
                              mono: true,
                              selected: _selectedFile == sec.path,
                              onTap: () => setState(() => _selectedFile = sec.path),
                            ),
                        ],
                      ),
                    ],
                    const SizedBox(height: RuyiSpace.md),
                    if (visibleSections.isEmpty && untrackedPaths.isEmpty)
                      _InspectorSectionCard(
                        child: Center(
                          child: Text(
                            l10n.noFileDifferences,
                            style: RuyiTextStyles.caption.copyWith(color: palette.textMuted),
                          ),
                        ),
                      )
                    else ...[
                      if (visibleSections.isNotEmpty)
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                          for (final sec in visibleSections)
                            _DiffFileCard(
                              key: ValueKey('${diff.fromSnapshotId}:${diff.toSnapshotId}:${sec.path}:$_splitMode'),
                              section: sec,
                              splitMode: _splitMode,
                              workspaceRoot: workspaceRoot,
                              revertSnapshotId: (diff.fromSnapshotId.isNotEmpty &&
                                      diff.fromSnapshotId != 'HEAD' &&
                                      diff.fromSnapshotId != 'WORKTREE' &&
                                      diff.toSnapshotId != 'WORKTREE')
                                  ? diff.fromSnapshotId
                                  : null,
                              comments: _comments
                                  .where((c) => c.path == sec.path)
                                  .toList(growable: false),
                              onAddComment: (lineNo) => _addReviewComment(sec.path, lineNo),
                              onSendComment: _sendCommentToChat,
                              onDeleteComment: _deleteReviewComment,
                              onRevertFile: (snapshotId) =>
                                  _confirmRevertFile(sec.path, snapshotId),
                            ),
                        ],
                      ),
                      if (untrackedPaths.isNotEmpty && _selectedFile == null) ...[
                        const SizedBox(height: RuyiSpace.sm),
                        _InspectorSectionCard(
                          padding: const EdgeInsets.symmetric(
                            horizontal: RuyiSpace.sm,
                            vertical: 6,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(left: 4, bottom: 4),
                                child: Text(
                                  tr(
                                    context,
                                    en: 'Untracked files (${untrackedPaths.length})',
                                    zh: '未跟踪文件（${untrackedPaths.length}）',
                                  ),
                                  style: RuyiTextStyles.caption.copyWith(
                                    fontWeight: FontWeight.w600,
                                    color: palette.textSecondary,
                                  ),
                                ),
                              ),
                              for (final filePath in untrackedPaths)
                                InkWell(
                                  borderRadius: RuyiRadius.radiusSm,
                                  onTap: workspaceRoot.isEmpty
                                      ? null
                                      : () => showRuyiFilePreview(
                                            context,
                                            workspaceRoot: workspaceRoot,
                                            relativePath: filePath,
                                          ),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 4,
                                      vertical: 3.5,
                                    ),
                                    child: Row(
                                      children: [
                                        HugeIcon(
                                          icon: HugeIcons.strokeRoundedFileAdd,
                                          size: 13,
                                          color: palette.success,
                                        ),
                                        const SizedBox(width: 6),
                                        Expanded(
                                          child: Tooltip(
                                            message: filePath,
                                            child: Text(
                                              filePath,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: RuyiTextStyles.mono.copyWith(
                                                fontSize: 11,
                                                color: palette.textPrimary,
                                              ),
                                            ),
                                          ),
                                        ),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 4,
                                            vertical: 0.5,
                                          ),
                                          decoration: BoxDecoration(
                                            color: palette.success.withValues(alpha: 0.14),
                                            borderRadius: RuyiRadius.radiusXs,
                                          ),
                                          child: Text(
                                            'U',
                                            style: RuyiTextStyles.caption.copyWith(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w700,
                                              color: palette.success,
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
                      ],
                    ],
                  ] else ...[
                    const SizedBox(height: RuyiSpace.lg),
                    _InspectorSectionCard(
                      padding: const EdgeInsets.all(RuyiSpace.lg),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          HugeIcon(
                            icon: HugeIcons.strokeRoundedFileDiff,
                            size: 20,
                            color: palette.textMuted,
                          ),
                          const SizedBox(height: RuyiSpace.sm),
                          Text(
                            l10n.noFileDifferences,
                            textAlign: TextAlign.center,
                            style: RuyiTextStyles.caption.copyWith(color: palette.textMuted),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _CompactSegment extends StatelessWidget {
  const _CompactSegment({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return InkWell(
      onTap: onTap,
      borderRadius: RuyiRadius.radiusXs,
      child: AnimatedContainer(
        duration: RuyiMotion.effective(context, RuyiMotion.instant),
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: selected ? palette.bgCanvas : Colors.transparent,
          borderRadius: RuyiRadius.radiusXs,
          boxShadow: selected ? context.tokens.elevationLow : null,
        ),
        child: Text(
          label,
          style: RuyiTextStyles.caption.copyWith(
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            color: selected ? palette.textPrimary : palette.textSecondary,
          ),
        ),
      ),
    );
  }
}

class _DiffFilterPill extends StatefulWidget {
  const _DiffFilterPill({
    required this.label,
    required this.selected,
    required this.onTap,
    this.tooltip,
    this.added,
    this.removed,
    this.mono = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final String? tooltip;
  final int? added;
  final int? removed;
  final bool mono;

  @override
  State<_DiffFilterPill> createState() => _DiffFilterPillState();
}

class _DiffFilterPillState extends State<_DiffFilterPill> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final bg = widget.selected
        ? palette.accentSoft
        : (_hovered ? palette.bgHover : palette.bgSubtle.withValues(alpha: 0.7));
    final border = widget.selected
        ? palette.accent.withValues(alpha: 0.45)
        : palette.borderHairline.withValues(alpha: 0.85);
    final pill = MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: RuyiMotion.effective(context, RuyiMotion.instant),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(99),
            border: Border.all(color: border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 160),
                child: Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: (widget.mono ? RuyiTextStyles.mono : RuyiTextStyles.caption).copyWith(
                    fontWeight: widget.selected ? FontWeight.w600 : FontWeight.w400,
                    color: widget.selected ? palette.accent : palette.textPrimary,
                  ),
                ),
              ),
              if (widget.added != null && widget.removed != null) ...[
                const SizedBox(width: 5),
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: '+${widget.added}',
                        style: TextStyle(color: palette.diffAddedText),
                      ),
                      const TextSpan(text: ' '),
                      TextSpan(
                        text: '-${widget.removed}',
                        style: TextStyle(color: palette.diffRemovedText),
                      ),
                    ],
                  ),
                  style: RuyiTextStyles.caption.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
    return widget.tooltip != null ? Tooltip(message: widget.tooltip!, child: pill) : pill;
  }
}

class _NumberedDiffLine {
  const _NumberedDiffLine(this.line, this.oldNo, this.newNo);

  final DiffLine line;
  final int? oldNo;
  final int? newNo;
}

List<_NumberedDiffLine> _numberDiffLines(List<DiffLine> lines) {
  final out = <_NumberedDiffLine>[];
  var oldNo = 0;
  var newNo = 0;
  final hunkRe = RegExp(r'^@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@');
  for (final line in lines) {
    switch (line.kind) {
      case DiffLineKind.hunk:
        final m = hunkRe.firstMatch(line.text);
        if (m != null) {
          oldNo = int.tryParse(m.group(1) ?? '') ?? 0;
          newNo = int.tryParse(m.group(2) ?? '') ?? 0;
        }
        out.add(_NumberedDiffLine(line, null, null));
      case DiffLineKind.fileHeader:
        out.add(_NumberedDiffLine(line, null, null));
      case DiffLineKind.removed:
        out.add(_NumberedDiffLine(line, oldNo, null));
        oldNo += 1;
      case DiffLineKind.added:
        out.add(_NumberedDiffLine(line, null, newNo));
        newNo += 1;
      case DiffLineKind.context:
        out.add(_NumberedDiffLine(line, oldNo, newNo));
        oldNo += 1;
        newNo += 1;
    }
  }
  return out;
}

class _DiffFileCard extends StatefulWidget {
  const _DiffFileCard({
    super.key,
    required this.section,
    required this.splitMode,
    required this.workspaceRoot,
    required this.onAddComment,
    this.revertSnapshotId,
    this.comments = const <ReviewComment>[],
    this.onSendComment,
    this.onDeleteComment,
    this.onRevertFile,
  });

  final DiffFileSection section;
  final bool splitMode;
  final String workspaceRoot;
  final ValueChanged<int?> onAddComment;
  final String? revertSnapshotId;
  final List<ReviewComment> comments;
  final ValueChanged<ReviewComment>? onSendComment;
  final ValueChanged<ReviewComment>? onDeleteComment;
  final ValueChanged<String>? onRevertFile;

  @override
  State<_DiffFileCard> createState() => _DiffFileCardState();
}

class _DiffFileCardState extends State<_DiffFileCard> {
  bool _collapsed = false;

  String? _fullPath() {
    if (widget.section.path.isEmpty || widget.section.path == 'changes') return null;
    if (p.isAbsolute(widget.section.path)) return widget.section.path;
    if (widget.workspaceRoot.isEmpty) return widget.section.path;
    return p.join(widget.workspaceRoot, widget.section.path);
  }

  String _patchForHunk(int startIndex) {
    final lines = widget.section.lines;
    final header = <String>[];
    for (final l in lines) {
      if (l.kind == DiffLineKind.hunk) break;
      if (l.kind == DiffLineKind.fileHeader) header.add(l.text);
    }
    final hunkLines = <String>[];
    for (var i = startIndex; i < lines.length; i++) {
      final l = lines[i];
      if (i > startIndex &&
          (l.kind == DiffLineKind.hunk || l.kind == DiffLineKind.fileHeader)) {
        break;
      }
      hunkLines.add(l.text);
    }
    final out = <String>[
      'diff --git a/${widget.section.path} b/${widget.section.path}',
      ...header.where((h) => !h.startsWith('diff --git ')),
      ...hunkLines,
    ];
    return '${out.join('\n')}\n';
  }

  Future<void> _revertHunk(BuildContext context, int startIndex) async {
    if (widget.workspaceRoot.isEmpty) return;
    final patch = _patchForHunk(startIndex);
    final bloc = context.read<WorkbenchBloc>();
    bloc.add(
      WorkbenchRevertHunkRequested(path: widget.section.path, patch: patch),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final sec = widget.section;
    final numbered = _numberDiffLines(sec.lines);
    var firstLineNo = 1;
    for (final nl in numbered) {
      final n = nl.newNo ?? nl.oldNo;
      if (n != null) {
        firstLineNo = n;
        break;
      }
    }
    final fullPath = _fullPath();
    final baseName = p.basename(sec.path);
    final dirName = p.dirname(sec.path);
    final displayTitle = baseName.isEmpty || baseName == '.' ? sec.path : baseName;
    final hasHunks = numbered.any((nl) => nl.line.kind == DiffLineKind.hunk);
    final visibleLines = hasHunks
        ? numbered.where((nl) => nl.line.kind != DiffLineKind.fileHeader).toList(growable: false)
        : numbered;
    return Container(
      margin: const EdgeInsets.only(bottom: RuyiSpace.sm),
      decoration: BoxDecoration(
        color: palette.bgCanvas,
        border: Border.all(color: palette.borderHairline.withValues(alpha: 0.9)),
        borderRadius: RuyiRadius.radiusMd,
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            color: palette.bgSidebar,
            padding: const EdgeInsets.fromLTRB(6, 5, 4, 5),
            child: Row(
              children: [
                InkWell(
                  onTap: () => setState(() => _collapsed = !_collapsed),
                  borderRadius: RuyiRadius.radiusXs,
                  child: Padding(
                    padding: const EdgeInsets.all(2),
                    child: HugeIcon(
                      icon: _collapsed
                          ? HugeIcons.strokeRoundedArrowRight01
                          : HugeIcons.strokeRoundedArrowDown01,
                      size: 14,
                      color: palette.textMuted,
                    ),
                  ),
                ),
                const SizedBox(width: 2),
                Expanded(
                  child: Tooltip(
                    message: sec.path,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          displayTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: RuyiTextStyles.mono.copyWith(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: palette.textPrimary,
                          ),
                        ),
                        if (dirName.isNotEmpty && dirName != '.')
                          Text(
                            dirName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: RuyiTextStyles.caption.copyWith(
                              fontSize: 10,
                              height: 1.15,
                              color: palette.textMuted,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                  decoration: BoxDecoration(
                    color: palette.bgSubtle,
                    borderRadius: RuyiRadius.radiusXs,
                    border: Border.all(
                      color: palette.borderHairline.withValues(alpha: 0.7),
                    ),
                  ),
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: '+${sec.addedCount}',
                          style: TextStyle(color: palette.diffAddedText),
                        ),
                        const TextSpan(text: '  '),
                        TextSpan(
                          text: '-${sec.removedCount}',
                          style: TextStyle(color: palette.diffRemovedText),
                        ),
                      ],
                    ),
                    style: RuyiTextStyles.caption.copyWith(
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                PopupMenuButton<String>(
                  tooltip: tr(context, en: 'File actions', zh: '文件操作'),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                  icon: HugeIcon(
                    icon: HugeIcons.strokeRoundedMoreHorizontal,
                    size: 14,
                    color: palette.textSecondary,
                  ),
                  itemBuilder: (_) => [
                    if (widget.revertSnapshotId != null)
                      PopupMenuItem(
                        value: 'revert',
                        child: Text(tr(context, en: 'Revert file to snapshot', zh: '回滚该文件到快照')),
                      ),
                    PopupMenuItem(
                      value: 'copy',
                      child: Text(tr(context, en: 'Copy file diff', zh: '复制文件 Diff')),
                    ),
                    PopupMenuItem(
                      value: 'comment',
                      child: Text(tr(context, en: 'Add review comment', zh: '添加评审评论')),
                    ),
                    if (fullPath != null)
                      PopupMenuItem(
                        value: 'preview',
                        child: Text(tr(context, en: 'Preview file', zh: '预览文件')),
                      ),
                    if (fullPath != null)
                      PopupMenuItem(
                        value: 'editor',
                        child: Text(context.l10n.openInEditor),
                      ),
                    if (fullPath != null)
                      PopupMenuItem(
                        value: 'reveal',
                        child: Text(context.l10n.revealInFinder),
                      ),
                  ],
                  onSelected: (act) async {
                    switch (act) {
                      case 'revert':
                        if (widget.revertSnapshotId != null) {
                          widget.onRevertFile?.call(widget.revertSnapshotId!);
                        }
                      case 'copy':
                        Clipboard.setData(
                          ClipboardData(text: sec.lines.map((l) => l.text).join('\n')),
                        );
                        RuyiToast.show(
                          context,
                          tr(context, en: 'File diff copied', zh: '已复制文件 Diff'),
                          kind: RuyiToastKind.success,
                        );
                      case 'comment':
                        widget.onAddComment(firstLineNo);
                      case 'preview':
                        await showRuyiFilePreview(
                          context,
                          workspaceRoot: widget.workspaceRoot,
                          relativePath: sec.path,
                        );
                      case 'editor':
                        if (fullPath != null) {
                          await MacosBridge.openInEditor(fullPath, line: firstLineNo);
                        }
                      case 'reveal':
                        if (fullPath != null) {
                          await MacosBridge.revealInFinder(fullPath);
                        }
                    }
                  },
                ),
              ],
            ),
          ),
          if (!_collapsed) ...[
            Divider(height: 1, color: palette.borderHairline.withValues(alpha: 0.7)),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: widget.splitMode
                  ? _SplitDiffView(
                      section: sec,
                      numbered: numbered,
                      onCommand: widget.onAddComment,
                    )
                  : SelectionArea(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (var i = 0; i < visibleLines.length; i++)
                            _DiffLineRow(
                              line: visibleLines[i].line,
                              oldNo: visibleLines[i].oldNo,
                              newNo: visibleLines[i].newNo,
                              onComment: visibleLines[i].line.kind == DiffLineKind.hunk
                                  ? () => widget.onAddComment(
                                        int.tryParse(
                                          RegExp(r'^@@ -\d+(?:,\d+)? \+(\d+)')
                                                  .firstMatch(visibleLines[i].line.text)
                                                  ?.group(1) ??
                                              '',
                                        ),
                                      )
                                  : null,
                              onRevert: visibleLines[i].line.kind == DiffLineKind.hunk &&
                                      widget.workspaceRoot.isNotEmpty
                                  ? () => _revertHunk(
                                        context,
                                        numbered.indexOf(visibleLines[i]),
                                      )
                                  : null,
                            ),
                        ],
                      ),
                    ),
            ),
          ],
          if (widget.comments.isNotEmpty)
            Container(
              width: double.infinity,
              decoration: BoxDecoration(
                color: palette.bgSidebar,
                border: Border(top: BorderSide(color: palette.borderHairline)),
              ),
              padding: const EdgeInsets.fromLTRB(RuyiSpace.sm, 6, RuyiSpace.sm, 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final comment in widget.comments)
                    Container(
                      margin: const EdgeInsets.only(bottom: 4),
                      padding: const EdgeInsets.symmetric(horizontal: RuyiSpace.sm, vertical: 6),
                      decoration: BoxDecoration(
                        color: palette.bgCanvas,
                        borderRadius: RuyiRadius.radiusSm,
                        border: Border.all(color: palette.borderHairline),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                            decoration: BoxDecoration(
                              color: palette.bgSubtle,
                              borderRadius: RuyiRadius.radiusXs,
                              border: Border.all(color: palette.borderHairline),
                            ),
                            child: Text(
                              comment.line != null ? 'L${comment.line}' : 'file',
                              style: RuyiTextStyles.mono.copyWith(
                                fontFeatures: const [FontFeature.tabularFigures()],
                                color: palette.textSecondary,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              comment.body,
                              style: RuyiTextStyles.caption.copyWith(
                                height: 1.4,
                                color: palette.textPrimary,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: tr(context, en: 'Add comment to chat', zh: '把评论加入对话'),
                            visualDensity: VisualDensity.compact,
                            constraints: const BoxConstraints(minWidth: 22, minHeight: 22),
                            padding: EdgeInsets.zero,
                            icon: HugeIcon(
                              icon: HugeIcons.strokeRoundedCommentAdd01,
                              size: 12.5,
                              color: palette.textMuted,
                            ),
                            onPressed: () => widget.onSendComment?.call(comment),
                          ),
                          IconButton(
                            tooltip: context.l10n.deleteAction,
                            visualDensity: VisualDensity.compact,
                            constraints: const BoxConstraints(minWidth: 22, minHeight: 22),
                            padding: EdgeInsets.zero,
                            icon: HugeIcon(
                              icon: HugeIcons.strokeRoundedDelete02,
                              size: 12.5,
                              color: palette.textMuted,
                            ),
                            onPressed: () => widget.onDeleteComment?.call(comment),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _SplitDiffView extends StatelessWidget {
  const _SplitDiffView({
    required this.section,
    required this.numbered,
    required this.onCommand,
  });

  final DiffFileSection section;
  final List<_NumberedDiffLine> numbered;
  final ValueChanged<int?> onCommand;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    final removedBuf = <_NumberedDiffLine>[];
    final addedBuf = <_NumberedDiffLine>[];

    void flushPending() {
      final count = removedBuf.length > addedBuf.length
          ? removedBuf.length
          : addedBuf.length;
      for (var i = 0; i < count; i++) {
        final left = i < removedBuf.length ? removedBuf[i] : null;
        final right = i < addedBuf.length ? addedBuf[i] : null;
        rows.add(Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: left != null
                  ? _DiffLineRow(
                      line: left.line,
                      oldNo: left.oldNo,
                      newNo: left.newNo,
                    )
                  : const SizedBox(height: 18),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: right != null
                  ? _DiffLineRow(
                      line: right.line,
                      oldNo: right.oldNo,
                      newNo: right.newNo,
                    )
                  : const SizedBox(height: 18),
            ),
          ],
        ));
      }
      removedBuf.clear();
      addedBuf.clear();
    }

    for (final nl in numbered) {
      switch (nl.line.kind) {
        case DiffLineKind.fileHeader:
          continue;
        case DiffLineKind.hunk:
          flushPending();
          rows.add(_DiffLineRow(
            line: nl.line,
            onComment: () => onCommand(
              int.tryParse(
                RegExp(r'^@@ -\d+(?:,\d+)? \+(\d+)')
                        .firstMatch(nl.line.text)
                        ?.group(1) ??
                    '',
              ),
            ),
          ));
        case DiffLineKind.removed:
          removedBuf.add(nl);
        case DiffLineKind.added:
          addedBuf.add(nl);
        case DiffLineKind.context:
          flushPending();
          rows.add(Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _DiffLineRow(
                  line: nl.line,
                  oldNo: nl.oldNo,
                  newNo: nl.newNo,
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: _DiffLineRow(
                  line: nl.line,
                  oldNo: nl.oldNo,
                  newNo: nl.newNo,
                ),
              ),
            ],
          ));
      }
    }
    flushPending();
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: SizedBox(
        width: 560,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: rows,
        ),
      ),
    );
  }
}

class _DiffLineRow extends StatelessWidget {
  const _DiffLineRow({
    required this.line,
    this.oldNo,
    this.newNo,
    this.onComment,
    this.onRevert,
  });

  final DiffLine line;
  final int? oldNo;
  final int? newNo;
  final VoidCallback? onComment;
  final VoidCallback? onRevert;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final (bg, fg) = switch (line.kind) {
      DiffLineKind.added => (palette.bgDiffAdded, palette.diffAddedText),
      DiffLineKind.removed => (palette.bgDiffRemoved, palette.diffRemovedText),
      DiffLineKind.hunk => (palette.bgDiffHunk, palette.diffHunkText),
      DiffLineKind.fileHeader => (Colors.transparent, palette.textPrimary),
      DiffLineKind.context => (Colors.transparent, palette.textSecondary),
    };
    final showNumbers = line.kind != DiffLineKind.fileHeader &&
        line.kind != DiffLineKind.hunk;
    final lineStyle = RuyiTextStyles.mono.copyWith(
      color: fg,
      fontWeight: line.kind == DiffLineKind.fileHeader
          ? FontWeight.w600
          : FontWeight.normal,
    );
    final numStyle = RuyiTextStyles.mono.copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
      color: palette.textMuted.withValues(alpha: 0.75),
    );
    final plain = line.kind == DiffLineKind.fileHeader || line.kind == DiffLineKind.hunk;
    return Container(
      width: double.infinity,
      color: bg,
      padding: EdgeInsets.symmetric(
        horizontal: line.kind == DiffLineKind.hunk ? 6 : 4,
        vertical: line.kind == DiffLineKind.hunk ? 3 : 1,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showNumbers) ...[
            SizedBox(
              width: 26,
              child: Text(
                oldNo?.toString() ?? '',
                textAlign: TextAlign.right,
                style: numStyle,
              ),
            ),
            const SizedBox(width: 2),
            SizedBox(
              width: 26,
              child: Text(
                newNo?.toString() ?? '',
                textAlign: TextAlign.right,
                style: numStyle,
              ),
            ),
            const SizedBox(width: 6),
          ],
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: plain
                  ? Text(line.text, softWrap: false, style: lineStyle)
                  : Text.rich(
                      highlightCode(line.text, palette: palette, baseStyle: lineStyle),
                      softWrap: false,
                    ),
            ),
          ),
          if (onComment != null)
            InkWell(
              onTap: onComment,
              borderRadius: RuyiRadius.radiusXs,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 1),
                child: HugeIcon(
                  icon: HugeIcons.strokeRoundedCommentAdd01,
                  size: 12,
                  color: palette.textMuted,
                ),
              ),
            ),
          if (onRevert != null)
            InkWell(
              onTap: onRevert,
              borderRadius: RuyiRadius.radiusXs,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 1),
                child: HugeIcon(
                  icon: HugeIcons.strokeRoundedUndo,
                  size: 12,
                  color: palette.warning,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _FileTreeEntry {
  _FileTreeEntry({required this.name, required this.path, required this.isDir});

  final String name;
  final String path;
  final bool isDir;
  final Map<String, _FileTreeEntry> children = <String, _FileTreeEntry>{};
}

_FileTreeEntry _buildFileTree(List<WorkspaceFileEntity> files) {
  final root = _FileTreeEntry(name: '', path: '', isDir: true);
  for (final file in files) {
    final parts = file.path.split('/');
    var cur = root;
    var acc = '';
    for (var i = 0; i < parts.length; i++) {
      final part = parts[i];
      if (part.isEmpty) continue;
      acc = acc.isEmpty ? part : '$acc/$part';
      final isDir = i < parts.length - 1;
      cur = cur.children.putIfAbsent(
        part,
        () => _FileTreeEntry(name: part, path: acc, isDir: isDir),
      );
    }
  }
  return root;
}

List<({int depth, _FileTreeEntry node})> _visibleFileTree(
  _FileTreeEntry root,
  Set<String> collapsed,
) {
  final out = <({int depth, _FileTreeEntry node})>[];
  void walk(_FileTreeEntry node, int depth) {
    final kids = node.children.values.toList()
      ..sort((a, b) {
        if (a.isDir != b.isDir) return a.isDir ? -1 : 1;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    for (final kid in kids) {
      out.add((depth: depth, node: kid));
      if (kid.isDir && !collapsed.contains(kid.path)) {
        walk(kid, depth + 1);
      }
    }
  }

  walk(root, 0);
  return out;
}

class _FilesInspector extends StatefulWidget {
  const _FilesInspector();

  @override
  State<_FilesInspector> createState() => _FilesInspectorState();
}

class _FilesInspectorState extends State<_FilesInspector> {
  final TextEditingController _searchCtrl = TextEditingController();
  Timer? _debounce;
  List<WorkspaceFileEntity> _files = const <WorkspaceFileEntity>[];
  bool _loading = false;
  bool _everLoaded = false;
  String? _error;
  String _loadedRoot = '';
  String? _openedFile;
  final Set<String> _collapsedDirs = <String>{};

  @override
  void dispose() {
    _debounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _scheduleLoad(String root) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () => _load(root));
  }

  Future<void> _load(String root) async {
    _debounce?.cancel();
    if (!mounted) return;
    final query = _searchCtrl.text.trim();
    setState(() {
      _loading = true;
      _error = null;
      _loadedRoot = root;
      _everLoaded = true;
    });
    try {
      final files = await sl<WorkbenchRepository>().listWorkspaceFiles(
        root: root.isEmpty ? null : root,
        query: query.isEmpty ? null : query,
        limit: 200,
      );
      if (!mounted) return;
      setState(() {
        _files = files;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
        _files = const <WorkspaceFileEntity>[];
      });
    }
  }

  Future<String?> _promptPath(
    String title, {
    String initial = '',
    String hint = '',
  }) async {
    final result = await showDialog<String>(
      context: context,
      builder: (_) => _PathPromptDialog(
        title: title,
        initial: initial,
        hint: hint,
      ),
    );
    return (result == null || result.isEmpty) ? null : result;
  }

  Future<void> _createEntry(String root, {required bool isDir}) async {
    final rel = await _promptPath(
      isDir
          ? tr(context, en: 'New folder', zh: '新建文件夹')
          : tr(context, en: 'New file', zh: '新建文件'),
      hint: isDir ? 'src/components' : 'src/example.dart',
    );
    if (rel == null || !mounted) return;
    try {
      await sl<WorkbenchRepository>().createWorkspaceFile(
        root: root,
        path: rel,
        isDir: isDir,
      );
      if (!mounted) return;
      await _load(root);
      if (!isDir && mounted) setState(() => _openedFile = rel);
    } catch (e) {
      if (!mounted) return;
      RuyiToast.show(context, '$e', kind: RuyiToastKind.error);
    }
  }

  Future<void> _renameEntry(String root, String fromPath) async {
    final toPath = await _promptPath(
      tr(context, en: 'Rename / move', zh: '重命名 / 移动'),
      initial: fromPath,
    );
    if (toPath == null || toPath == fromPath || !mounted) return;
    try {
      await sl<WorkbenchRepository>().renameWorkspaceFile(
        root: root,
        from: fromPath,
        to: toPath,
      );
      if (!mounted) return;
      if (_openedFile == fromPath) setState(() => _openedFile = toPath);
      await _load(root);
    } catch (e) {
      if (!mounted) return;
      RuyiToast.show(context, '$e', kind: RuyiToastKind.error);
    }
  }

  Future<void> _deleteEntry(String root, String relPath) async {
    final ok = await showRuyiConfirmDialog(
      context,
      title: tr(context, en: 'Delete "$relPath"?', zh: '删除“$relPath”？'),
      message: tr(
        context,
        en: 'This permanently removes the file or directory from the workspace.',
        zh: '这将从工作区永久删除该文件或文件夹。',
      ),
      confirmLabel: context.l10n.deleteAction,
      danger: true,
    );
    if (!ok || !mounted) return;
    try {
      await sl<WorkbenchRepository>().deleteWorkspaceFile(root: root, path: relPath);
      if (!mounted) return;
      if (_openedFile == relPath) setState(() => _openedFile = null);
      await _load(root);
    } catch (e) {
      if (!mounted) return;
      RuyiToast.show(context, '$e', kind: RuyiToastKind.error);
    }
  }

  Color _gitBadgeColor(RuyiPalette palette, String status) {
    if (status.contains('D')) return palette.error;
    if (status.contains('A') || status.contains('?')) return palette.success;
    return palette.warning;
  }

  String _gitBadgeLetter(String status) {
    if (status.contains('?')) return 'U';
    if (status.contains('A')) return 'A';
    if (status.contains('D')) return 'D';
    if (status.contains('M')) return 'M';
    return status.isEmpty ? '' : status.substring(0, 1);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final activeSession = context.select<WorkbenchBloc, SessionEntity?>((b) {
      final id = b.state.activeSessionId;
      if (id == null) return null;
      for (final s in b.state.sessions) {
        if (s.sessionId == id) return s;
      }
      return null;
    });
    final gitFiles = context.select<WorkbenchBloc, Map<String, String>>((b) {
      final status = b.state.gitStatus;
      if (status == null || status.files.isEmpty) return const <String, String>{};
      return {for (final f in status.files) f.path: f.status};
    });
    final hostRoot = context.select((HostBloc b) => b.state.workspaceRoot);
    final root = activeSession != null && activeSession.workspaceRoots.isNotEmpty
        ? activeSession.workspaceRoots.first
        : hostRoot;

    if (_openedFile != null) {
      return InspectorFileViewer(
        workspaceRoot: root,
        relativePath: _openedFile!,
        onBack: () => setState(() => _openedFile = null),
      );
    }

    if ((!_everLoaded || root != _loadedRoot) && !_loading) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _load(root);
      });
    }
    return Column(
      children: [
        Container(
          color: palette.bgSidebar.withValues(alpha: 0.55),
          padding: const EdgeInsets.fromLTRB(RuyiSpace.sm, RuyiSpace.sm, 6, RuyiSpace.sm),
          child: Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 28,
                  child: TextField(
                    controller: _searchCtrl,
                    onChanged: (_) => _scheduleLoad(root),
                    style: RuyiTextStyles.caption.copyWith(color: palette.textPrimary),
                    decoration: InputDecoration(
                      hintText: tr(context, en: 'Filter files…', zh: '筛选文件…'),
                      hintStyle: RuyiTextStyles.caption.copyWith(color: palette.textMuted),
                      isDense: true,
                      filled: true,
                      fillColor: palette.bgCanvas,
                      prefixIcon: Padding(
                        padding: const EdgeInsets.only(left: 8, right: 4),
                        child: HugeIcon(
                          icon: HugeIcons.strokeRoundedSearch01,
                          size: 13,
                          color: palette.textMuted,
                        ),
                      ),
                      prefixIconConstraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: RuyiRadius.radiusMd,
                        borderSide: BorderSide(
                          color: palette.borderHairline.withValues(alpha: 0.9),
                        ),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: RuyiRadius.radiusMd,
                        borderSide: BorderSide(color: palette.accent, width: 1.25),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                tooltip: tr(context, en: 'New file', zh: '新建文件'),
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                padding: EdgeInsets.zero,
                icon: HugeIcon(
                  icon: HugeIcons.strokeRoundedFileAdd,
                  size: 14,
                  color: palette.textSecondary,
                ),
                onPressed: root.isEmpty ? null : () => _createEntry(root, isDir: false),
              ),
              IconButton(
                tooltip: tr(context, en: 'New folder', zh: '新建文件夹'),
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                padding: EdgeInsets.zero,
                icon: HugeIcon(
                  icon: HugeIcons.strokeRoundedFolderAdd,
                  size: 14,
                  color: palette.textSecondary,
                ),
                onPressed: root.isEmpty ? null : () => _createEntry(root, isDir: true),
              ),
              IconButton(
                tooltip: tr(context, en: 'Refresh', zh: '刷新'),
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                padding: EdgeInsets.zero,
                icon: HugeIcon(
                  icon: HugeIcons.strokeRoundedRefresh,
                  size: 13.5,
                  color: palette.textSecondary,
                ),
                onPressed: () => _load(root),
              ),
            ],
          ),
        ),
        if (root.isNotEmpty)
          Container(
            color: palette.bgSidebar.withValues(alpha: 0.3),
            padding: const EdgeInsets.fromLTRB(RuyiSpace.md, 0, RuyiSpace.md, 6),
            child: Row(
              children: [
                HugeIcon(
                  icon: HugeIcons.strokeRoundedFolder01,
                  size: 12.5,
                  color: palette.textMuted,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Tooltip(
                    message: root,
                    child: Text(
                      p.basename(root).isEmpty ? root : p.basename(root),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: RuyiTextStyles.caption.copyWith(
                        fontWeight: FontWeight.w600,
                        color: palette.textSecondary,
                      ),
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(
                    color: palette.bgSubtle,
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Text(
                    '${_files.length}',
                    style: RuyiTextStyles.caption.copyWith(
                      color: palette.textMuted,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
          ),
        Divider(height: 1, color: palette.borderHairline.withValues(alpha: 0.75)),
        Expanded(
          child: _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(RuyiSpace.lg),
                    child: Container(
                      padding: const EdgeInsets.all(RuyiSpace.md),
                      decoration: BoxDecoration(
                        color: palette.errorBg,
                        borderRadius: RuyiRadius.radiusMd,
                        border: Border.all(
                          color: palette.errorBorder.withValues(alpha: 0.65),
                        ),
                      ),
                      child: Text(
                        _error!,
                        textAlign: TextAlign.center,
                        style: RuyiTextStyles.caption.copyWith(color: palette.error),
                      ),
                    ),
                  ),
                )
              : _loading && _files.isEmpty
                  ? Center(
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: palette.accent,
                        ),
                      ),
                    )
                  : _files.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(RuyiSpace.xl),
                            child: _InspectorSectionCard(
                              padding: const EdgeInsets.all(RuyiSpace.lg),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  HugeIcon(
                                    icon: HugeIcons.strokeRoundedFolder01,
                                    size: 20,
                                    color: palette.textMuted,
                                  ),
                                  const SizedBox(height: RuyiSpace.sm),
                                  Text(
                                    root.isEmpty
                                        ? tr(context, en: 'Open a workspace first', zh: '请先打开工作区')
                                        : tr(context, en: 'No matching files', zh: '没有匹配的文件'),
                                    textAlign: TextAlign.center,
                                    style: RuyiTextStyles.caption.copyWith(
                                      color: palette.textMuted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        )
                      : Builder(
                          builder: (context) {
                            final hasQuery = _searchCtrl.text.trim().isNotEmpty;
                            final entries = _visibleFileTree(
                              _buildFileTree(_files),
                              hasQuery ? const <String>{} : _collapsedDirs,
                            );
                            return ListView.builder(
                              padding: const EdgeInsets.fromLTRB(6, 6, 6, RuyiSpace.md),
                              itemCount: entries.length,
                              itemBuilder: (context, i) {
                                final entry = entries[i];
                                final node = entry.node;
                                final collapsed = _collapsedDirs.contains(node.path);
                                final gitStatus = node.isDir ? null : gitFiles[node.path];
                                return _FileTreeRow(
                                  node: node,
                                  depth: entry.depth,
                                  collapsed: collapsed,
                                  gitStatus: gitStatus,
                                  gitBadgeColor: gitStatus != null
                                      ? _gitBadgeColor(palette, gitStatus)
                                      : null,
                                  gitBadgeLetter:
                                      gitStatus != null ? _gitBadgeLetter(gitStatus) : null,
                                  onTap: node.isDir
                                      ? () => setState(() {
                                            if (!_collapsedDirs.remove(node.path)) {
                                              _collapsedDirs.add(node.path);
                                            }
                                          })
                                      : () => setState(() => _openedFile = node.path),
                                  onAddReference: () {
                                    context.read<WorkbenchBloc>().add(
                                          WorkbenchDraftAppended('@${node.path} '),
                                        );
                                    RuyiToast.show(
                                      context,
                                      tr(
                                        context,
                                        en: 'Reference added to composer',
                                        zh: '已把引用添加到输入框',
                                      ),
                                      kind: RuyiToastKind.success,
                                    );
                                  },
                                  onRename: () => _renameEntry(root, node.path),
                                  onDelete: () => _deleteEntry(root, node.path),
                                );
                              },
                            );
                          },
                        ),
        ),
      ],
    );
  }
}

class _FileTreeRow extends StatefulWidget {
  const _FileTreeRow({
    required this.node,
    required this.depth,
    required this.collapsed,
    required this.onTap,
    required this.onAddReference,
    required this.onRename,
    required this.onDelete,
    this.gitStatus,
    this.gitBadgeColor,
    this.gitBadgeLetter,
  });

  final _FileTreeEntry node;
  final int depth;
  final bool collapsed;
  final String? gitStatus;
  final Color? gitBadgeColor;
  final String? gitBadgeLetter;
  final VoidCallback onTap;
  final VoidCallback onAddReference;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  @override
  State<_FileTreeRow> createState() => _FileTreeRowState();
}

class _FileTreeRowState extends State<_FileTreeRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final node = widget.node;
    final gitColor = widget.gitBadgeColor;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          height: 24,
          duration: RuyiMotion.effective(context, RuyiMotion.instant),
          decoration: BoxDecoration(
            color: _hovered ? palette.bgHover.withValues(alpha: 0.55) : Colors.transparent,
            borderRadius: RuyiRadius.radiusSm,
          ),
          padding: EdgeInsets.fromLTRB(
            6 + widget.depth * 10.0,
            0,
            4,
            0,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              if (node.isDir) ...[
                HugeIcon(
                  icon: widget.collapsed
                      ? HugeIcons.strokeRoundedArrowRight01
                      : HugeIcons.strokeRoundedArrowDown01,
                  size: 11.5,
                  color: palette.textMuted,
                ),
                const SizedBox(width: 2),
                HugeIcon(
                  icon: widget.collapsed
                      ? HugeIcons.strokeRoundedFolder01
                      : HugeIcons.strokeRoundedFolder02,
                  size: 13,
                  color: palette.textSecondary,
                ),
              ] else ...[
                const SizedBox(width: 13.5),
                HugeIcon(
                  icon: HugeIcons.strokeRoundedFile02,
                  size: 12.5,
                  color: gitColor ?? palette.textMuted,
                ),
              ],
              const SizedBox(width: 5),
              Expanded(
                child: Tooltip(
                  message: node.path,
                  child: Text(
                    node.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: (node.isDir ? RuyiTextStyles.caption : RuyiTextStyles.mono).copyWith(
                      fontSize: node.isDir ? 11.5 : 11,
                      fontWeight: node.isDir ? FontWeight.w500 : FontWeight.w400,
                      color: gitColor ??
                          (node.isDir ? palette.textPrimary : palette.textPrimary.withValues(alpha: 0.9)),
                    ),
                  ),
                ),
              ),
              if (widget.gitBadgeLetter != null && gitColor != null)
                Container(
                  margin: const EdgeInsets.only(right: 4),
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 0.5),
                  decoration: BoxDecoration(
                    color: gitColor.withValues(alpha: 0.14),
                    borderRadius: RuyiRadius.radiusXs,
                  ),
                  child: Text(
                    widget.gitBadgeLetter!,
                    style: RuyiTextStyles.caption.copyWith(
                      fontWeight: FontWeight.w700,
                      color: gitColor,
                    ),
                  ),
                ),
              if (_hovered && !node.isDir)
                Tooltip(
                  message: tr(context, en: 'Add @ reference', zh: '添加 @ 引用'),
                  child: InkWell(
                    borderRadius: RuyiRadius.radiusXs,
                    onTap: widget.onAddReference,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                      child: Text(
                        '@',
                        style: RuyiTextStyles.caption.copyWith(
                          fontWeight: FontWeight.w600,
                          color: palette.accent,
                        ),
                      ),
                    ),
                  ),
                ),
              if (_hovered)
                PopupMenuButton<String>(
                  tooltip: tr(context, en: 'Actions', zh: '操作'),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 20, minHeight: 20),
                  icon: HugeIcon(
                    icon: HugeIcons.strokeRoundedMoreHorizontal,
                    size: 13,
                    color: palette.textSecondary,
                  ),
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: 'rename',
                      child: Text(tr(context, en: 'Rename / move', zh: '重命名 / 移动')),
                    ),
                    PopupMenuItem(
                      value: 'delete',
                      child: Text(
                        context.l10n.deleteAction,
                        style: TextStyle(color: palette.error),
                      ),
                    ),
                  ],
                  onSelected: (act) {
                    if (act == 'rename') {
                      widget.onRename();
                    } else if (act == 'delete') {
                      widget.onDelete();
                    }
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PathPromptDialog extends StatefulWidget {
  const _PathPromptDialog({
    required this.title,
    this.initial = '',
    this.hint = '',
  });

  final String title;
  final String initial;
  final String hint;

  @override
  State<_PathPromptDialog> createState() => _PathPromptDialogState();
}

class _PathPromptDialogState extends State<_PathPromptDialog> {
  late final TextEditingController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initial);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title, style: RuyiTextStyles.section),
      content: TextField(
        controller: _ctrl,
        autofocus: true,
        style: RuyiTextStyles.mono,
        decoration: InputDecoration(hintText: widget.hint, isDense: true),
        onSubmitted: (v) => Navigator.of(context).pop(v.trim()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.l10n.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_ctrl.text.trim()),
          child: Text(context.l10n.save),
        ),
      ],
    );
  }
}

class _CommitMessageDialog extends StatefulWidget {
  const _CommitMessageDialog();

  @override
  State<_CommitMessageDialog> createState() => _CommitMessageDialogState();
}

class _CommitMessageDialogState extends State<_CommitMessageDialog> {
  final TextEditingController _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(
        tr(context, en: 'Commit workspace changes', zh: '提交工作区更改'),
        style: RuyiTextStyles.title,
      ),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tr(
                context,
                en: 'Stages and commits all uncommitted changes in this session workspace. Review the Uncommitted diff first.',
                zh: '将暂存并提交此会话工作区内的全部未提交改动；请先用「未提交」Diff 审查。',
              ),
              style: RuyiTextStyles.bodySmall.copyWith(color: context.palette.textSecondary),
            ),
            const SizedBox(height: RuyiSpace.md),
            TextField(
              controller: _ctrl,
              autofocus: true,
              minLines: 2,
              maxLines: 4,
              decoration: InputDecoration(
                hintText: tr(context, en: 'Commit message', zh: '提交信息'),
                isDense: true,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.l10n.cancel),
        ),
        FilledButton(
          onPressed: () {
            final message = _ctrl.text.trim();
            if (message.isEmpty) return;
            Navigator.of(context).pop(message);
          },
          child: Text(tr(context, en: 'Commit', zh: '提交')),
        ),
      ],
    );
  }
}

class _JobsInspector extends StatefulWidget {
  const _JobsInspector();

  @override
  State<_JobsInspector> createState() => _JobsInspectorState();
}

class _JobsInspectorState extends State<_JobsInspector> {
  final TextEditingController _stdinCtrl = TextEditingController();
  final ScrollController _outputScroll = ScrollController();
  bool _appendNewline = true;
  int _lastOutputLength = -1;

  @override
  void dispose() {
    _stdinCtrl.dispose();
    _outputScroll.dispose();
    super.dispose();
  }

  void _sendCustom(String jobId) {
    final raw = _stdinCtrl.text;
    if (raw.isEmpty) return;
    _stdinCtrl.clear();
    context.read<WorkbenchBloc>().add(
          WorkbenchJobInputSent(
            jobId: jobId,
            data: _appendNewline ? '$raw\n' : raw,
          ),
        );
  }

  void _sendRaw(String jobId, String data) {
    context.read<WorkbenchBloc>().add(
          WorkbenchJobInputSent(jobId: jobId, data: data),
        );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = context.l10n;
    return BlocBuilder<WorkbenchBloc, WorkbenchState>(
      buildWhen: (pState, nState) =>
          pState.jobs != nState.jobs ||
          pState.activeJobId != nState.activeJobId ||
          pState.activeJobOutput != nState.activeJobOutput,
      builder: (context, state) {
        final activeId = state.activeJobId;
        return Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(RuyiSpace.md),
                children: [
                  if (state.jobs.isEmpty)
                    _InspectorSectionCard(
                      padding: const EdgeInsets.all(RuyiSpace.lg),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          HugeIcon(
                            icon: HugeIcons.strokeRoundedCpu,
                            size: 20,
                            color: palette.textMuted,
                          ),
                          const SizedBox(height: RuyiSpace.sm),
                          Text(
                            l10n.noBackgroundJobs,
                            textAlign: TextAlign.center,
                            style: RuyiTextStyles.caption.copyWith(color: palette.textMuted),
                          ),
                        ],
                      ),
                    ),
                  for (final job in state.jobs)
                    Builder(
                      builder: (context) {
                        final isSelected = job.jobId == activeId;
                        final statusColor = job.status == 'running'
                            ? palette.warning
                            : (job.status == 'exited' ? palette.success : palette.textMuted);
                        final statusLabel = switch (job.status) {
                          'running' => tr(context, en: 'running', zh: '运行中'),
                          'exited' => tr(context, en: 'exited', zh: '已结束'),
                          'killed' => tr(context, en: 'killed', zh: '已终止'),
                          _ => job.status,
                        };
                        return Container(
                          key: ValueKey(job.jobId),
                          margin: const EdgeInsets.only(bottom: RuyiSpace.sm),
                          decoration: BoxDecoration(
                            color: isSelected
                                ? palette.bgSubtle.withValues(alpha: 0.75)
                                : palette.bgSubtle.withValues(alpha: 0.35),
                            borderRadius: RuyiRadius.radiusMd,
                            border: Border.all(
                              color: isSelected
                                  ? palette.accent.withValues(alpha: 0.45)
                                  : palette.borderHairline.withValues(alpha: 0.8),
                            ),
                          ),
                          child: InkWell(
                            borderRadius: RuyiRadius.radiusMd,
                            onTap: () => context
                                .read<WorkbenchBloc>()
                                .add(WorkbenchJobOutputRequested(job.jobId)),
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Container(
                                        width: 12,
                                        height: 12,
                                        alignment: Alignment.center,
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: statusColor.withValues(alpha: 0.16),
                                        ),
                                        child: Container(
                                          width: 6,
                                          height: 6,
                                          decoration: BoxDecoration(
                                            color: statusColor,
                                            shape: BoxShape.circle,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Expanded(
                                        child: Text(
                                          job.jobId,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: RuyiTextStyles.mono.copyWith(
                                            fontWeight: FontWeight.w600,
                                            color: palette.textPrimary,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 1.5,
                                        ),
                                        decoration: BoxDecoration(
                                          color: statusColor.withValues(alpha: 0.12),
                                          borderRadius: BorderRadius.circular(99),
                                        ),
                                        child: Text(
                                          statusLabel,
                                          style: RuyiTextStyles.caption.copyWith(
                                            fontWeight: FontWeight.w600,
                                            color: statusColor,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 5),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          job.command,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: RuyiTextStyles.mono.copyWith(
                                            color: palette.textSecondary,
                                          ),
                                        ),
                                      ),
                                      TextButton(
                                        style: TextButton.styleFrom(
                                          minimumSize: Size.zero,
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 2,
                                          ),
                                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                        ),
                                        onPressed: () => context
                                            .read<WorkbenchBloc>()
                                            .add(WorkbenchJobOutputRequested(job.jobId)),
                                        child: Text(
                                          l10n.outputAction,
                                          style: RuyiTextStyles.caption.copyWith(
                                            color: palette.accent,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                      if (job.status == 'running')
                                        TextButton(
                                          style: TextButton.styleFrom(
                                            minimumSize: Size.zero,
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 6,
                                              vertical: 2,
                                            ),
                                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                            foregroundColor: palette.error,
                                          ),
                                          onPressed: () => context
                                              .read<WorkbenchBloc>()
                                              .add(WorkbenchJobKilled(job.jobId)),
                                          child: Text(
                                            l10n.killAction,
                                            style: RuyiTextStyles.caption.copyWith(
                                              color: palette.error,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  if (state.activeJobOutput != null) ...[
                    const SizedBox(height: RuyiSpace.xs),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${l10n.outputAction} (${activeId ?? ''})',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: RuyiTextStyles.caption.copyWith(
                              fontWeight: FontWeight.w600,
                              color: palette.textSecondary,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: l10n.copy,
                          visualDensity: VisualDensity.compact,
                          constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                          padding: EdgeInsets.zero,
                          icon: HugeIcon(
                            icon: HugeIcons.strokeRoundedCopy01,
                            size: 13.5,
                            color: palette.textSecondary,
                          ),
                          onPressed: () {
                            Clipboard.setData(
                              ClipboardData(text: state.activeJobOutput!.content),
                            );
                            RuyiToast.show(
                              context,
                              l10n.copied,
                              kind: RuyiToastKind.success,
                            );
                          },
                        ),
                        if (activeId != null)
                          IconButton(
                            tooltip: l10n.refreshOutput,
                            visualDensity: VisualDensity.compact,
                            constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                            padding: EdgeInsets.zero,
                            icon: HugeIcon(
                              icon: HugeIcons.strokeRoundedRefresh,
                              size: 13.5,
                              color: palette.textSecondary,
                            ),
                            onPressed: () => context
                                .read<WorkbenchBloc>()
                                .add(WorkbenchJobOutputRequested(activeId)),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Builder(builder: (context) {
                      final content = state.activeJobOutput!.content.isEmpty
                          ? l10n.emptyOutput
                          : state.activeJobOutput!.content;
                      if (content.length != _lastOutputLength) {
                        _lastOutputLength = content.length;
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (_outputScroll.hasClients) {
                            _outputScroll.jumpTo(
                              _outputScroll.position.maxScrollExtent,
                            );
                          }
                        });
                      }
                      return Container(
                        constraints: const BoxConstraints(maxHeight: 280),
                        width: double.infinity,
                        padding: const EdgeInsets.all(RuyiSpace.sm),
                        decoration: BoxDecoration(
                          color: palette.bgCode,
                          border: Border.all(
                            color: palette.borderHairline.withValues(alpha: 0.9),
                          ),
                          borderRadius: RuyiRadius.radiusMd,
                        ),
                        child: SingleChildScrollView(
                          controller: _outputScroll,
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: SelectableText.rich(
                              AnsiParser.toTextSpan(
                                content,
                                baseStyle: RuyiTextStyles.mono.copyWith(
                                  color: palette.textPrimary,
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    }),
                  ],
                ],
              ),
            ),
            if (activeId != null) ...[
              Divider(height: 1, color: palette.borderHairline.withValues(alpha: 0.75)),
              Container(
                color: palette.bgSidebar.withValues(alpha: 0.6),
                padding: const EdgeInsets.fromLTRB(
                  RuyiSpace.sm,
                  RuyiSpace.sm,
                  RuyiSpace.sm,
                  RuyiSpace.sm,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        _TermKey(
                          label: 'Ctrl+C',
                          onTap: () => _sendRaw(activeId, '\x03'),
                        ),
                        _TermKey(
                          label: 'Tab',
                          onTap: () => _sendRaw(activeId, '\t'),
                        ),
                        _TermKey(
                          label: '↑',
                          onTap: () => _sendRaw(activeId, '\x1b[A'),
                        ),
                        _TermKey(
                          label: '↓',
                          onTap: () => _sendRaw(activeId, '\x1b[B'),
                        ),
                        _TermKey(
                          label: 'Esc',
                          onTap: () => _sendRaw(activeId, '\x1b'),
                        ),
                        _TermKey(
                          label: tr(context, en: '↵ newline', zh: '↵ 换行'),
                          selected: _appendNewline,
                          onTap: () => setState(() => _appendNewline = !_appendNewline),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: SizedBox(
                            height: 30,
                            child: TextField(
                              controller: _stdinCtrl,
                              onSubmitted: (_) => _sendCustom(activeId),
                              style: RuyiTextStyles.mono.copyWith(color: palette.textPrimary),
                              decoration: InputDecoration(
                                hintText: l10n.sendStdinHint,
                                hintStyle: RuyiTextStyles.caption.copyWith(
                                  color: palette.textMuted,
                                ),
                                isDense: true,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 7,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        FilledButton(
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(0, 30),
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            textStyle: RuyiTextStyles.caption.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          onPressed: () => _sendCustom(activeId),
                          child: Text(l10n.sendAction),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _TermKey extends StatefulWidget {
  const _TermKey({
    required this.label,
    required this.onTap,
    this.selected = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool selected;

  @override
  State<_TermKey> createState() => _TermKeyState();
}

class _TermKeyState extends State<_TermKey> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final bg = widget.selected
        ? palette.accentSoft
        : (_hovered ? palette.bgHover : palette.bgCanvas);
    final border = widget.selected
        ? palette.accent.withValues(alpha: 0.45)
        : palette.borderHairline;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: RuyiMotion.effective(context, RuyiMotion.instant),
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: RuyiRadius.radiusXs,
            border: Border.all(color: border),
          ),
          child: Text(
            widget.label,
            style: RuyiTextStyles.mono.copyWith(
              color: widget.selected ? palette.accent : palette.textSecondary,
              fontWeight: widget.selected ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
        ),
      ),
    );
  }
}
