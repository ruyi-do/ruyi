part of '../inspector_shell.dart';

String _shortSnapshotId(String id) {
  if (id.length <= 13) return id;
  return '${id.substring(0, 7)}…${id.substring(id.length - 4)}';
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
    } catch (e) {
      debugPrint('review comments reload failed: $e');
    }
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
          pState.session.stagedRevertSeq != nState.session.stagedRevertSeq ||
          pState.session.lastPreSnapId != nState.session.lastPreSnapId ||
          pState.session.lastPreSnapSeq != nState.session.lastPreSnapSeq ||
          pState.session.snapshots != nState.session.snapshots ||
          pState.session.activeDiff != nState.session.activeDiff ||
          pState.session.diffScope != nState.session.diffScope ||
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
        final diff = state.session.activeDiff;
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

        final showRevertRow =
            state.session.lastPreSnapId != null || state.session.stagedRevertSeq != null;

        return Column(
          children: [
            Container(
              width: double.infinity,
              color: palette.bgSidebar.withValues(alpha: 0.5),
              padding: const EdgeInsets.fromLTRB(RuyiSpace.md, RuyiSpace.sm, RuyiSpace.md, RuyiSpace.sm),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            if (isRealSession &&
                                activeWorktree != null &&
                                activeWorktree.exists &&
                                activeWorktree.ahead > 0)
                              OutlinedButton(
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(0, 28),
                                  padding: const EdgeInsets.symmetric(horizontal: 8),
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
                                state.session.stagedRevertSeq == null &&
                                state.session.lastPreSnapId != null)
                              OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(0, 28),
                                  padding: const EdgeInsets.symmetric(horizontal: 8),
                                  side: BorderSide(color: palette.borderHairline),
                                  foregroundColor: palette.textPrimary,
                                  backgroundColor: palette.bgCanvas,
                                  textStyle: RuyiTextStyles.caption.copyWith(fontWeight: FontWeight.w500),
                                  shape: RoundedRectangleBorder(borderRadius: RuyiRadius.radiusMd),
                                ),
                                onPressed: () => context.read<WorkbenchBloc>().add(
                                      WorkbenchStageRevertRequested(
                                        snapshotId: state.session.lastPreSnapId,
                                        targetSeq: state.session.lastPreSnapSeq,
                                      ),
                                    ),
                                icon: HugeIcon(
                                  icon: RuyiIcons.undo,
                                  size: 13,
                                  color: palette.textSecondary,
                                ),
                                label: Text(l10n.stageUndo),
                              ),
                            if (state.session.stagedRevertSeq != null) ...[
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
                                  padding: const EdgeInsets.symmetric(horizontal: 8),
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
                      ),
                      const SizedBox(width: 8),
                      Tooltip(
                        message: canCommit
                            ? tr(context, en: 'Commit workspace changes', zh: '提交工作区更改')
                            : tr(context, en: 'No uncommitted changes to commit', zh: '没有可提交的未提交改动'),
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(0, 28),
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            backgroundColor: palette.accent,
                            foregroundColor: Theme.of(context).colorScheme.onPrimary,
                            disabledBackgroundColor: palette.bgSubtle,
                            disabledForegroundColor: palette.textMuted,
                            textStyle: RuyiTextStyles.caption.copyWith(fontWeight: FontWeight.w600),
                            shape: RoundedRectangleBorder(borderRadius: RuyiRadius.radiusMd),
                          ),
                          onPressed: canCommit ? () => _openCommitDialog(context) : null,
                          child: Text(tr(context, en: 'Commit changes', zh: '提交更改')),
                        ),
                      ),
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
                                padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
                                decoration: BoxDecoration(
                                  color: state.session.diffScope == opt.$1
                                      ? palette.bgCanvas
                                      : Colors.transparent,
                                  borderRadius: RuyiRadius.radiusSm,
                                  boxShadow: state.session.diffScope == opt.$1
                                      ? context.tokens.elevationLow
                                      : null,
                                ),
                                child: Text(
                                  opt.$2,
                                  textAlign: TextAlign.center,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: RuyiTextStyles.caption.copyWith(
                                    fontWeight: state.session.diffScope == opt.$1
                                        ? FontWeight.w600
                                        : FontWeight.w400,
                                    color: state.session.diffScope == opt.$1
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
                              vertical: 8,
                            ),
                            child: Row(
                              children: [
                                HugeIcon(
                                  icon: _snapshotsExpanded
                                      ? RuyiIcons.chevronDown
                                      : RuyiIcons.chevronRight,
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
                                    borderRadius: BorderRadius.circular(RuyiRadius.pill),
                                  ),
                                  child: Text(
                                    '${state.session.snapshots.length}',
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
                          if (state.session.snapshots.isEmpty)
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
                                  for (final snap in state.session.snapshots.reversed.take(12))
                                    Container(
                                      key: ValueKey(snap.snapshotId),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 4,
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
                                                Tooltip(
                                                  message: snap.snapshotId,
                                                  child: InkWell(
                                                    borderRadius: RuyiRadius.radiusXs,
                                                    onTap: () {
                                                      Clipboard.setData(ClipboardData(text: snap.snapshotId));
                                                      RuyiToast.show(
                                                        context,
                                                        tr(context, en: 'Snapshot ID copied', zh: '已复制快照 ID'),
                                                        kind: RuyiToastKind.success,
                                                        duration: const Duration(milliseconds: 1400),
                                                      );
                                                    },
                                                    child: Text(
                                                      _shortSnapshotId(snap.snapshotId),
                                                      maxLines: 1,
                                                      overflow: TextOverflow.ellipsis,
                                                      style: RuyiTextStyles.mono.copyWith(
                                                        color: palette.textMuted,
                                                      ),
                                                    ),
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
                            message: '${diff.fromSnapshotId} → ${diff.toSnapshotId}',
                            child: Text(
                              '${_shortSnapshotId(diff.fromSnapshotId)} → ${_shortSnapshotId(diff.toSnapshotId)}',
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
                              icon: RuyiIcons.warning,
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
                      InspectorEmptyState(
                        icon: RuyiIcons.fileDiff,
                        title: l10n.noFileDifferences,
                        description: tr(
                          context,
                          en: 'Switch scope above or select another snapshot to compare.',
                          zh: '可切换上方范围或选择其他快照进行对比。',
                        ),
                        actions: [
                          OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(0, 28),
                              padding: const EdgeInsets.symmetric(horizontal: 12),
                              side: BorderSide(color: palette.borderHairline),
                              foregroundColor: palette.accent,
                              textStyle: RuyiTextStyles.caption.copyWith(fontWeight: FontWeight.w600),
                              shape: RoundedRectangleBorder(borderRadius: RuyiRadius.radiusMd),
                            ),
                            onPressed: () {
                              final nextScope = state.session.diffScope == 'worktree'
                                  ? 'session'
                                  : 'worktree';
                              setState(() => _selectedFile = null);
                              context
                                  .read<WorkbenchBloc>()
                                  .add(WorkbenchDiffScopeChanged(scope: nextScope));
                            },
                            child: Text(
                              state.session.diffScope == 'worktree'
                                  ? tr(context, en: 'View session changes', zh: '查看本会话变更')
                                  : tr(context, en: 'View uncommitted', zh: '查看未提交变更'),
                            ),
                          ),
                        ],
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
                                          icon: RuyiIcons.fileAdd,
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
                                                fontSize: 11.5,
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
                    InspectorEmptyState(
                      icon: RuyiIcons.fileDiff,
                      title: l10n.noFileDifferences,
                      description: tr(
                        context,
                        en: 'Switch scope above or select another snapshot to compare.',
                        zh: '可切换上方范围或选择其他快照进行对比。',
                      ),
                      actions: [
                        OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 28),
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            side: BorderSide(color: palette.borderHairline),
                            foregroundColor: palette.accent,
                            textStyle: RuyiTextStyles.caption.copyWith(fontWeight: FontWeight.w600),
                            shape: RoundedRectangleBorder(borderRadius: RuyiRadius.radiusMd),
                          ),
                          onPressed: () {
                            final nextScope = state.session.diffScope == 'worktree'
                                ? 'session'
                                : 'worktree';
                            setState(() => _selectedFile = null);
                            context
                                .read<WorkbenchBloc>()
                                .add(WorkbenchDiffScopeChanged(scope: nextScope));
                          },
                          child: Text(
                            state.session.diffScope == 'worktree'
                                ? tr(context, en: 'View session changes', zh: '查看本会话变更')
                                : tr(context, en: 'View uncommitted', zh: '查看未提交变更'),
                          ),
                        ),
                      ],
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
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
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
            borderRadius: BorderRadius.circular(RuyiRadius.pill),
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
    final numbered = sec.numberedLines;
    var firstLineNo = 1;
    for (final nl in numbered) {
      final n = nl.newNumber ?? nl.oldNumber;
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
            padding: const EdgeInsets.fromLTRB(6, 4, 4, 4),
            child: Row(
              children: [
                InkWell(
                  onTap: () => setState(() => _collapsed = !_collapsed),
                  borderRadius: RuyiRadius.radiusXs,
                  child: Padding(
                    padding: const EdgeInsets.all(2),
                    child: HugeIcon(
                      icon: _collapsed
                          ? RuyiIcons.chevronRight
                          : RuyiIcons.chevronDown,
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
                    icon: RuyiIcons.more,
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
                      onCommand: widget.onAddComment,
                    )
                  : SelectionArea(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (var i = 0; i < visibleLines.length; i++)
                            _DiffLineRow(
                              line: visibleLines[i].line,
                              oldNo: visibleLines[i].oldNumber,
                              newNo: visibleLines[i].newNumber,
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
                            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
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
                              icon: RuyiIcons.newChat,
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
                              icon: RuyiIcons.delete,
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
    required this.onCommand,
  });

  final DiffFileSection section;
  final ValueChanged<int?> onCommand;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];

    Widget buildCell(NumberedDiffLine? numbered) {
      if (numbered == null) return const SizedBox(height: 18);
      return _DiffLineRow(
        line: numbered.line,
        oldNo: numbered.oldNumber,
        newNo: numbered.newNumber,
      );
    }

    for (final row in section.toSplitRows()) {
      if (row.isHunk) {
        final line = row.left!.line;
        rows.add(_DiffLineRow(
          line: line,
          onComment: () => onCommand(
            int.tryParse(
              RegExp(r'^@@ -\d+(?:,\d+)? \+(\d+)')
                      .firstMatch(line.text)
                      ?.group(1) ??
                  '',
            ),
          ),
        ));
        continue;
      }
      rows.add(Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: buildCell(row.left)),
          const SizedBox(width: 4),
          Expanded(child: buildCell(row.right)),
        ],
      ));
    }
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
        vertical: line.kind == DiffLineKind.hunk ? 4 : 1,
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
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                child: HugeIcon(
                  icon: RuyiIcons.newChat,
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
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                child: HugeIcon(
                  icon: RuyiIcons.undo,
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
