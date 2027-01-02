part of '../inspector_shell.dart';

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
          Semantics(
            button: true,
            expanded: !entry.collapsed,
            label: sec.path,
            child: InkWell(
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
            tooltip: context.l10n.reviewTabFileActions,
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
                  child: Text(context.l10n.reviewTabRevertFileToSnapshot),
                ),
              PopupMenuItem(
                value: 'copy',
                child: Text(context.l10n.reviewTabCopyFileDiff),
              ),
              PopupMenuItem(
                value: 'comment',
                child: Text(context.l10n.reviewTabAddReviewComment),
              ),
              if (fullPath != null)
                PopupMenuItem(
                  value: 'preview',
                  child: Text(context.l10n.reviewTabPreviewFile),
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
                    context.l10n.reviewTabFileDiffCopied,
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
              Semantics(
                button: true,
                label: context.l10n.reviewTabAddReviewComment,
                child: Tooltip(
                  message: context.l10n.reviewTabAddReviewComment,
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
              ),
            if (widget.onRevert != null && showActions)
              Semantics(
                button: true,
                label: context.l10n.reviewTabRevertHunk,
                child: Tooltip(
                  message: context.l10n.reviewTabRevertHunk,
                  child: InkWell(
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
                ),
              ),
          ],
        ),
      ),
    );
  }
}
