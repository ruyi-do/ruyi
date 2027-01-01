part of '../inspector_shell.dart';

String _shortSnapshotId(String id) {
  if (id.length <= 13) return id;
  return '${id.substring(0, 7)}…${id.substring(id.length - 4)}';
}

final RegExp _reviewHunkNewStartRe = RegExp(r'^@@ -\d+(?:,\d+)? \+(\d+)');

int? _parseHunkNewStart(String text) =>
    int.tryParse(_reviewHunkNewStartRe.firstMatch(text)?.group(1) ?? '');

sealed class _ReviewDiffEntry {
  const _ReviewDiffEntry();
}

final class _ReviewFileHeaderEntry extends _ReviewDiffEntry {
  const _ReviewFileHeaderEntry({
    required this.section,
    required this.collapsed,
    required this.hasBody,
    required this.hasComments,
    required this.firstLineNo,
  });

  final DiffFileSection section;
  final bool collapsed;
  final bool hasBody;
  final bool hasComments;
  final int firstLineNo;

  bool get isStandalone => !hasBody && !hasComments;
}

final class _ReviewUnifiedLineEntry extends _ReviewDiffEntry {
  const _ReviewUnifiedLineEntry({
    required this.section,
    required this.numberedLine,
    required this.rawLineIndex,
    required this.rowIndex,
    required this.hunkStartLine,
    required this.isFirstInBody,
    required this.isLastInBody,
    required this.isLastInCard,
  });

  final DiffFileSection section;
  final NumberedDiffLine numberedLine;
  final int rawLineIndex;
  final int rowIndex;
  final int? hunkStartLine;
  final bool isFirstInBody;
  final bool isLastInBody;
  final bool isLastInCard;
}

final class _ReviewSplitLineEntry extends _ReviewDiffEntry {
  const _ReviewSplitLineEntry({
    required this.section,
    required this.row,
    required this.rowIndex,
    required this.hunkStartLine,
    required this.isFirstInBody,
    required this.isLastInBody,
    required this.isLastInCard,
  });

  final DiffFileSection section;
  final SplitDiffRow row;
  final int rowIndex;
  final int? hunkStartLine;
  final bool isFirstInBody;
  final bool isLastInBody;
  final bool isLastInCard;
}

final class _ReviewCommentEntry extends _ReviewDiffEntry {
  const _ReviewCommentEntry({
    required this.section,
    required this.comment,
    required this.isFirstComment,
    required this.isLastComment,
  });

  final DiffFileSection section;
  final ReviewComment comment;
  final bool isFirstComment;
  final bool isLastComment;
}

class _DiffInspector extends StatefulWidget {
  const _DiffInspector({this.onOpenFile});

  final ValueChanged<String>? onOpenFile;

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
  String? _cachedDiffText;
  String? _pendingDiffText;
  List<DiffFileSection> _cachedDiffSections = const <DiffFileSection>[];
  Set<String> _cachedSectionPaths = const <String>{};

  // Per-diff derived caches for row-level virtualization.
  final Set<String> _collapsedFiles = <String>{};
  int _collapsedVersion = 0;
  final Map<String, List<({NumberedDiffLine numbered, int rawIndex})>> _visibleLinesByPath =
      <String, List<({NumberedDiffLine numbered, int rawIndex})>>{};
  final Map<String, List<SplitDiffRow>> _splitRowsByPath = <String, List<SplitDiffRow>>{};
  final Map<String, int> _firstLineNoByPath = <String, int>{};

  // Cached flattened entries rebuilt only when dependencies change.
  List<_ReviewDiffEntry> _cachedFlatEntries = const <_ReviewDiffEntry>[];
  List<DiffFileSection>? _flatCacheSectionsRef;
  String? _flatCacheSelectedFile;
  bool? _flatCacheSplitMode;
  int _flatCacheCollapsedVersion = -1;
  List<ReviewComment>? _flatCacheCommentsRef;

  void _resetDerivedDiffCaches() {
    _collapsedFiles.clear();
    _collapsedVersion++;
    _visibleLinesByPath.clear();
    _splitRowsByPath.clear();
    _firstLineNoByPath.clear();
    _cachedFlatEntries = const <_ReviewDiffEntry>[];
    _flatCacheSectionsRef = null;
  }

  void _ensureDiffParsed(String? rawDiff) {
    if (rawDiff == null || rawDiff.isEmpty) {
      _pendingDiffText = null;
      if (_cachedDiffText != null) {
        _cachedDiffText = null;
        _cachedDiffSections = const <DiffFileSection>[];
        _cachedSectionPaths = const <String>{};
        _resetDerivedDiffCaches();
      }
      return;
    }
    if (identical(rawDiff, _cachedDiffText) || rawDiff == _cachedDiffText) {
      _pendingDiffText = null;
      return;
    }
    if (rawDiff.length < UnifiedDiffParser.asyncIsolateThreshold) {
      _pendingDiffText = null;
      final sections = _parser.parseSections(rawDiff);
      _cachedDiffText = rawDiff;
      _cachedDiffSections = sections;
      _cachedSectionPaths = sections.map((s) => s.path).toSet();
      _resetDerivedDiffCaches();
      return;
    }
    if (identical(rawDiff, _pendingDiffText) || rawDiff == _pendingDiffText) {
      return;
    }
    _pendingDiffText = rawDiff;
    unawaited(_parseDiffAsync(rawDiff));
  }

  Future<void> _parseDiffAsync(String rawDiff) async {
    final sections = await _parser.parseSectionsAsync(rawDiff);
    if (!mounted) return;
    if (!identical(rawDiff, _pendingDiffText) && rawDiff != _pendingDiffText) {
      return;
    }
    setState(() {
      _cachedDiffText = rawDiff;
      _pendingDiffText = null;
      _cachedDiffSections = sections;
      _cachedSectionPaths = sections.map((s) => s.path).toSet();
      _resetDerivedDiffCaches();
    });
  }

  int _firstLineNoFor(DiffFileSection sec) {
    return _firstLineNoByPath.putIfAbsent(sec.path, () {
      for (final nl in sec.numberedLines) {
        final n = nl.newNumber ?? nl.oldNumber;
        if (n != null) return n;
      }
      return 1;
    });
  }

  List<({NumberedDiffLine numbered, int rawIndex})> _visibleLinesFor(
    DiffFileSection sec,
  ) {
    return _visibleLinesByPath.putIfAbsent(sec.path, () {
      final numbered = sec.numberedLines;
      final hasHunks = numbered.any((nl) => nl.line.kind == DiffLineKind.hunk);
      final out = <({NumberedDiffLine numbered, int rawIndex})>[];
      for (var i = 0; i < numbered.length; i++) {
        final nl = numbered[i];
        if (hasHunks && nl.line.kind == DiffLineKind.fileHeader) continue;
        out.add((numbered: nl, rawIndex: i));
      }
      return List<({NumberedDiffLine numbered, int rawIndex})>.unmodifiable(out);
    });
  }

  List<SplitDiffRow> _splitRowsFor(DiffFileSection sec) {
    return _splitRowsByPath.putIfAbsent(
      sec.path,
      () => List<SplitDiffRow>.unmodifiable(sec.toSplitRows()),
    );
  }

  List<_ReviewDiffEntry> _ensureFlatEntries(
    List<DiffFileSection> allSections,
    List<DiffFileSection> visibleSections, {
    required bool splitMode,
  }) {
    if (identical(_flatCacheSectionsRef, allSections) &&
        _flatCacheSelectedFile == _selectedFile &&
        _flatCacheSplitMode == splitMode &&
        _flatCacheCollapsedVersion == _collapsedVersion &&
        identical(_flatCacheCommentsRef, _comments)) {
      return _cachedFlatEntries;
    }

    Map<String, List<ReviewComment>>? commentsByPath;
    if (_comments.isNotEmpty) {
      commentsByPath = <String, List<ReviewComment>>{};
      for (final c in _comments) {
        (commentsByPath[c.path] ??= <ReviewComment>[]).add(c);
      }
    }

    final entries = <_ReviewDiffEntry>[];
    for (final sec in visibleSections) {
      final collapsed = _collapsedFiles.contains(sec.path);
      final secComments = commentsByPath?[sec.path] ?? const <ReviewComment>[];
      final hasComments = secComments.isNotEmpty;
      final firstLineNo = _firstLineNoFor(sec);

      if (collapsed) {
        entries.add(
          _ReviewFileHeaderEntry(
            section: sec,
            collapsed: true,
            hasBody: false,
            hasComments: hasComments,
            firstLineNo: firstLineNo,
          ),
        );
      } else if (splitMode) {
        final splitRows = _splitRowsFor(sec);
        entries.add(
          _ReviewFileHeaderEntry(
            section: sec,
            collapsed: false,
            hasBody: splitRows.isNotEmpty,
            hasComments: hasComments,
            firstLineNo: firstLineNo,
          ),
        );
        for (var i = 0; i < splitRows.length; i++) {
          final row = splitRows[i];
          final isLastInBody = i == splitRows.length - 1;
          entries.add(
            _ReviewSplitLineEntry(
              section: sec,
              row: row,
              rowIndex: i,
              hunkStartLine:
                  row.isHunk && row.left != null ? _parseHunkNewStart(row.left!.line.text) : null,
              isFirstInBody: i == 0,
              isLastInBody: isLastInBody,
              isLastInCard: isLastInBody && !hasComments,
            ),
          );
        }
      } else {
        final visibleLines = _visibleLinesFor(sec);
        entries.add(
          _ReviewFileHeaderEntry(
            section: sec,
            collapsed: false,
            hasBody: visibleLines.isNotEmpty,
            hasComments: hasComments,
            firstLineNo: firstLineNo,
          ),
        );
        for (var i = 0; i < visibleLines.length; i++) {
          final item = visibleLines[i];
          final isLastInBody = i == visibleLines.length - 1;
          entries.add(
            _ReviewUnifiedLineEntry(
              section: sec,
              numberedLine: item.numbered,
              rawLineIndex: item.rawIndex,
              rowIndex: i,
              hunkStartLine: item.numbered.line.kind == DiffLineKind.hunk
                  ? _parseHunkNewStart(item.numbered.line.text)
                  : null,
              isFirstInBody: i == 0,
              isLastInBody: isLastInBody,
              isLastInCard: isLastInBody && !hasComments,
            ),
          );
        }
      }

      for (var i = 0; i < secComments.length; i++) {
        entries.add(
          _ReviewCommentEntry(
            section: sec,
            comment: secComments[i],
            isFirstComment: i == 0,
            isLastComment: i == secComments.length - 1,
          ),
        );
      }
    }

    _cachedFlatEntries = entries;
    _flatCacheSectionsRef = allSections;
    _flatCacheSelectedFile = _selectedFile;
    _flatCacheSplitMode = splitMode;
    _flatCacheCollapsedVersion = _collapsedVersion;
    _flatCacheCommentsRef = _comments;
    return entries;
  }

  void _toggleFileCollapsed(String path) {
    setState(() {
      if (!_collapsedFiles.add(path)) {
        _collapsedFiles.remove(path);
      }
      _collapsedVersion++;
    });
  }

  String? _fullPathFor(DiffFileSection sec, String workspaceRoot) {
    if (sec.path.isEmpty || sec.path == 'changes') return null;
    if (p.isAbsolute(sec.path)) return sec.path;
    if (workspaceRoot.isEmpty) return sec.path;
    return p.join(workspaceRoot, sec.path);
  }

  String _patchForHunk(DiffFileSection sec, int startIndex) {
    final lines = sec.lines;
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
      'diff --git a/${sec.path} b/${sec.path}',
      ...header.where((h) => !h.startsWith('diff --git ')),
      ...hunkLines,
    ];
    return '${out.join('\n')}\n';
  }

  Future<void> _revertHunk(
    BuildContext context,
    DiffFileSection sec,
    int startIndex,
    String workspaceRoot,
  ) async {
    if (workspaceRoot.isEmpty) return;
    final patch = _patchForHunk(sec, startIndex);
    final bloc = context.read<WorkbenchBloc>();
    bloc.add(
      WorkbenchRevertHunkRequested(path: sec.path, patch: patch),
    );
  }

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
    final at = lineNo != null ? '$path:$lineNo' : path;
    final text = await showRuyiTextPromptDialog(
      context: context,
      title: tr(context, en: 'Review comment', zh: '评审评论'),
      titleStyle: RuyiTextStyles.title,
      subtitle: at,
      hintText: tr(
        context,
        en: 'Describe the issue or follow-up…',
        zh: '描述问题或后续动作…',
      ),
      width: 420,
      minLines: 2,
      maxLines: 5,
      submitOnEnter: false,
      cancelLabel: context.l10n.cancel,
      confirmLabel: context.l10n.save,
    );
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

  void _sendAllCommentsToChat() {
    if (_comments.isEmpty) return;
    final buf = StringBuffer(
      tr(context, en: 'Review comments:\n', zh: '评审意见：\n'),
    );
    for (final comment in _comments) {
      final at = comment.line != null ? '${comment.path}:${comment.line}' : comment.path;
      buf.writeln('- @$at — ${comment.body}');
    }
    context.read<WorkbenchBloc>().add(WorkbenchDraftAppended(buf.toString()));
    RuyiToast.show(
      context,
      tr(
        context,
        en: '${_comments.length} review comments added to composer',
        zh: '已将 ${_comments.length} 条评审意见添加到输入框',
      ),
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

  Widget _buildEmptyDiffState(
    BuildContext context,
    WorkbenchState state,
    RuyiPalette palette,
    int worktreeDirtyCount,
  ) {
    final scope = state.session.diffScope;
    final title = switch (scope) {
      'turn' => tr(context, en: 'No files changed in this turn', zh: '本轮未修改任何文件'),
      'session' => tr(
          context,
          en: 'No file changes in this session',
          zh: '本会话暂无文件变更',
        ),
      _ => tr(context, en: 'No uncommitted changes', zh: '工作区没有未提交变更'),
    };
    final showSwitchToWorktree = scope != 'worktree' && worktreeDirtyCount > 0;
    return InspectorEmptyState(
      icon: RuyiIcons.fileDiff,
      title: title,
      description: tr(
        context,
        en: 'Switch scope above, or review changes in another scope.',
        zh: '可切换上方范围，或查看其他范围的改动。',
      ),
      actions: [
        if (showSwitchToWorktree)
          FilledButton(
            key: const ValueKey('review_view_uncommitted'),
            style: FilledButton.styleFrom(
              minimumSize: const Size(0, 28),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              backgroundColor: palette.accent,
              foregroundColor: Theme.of(context).colorScheme.onPrimary,
              textStyle: RuyiTextStyles.caption.copyWith(fontWeight: FontWeight.w600),
              shape: RoundedRectangleBorder(borderRadius: RuyiRadius.radiusMd),
            ),
            onPressed: () {
              setState(() => _selectedFile = null);
              context
                  .read<WorkbenchBloc>()
                  .add(const WorkbenchDiffScopeChanged(scope: 'worktree'));
            },
            child: Text(
              tr(
                context,
                en: 'View uncommitted ($worktreeDirtyCount)',
                zh: '查看未提交变更 ($worktreeDirtyCount)',
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildDiffEntry(
    BuildContext context,
    _ReviewDiffEntry entry, {
    required RuyiPalette palette,
    required String workspaceRoot,
    required String? revertSnapshotId,
  }) {
    final cardBorderSide = BorderSide(
      color: palette.borderHairline.withValues(alpha: 0.9),
    );
    switch (entry) {
      case _ReviewFileHeaderEntry():
        return _ReviewFileHeaderRow(
          entry: entry,
          workspaceRoot: workspaceRoot,
          fullPath: _fullPathFor(entry.section, workspaceRoot),
          revertSnapshotId: revertSnapshotId,
          onToggleCollapsed: () => _toggleFileCollapsed(entry.section.path),
          onAddComment: () => _addReviewComment(entry.section.path, entry.firstLineNo),
          onOpenFile: widget.onOpenFile,
          onRevertFile: revertSnapshotId == null
              ? null
              : () => _confirmRevertFile(entry.section.path, revertSnapshotId),
        );
      case _ReviewUnifiedLineEntry():
        final line = entry.numberedLine.line;
        final isHunk = line.kind == DiffLineKind.hunk;
        final lineNo = isHunk
            ? entry.hunkStartLine
            : (entry.numberedLine.newNumber ?? entry.numberedLine.oldNumber);
        final canCommentLine = isHunk ||
            line.kind == DiffLineKind.added ||
            line.kind == DiffLineKind.removed ||
            line.kind == DiffLineKind.context;
        return Container(
          key: ValueKey('review-diff-row:${entry.section.path}:u:${entry.rowIndex}'),
          margin: entry.isLastInCard
              ? const EdgeInsets.only(bottom: RuyiSpace.sm)
              : EdgeInsets.zero,
          padding: EdgeInsets.only(
            top: entry.isFirstInBody ? 2 : 0,
            bottom: entry.isLastInBody ? 2 : 0,
          ),
          decoration: BoxDecoration(
            color: palette.bgCanvas,
            border: Border(
              left: cardBorderSide,
              right: cardBorderSide,
              bottom: entry.isLastInCard ? cardBorderSide : BorderSide.none,
            ),
          ),
          child: _DiffLineRow(
            line: line,
            oldNo: entry.numberedLine.oldNumber,
            newNo: entry.numberedLine.newNumber,
            alwaysShowActions: isHunk,
            onComment: canCommentLine
                ? () => _addReviewComment(entry.section.path, lineNo)
                : null,
            onRevert: isHunk && workspaceRoot.isNotEmpty
                ? () => _revertHunk(
                      context,
                      entry.section,
                      entry.rawLineIndex,
                      workspaceRoot,
                    )
                : null,
          ),
        );
      case _ReviewSplitLineEntry():
        final row = entry.row;
        final Widget content;
        if (row.isHunk && row.left != null) {
          content = _DiffLineRow(
            line: row.left!.line,
            alwaysShowActions: true,
            onComment: () => _addReviewComment(entry.section.path, entry.hunkStartLine),
          );
        } else {
          content = Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: row.left == null
                    ? const SizedBox(height: 18)
                    : _DiffLineRow(
                        line: row.left!.line,
                        oldNo: row.left!.oldNumber,
                        showOldNumber: true,
                        showNewNumber: false,
                        onComment: () => _addReviewComment(
                          entry.section.path,
                          row.left!.oldNumber,
                        ),
                      ),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: row.right == null
                    ? const SizedBox(height: 18)
                    : _DiffLineRow(
                        line: row.right!.line,
                        newNo: row.right!.newNumber,
                        showOldNumber: false,
                        showNewNumber: true,
                        onComment: () => _addReviewComment(
                          entry.section.path,
                          row.right!.newNumber,
                        ),
                      ),
              ),
            ],
          );
        }
        return Container(
          key: ValueKey('review-diff-row:${entry.section.path}:s:${entry.rowIndex}'),
          margin: entry.isLastInCard
              ? const EdgeInsets.only(bottom: RuyiSpace.sm)
              : EdgeInsets.zero,
          padding: EdgeInsets.only(
            top: entry.isFirstInBody ? 2 : 0,
            bottom: entry.isLastInBody ? 2 : 0,
          ),
          decoration: BoxDecoration(
            color: palette.bgCanvas,
            border: Border(
              left: cardBorderSide,
              right: cardBorderSide,
              bottom: entry.isLastInCard ? cardBorderSide : BorderSide.none,
            ),
          ),
          child: content,
        );
      case _ReviewCommentEntry():
        final comment = entry.comment;
        return Container(
          key: ValueKey('review-comment-row:${comment.id}'),
          margin: entry.isLastComment
              ? const EdgeInsets.only(bottom: RuyiSpace.sm)
              : EdgeInsets.zero,
          padding: EdgeInsets.fromLTRB(
            RuyiSpace.sm,
            entry.isFirstComment ? 6 : 0,
            RuyiSpace.sm,
            entry.isLastComment ? 6 : 4,
          ),
          decoration: BoxDecoration(
            color: palette.bgSidebar,
            border: Border(
              top: entry.isFirstComment
                  ? BorderSide(color: palette.borderHairline)
                  : BorderSide.none,
              left: cardBorderSide,
              right: cardBorderSide,
              bottom: entry.isLastComment ? cardBorderSide : BorderSide.none,
            ),
          ),
          child: Container(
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
                  onPressed: () => _sendCommentToChat(comment),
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
                  onPressed: () => _deleteReviewComment(comment),
                ),
              ],
            ),
          ),
        );
    }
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
        final diff = state.session.activeDiff;
        _ensureDiffParsed(diff?.diff);
        final sections = _cachedDiffSections;
        final sectionPaths = _cachedSectionPaths;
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
        final revertSnapshotId = (diff != null &&
                diff.fromSnapshotId.isNotEmpty &&
                diff.fromSnapshotId != 'HEAD' &&
                diff.fromSnapshotId != 'WORKTREE' &&
                diff.toSnapshotId != 'WORKTREE')
            ? diff.fromSnapshotId
            : null;

        final showRevertRow =
            state.session.lastPreSnapId != null || state.session.stagedRevertSeq != null;
        final showUntracked =
            diff != null && untrackedPaths.isNotEmpty && _selectedFile == null;
        final scope = state.session.diffScope;
        final currentScopeHasDiff =
            visibleSections.isNotEmpty || untrackedPaths.isNotEmpty;
        final worktreeDirtyCount = state.gitStatus != null &&
                state.gitStatus!.isRepo &&
                state.gitStatus!.dirty
            ? state.gitStatus!.changedCount
            : 0;
        final canCommit = state.activeSessionId != null &&
            isRealSession &&
            (knownDirty == null || knownDirty) &&
            (currentScopeHasDiff || scope == 'worktree');
        final downgradeCommit =
            !currentScopeHasDiff && scope != 'worktree' && worktreeDirtyCount > 0;

        return LayoutBuilder(
          builder: (context, constraints) {
            const minSplitDiffWidth = 560.0;
            final allowSplit = constraints.maxWidth >= minSplitDiffWidth;
            final effectiveSplitMode = allowSplit && _splitMode;
            final flatEntries = diff == null || visibleSections.isEmpty
                ? const <_ReviewDiffEntry>[]
                : _ensureFlatEntries(
                    sections,
                    visibleSections,
                    splitMode: effectiveSplitMode,
                  );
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
                        child: downgradeCommit
                            ? OutlinedButton(
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(0, 28),
                                  padding: const EdgeInsets.symmetric(horizontal: 12),
                                  side: BorderSide(color: palette.borderHairline),
                                  foregroundColor: palette.textPrimary,
                                  disabledForegroundColor: palette.textMuted,
                                  textStyle: RuyiTextStyles.caption.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: RuyiRadius.radiusMd,
                                  ),
                                ),
                                onPressed:
                                    canCommit ? () => _openCommitDialog(context) : null,
                                child: Text(
                                  tr(context, en: 'Commit changes', zh: '提交更改'),
                                ),
                              )
                            : FilledButton(
                                style: FilledButton.styleFrom(
                                  minimumSize: const Size(0, 28),
                                  padding: const EdgeInsets.symmetric(horizontal: 12),
                                  backgroundColor: palette.accent,
                                  foregroundColor: Theme.of(context).colorScheme.onPrimary,
                                  disabledBackgroundColor: palette.bgSubtle,
                                  disabledForegroundColor: palette.textMuted,
                                  textStyle: RuyiTextStyles.caption.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: RuyiRadius.radiusMd,
                                  ),
                                ),
                                onPressed:
                                    canCommit ? () => _openCommitDialog(context) : null,
                                child: Text(
                                  tr(context, en: 'Commit changes', zh: '提交更改'),
                                ),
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
              child: SelectionArea(
                child: CustomScrollView(
                  slivers: [
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(
                        RuyiSpace.md,
                        RuyiSpace.md,
                        RuyiSpace.md,
                        0,
                      ),
                      sliver: SliverToBoxAdapter(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _InspectorSectionCard(
                              padding: EdgeInsets.zero,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  if (state.session.snapshots.isEmpty)
                                    SizedBox(
                                      key: const ValueKey('snapshot_history_static'),
                                      height: 36,
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: RuyiSpace.md,
                                        ),
                                        child: Row(
                                          children: [
                                            Flexible(
                                              flex: 3,
                                              child: Row(
                                                children: [
                                                  Expanded(
                                                    child: Text(
                                                      tr(
                                                        context,
                                                        en: 'Snapshot history',
                                                        zh: '快照历史',
                                                      ),
                                                      maxLines: 1,
                                                      overflow: TextOverflow.ellipsis,
                                                      style: RuyiTextStyles.caption
                                                          .copyWith(
                                                        color: palette.textSecondary,
                                                        fontWeight: FontWeight.w600,
                                                      ),
                                                    ),
                                                  ),
                                                  const SizedBox(width: 6),
                                                  Container(
                                                    padding: const EdgeInsets.symmetric(
                                                      horizontal: 6,
                                                      vertical: 1,
                                                    ),
                                                    decoration: BoxDecoration(
                                                      color: palette.bgCanvas,
                                                      borderRadius: BorderRadius.circular(
                                                        RuyiRadius.pill,
                                                      ),
                                                    ),
                                                    child: Text(
                                                      '0',
                                                      style: RuyiTextStyles.caption
                                                          .copyWith(
                                                        color: palette.textMuted,
                                                        fontFeatures: const [
                                                          FontFeature.tabularFigures(),
                                                        ],
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            Flexible(
                                              flex: 2,
                                              child: Text(
                                                tr(
                                                  context,
                                                  en: 'No snapshots',
                                                  zh: '暂无快照',
                                                ),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                textAlign: TextAlign.right,
                                                style: RuyiTextStyles.caption.copyWith(
                                                  color: palette.textMuted,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    )
                                  else ...[
                                  InkWell(
                                    onTap: () => setState(
                                      () => _snapshotsExpanded = !_snapshotsExpanded,
                                    ),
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
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 6,
                                              vertical: 1,
                                            ),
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
                                    Divider(
                                      height: 1,
                                      color: palette.borderHairline.withValues(alpha: 0.7),
                                    ),
                                    Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: RuyiSpace.sm,
                                          vertical: 6,
                                        ),
                                        child: Column(
                                          children: [
                                            for (final snap
                                                in state.session.snapshots.reversed.take(12))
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
                                                        crossAxisAlignment:
                                                            CrossAxisAlignment.start,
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
                                                                Clipboard.setData(
                                                                  ClipboardData(
                                                                    text: snap.snapshotId,
                                                                  ),
                                                                );
                                                                RuyiToast.show(
                                                                  context,
                                                                  tr(
                                                                    context,
                                                                    en: 'Snapshot ID copied',
                                                                    zh: '已复制快照 ID',
                                                                  ),
                                                                  kind: RuyiToastKind.success,
                                                                  duration: const Duration(
                                                                    milliseconds: 1400,
                                                                  ),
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
                                                        tapTargetSize:
                                                            MaterialTapTargetSize.shrinkWrap,
                                                      ),
                                                      onPressed: () =>
                                                          context.read<WorkbenchBloc>().add(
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
                                          selected: !effectiveSplitMode,
                                          onTap: () => setState(() => _splitMode = false),
                                        ),
                                        Tooltip(
                                          message: allowSplit
                                              ? l10n.splitMode
                                              : tr(
                                                  context,
                                                  en: 'Widen the panel (≥ 560px) to use split diff',
                                                  zh: '拉宽面板（≥ 560px）以使用分栏对比',
                                                ),
                                          child: _CompactSegment(
                                            label: l10n.splitMode,
                                            selected: effectiveSplitMode,
                                            onTap: allowSplit
                                                ? () => setState(() => _splitMode = true)
                                                : null,
                                          ),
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
                                          style: RuyiTextStyles.caption.copyWith(
                                            color: palette.textPrimary,
                                          ),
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
                                      label: l10n.allFilesCount(
                                        sections.length + untrackedPaths.length,
                                      ),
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
                                _buildEmptyDiffState(
                                  context,
                                  state,
                                  palette,
                                  worktreeDirtyCount,
                                ),
                            ] else ...[
                              const SizedBox(height: RuyiSpace.lg),
                              _buildEmptyDiffState(
                                context,
                                state,
                                palette,
                                worktreeDirtyCount,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    if (flatEntries.isNotEmpty)
                      SliverPadding(
                        padding: const EdgeInsets.symmetric(horizontal: RuyiSpace.md),
                        sliver: SliverList.builder(
                          itemCount: flatEntries.length,
                          itemBuilder: (context, index) => _buildDiffEntry(
                            context,
                            flatEntries[index],
                            palette: palette,
                            workspaceRoot: workspaceRoot,
                            revertSnapshotId: revertSnapshotId,
                          ),
                        ),
                      ),
                    if (showUntracked)
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(
                          RuyiSpace.md,
                          RuyiSpace.sm,
                          RuyiSpace.md,
                          RuyiSpace.md,
                        ),
                        sliver: SliverToBoxAdapter(
                          child: _InspectorSectionCard(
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
                                        : () {
                                            if (widget.onOpenFile != null) {
                                              widget.onOpenFile!(filePath);
                                            } else {
                                              showRuyiFilePreview(
                                                context,
                                                workspaceRoot: workspaceRoot,
                                                relativePath: filePath,
                                              );
                                            }
                                          },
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
                                              border: Border.all(
                                                color: palette.success.withValues(alpha: 0.25),
                                              ),
                                            ),
                                            child: Text(
                                              'U',
                                              style: RuyiTextStyles.micro.copyWith(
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
                        ),
                      )
                    else
                      const SliverToBoxAdapter(child: SizedBox(height: RuyiSpace.md)),
                  ],
                ),
              ),
            ),
            if (_comments.isNotEmpty)
              Container(
                key: const ValueKey('review_comments_dock'),
                padding: const EdgeInsets.symmetric(
                  horizontal: RuyiSpace.md,
                  vertical: RuyiSpace.sm,
                ),
                decoration: BoxDecoration(
                  color: palette.bgSidebar,
                  border: Border(
                    top: BorderSide(
                      color: palette.borderHairline.withValues(alpha: 0.9),
                    ),
                  ),
                ),
                child: Row(
                  children: [
                    HugeIcon(
                      icon: RuyiIcons.newChat,
                      size: 13.5,
                      color: palette.accent,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        tr(
                          context,
                          en: '${_comments.length} review ${_comments.length == 1 ? 'comment' : 'comments'}',
                          zh: '已暂存 ${_comments.length} 条评审意见',
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: RuyiTextStyles.caption.copyWith(
                          color: palette.textPrimary,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    const SizedBox(width: RuyiSpace.sm),
                    FilledButton(
                      key: const ValueKey('review_send_all_comments_btn'),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 28),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        backgroundColor: palette.accent,
                        foregroundColor: Theme.of(context).colorScheme.onPrimary,
                        textStyle: RuyiTextStyles.caption.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: RuyiRadius.radiusMd,
                        ),
                      ),
                      onPressed: _sendAllCommentsToChat,
                      child: Text(
                        tr(context, en: 'Send to chat', zh: '发送到对话'),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        );
          },
        );
      },
    );
  }
}

class _ReviewFileHeaderRow extends StatelessWidget {
  const _ReviewFileHeaderRow({
    required this.entry,
    required this.workspaceRoot,
    required this.fullPath,
    required this.revertSnapshotId,
    required this.onToggleCollapsed,
    required this.onAddComment,
    required this.onRevertFile,
    this.onOpenFile,
  });

  final _ReviewFileHeaderEntry entry;
  final String workspaceRoot;
  final String? fullPath;
  final String? revertSnapshotId;
  final VoidCallback onToggleCollapsed;
  final VoidCallback onAddComment;
  final VoidCallback? onRevertFile;
  final ValueChanged<String>? onOpenFile;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final sec = entry.section;
    final baseName = p.basename(sec.path);
    final dirName = p.dirname(sec.path);
    final displayTitle = baseName.isEmpty || baseName == '.' ? sec.path : baseName;
    final borderColor = palette.borderHairline.withValues(alpha: 0.9);
    return Container(
      key: ValueKey('review-file-header:${sec.path}'),
      margin: entry.isStandalone ? const EdgeInsets.only(bottom: RuyiSpace.sm) : EdgeInsets.zero,
      decoration: BoxDecoration(
        color: palette.bgSidebar,
        border: Border.all(color: borderColor),
        borderRadius: entry.isStandalone
            ? RuyiRadius.radiusMd
            : const BorderRadius.vertical(top: Radius.circular(RuyiRadius.md)),
      ),
      padding: const EdgeInsets.fromLTRB(6, 4, 4, 4),
      child: Row(
        children: [
          InkWell(
            key: ValueKey('review-file-toggle:${sec.path}'),
            onTap: onToggleCollapsed,
            borderRadius: RuyiRadius.radiusXs,
            child: Padding(
              padding: const EdgeInsets.all(2),
              child: HugeIcon(
                icon: entry.collapsed ? RuyiIcons.chevronRight : RuyiIcons.chevronDown,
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
                      fontWeight: FontWeight.w600,
                      color: palette.textPrimary,
                    ),
                  ),
                  if (dirName.isNotEmpty && dirName != '.')
                    Text(
                      dirName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: RuyiTextStyles.micro.copyWith(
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
              if (revertSnapshotId != null)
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
                  onRevertFile?.call();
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
                  onAddComment();
                case 'preview':
                  if (onOpenFile != null) {
                    onOpenFile!(sec.path);
                  } else {
                    await showRuyiFilePreview(
                      context,
                      workspaceRoot: workspaceRoot,
                      relativePath: sec.path,
                    );
                  }
                case 'editor':
                  if (fullPath != null) {
                    await MacosBridge.openInEditor(fullPath!, line: entry.firstLineNo);
                  }
                case 'reveal':
                  if (fullPath != null) {
                    await MacosBridge.revealInFinder(fullPath!);
                  }
              }
            },
          ),
        ],
      ),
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
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final enabled = onTap != null;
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
            color: !enabled
                ? palette.textMuted.withValues(alpha: 0.6)
                : (selected ? palette.textPrimary : palette.textSecondary),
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

class _DiffLineRow extends StatefulWidget {
  const _DiffLineRow({
    required this.line,
    this.oldNo,
    this.newNo,
    this.showOldNumber = true,
    this.showNewNumber = true,
    this.alwaysShowActions = false,
    this.onComment,
    this.onRevert,
  });

  final DiffLine line;
  final int? oldNo;
  final int? newNo;
  final bool showOldNumber;
  final bool showNewNumber;
  final bool alwaysShowActions;
  final VoidCallback? onComment;
  final VoidCallback? onRevert;

  @override
  State<_DiffLineRow> createState() => _DiffLineRowState();
}

class _DiffLineRowState extends State<_DiffLineRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final line = widget.line;
    final (bg, fg) = switch (line.kind) {
      DiffLineKind.added => (palette.bgDiffAdded, palette.diffAddedText),
      DiffLineKind.removed => (palette.bgDiffRemoved, palette.diffRemovedText),
      DiffLineKind.hunk => (palette.bgDiffHunk, palette.diffHunkText),
      DiffLineKind.fileHeader => (Colors.transparent, palette.textPrimary),
      DiffLineKind.context => (Colors.transparent, palette.textSecondary),
    };
    final showNumbers =
        line.kind != DiffLineKind.fileHeader && line.kind != DiffLineKind.hunk;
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
    final showActions = widget.alwaysShowActions || _hovered;
    return MouseRegion(
      onEnter: (_) {
        if (!_hovered) setState(() => _hovered = true);
      },
      onExit: (_) {
        if (_hovered) setState(() => _hovered = false);
      },
      child: Container(
        width: double.infinity,
        color: bg,
        padding: EdgeInsets.symmetric(
          horizontal: line.kind == DiffLineKind.hunk ? 6 : 4,
          vertical: line.kind == DiffLineKind.hunk ? 4 : 1,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (showNumbers && (widget.showOldNumber || widget.showNewNumber)) ...[
              if (widget.showOldNumber)
                SizedBox(
                  width: 26,
                  child: Text(
                    widget.oldNo?.toString() ?? '',
                    textAlign: TextAlign.right,
                    style: numStyle,
                  ),
                ),
              if (widget.showOldNumber && widget.showNewNumber) const SizedBox(width: 2),
              if (widget.showNewNumber)
                SizedBox(
                  width: 26,
                  child: Text(
                    widget.newNo?.toString() ?? '',
                    textAlign: TextAlign.right,
                    style: numStyle,
                  ),
                ),
              const SizedBox(width: 6),
            ],
            Expanded(
              child: plain
                  ? Text(
                      line.text,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                      style: lineStyle,
                    )
                  : Text.rich(
                      highlightCode(line.text, palette: palette, baseStyle: lineStyle),
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                    ),
            ),
            if (widget.onComment != null && showActions)
              Tooltip(
                message: tr(context, en: 'Add review comment', zh: '添加评审评论'),
                child: InkWell(
                  onTap: widget.onComment,
                  borderRadius: RuyiRadius.radiusXs,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                    child: HugeIcon(
                      icon: widget.alwaysShowActions ? RuyiIcons.newChat : RuyiIcons.plus,
                      size: 12,
                      color: widget.alwaysShowActions ? palette.textMuted : palette.accent,
                    ),
                  ),
                ),
              ),
            if (widget.onRevert != null && showActions)
              InkWell(
                onTap: widget.onRevert,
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
      ),
    );
  }
}
